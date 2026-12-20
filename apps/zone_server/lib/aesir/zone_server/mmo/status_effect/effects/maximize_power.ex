defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.MaximizePower do
  @moduledoc """
  Maximize Power (SC_MAXIMIZEPOWER).

  Forces weapon variance to its maximum, suppresses natural SP regeneration,
  and drains one SP at the caster-provided per-level tick interval on SP-using
  holders. For monsters the status lasts ten seconds without upkeep.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_maximizepower,
    remove_on_death: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    target_types: [:player, :mob, :homunculus],
    calc_flags: [:atk],
    icon: :maximize

  import Aesir.ZoneServer.Mmo.StatusEffect.Helpers, only: [consume_sp: 2]

  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.Resource

  @impl true
  def resolve_duration({:mob, _id}, instance, _duration), do: {10_000, instance}
  def resolve_duration(_target, instance, _duration), do: {nil, instance}

  @impl true
  @spec modifiers(StatusEntry.t(), map()) :: %{
          max_weapon_damage: true,
          no_natural_sp_regen: true
        }
  def modifiers(_instance, _context), do: %{max_weapon_damage: true, no_natural_sp_regen: true}

  @impl true
  @spec on_tick(Definition.target(), StatusEntry.t(), map()) :: {:ok, StatusEntry.t()} | :remove
  def on_tick({:player, _id} = target, instance, %{target: %{sp: sp}}) when sp > 0 do
    consume_sp(target, 1)
    {:ok, instance}
  end

  def on_tick({:homunculus, _id} = target, instance, %{target: %{sp: sp}}) when sp > 0 do
    Resource.drain_sp(target, 1)
    {:ok, instance}
  end

  def on_tick({:mob, _id}, instance, _context), do: {:ok, instance}
  def on_tick(_target, _instance, _context), do: :remove
end
