defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlTeleport do
  @moduledoc """
  Teleport (AL_TELEPORT). In both modes the cast spends 10 or 9 SP before
  offering a random cell on the current map, plus the save point at level 2.
  Cancelling leaves the caster in place. The selected warp is staged on
  `pending_warp` for the player's session.

  A mob caster has no `pending_warp` staging step: it relocates immediately
  via `MobSession.teleport/1`, a cast to the mob's own session pid, regardless
  of level.

  A Butterfly Wing casts level 3: a direct warp to the save point with no menu
  and no effect.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 26,
    name: :al_teleport,
    requires: [],
    display_name: "Teleport",
    max_level: 2,
    target_type: :self,
    damage_kind: :magic,
    sp_cost: [10, 9]

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Menu
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @behaviour Active
  @behaviour Menu

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, target, level, definition),
    do: cast_with_origin(caster, target, level, definition, :normal)

  @doc """
  A monster warps without an effect. A player's cast shows its effect when it
  would offer the destination menu: not when automatic, not from an item at
  level 1, and not at the wing's level 3.
  """
  @impl Active
  @spec cast_with_origin(
          Active.caster(),
          Active.target(),
          pos_integer(),
          Definition.t(),
          Active.cast_origin()
        ) :: {:ok, Active.caster()}
  def cast_with_origin(
        %MobState{process_pid: pid} = caster,
        _target,
        _level,
        _definition,
        _origin
      ) do
    MobSession.teleport(pid)
    {:ok, caster}
  end

  def cast_with_origin(caster, :self, level, definition, origin) do
    if Origin.autocast?({:player, caster.character_id}) or {origin, level} == {:item, 1} or
         level == 3 do
      warp(caster, level)
    else
      Effect.show(caster, :self, level, definition)

      offer = %{
        skill_id: definition.id,
        kind: :OPTIONS,
        level: level,
        entry_ids: Enum.to_list(1..level),
        labels: if(level == 1, do: ["Random"], else: ["Random", caster.save_map])
      }

      {:ok, %{caster | pending_menu_offer: offer}}
    end
  end

  @impl Menu
  def on_menu_reply(caster, %{id: 1}, _level), do: warp(caster, 1)
  def on_menu_reply(caster, %{id: 2}, 2), do: warp(caster, 2)
  def on_menu_reply(_caster, _selection, _level), do: {:error, :invalid_target}

  # A Teleport that follows another can start on a map another node runs.
  defp warp(%{map_name: map} = caster, 1) do
    case Owner.call(map, Cell, :random_traversable, [map], kind: :read, timeout: 1_000) do
      {:ok, {:ok, {x, y}}} -> {:ok, %{caster | pending_warp: {map, x, y}}}
      _no_cell -> {:ok, caster}
    end
  end

  defp warp(caster, level) when level in [2, 3] do
    {:ok, %{caster | pending_warp: {caster.save_map, caster.save_x, caster.save_y}}}
  end
end
