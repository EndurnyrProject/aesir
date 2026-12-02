defmodule Aesir.ZoneServer.Mmo.Combat.SwingImpactTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.SwingImpact
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "an ordinary hit applies damage and rolls the held stance at impact, not launch" do
    source =
      build(:player_state,
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{atk: 50, hit: 200},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    target = build(:mob_state, instance_id: 9103, x: 101, y: 100, map_name: source.map_name)
    {:ok, _} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    assert {{:land_at, at, impact, land}, launched} =
             Combat.execute_attack(
               source.stats,
               source,
               {:mob, target.instance_id},
               {:launch, &Function.identity/1}
             )

    assert at > System.monotonic_time(:millisecond)
    assert launched.taekwon_combo == nil
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}

    :ok = StatusStorage.apply_status(:player, source.character_id, :sc_readystorm)
    :rand.seed(:exsss, {1, 1, 1})
    launched = %{launched | pending_swing_impacts: MapSet.new([impact.token])}
    state = build(:session_state, game_state: launched)

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 116, 100, source.map_name)
    assert {:noreply, discarded} = CombatActionHandler.land_swing(state, impact, land)
    assert discarded.game_state.taekwon_combo == nil
    assert MapSet.size(discarded.game_state.pending_swing_impacts) == 0
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 101, 100, source.map_name)

    assert {:noreply, %{game_state: %{taekwon_combo: %Combo{skill_id: 413}}}} =
             CombatActionHandler.land_swing(state, impact, land)

    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  test "held stat changes flush after the last pending hit even when it is discarded" do
    source =
      build(:player_state,
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    target = build(:mob_state, instance_id: 9104, x: 101, y: 100, map_name: source.map_name)
    {:ok, first} = register_impact(source, target, self())
    second = SwingImpact.capture({source.x, source.y}, MobState.to_combatant(target), self())
    source = %{source | pending_swing_impacts: MapSet.new([first.token, second.token])}
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())

    :ok =
      StatusStorage.apply_status(:player, source.character_id, :sc_increaseagi, val1: 1, val2: 3)

    held = PlayerCaster.refresh_status_events(source, [{:sc_increaseagi, :apply}])
    assert Stats.get_effective_stat(held.stats, :agi) == 1
    assert StatusStorage.has_status?(:player, source.character_id, :sc_increaseagi)

    SpatialIndex.remove_unit(:mob, target.instance_id)
    land = fn _, _ -> flunk("discarded hit ran its effects") end
    state = build(:session_state, game_state: held)
    assert {:noreply, first_done} = CombatActionHandler.land_swing(state, first, land)
    assert Stats.get_effective_stat(first_done.game_state.stats, :agi) == 1
    assert {:noreply, ^first_done} = CombatActionHandler.land_swing(first_done, first, land)
    assert {:noreply, last_done} = CombatActionHandler.land_swing(first_done, second, land)
    assert Stats.get_effective_stat(last_done.game_state.stats, :agi) == 4
  end

  test "devotion forwards HP damage immediately but releases the blocked hit at impact" do
    source = build(:player_combatant, unit_id: 100, position: {50, 50})

    devotee =
      build(:player_state,
        character_id: 101,
        x: 51,
        y: 50,
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    crusader =
      build(:player_state,
        character_id: 102,
        x: 52,
        y: 50,
        stats: %{combat_stats: %CombatStats{}}
      )

    for player <- [devotee, crusader] do
      :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
      :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    end

    link = make_ref()

    :ok =
      StatusStorage.apply_status(:player, 101, :sc_devotion,
        state: %{peer: {:player, 102}, link_id: link, range: 7}
      )

    :ok =
      StatusStorage.apply_status(:player, 102, :sc_devoted_by,
        state: %{links: %{101 => %{peer: {:player, 101}, link_id: link}}}
      )

    target = PlayerState.to_combatant(devotee)
    flag = BattleFlags.build(:weapon, :short, false)
    impact = SwingImpact.capture(source.position, target, self())
    proc = EquipProcDispatch.spec(source, target, devotee, flag)
    hit = %{dmg_type: :physical, is_short: true, proc: proc, swing_impact: impact}

    swing = %HandedAttack{
      primary: %{damage: 20, is_critical: false},
      secondary: nil,
      raw_total: 20,
      display_divisions: 1,
      outcome: :hit,
      primary_element: :neutral
    }

    assert {%HandedAttack{primary: %{damage: 0}}, {:in_flight, ^impact, land}} =
             DamageApplication.apply_weapon_swing(
               :player,
               self(),
               101,
               swing,
               hit,
               {:player, 100}
             )

    assert_received {:"$gen_cast",
                     {:unit, {:apply_damage, 20, {:player, 100}, %{redirected: true}}}}

    refute_received {:"$gen_cast", {:unit, {:apply_damage, 0, _, _}}}

    assert {%HandedAttack{stages: %{hit_class: :block, attack_effects?: true}}, :ok} =
             land.(devotee)

    assert_received {:"$gen_cast",
                     {:unit, {:apply_damage, 0, {:player, 100}, %{devotion_rerouted?: true}}}}
  end

  test "Cicada can open a stance before the pending swing lands" do
    source =
      build(:player_state,
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{atk: 50, hit: 200},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    target = build(:mob_state, instance_id: 9105, x: 101, y: 100, map_name: source.map_name)
    {:ok, _} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    :ok = StatusStorage.apply_status(:player, source.character_id, :sc_readystorm)
    :ok = StatusStorage.apply_status(:mob, target.instance_id, :sc_utsusemi, val2: 1, val3: 7)

    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      :rand.seed(:exsss, {1, 1, 1})
      {:ok, %{damage: 20, is_critical: false}}
    end)

    assert {{:land_at, _at, _impact, _land}, %{taekwon_combo: %Combo{skill_id: 413}}} =
             Combat.execute_attack(
               source.stats,
               source,
               {:mob, target.instance_id},
               {:launch, &Function.identity/1}
             )

    assert_received {:"$gen_cast", {:combat, {:cicada_block, _}}}
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a dodged swing does not roll Coma until impact" do
    source =
      build(:player_state,
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    target = build(:mob_state, instance_id: 9106, x: 101, y: 100, map_name: source.map_name)
    {:ok, _} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :perfect_dodge end)

    stub(EquipComa, :trigger?, fn _, _ ->
      send(self(), :coma_rolled)
      true
    end)

    assert {{:land_at, _at, impact, land}, launched} =
             Combat.execute_attack(
               source.stats,
               source,
               {:mob, target.instance_id},
               {:launch, &Function.identity/1}
             )

    refute_received :coma_rolled
    launched = %{launched | pending_swing_impacts: MapSet.new([impact.token])}

    {:noreply, _state} =
      CombatActionHandler.land_swing(build(:session_state, game_state: launched), impact, land)

    assert_received :coma_rolled
    assert_received {:"$gen_cast", {:combat, {:apply_coma, {:player, _}, %{hit_damage: 0}}}}
  end

  test "uses launch distance plus fourteen cells, not weapon range or a stale position" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9101, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 115, 115, source.map_name)
    assert {:ok, _, %{x: 115, y: 115}, :mob} = SwingImpact.resolve(impact, source)

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 116, 100, source.map_name)
    assert :discard = SwingImpact.resolve(impact, source)

    SpatialIndex.remove_unit(:mob, target.instance_id)
    assert :discard = SwingImpact.resolve(impact, source)
  end

  test "does not deliver to a dead target or a new process with the same id" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9102, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())

    :ok =
      UnitRegistry.update_unit_state(:mob, target.instance_id, %{target | hp: 0, is_dead: true})

    assert :discard = SwingImpact.resolve(impact, source)

    replacement = start_supervised!({Agent, fn -> nil end})
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, replacement)
    assert :discard = SwingImpact.resolve(impact, source)
  end

  test "a queued hit lands before an owner input of the same millisecond" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9105, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    source = %{source | pending_swing_impacts: MapSet.new([impact.token])}
    now = System.monotonic_time(:millisecond)
    token = make_ref()

    landing =
      {:land_at, now, impact,
       fn player, _target ->
         send(self(), :landed)
         player
       end}

    stop = fn state ->
      send(self(), :stopped)
      {:stop, :normal, state}
    end

    parked = %{
      token: token,
      monitor: make_ref(),
      finish: &{:noreply, &1},
      inputs: [{now, landing}, {now, stop}]
    }

    state = build(:session_state, game_state: source, parked_swing: parked)

    assert {:stop, :normal, _state} = CombatActionHandler.resume_swing(state, token)
    assert_received :landed
    assert_received :stopped
  end

  defp register_impact(source, target, pid) do
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, pid)
    :ok = SpatialIndex.add_unit(:mob, target.instance_id, target.x, target.y, target.map_name)
    {:ok, SwingImpact.capture({source.x, source.y}, MobState.to_combatant(target), pid)}
  end
end
