defmodule Aesir.ZoneServer.Unit.Mob.MobAttackedEventTest do
  @moduledoc """
  Verifies which delivered hits schedule a mob's attacked event, after which
  walk delay, and when the event is a "norm" one.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.AttackedEvent
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {101, 100, "prontera"}} end)
    :ok
  end

  @attacker {:player, 42}
  @hit %{dmg_type: :physical, is_short: true, skill_id: nil, div: 1}
  @homunculus_gid 4_100_013

  describe "walk_delay/3" do
    test "is the damage motion plus 200 ms per extra division, more than 10 counting as 2" do
      assert AttackedEvent.walk_delay(50, 1, 300) == 300
      assert AttackedEvent.walk_delay(50, 3, 300) == 700
      assert AttackedEvent.walk_delay(50, 12, 300) == 500
    end

    test "is 0 below 1 damage or without divisions, else at least 1" do
      assert AttackedEvent.walk_delay(0, 3, 300) == 0
      assert AttackedEvent.walk_delay(50, 0, 300) == 0
      assert AttackedEvent.walk_delay(50, 1, 0) == 1
    end
  end

  describe "a delivered hit" do
    test "that landed schedules the attacked event after its walk delay" do
      hit(100, Map.put(@hit, :div, 2))

      refute_receive {:ai, {:attacked, _, _}}, 400
      assert_receive {:ai, {:attacked, @attacker, false}}, 300
    end

    test "that missed, was blocked or is a status tick schedules nothing" do
      hit(0, @hit)
      hit(0, Map.put(@hit, :blocked?, true))
      hit(30, %{status_tick?: true, div: 1})
      hit(30, Map.delete(@hit, :div))

      refute_receive {:ai, {:attacked, _, _}}, 400
    end

    test "dealt as fixed damage without divisions schedules at once" do
      hit(500, %{dmg_type: :misc, skill_id: 489, walk_delay?: false, div: 0})

      assert_receive {:ai, {:attacked, @attacker, false}}, 50
    end

    test "returned by a reflect connects even for no damage" do
      hit(0, %{reflected: true, div: 1})

      assert_receive {:ai, {:attacked, @attacker, false}}, 50
    end

    test "dealt connected for no damage schedules at once and logs its attacker" do
      {:noreply, state} =
        hit(0, %{skill_id: nil, div: 1, connected?: true, pre_delivery_prepared?: true})

      assert_receive {:ai, {:attacked, @attacker, false}}, 50
      assert %{damage: 0} = state.typed_aggro_list[@attacker]
      assert state.hp == 1000
      assert is_integer(state.last_damage_time)
    end

    test "a normal attack on a mob attacking someone else from within its range + 1 is norm" do
      attacking = %{mob_state() | skill_state: :berserk, target_ref: {:player, 7}}
      normal = Map.put(@hit, :weapon_attack?, true)

      hit(10, normal, attacking)
      hit(10, Map.put(@hit, :basic_attack?, true), attacking)
      hit(10, normal, %{attacking | skill_state: :angry})

      assert_receive {:ai, {:attacked, @attacker, true}}, 400
      assert_receive {:ai, {:attacked, @attacker, false}}, 400
      assert_receive {:ai, {:attacked, @attacker, false}}, 400
    end
  end

  test "an equipment coma hit carries its attacked event through the coma path" do
    {:noreply, _state} =
      MobSession.handle_cast(
        {:combat, {:apply_coma, @attacker, Map.merge(@hit, %{coma?: true, hit_damage: 50})}},
        mob_state()
      )

    assert_receive {:ai, {:attacked, @attacker, false}}, 400
  end

  test "an equipment coma hit keeps the target switch its swing decided" do
    coma = Map.merge(@hit, %{coma?: true, hit_damage: 50, norm_attacked?: true})

    {:noreply, _state} =
      MobSession.handle_cast({:combat, {:apply_coma, @attacker, coma}}, mob_state())

    assert_receive {:ai, {:attacked, @attacker, true}}, 400
  end

  test "a coma on a missed or blocked hit leaves 1 HP but schedules nothing" do
    for metadata <- [
          Map.merge(@hit, %{coma?: true, hit_damage: 0}),
          Map.merge(@hit, %{coma?: true, hit_damage: 0, blocked?: true})
        ] do
      {:noreply, state} =
        MobSession.handle_cast({:combat, {:apply_coma, @attacker, metadata}}, mob_state())

      assert state.hp == 1
      assert state.sp == 1
    end

    refute_receive {:ai, {:attacked, _, _}}, 400
  end

  test "a coma on a connected hit of no damage schedules the event at once" do
    {:noreply, _state} =
      MobSession.handle_cast(
        {:combat,
         {:apply_coma, @attacker,
          %{connected?: true, coma?: true, hit_damage: 0, div: 1, skill_id: nil}}},
        mob_state()
      )

    assert_receive {:ai, {:attacked, @attacker, false}}, 50
  end

  test "a status-started coma schedules nothing" do
    {:noreply, _state} =
      MobSession.handle_cast({:combat, {:apply_coma, @attacker, %{}}}, mob_state())

    refute_receive {:ai, {:attacked, _, _}}, 400
  end

  describe "a normal attack on a monster attacking someone else" do
    setup :setup_ets_tables

    setup do
      stub(
        SpatialIndex,
        :get_unit_position,
        &call_original(SpatialIndex, :get_unit_position, [&1, &2])
      )

      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

      stub(DamageCalculator, :calculate_damage, fn _, _ ->
        {:ok, %{damage: 20, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
        {:ok, %{damage: 20, is_critical: false}}
      end)

      target = %{MobState.set_state(mob_state(), :berserk) | target_ref: {:player, 7}}
      :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, self())
      :ok = SpatialIndex.add_unit(:mob, target.instance_id, target.x, target.y, target.map_name)
      %{target: target}
    end

    test "from a player keeps, when delayed, the target switch it decided as it started",
         %{target: target} do
      stub(Config, :delay_battle_damage?, fn -> true end)
      player = swinging_player()

      assert {%Landing{at: at} = landing, launched} =
               Combat.execute_attack(
                 player.stats,
                 player,
                 {:mob, target.instance_id},
                 {:launch, &Function.identity/1}
               )

      moved = move_three_cells(target)
      :ok = DelayedHit.track(landing)

      {:noreply, _session} =
        CombatActionHandler.land_hits(build(:session_state, game_state: launched), at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, _, @attacker, _}} = hit}
      {:noreply, _struck} = MobSession.handle_cast(hit, moved)
      assert_receive {:ai, {:attacked, @attacker, true}}, 500
    end

    test "from a player that lands at once never switches the target", %{target: target} do
      stub(Config, :delay_battle_damage?, fn -> false end)
      player = swinging_player()

      Combat.execute_attack(
        player.stats,
        player,
        {:mob, target.instance_id},
        {:launch, &Function.identity/1}
      )

      assert_received {:"$gen_cast", {:combat, {:apply_damage, _, @attacker, _}} = hit}
      {:noreply, _struck} = MobSession.handle_cast(hit, target)
      assert_receive {:ai, {:attacked, @attacker, false}}, 500
    end

    test "from a homunculus keeps, when delayed, the target switch it decided as it started",
         %{target: target} do
      stub(Config, :delay_battle_damage?, fn -> true end)
      session = homunculus_session()
      homunculus = {:homunculus, @homunculus_gid}

      assert :ok =
               AutoAttack.execute_homunculus_attack(
                 session.homunculus,
                 {:mob, target.instance_id}
               )

      assert_receive {:combat, {:land_hits, at}}, 1_000
      moved = move_three_cells(target)
      {:noreply, _session} = CombatActionHandler.land_hits(session, at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, _, ^homunculus, _}} = hit}
      {:noreply, _struck} = MobSession.handle_cast(hit, moved)
      assert_receive {:ai, {:attacked, ^homunculus, true}}, 500
    end

    test "from a homunculus that lands at once never switches the target", %{target: target} do
      stub(Config, :delay_battle_damage?, fn -> false end)
      session = homunculus_session()
      homunculus = {:homunculus, @homunculus_gid}

      assert :ok =
               AutoAttack.execute_homunculus_attack(
                 session.homunculus,
                 {:mob, target.instance_id}
               )

      assert_received {:"$gen_cast", {:combat, {:apply_damage, _, ^homunculus, _}} = hit}
      {:noreply, _struck} = MobSession.handle_cast(hit, target)
      assert_receive {:ai, {:attacked, ^homunculus, false}}, 500
    end
  end

  defp swinging_player do
    {:player, id} = @attacker

    player =
      build(:player_state,
        character_id: id,
        map_name: "prontera",
        x: 99,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{atk: 50, hit: 200},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_unit(:player, id, 99, 100, "prontera")
    player
  end

  defp homunculus_session do
    owner =
      build(:player_state,
        x: 98,
        y: 100,
        map_name: "prontera",
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    :ok = UnitRegistry.register_unit(:player, owner.character_id, PlayerState, owner, self())

    homunculus = %{
      build(:homunculus_state)
      | world_gid: @homunculus_gid,
        owner_character_id: owner.character_id,
        owner_session_pid: self(),
        lifecycle: :active,
        hp: 1_000,
        max_hp: 1_000,
        map_name: "prontera",
        x: 99,
        y: 100,
        attack_delay_ms: 100
    }

    :ok =
      UnitRegistry.register_unit(
        :homunculus,
        @homunculus_gid,
        HomunculusState,
        homunculus,
        self()
      )

    :ok = SpatialIndex.add_unit(:homunculus, @homunculus_gid, 99, 100, "prontera")
    build(:session_state, game_state: owner, homunculus: homunculus)
  end

  # Out of the attacker's reach for a target switch, still within the hit's reach.
  defp move_three_cells(%MobState{} = target) do
    moved = %{target | x: target.x + 3}
    :ok = UnitRegistry.update_unit_state(:mob, moved.instance_id, moved)

    :ok =
      SpatialIndex.update_unit_position(:mob, moved.instance_id, moved.x, moved.y, moved.map_name)

    moved
  end

  defp hit(damage, metadata, state \\ mob_state()) do
    {:noreply, _state} =
      MobSession.handle_cast({:combat, {:apply_damage, damage, @attacker, metadata}}, state)
  end

  defp mob_state do
    mob_data = %MobDefinition{
      id: 1001,
      aegis_name: "test_mob",
      name: "Test Mob",
      level: 25,
      hp: 1000,
      sp: 0,
      stats: %{str: 40, agi: 30, vit: 50, int: 20, dex: 35, luk: 15},
      atk: 50,
      matk: 60,
      def: 25,
      mdef: 10,
      attack_range: 1,
      chase_range: 12,
      walk_speed: 200,
      attack_delay: 1200,
      attack_motion: 500,
      client_attack_motion: 400,
      damage_motion: 300,
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([:can_move, :can_attack]),
      modes: [:can_move, :can_attack]
    }

    spawn_ref = %MobSpawn{
      mob: 1001,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    MobState.new(1, mob_data, spawn_ref, "prontera", 100, 100)
  end
end
