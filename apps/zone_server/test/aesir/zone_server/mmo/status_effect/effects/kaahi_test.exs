defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.KaahiTest do
  @moduledoc """
  Kaahi settled by its holder: what a swing costs and heals, what stops it and
  how a recast meets the held one.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnergyCoat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler, as: MobCombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_stats, fn _id, _changes, _opts -> :ok end)
    :ok
  end

  describe "a player holder" do
    test "level 7 pays 35 SP for 1400 HP, or for only what is missing" do
      state = holder(%{hp: 100, sp: 100})
      kaahi!(state, 7)
      sp = StatusParams.sp()
      hp = StatusParams.hp()

      state = swing(state)
      assert vitals(state) == {1_500, 65}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^sp, value: 65}}}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^hp, value: 1_500}}}

      almost = holder(%{hp: 4_990, sp: 35})
      kaahi!(almost, 7)
      assert vitals(swing(almost)) == {5_000, 0}
    end

    test "at full HP or one SP short nothing happens" do
      for vitals <- [%{hp: 5_000, sp: 100}, %{hp: 100, sp: 34}] do
        state = holder(vitals)
        kaahi!(state, 7)
        assert swing(state) == state
      end
    end

    test "Frenzy takes the SP and refuses the HP" do
      state = holder(%{hp: 100, sp: 100})
      kaahi!(state, 7)
      :ok = StatusStorage.apply_status(:player, id(state), :sc_berserk, val1: 1)

      assert vitals(swing(state)) == {100, 65}
    end

    test "Energy Coat judges the same swing with the SP the payment leaves" do
      # Kaahi 7 takes 35 of 35 SP: nothing is left for the coat's charge.
      state = holder(%{hp: 100, sp: 35})
      kaahi!(state, 7)
      coat!(state)
      :ok = Interpreter.before_normal_hit(:player, id(state))
      assert {:remove, _reduced} = soak(state)
      assert_received {:"$gen_cast", message}

      {:noreply, paid} = PlayerSession.handle_cast(message, state)
      assert vitals(paid) == {1_500, 0}
    end

    test "SP counted for a payment that is not made is free again for Energy Coat" do
      state = holder(%{hp: 100, sp: 40})
      kaahi!(state, 7)
      coat!(state)
      :ok = Interpreter.before_normal_hit(:player, id(state))
      assert_received {:"$gen_cast", message}

      full = put_in(state.game_state.stats.current_state.hp, 5_000)
      {:noreply, unpaid} = PlayerSession.handle_cast(message, full)
      assert vitals(unpaid) == {5_000, 40}
      assert {:ok, _reduced, _coat} = soak(unpaid)
    end

    test "a swing against a status since replaced or ended does nothing" do
      state = holder(%{hp: 100, sp: 100})
      kaahi!(state, 7)
      :ok = Interpreter.before_normal_hit(:player, id(state))
      assert_received {:"$gen_cast", stale}

      kaahi!(state, 7)
      assert {:noreply, ^state} = PlayerSession.handle_cast(stale, state)

      :ok = Interpreter.before_normal_hit(:player, id(state))
      assert_received {:"$gen_cast", ended}
      :ok = Interpreter.remove_status(:player, id(state), :sc_kaahi)
      assert {:noreply, ^state} = PlayerSession.handle_cast(ended, state)
    end

    test "a recast replaces the held one, a lower level included" do
      state = holder(%{hp: 100, sp: 100})
      kaahi!(state, 7)
      kaahi!(state, 2)

      assert vitals(swing(state)) == {500, 90}
    end
  end

  test "a monster holder is healed for free" do
    mob = build(:mob_state, instance_id: System.unique_integer([:positive]))
    mob = put_in(mob.calculated.max_hp, 5_000)
    mob = %{mob | hp: 100}
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = Interpreter.apply_status(:mob, mob.instance_id, :sc_kaahi, val1: 3, duration: 350_000)

    :ok = Interpreter.before_normal_hit(:mob, mob.instance_id)
    assert_received {:"$gen_cast", {:unit, {:heal, amount}}}
    assert {:noreply, %{hp: 700}} = MobCombatHandler.handle_heal(amount, mob)
  end

  test "a Homunculus holder pays its own SP" do
    state = homunculus_holder(hp: 100, max_hp: 5_000, sp: 20, max_sp: 100)
    gid = state.homunculus.world_gid
    :ok = Interpreter.apply_status(:homunculus, gid, :sc_kaahi, val1: 3, duration: 350_000)
    drain()

    state = swing(state, {:homunculus, gid})
    assert %{hp: 700, sp: 5} = state.homunculus

    assert %{hp: 700, sp: 5} = swing(state, {:homunculus, gid}).homunculus
  end

  defp swing(state), do: swing(state, {:player, id(state)})

  defp swing(state, {type, id}) do
    :ok = Interpreter.before_normal_hit(type, id)
    assert_received {:"$gen_cast", message}
    {:noreply, state} = PlayerSession.handle_cast(message, state)
    state
  end

  defp holder(vitals) do
    player =
      build(:player_state,
        character_id: System.unique_integer([:positive]),
        stats: %{
          current_state: vitals,
          derived_stats: %{max_hp: 5_000, max_sp: 200},
          combat_stats: %CombatStats{}
        }
      )

    :ok = UnitRegistry.register_player(player, self())
    build(:session_state, game_state: player)
  end

  defp homunculus_holder(attrs) do
    state = holder(%{})
    gid = System.unique_integer([:positive])

    homunculus =
      build(
        :homunculus_state,
        [
          world_gid: gid,
          owner_character_id: id(state),
          owner_session_pid: self(),
          lifecycle: :active,
          map_name: "prontera",
          x: 100,
          y: 100
        ] ++ attrs
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    %{state | homunculus: homunculus}
  end

  defp kaahi!(state, level) do
    :ok =
      Interpreter.apply_status(:player, id(state), :sc_kaahi, val1: level, duration: 350_000)

    drain()
  end

  defp coat!(state) do
    :ok = StatusStorage.apply_status(:player, id(state), :sc_energycoat, val1: 1)
  end

  defp soak(%{game_state: %{stats: %{current_state: current}}} = state) do
    vitals = %{sp: current.sp, max_sp: 200, coat_debits: current.coat_debits}
    coat = StatusStorage.get_status(:player, id(state), :sc_energycoat)
    EnergyCoat.soak({:player, id(state)}, coat, 100, vitals)
  end

  defp drain do
    receive do
      _message -> drain()
    after
      0 -> :ok
    end
  end

  defp id(state), do: state.game_state.character_id

  defp vitals(%{game_state: %{stats: %{current_state: %{hp: hp, sp: sp}}}}), do: {hp, sp}
end
