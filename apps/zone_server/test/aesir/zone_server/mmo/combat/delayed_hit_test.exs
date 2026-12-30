defmodule Aesir.ZoneServer.Mmo.Combat.DelayedHitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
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

    assert {%Landing{at: at} = landing, launched} =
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
    :ok = DelayedHit.track(landing)
    state = build(:session_state, game_state: launched)

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 116, 100, source.map_name)
    assert {:noreply, discarded} = CombatActionHandler.land_hits(state, at)
    assert discarded.game_state.taekwon_combo == nil
    refute DelayedHit.pending?({:player, source.character_id})
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 101, 100, source.map_name)
    :ok = DelayedHit.track(landing)

    assert {:noreply, %{game_state: %{taekwon_combo: %Combo{skill_id: 413}}}} =
             CombatActionHandler.land_hits(state, at)

    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  test "releases the held recalculation when the last landing is discarded" do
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
    {:ok, impact} = register_impact(source, target, self())
    land = fn _, _ -> flunk("discarded hit ran its effects") end
    first = landing(source, impact, 1_000, land)
    second = landing(source, impact, 2_000, land)
    :ok = DelayedHit.track(first)
    :ok = DelayedHit.track(second)
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())

    :ok =
      StatusStorage.apply_status(:player, source.character_id, :sc_increaseagi, val1: 1, val2: 3)

    held = PlayerCaster.refresh_status_events(source, [{:sc_increaseagi, :apply}])
    assert Stats.get_effective_stat(held.stats, :agi) == 1
    assert StatusStorage.has_status?(:player, source.character_id, :sc_increaseagi)

    SpatialIndex.remove_unit(:mob, target.instance_id)
    state = build(:session_state, game_state: held)
    assert {:noreply, first_done} = CombatActionHandler.land_hits(state, first.at)
    assert Stats.get_effective_stat(first_done.game_state.stats, :agi) == 1
    assert {:noreply, ^first_done} = CombatActionHandler.land_hits(first_done, first.at)
    assert {:noreply, last_done} = CombatActionHandler.land_hits(first_done, second.at)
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
    impact = DelayedHit.capture(source, target.position, target, self())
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

  test "an SP race vanish drains when the swing lands, without procs or HP damage" do
    source = build(:player_combatant, unit_id: 103, position: {50, 50})

    victim =
      build(:player_state,
        character_id: 104,
        x: 51,
        y: 50,
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    :ok = UnitRegistry.register_unit(:player, 104, PlayerState, victim, self())

    target = PlayerState.to_combatant(victim)
    impact = DelayedHit.capture(source, target.position, target, self())
    flag = BattleFlags.build(:weapon, :short, false)

    hit = %{
      dmg_type: :physical,
      is_short: true,
      proc: EquipProcDispatch.spec(source, target, victim, flag),
      swing_impact: impact,
      race_vanish: {:sp, 30}
    }

    swing = %HandedAttack{
      primary: %{damage: 20, is_critical: false},
      secondary: nil,
      raw_total: 20,
      display_divisions: 1,
      outcome: :hit,
      primary_element: :neutral
    }

    reject(&EquipProcDispatch.dispatch_delivered/3)

    assert {%HandedAttack{primary: %{damage: 30}, sp_damage?: true}, {:in_flight, ^impact, land}} =
             DamageApplication.apply_weapon_swing(
               :player,
               self(),
               104,
               swing,
               hit,
               {:player, 103}
             )

    refute_received {:"$gen_cast", _launched}
    assert {%HandedAttack{sp_damage?: true}, :ok} = land.(victim)
    assert_received {:"$gen_cast", {:unit, {:drain_sp, 30}}}
    refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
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

    assert {%Landing{}, %{taekwon_combo: %Combo{skill_id: 413}}} =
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

    assert {%Landing{at: at} = landing, launched} =
             Combat.execute_attack(
               source.stats,
               source,
               {:mob, target.instance_id},
               {:launch, &Function.identity/1}
             )

    refute_received :coma_rolled
    :ok = DelayedHit.track(landing)

    {:noreply, _state} =
      CombatActionHandler.land_hits(build(:session_state, game_state: launched), at)

    assert_received :coma_rolled
    assert_received {:"$gen_cast", {:combat, {:apply_coma, {:player, _}, %{hit_damage: 0}}}}
  end

  test "uses launch distance plus fourteen cells, not weapon range or a stale position" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9101, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 115, 115, source.map_name)
    assert {:ok, _, %{x: 115, y: 115}, :mob} = DelayedHit.resolve(impact, source)

    :ok = SpatialIndex.update_unit_position(:mob, target.instance_id, 116, 100, source.map_name)
    assert :discard = DelayedHit.resolve(impact, source)

    SpatialIndex.remove_unit(:mob, target.instance_id)
    assert :discard = DelayedHit.resolve(impact, source)
  end

  test "does not deliver to a dead target or a new process with the same id" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9102, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())

    :ok =
      UnitRegistry.update_unit_state(:mob, target.instance_id, %{target | hp: 0, is_dead: true})

    assert :discard = DelayedHit.resolve(impact, source)

    replacement = start_supervised!({Agent, fn -> nil end})
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, replacement)
    assert :discard = DelayedHit.resolve(impact, source)
  end

  test "a queued hit lands before an owner input of the same millisecond" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9105, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    now = System.monotonic_time(:millisecond)
    token = make_ref()

    landing = %Landing{
      at: now,
      caster: {:player, source.character_id},
      impact: impact,
      land: fn player, _target ->
        send(self(), :landed)
        player
      end
    }

    :ok = DelayedHit.track(landing)

    stop = fn state ->
      send(self(), :stopped)
      {:stop, :normal, state}
    end

    parked = %{
      token: token,
      monitor: make_ref(),
      finish: &{:noreply, &1},
      inputs: [{now, {:land_hits, now}}, {now, stop}]
    }

    state = build(:session_state, game_state: source, parked_swing: parked)

    assert {:stop, :normal, _state} = CombatActionHandler.resume_swing(state, token)
    assert_received :landed
    assert_received :stopped
  end

  describe "delay/2" do
    test "a player lands after its attack motion, uncapped" do
      player = build(:player_combatant, amotion: 1_500)

      assert DelayedHit.delay(player, []) == 1_500
      assert DelayedHit.delay(player, skill_id: 5) == 1_500
    end

    test "ground skills, skill-unit hits and Self-Destruction land at once" do
      player = build(:player_combatant, amotion: 400)

      assert DelayedHit.delay(player, skill_id: 83) == 0
      assert DelayedHit.delay(player, skill_id: 5, delivery: :unit) == 0
      assert DelayedHit.delay(player, skill_id: 173) == 0
    end

    test "a skill missing from the catalog is still delayed" do
      assert DelayedHit.delay(build(:player_combatant, amotion: 400), skill_id: 999_999) == 400
    end

    test "an attack motion of at most 1 ms lands at once" do
      assert DelayedHit.delay(build(:player_combatant, amotion: 0), []) == 0
      assert DelayedHit.delay(build(:player_combatant, amotion: 1), []) == 0
      assert DelayedHit.delay(build(:player_combatant, amotion: 2), []) == 2
    end

    test "every hit lands at once with the setting off" do
      disable_delay(%{})

      assert DelayedHit.delay(build(:player_combatant, amotion: 400), skill_id: 5) == 0
    end
  end

  test "lands a same-millisecond batch in scheduling order on one timer" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9107, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    at = System.monotonic_time(:millisecond)

    for n <- [1, 2] do
      :ok =
        DelayedHit.track(%Landing{
          at: at,
          caster: {:player, source.character_id},
          impact: impact,
          land: fn player, _target ->
            send(self(), {:landed, n})
            player
          end
        })
    end

    assert_receive {:combat, {:land_hits, ^at}}
    refute_receive {:combat, {:land_hits, ^at}}, 10

    DelayedHit.land_due(at, build(:session_state, game_state: source))
    assert [1, 2] == for(_ <- 1..2, do: receive(do: ({:landed, n} -> n)))
  end

  test "releases the hold only after the last landing of a same-millisecond batch" do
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

    target = build(:mob_state, instance_id: 9108, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())

    land = fn player, _target ->
      send(self(), {:agi_at_landing, Stats.get_effective_stat(player.stats, :agi)})
      player
    end

    first = landing(source, impact, 1_000, land)
    :ok = DelayedHit.track(first)
    :ok = DelayedHit.track(%{first | impact: %{impact | token: make_ref()}})

    :ok =
      StatusStorage.apply_status(:player, source.character_id, :sc_increaseagi, val1: 1, val2: 3)

    held = PlayerCaster.refresh_status_events(source, [{:sc_increaseagi, :apply}])

    assert {:noreply, landed} =
             CombatActionHandler.land_hits(build(:session_state, game_state: held), first.at)

    assert_received {:agi_at_landing, 1}
    assert_received {:agi_at_landing, 1}
    assert Stats.get_effective_stat(landed.game_state.stats, :agi) == 4
  end

  test "a status refreshed by a landing stays held for the rest of its batch" do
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

    target = build(:mob_state, instance_id: 9112, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())

    buff = fn player, _target ->
      :ok =
        StatusStorage.apply_status(:player, player.character_id, :sc_increaseagi,
          val1: 1,
          val2: 3
        )

      PlayerCaster.refresh_status_events(player, [{:sc_increaseagi, :apply}])
    end

    observe = fn player, _target ->
      send(self(), {:agi_at_landing, Stats.get_effective_stat(player.stats, :agi)})
      player
    end

    first = landing(source, impact, 1_000, buff)
    :ok = DelayedHit.track(first)
    :ok = DelayedHit.track(%{first | impact: %{impact | token: make_ref()}, land: observe})

    assert {:noreply, landed} =
             CombatActionHandler.land_hits(build(:session_state, game_state: source), first.at)

    assert_received {:agi_at_landing, 1}
    assert Stats.get_effective_stat(landed.game_state.stats, :agi) == 4
  end

  test "the held recalculation's release publishes the landing and the recalculation once" do
    source =
      build(:player_state,
        x: 100,
        y: 100,
        party_id: 77,
        stats: %{
          combat_stats: %CombatStats{},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    target = build(:mob_state, instance_id: 9113, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    hp = source.stats.current_state.hp

    stub(PartyManager, :sync_member, fn 77, _id, member ->
      send(self(), {:party_hp, member.hp, member.max_hp})
      {:ok, nil}
    end)

    drain = fn player, _target -> put_in(player.stats.current_state.hp, hp - 1) end
    landing = landing(source, impact, 1_000, drain)
    :ok = DelayedHit.track(landing)
    held = put_in(source.stats.recalc_held, true)

    CombatActionHandler.land_hits(build(:session_state, game_state: held), landing.at)

    max_hp = Calculator.calculate_stats(source.stats, source.character_id).derived_stats.max_hp
    refute max_hp == source.stats.derived_stats.max_hp
    assert_received {:party_hp, landed_hp, ^max_hp}
    assert landed_hp == hp - 1
    refute_received {:party_hp, _, _}
  end

  test "a landing that drops the ledger ends its batch" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9114, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())

    first =
      landing(source, impact, 1_000, fn player, _target ->
        :ok = DelayedHit.drop_all()
        player
      end)

    :ok = DelayedHit.track(first)
    :ok = DelayedHit.track(%{first | land: fn _, _ -> flunk("dropped hit landed") end})

    DelayedHit.land_due(first.at, build(:session_state, game_state: source))
    refute DelayedHit.pending?({:player, source.character_id})
  end

  test "a landing stays pending while a nested batch lands" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9115, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    caster = {:player, source.character_id}

    inner =
      landing(source, impact, 2_000, fn player, _target ->
        send(self(), :inner)
        player
      end)

    outer =
      landing(source, impact, 1_000, fn player, _target ->
        DelayedHit.land_due(inner.at, build(:session_state, game_state: player))
        send(self(), {:outer_pending, DelayedHit.pending?(caster)})
        player
      end)

    :ok = DelayedHit.track(outer)
    :ok = DelayedHit.track(inner)

    DelayedHit.land_due(outer.at, build(:session_state, game_state: source))
    assert_received :inner
    refute_received :inner
    assert_received {:outer_pending, true}
    refute_received {:outer_pending, _}
    refute DelayedHit.pending?(caster)
  end

  test "pending?/1 counts only the given caster's landings" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9109, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    refute DelayedHit.pending?({:player, source.character_id})

    :ok = DelayedHit.track(landing(source, impact, 1_000, fn player, _ -> player end))

    assert DelayedHit.pending?({:player, source.character_id})
    refute DelayedHit.pending?({:player, source.character_id + 1})
    :ok = DelayedHit.drop_all()
    refute DelayedHit.pending?({:player, source.character_id})
  end

  test "schedules by message from another process" do
    source = build(:player_state, x: 100, y: 100)
    target = build(:mob_state, instance_id: 9110, x: 101, y: 100, map_name: source.map_name)
    {:ok, impact} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    landing = landing(source, impact, 1_000, fn player, _ -> player end)

    Task.await(Task.async(fn -> DelayedHit.schedule(landing) end))

    assert_received {:combat, {:schedule_hit, ^landing}}
    refute DelayedHit.pending?({:player, source.character_id})

    :ok = DelayedHit.schedule(landing)
    assert DelayedHit.pending?({:player, source.character_id})
  end

  test "a hit scheduled just after its caster moved to another node follows it" do
    source = build(:player_state)
    :ok = UnitRegistry.mark_moved(source.character_id, self())
    impact = foreign_impact(9_111)
    hit = %{landing(source, impact, 500, fn player, _ -> player end) | orphan: &flunk/0}

    :ok = DelayedHit.schedule(hit)

    assert_received {:combat, {:schedule_hit, ^hit}}
  end

  test "a hit passed on to its caster's new node is pending until it is due, then dropped" do
    source = build(:player_state, x: 100, y: 100, map_name: "prontera")
    # The unit with the target's id on this node is another one.
    other = build(:mob_state, instance_id: 9_112, x: 101, y: 100, map_name: "prontera")
    {:ok, _} = register_impact(source, other, self())

    hit =
      landing(source, foreign_impact(9_112), 0, fn player, _ ->
        send(self(), :landed)
        player
      end)

    # The other node's clock is a day ahead and cannot be read any more: the hit
    # then waits its own 500 ms again.
    hit = %{hit | at: 86_400_500, impact: %{hit.impact | started_at: 86_400_000}}
    before = System.monotonic_time(:millisecond)
    state = build(:session_state, game_state: source)

    {:noreply, state} = PlayerSession.handle_info({:combat, {:schedule_hit, hit}}, state)

    assert DelayedHit.pending?({:player, source.character_id})
    due = DelayedHit.last_due()
    assert due in (before + 500)..(System.monotonic_time(:millisecond) + 500)

    {:noreply, _state} = CombatActionHandler.land_hits(state, due)
    refute_received :landed
    refute DelayedHit.pending?()
  end

  @tag :capture_log
  test "a hit that outlives its caster lands nothing on another node than its target's" do
    test = self()
    source = build(:player_state)
    orphan = fn -> send(test, :landed) end
    hit = landing(source, foreign_impact(9_113), 0, fn player, _ -> player end)

    :ok = DelayedHit.orphan(%{hit | orphan: orphan})

    refute_receive :landed
  end

  test "lands a swing at once when the setting is off" do
    disable_delay(%{})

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

    target = build(:mob_state, instance_id: 9111, x: 101, y: 100, map_name: source.map_name)
    {:ok, _} = register_impact(source, target, self())
    :ok = UnitRegistry.register_unit(:player, source.character_id, PlayerState, source, self())
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    assert {result, _player} =
             Combat.execute_attack(
               source.stats,
               source,
               {:mob, target.instance_id},
               {:launch, &Function.identity/1}
             )

    refute match?(%Landing{}, result)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  defp register_impact(source, target, pid) do
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, pid)
    :ok = SpatialIndex.add_unit(:mob, target.instance_id, target.x, target.y, target.map_name)
    target = MobState.to_combatant(target)
    {:ok, DelayedHit.capture(PlayerState.to_combatant(source), target.position, target, pid)}
  end

  # A hit's target on a node that no longer answers.
  defp foreign_impact(mob_id) do
    peer = "gone@127.0.0.1"
    pid = :erlang.binary_to_term(<<131, 88, 119, byte_size(peer), peer::binary, 9::96>>)

    %DelayedHit.Impact{
      token: make_ref(),
      target: {:mob, mob_id},
      target_pid: pid,
      started_at: 0,
      max_distance: 15
    }
  end

  defp landing(source, impact, offset, land) do
    %Landing{
      at: System.monotonic_time(:millisecond) + offset,
      caster: {:player, source.character_id},
      impact: impact,
      land: land
    }
  end
end
