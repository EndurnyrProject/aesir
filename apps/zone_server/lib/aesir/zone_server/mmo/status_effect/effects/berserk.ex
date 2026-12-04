defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Berserk do
  @moduledoc """
  Berserk (SC_BERSERK) triples maximum HP, suppresses recovery and most player
  actions, grants an infinite Endure rider, and drains 5% maximum HP every ten
  seconds. Renewal adds 200 to every weapon attack's skill ratio and 15 ASPD;
  pre-renewal adds 100 to the ratio and 30% ASPD rate. Natural expiry reduces
  HP to 100, but Dispel does not. Every end drops the Endure rider and blocks
  natural HP and SP regeneration for 300 seconds (a Regeneration with `val4`).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_berserk,
    no_dispel: false,
    no_clear_buff: false,
    no_save: true,
    properties: [
      :buff,
      :prevents_skills,
      :prevents_items,
      :prevents_chat,
      :prevents_equip_change
    ],
    target_types: [:player],
    tick_interval: 10_000,
    prevented_by: [:sc_saturdaynightfever, :sc__bloodylust],
    icon: :berserk,
    opt3: :berserk

  import Bitwise

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @end_hp 100
  @regen_hp 0x01
  @regen_sp 0x02

  @impl true
  def defense_step(_channel, _entry, _value, _context), do: {:set, 0}

  @impl true
  def modifiers(_instance, _context) do
    shared = %{
      max_hp_rate: 200,
      skill_ratio: if(GameMode.mode() == :renewal, do: 200, else: 100),
      flee_rate: -50,
      def_override: 0,
      mdef_override: 0,
      mdef2_rate: -100,
      haste_rate: 25,
      no_regen: true
    }

    Map.merge(
      shared,
      if(GameMode.mode() == :renewal,
        do: %{aspd_rate_strongest: 15},
        else: %{aspd_rate_strongest: 30}
      )
    )
  end

  @impl true
  def on_apply({:player, id} = target, instance, _context) do
    _ =
      Interpreter.apply_status(:player, id, :sc_endure,
        val1: 10,
        val4: 1,
        duration: 300_000,
        caster_id: id
      )

    Helpers.set_vitals(target, hp: :max, sp: 0)
    {:ok, Helpers.put_state(instance, :penalty_armed, true)}
  end

  @impl true
  def on_tick(target, instance, %{target: %{hp: hp, max_hp: max_hp}}) do
    drain = div(max_hp * 5, 100)

    cond do
      hp <= drain ->
        :remove

      hp - drain <= 100 ->
        Helpers.deal_damage(target, drain)
        :remove

      true ->
        Helpers.deal_damage(target, drain)
        {:ok, instance}
    end
  end

  @doc "Ends held Berserk after HP loss leaves the holder alive at or below 100 HP."
  @spec end_on_hp_loss(:player | :mob, integer(), integer(), integer()) :: :ok
  def end_on_hp_loss(type, id, before, hp) when hp in 1..@end_hp and hp < before do
    with %StatusEntry{} = entry <- StatusStorage.get_status(type, id, :sc_berserk) do
      Interpreter.remove_status_if_current(type, id, :sc_berserk, entry, target_hp: hp)
    end

    :ok
  end

  def end_on_hp_loss(_type, _id, _before, _hp), do: :ok

  @impl true
  def on_damage(_target, _instance, _damage_info, %{target: %{hp: hp}}) when hp <= @end_hp,
    do: :remove

  def on_damage(_target, instance, _damage_info, _context), do: {:ok, instance}

  @impl true
  def on_expire({type, id} = target, %StatusEntry{state: state}, %{target: target_stats}) do
    penalize(target, state, target_stats)

    case StatusStorage.get_status(type, id, :sc_endure) do
      %StatusEntry{val4: 1} -> Interpreter.remove_status(type, id, :sc_endure)
      _ -> :ok
    end

    block_regeneration(type, id, target_stats)
  end

  # A holder already gone from the world has no HP left to set. The owner
  # applies the cap to its live HP, since it may have committed a lower HP
  # after this expiry read the published one.
  defp penalize(_target, _state, target_stats) when target_stats == %{}, do: :ok

  defp penalize(target, state, %{hp: hp}) do
    if Map.get(state || %{}, :penalty_armed, false) and hp > @end_hp do
      Helpers.set_vitals(target, hp: {:at_most, @end_hp})
    end
  end

  # The end blocks natural HP and SP regeneration (val4) for the skill's duration.
  defp block_regeneration(_type, _id, target_stats) when target_stats == %{}, do: :ok

  defp block_regeneration(type, id, _target_stats) do
    _ =
      Interpreter.apply_status(type, id, :sc_regeneration,
        val1: 10,
        val4: @regen_hp ||| @regen_sp,
        duration: 300_000,
        caster_id: id
      )

    :ok
  end
end
