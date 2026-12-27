defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Cloaking do
  @moduledoc """
  Cloaking (SC_CLOAKING).

  In renewal and pre-renewal, conceals its holder, doubles CRIT, and applies
  wall-sensitive movement speed. Wall-adjacent haste keeps only the strongest
  haste buff; open-ground slows remain additive. Player movement commands
  refresh the stored adjacency branch. Active damage breaks it. A logout saves
  it; restoring it at login fails, as starting it does, for a player whose
  learned Cloaking is below level 3 with no impassable neighbouring cell.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_cloaking,
    no_dispel: true,
    no_clear_buff: false,
    properties: [:buff, :conceals],
    calc_flags: [:cri, :speed],
    flags: [:cloak, :no_pick_item, :stop_attacking, :remove_on_damaged, :on_touch],
    icon: :cloaking,
    option: :cloak

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Upkeep
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @cloaking 135

  @impl true
  @spec on_apply(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()} | {:error, :impassable_neighbor_required}
  def on_apply({:player, unit_id}, %StatusEntry{val4: flags} = instance, context)
      when context.loaded or Bitwise.band(flags, 6) == 6 do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, %PlayerState{} = player, _pid}} -> restore(player, instance)
      _ -> {:ok, instance}
    end
  end

  def on_apply(_target, instance, _context), do: {:ok, instance}

  defp restore(player, instance) do
    adjacent? = MapCache.adjacent_impassable?(player.map_name, player.x, player.y)

    if PlayerStats.skill_level(player.stats, @cloaking) < 3 and not adjacent?,
      do: {:error, :impassable_neighbor_required},
      else: {:ok, %{instance | state: Map.put(instance.state, :adjacent_impassable?, adjacent?)}}
  end

  @impl true
  @spec modifiers(StatusEntry.t(), map()) :: %{
          critical_rate: 100,
          movement_speed: integer(),
          haste_rate: non_neg_integer()
        }
  def modifiers(%StatusEntry{val1: level, state: state}, _context) when level in 1..10 do
    adjacent? = Map.get(state, :adjacent_impassable?, false)

    %{
      critical_rate: 100,
      movement_speed: if(adjacent?, do: 0, else: movement_modifier(level)),
      haste_rate: if(adjacent?, do: min(25, 3 * level - 3), else: 0)
    }
  end

  # A structurally-valid sc_cloaking entry whose level falls outside the
  # learnable 1..10 range (e.g. a level-less status applied directly by a
  # utility/test path) must not crash the modifier pipeline and take the unit's
  # whole stat recalculation down with it. Keep the concealment CRIT bonus and
  # contribute no speed delta, since no level-specific branch applies.
  def modifiers(%StatusEntry{}, _context),
    do: %{critical_rate: 100, movement_speed: 0, haste_rate: 0}

  @impl true
  @spec on_movement_intent(Definition.target(), StatusEntry.t(), map(), Definition.context()) ::
          {:ok, StatusEntry.t()} | :remove
  def on_movement_intent(
        {:player, _unit_id},
        %StatusEntry{val1: level} = instance,
        %{map: map, x: x, y: y},
        _context
      ) do
    adjacent? = MapCache.adjacent_impassable?(map, x, y)

    if level in 1..2 and not adjacent? do
      :remove
    else
      {:ok, %{instance | state: Map.put(instance.state, :adjacent_impassable?, adjacent?)}}
    end
  end

  def on_movement_intent({:mob, _unit_id}, instance, _position, _context),
    do: {:ok, instance}

  @impl true
  @spec on_committed_action(
          Definition.target(),
          StatusEntry.t(),
          Definition.committed_action(),
          Definition.context()
        ) :: {:ok, StatusEntry.t()} | :remove
  def on_committed_action(_target, %StatusEntry{val4: flags} = instance, :normal_attack, _context)
      when Bitwise.band(flags, 2) != 0, do: {:ok, instance}

  def on_committed_action(_target, %StatusEntry{val4: flags} = instance, {:skill, _}, _context)
      when Bitwise.band(flags, 4) != 0, do: {:ok, instance}

  def on_committed_action({:player, _unit_id}, instance, {:skill, @cloaking}, _context),
    do: {:ok, instance}

  def on_committed_action({:player, _unit_id}, _instance, :normal_attack, _context), do: :remove

  def on_committed_action({:player, _unit_id}, _instance, {:skill, _skill_id}, _context),
    do: :remove

  def on_committed_action({:mob, _unit_id}, _instance, :normal_attack, _context), do: :remove

  def on_committed_action({:mob, _unit_id}, instance, {:skill, _skill_id}, _context),
    do: {:ok, instance}

  @impl true
  @spec on_tick(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()} | :remove
  def on_tick({:player, _unit_id} = target, instance, _context) do
    case Upkeep.charge(target, instance, 1) do
      :ok -> {:ok, instance}
      {:error, :not_found} -> :remove
    end
  end

  def on_tick({:mob, _unit_id}, instance, _context), do: {:ok, instance}

  defp movement_modifier(level) when level in 1..2, do: 300
  defp movement_modifier(level), do: 30 - 3 * level
end
