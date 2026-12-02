defmodule Aesir.ZoneServer.Mmo.Skill.TaekwonRunning do
  @moduledoc """
  TaeKwon Running's movement policy, the end of a run and the unarmed bonuses
  of the Running level.

  A run heads in the direction its holder faced when Running started. From the
  cell the holder stands on, it covers up to 14 cells, stopping before the first
  cell that cannot be walked or that holds a player, a monster or an NPC (hidden
  and disabled NPCs aside). A run with fewer than two cells is a collision. The
  holder's session walks the run and, while still running, starts the next one
  where it ends (`Unit.Player.Handlers.MovementHandler`).

  Ending Running grants Spurt when the holder was still running, Running is
  level 7 or more, it ran for at most one second and a player holder wields no
  weapon in either hand. A collision and Flying Kick stop running first, so
  they never grant it.

  In both modes a Running level adds 10 ATK per level to an unarmed hand's
  masteries, and 10 per level to Tornado, Heel Drop, Roundhouse and Counter
  kicks made with both hands unarmed (`kick_atk/1`).
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition, as: SkillDefinition
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkRun
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shop.Registry, as: ShopRegistry
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @tk_run_id 411
  @reach 14
  @spurt_level 7
  @spurt_window 1_000

  @doc "Whether the caster holds Running."
  @spec active?(Active.caster()) :: boolean()
  def active?(caster) do
    adapter = Caster.for(caster)
    StatusStorage.has_status?(adapter.unit_type(caster), adapter.id(caster), :sc_run)
  end

  @doc """
  The cells a run from `{x, y}` facing `dir` walks, in order, or `:blocked`
  when it would cover fewer than two cells.
  """
  @spec path(String.t(), {integer(), integer()}, 0..7) ::
          {:ok, [{integer(), integer()}]} | :blocked
  def path(map_name, {x, y}, dir) do
    {dx, dy} = Geometry.facing_delta(dir)

    cells =
      Enum.reduce_while(1..@reach, [], fn step, cells ->
        cell = {x + dx * step, y + dy * step}
        if open?(map_name, cell), do: {:cont, [cell | cells]}, else: {:halt, cells}
      end)

    case cells do
      [_, _ | _] -> {:ok, Enum.reverse(cells)}
      _short -> :blocked
    end
  end

  defp open?(map_name, {x, y}),
    do: Cell.traversable?(map_name, x, y) and not occupied?(map_name, x, y)

  @doc """
  Whether a run cannot enter `{x, y}` for what stands on it: any player or
  monster, or an NPC, warp or shop that is not hidden or disabled.
  """
  @spec occupied?(String.t(), integer(), integer()) :: boolean()
  def occupied?(map_name, x, y) do
    Enum.any?(SpatialIndex.units_in_cell(map_name, x, y), fn {type, _id} ->
      type in [:player, :mob]
    end) or npc_on?(map_name, x, y)
  end

  defp npc_on?(map_name, x, y) do
    Enum.any?(NpcRegistry.entries_at(map_name, x, y), fn {_module, placement} ->
      not NpcSession.hidden?(NpcRegistry.entity_id(placement))
    end) or warp_on?(map_name, x, y) or shop_on?(map_name, x, y)
  end

  defp warp_on?(map_name, x, y) do
    case Warps.for_map(map_name) do
      {:ok, warps} ->
        Enum.any?(warps, fn %Warp{} = warp ->
          warp.x == x and warp.y == y and not NpcSession.hidden?(warp)
        end)

      :error ->
        false
    end
  end

  defp shop_on?(map_name, x, y) do
    case ShopRegistry.by_cell(map_name, x, y) do
      {:ok, %Shop{} = shop} -> not NpcSession.hidden?(ShopRegistry.entity_id(shop))
      :error -> false
    end
  end

  @doc "Running started on `target`: a player's session starts it running."
  @spec started(Definition.target()) :: :ok
  def started({:player, id}) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) -> PlayerSession.run(pid)
      _missing -> :ok
    end
  end

  def started(_target), do: :ok

  @doc """
  Running ended on `target`: Spurt starts when the holder earned it, then a
  player's session stops the run walk this Running drove.
  """
  @spec ended(Definition.target(), StatusEntry.t(), Definition.context()) :: :ok
  def ended({unit_type, unit_id} = target, %StatusEntry{} = entry, _context) do
    if spurt?(target, entry) do
      StatusInterpreter.apply_status(unit_type, unit_id, :sc_spurt,
        val1: entry.val1,
        duration: spurt_duration(entry.val1),
        caster_id: unit_id,
        source_type: unit_type,
        owner_refresh: :notify
      )
    end

    notify_end(target, entry)
  end

  defp spurt?(target, %StatusEntry{val1: level, val4: 1} = entry) when level >= @spurt_level,
    do: Helpers.elapsed_ms(entry) <= @spurt_window and unarmed_holder?(target)

  defp spurt?(_target, _entry), do: false

  defp unarmed_holder?({:player, id}) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, %PlayerState{stats: stats}, _pid}} -> unarmed?(stats)
      _missing -> false
    end
  end

  defp unarmed_holder?(_target), do: true

  defp spurt_duration(level), do: SkillDefinition.duration2_at_level(TkRun.definition(), level)

  defp notify_end({:player, id}, %StatusEntry{generation: generation})
       when is_integer(generation) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) -> PlayerSession.run_ended(pid, generation)
      _missing -> :ok
    end
  end

  defp notify_end(_target, _entry), do: :ok

  @doc """
  Marks the holder as no longer running, so ending its Running grants no
  Spurt (a collision, Flying Kick).
  """
  @spec stop_running(Unit.unit_type(), integer()) :: :ok
  def stop_running(unit_type, unit_id),
    do: StatusStorage.update_status(unit_type, unit_id, :sc_run, &%{&1 | val4: 0})

  @doc """
  Flying Kick's stop of a running player before its hit: it stops running
  without earning Spurt, Running ends and the walk stops where the player
  stands.
  """
  @spec stop_for_kick(PlayerState.t()) :: PlayerState.t()
  def stop_for_kick(%PlayerState{character_id: id} = player) do
    :ok = stop_running(:player, id)
    :ok = StatusInterpreter.remove_status(:player, id, :sc_run, owner_refresh: :notify)
    %{PlayerState.stop_walking(player) | running: nil}
  end

  @doc "Whether a player wields no weapon in either hand; a shield is no weapon."
  @spec unarmed?(PlayerStats.t() | nil) :: boolean()
  def unarmed?(%PlayerStats{equipment: %Equipment{} = equipment}) do
    PlayerStats.weapon_type(equipment) == :fist and
      (is_nil(equipment.left_hand) or PlayerStats.shield?(equipment))
  end

  def unarmed?(_stats), do: true

  @doc """
  The ATK Running adds to a stance kick: 10 per Running level for a player with
  both hands unarmed, else 0.
  """
  @spec kick_atk(Active.caster()) :: non_neg_integer()
  def kick_atk(%PlayerState{stats: %PlayerStats{} = stats}) do
    if unarmed?(stats), do: 10 * PlayerStats.skill_level(stats, @tk_run_id), else: 0
  end

  def kick_atk(_caster), do: 0
end
