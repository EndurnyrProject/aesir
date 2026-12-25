defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ChaseWalk do
  @moduledoc """
  Chase Walk conceals its holder in both modes. The holder cannot attack, pick up
  items or use any skill but Chase Walk. Active damage, a map change and death end
  it; ending it re-checks a warp under the player.

  At the start, the walk takes a `35 - 5 * level` percent slow, or subtracts 40
  from that for a Rogue-linked holder. That haste replaces other slows for a
  player unless Tunnel Drive applies. Gaining or losing the link does not change
  the walk's speed adjustment.

  Every 10 s, the walk drains `10 + 2 * level` SP, five times as much when
  started on a GvG or battleground map. An unpaid drain ends the walk; a monster
  has no SP to pay. A paid drain grants the STR bonus if it is not already held,
  for 300 s with the Rogue link at the drain and 30 s without it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_chasewalk,
    permanent: true,
    remove_on_death: true,
    no_dispel: true,
    no_clear_buff: false,
    properties: [:buff, :conceals, :prevents_attack],
    calc_flags: [:speed],
    flags: [
      :no_pick_item,
      :stop_attacking,
      :remove_on_damaged,
      :on_touch,
      :no_clearance,
      :no_banishing_buster
    ],
    remove_on_map_change: true,
    tick_interval: 10_000,
    icon: :chasewalk,
    option: [:cloak, :chasewalk]

  import Bitwise

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Upkeep
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @str_duration 30_000

  @doc "Fixes the speed adjustment and drain when the walk starts; a restore keeps both."
  @impl true
  @spec on_apply(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()}
  def on_apply(_target, instance, %{loaded: true}), do: {:ok, instance}

  def on_apply({unit_type, unit_id} = target, %StatusEntry{val1: level} = instance, _context) do
    slow = 35 - 5 * level - if(SoulLink.held?(target, :rogue), do: 40, else: 0)
    cost = (10 + 2 * level) * if(costly_map?(unit_type, unit_id), do: 5, else: 1)
    {:ok, %{instance | val3: slow, val4: cost}}
  end

  defp costly_map?(unit_type, unit_id) do
    case SpatialIndex.get_unit_position(unit_type, unit_id) do
      {:ok, {_x, _y, map}} -> MapFlags.gvg2?(map) or MapFlags.get(map, :battleground)
      {:error, :not_found} -> false
    end
  end

  @impl true
  @spec modifiers(StatusEntry.t(), map()) :: %{movement_speed: non_neg_integer()}
  def modifiers(%StatusEntry{val3: slow}, _context), do: %{movement_speed: max(slow, 0)}

  @impl true
  @spec on_tick(Definition.target(), StatusEntry.t(), Definition.context()) ::
          {:ok, StatusEntry.t()} | :remove
  def on_tick({:player, _unit_id} = target, %StatusEntry{val4: cost} = instance, _context) do
    case Upkeep.charge(target, instance, cost) do
      :ok -> {:ok, instance}
      {:error, :not_found} -> :remove
    end
  end

  def on_tick({:mob, unit_id}, %StatusEntry{val1: level} = instance, _context) do
    grant_str(:mob, unit_id, level, [])
    {:ok, instance}
  end

  @doc "Grants the STR bonus once the player holder paid the drain, in its session."
  @impl true
  @spec after_upkeep(Definition.target(), StatusEntry.t(), non_neg_integer()) :: :ok
  def after_upkeep({:player, unit_id}, %StatusEntry{val1: level}, _sp_left),
    do: grant_str(:player, unit_id, level, owner_refresh: :notify)

  defp grant_str(unit_type, unit_id, level, opts) do
    unless StatusStorage.has_status?(unit_type, unit_id, :sc_chasewalk2) do
      duration = @str_duration * if(SoulLink.held?({unit_type, unit_id}, :rogue), do: 10, else: 1)

      Interpreter.apply_status(
        unit_type,
        unit_id,
        :sc_chasewalk2,
        [
          val1: 1 <<< (level - 1),
          duration: duration,
          caster_id: unit_id,
          source_type: unit_type
        ] ++ opts
      )
    end

    :ok
  end
end
