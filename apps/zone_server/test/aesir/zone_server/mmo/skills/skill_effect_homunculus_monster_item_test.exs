defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectHomunculusMonsterItemTest do
  use ExUnit.Case, async: true
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Homunculus, as: HomunculusRow
  alias Aesir.Net.SkillEffect
  alias Aesir.Net.UnitHp
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HamiDefence
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HfliFleet
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifAvoid
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifChange
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHeal
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HvanChaotic
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcAgiup
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcAllheal
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcCallslave
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcRandommove
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSpeedup
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSummonslave
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidecurse
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Clock
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Persistence
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler, as: MobCombatHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @map "prontera"
  @player_id 1_000
  @mob_id 3_000
  @ally_mob_id 3_001
  @homunculus_id 4_000
  @homunculus_record_id 41

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(TargetResolver, :resolve_target_position, fn _target ->
      {:ok, :player, {50, 50, @map}}
    end)

    :ok
  end

  defp monster, do: build(:mob_state, instance_id: @mob_id, map_name: @map, x: 50, y: 50)

  defp homunculus(fields \\ []) do
    build(
      :homunculus_state,
      [
        id: @homunculus_record_id,
        world_gid: @homunculus_id,
        owner_character_id: @player_id,
        lifecycle: :active,
        map_name: @map,
        x: 51,
        y: 50
      ] ++ fields
    )
  end

  defp owner(fields) do
    build(
      :player_state,
      [character_id: @player_id, map_name: @map, x: 55, y: 52] ++ fields
    )
  end

  defp session(homunculus, owner \\ owner([])) do
    %SessionState{
      connection_pid: self(),
      game_state: owner,
      homunculus: homunculus,
      homunculus_runtime: %Runtime{private_dirty: false}
    }
  end

  test "a monster's Agility Up shows its start result with the monster as source" do
    caster = monster()
    stub(StatusInterpreter, :apply_status, fn :mob, @mob_id, :sc_agiup, _params -> :ok end)

    assert {:ok, ^caster} = NpcAgiup.cast(caster, {:unit, @mob_id}, 3, NpcAgiup.definition())

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 350,
                       level: 3,
                       src_id: @mob_id,
                       target_id: @mob_id,
                       result: 1
                     }}

    stub(StatusInterpreter, :apply_status, fn :mob, @mob_id, :sc_agiup, _params ->
      {:error, :prevented}
    end)

    assert {:ok, ^caster} = NpcAgiup.cast(caster, {:unit, @mob_id}, 3, NpcAgiup.definition())
    assert_received {:packet, %SkillEffect{skill_id: 350, src_id: @mob_id, result: 0}}
  end

  describe "Full Heal" do
    setup do
      target = build(:mob_state, instance_id: @ally_mob_id, hp: 1)

      stub(UnitRegistry, :get_unit, fn :mob, @ally_mob_id -> {:ok, {MobState, target, self()}} end)

      {:ok, missing: target.calculated.max_hp - 1}
    end

    test "Full Heal asks the target for its whole max HP, shown as Heal with no source" do
      test_pid = self()
      max_hp = build(:mob_state, instance_id: @ally_mob_id).calculated.max_hp
      expect(MobSession, :heal, fn ^test_pid, ^max_hp, {0, 28} -> :ok end)

      assert {:ok, _caster} =
               NpcAllheal.cast(monster(), {:unit, @ally_mob_id}, 1, NpcAllheal.definition())

      refute_received {:packet, %SkillEffect{}}
    end

    test "Full Heal shows Heal's id with the HP the target accepted", %{missing: missing} do
      target = build(:mob_state, instance_id: @ally_mob_id, map_name: @map, x: 50, y: 50, hp: 1)

      assert {:noreply, healed} =
               MobCombatHandler.handle_heal(target.calculated.max_hp * 2, target, {0, 28})

      assert healed.hp == target.calculated.max_hp

      assert_received {:packet,
                       %SkillEffect{
                         skill_id: 28,
                         level: ^missing,
                         src_id: 0,
                         target_id: @ally_mob_id,
                         result: 1
                       }}
    end

    test "a monster at full HP accepts no Full Heal, shows 0 and sends no HP update" do
      target = build(:mob_state, instance_id: @ally_mob_id, map_name: @map, x: 50, y: 50)

      assert {:noreply, ^target} =
               MobCombatHandler.handle_heal(target.calculated.max_hp, target, {0, 28})

      assert_received {:packet, %SkillEffect{skill_id: 28, level: 0, target_id: @ally_mob_id}}
      refute_received {:packet, %UnitHp{}}
    end

    test "a monster in Frenzy accepts no Full Heal and shows 0" do
      stub(StatusStorage, :has_status?, fn :mob, @ally_mob_id, status -> status == :sc_berserk end)

      target = build(:mob_state, instance_id: @ally_mob_id, map_name: @map, x: 50, y: 50, hp: 1)

      assert {:noreply, %MobState{hp: 1}} = MobCombatHandler.handle_heal(500, target, {0, 28})
      assert_received {:packet, %SkillEffect{skill_id: 28, level: 0, target_id: @ally_mob_id}}
    end

    test "Full Heal on a target in Hermode heals nothing and shows nothing" do
      stub(StatusStorage, :has_status?, fn :mob, @ally_mob_id, status -> status == :sc_hermode end)

      reject(&MobSession.heal/3)

      assert {:ok, _caster} =
               NpcAllheal.cast(monster(), {:unit, @ally_mob_id}, 1, NpcAllheal.definition())

      refute_received {:packet, %SkillEffect{}}
    end
  end

  test "Chaotic Blessings shows Heal's number on the healed unit and its own effect" do
    stub(SkillHeal, :caster, fn _caster -> :heal_caster end)
    stub(SkillHeal, :amount, fn :heal_caster, _target, 8_014, _rank, true -> 250 end)

    assert {:local_effects, _caster, [_heal]} =
             HvanChaotic.cast(homunculus(), :self, 1, HvanChaotic.definition())

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 28,
                       level: 250,
                       src_id: @homunculus_id,
                       target_id: healed,
                       result: 1
                     }}

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 8_014,
                       level: 1,
                       src_id: @homunculus_id,
                       target_id: ^healed,
                       result: 1
                     }}

    assert healed in [@homunculus_id, @player_id]
  end

  test "a homunculus status skill shows its start result with the homunculus as source" do
    stub(StatusInterpreter, :apply_status, fn :homunculus, @homunculus_id, :sc_fleet, _ -> :ok end)

    HfliFleet.cast(homunculus(), :self, 2, HfliFleet.definition())

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 8_010,
                       level: 2,
                       src_id: @homunculus_id,
                       target_id: @homunculus_id,
                       result: 1
                     }}

    stub(StatusInterpreter, :apply_status, fn
      :player, @player_id, :sc_avoid, _params -> :ok
      :homunculus, @homunculus_id, :sc_avoid, _params -> {:error, :prevented}
    end)

    HlifAvoid.cast(homunculus(), :self, 1, HlifAvoid.definition())

    assert_received {:packet, %SkillEffect{skill_id: 8_002, target_id: @homunculus_id, result: 0}}
  end

  describe "Mental Change" do
    setup do
      {:ok, caster: homunculus(hp: 10, max_hp: 100, sp: 5, max_sp: 50)}
    end

    @tag game_mode: :pre_renewal
    test "restores the homunculus's missing HP and SP before its status in pre-renewal", %{
      caster: caster
    } do
      reject(&StatusInterpreter.apply_status/4)

      assert {:local_effects, ^caster,
              [
                {:homunculus,
                 {:apply_heal, @homunculus_id, {:potion, 90, 45}, {:homunculus, @homunculus_id}}},
                {:homunculus, {:mental_change, @homunculus_id, 1}}
              ]} = HlifChange.cast(caster, :self, 1, HlifChange.definition())

      refute_received {:packet, %SkillEffect{}}
    end

    test "the status step after the heal starts the status and shows its result", %{
      caster: caster
    } do
      expect(StatusInterpreter, :apply_status, fn :homunculus, @homunculus_id, :sc_change, p ->
        assert {p[:val1], p[:val2], p[:val3], p[:duration]} == {2, 60, 40, 180_000}
        {:error, :prevented}
      end)

      session = session(caster)

      assert {:noreply, ^session} =
               CommandHandler.local_effect(
                 {:homunculus, {:mental_change, @homunculus_id, 2}},
                 session
               )

      assert_received {:packet,
                       %SkillEffect{skill_id: 8_004, level: 2, src_id: @homunculus_id, result: 0}}
    end

    @tag game_mode: :renewal
    test "restores nothing in renewal", %{caster: caster} do
      stub(StatusInterpreter, :apply_status, fn :homunculus, @homunculus_id, :sc_change, _ ->
        :ok
      end)

      assert {:ok, ^caster} = HlifChange.cast(caster, :self, 1, HlifChange.definition())
      assert_received {:packet, %SkillEffect{skill_id: 8_004, result: 1}}
    end
  end

  test "Healing Touch, Urgent Escape and Defence on a dead owner pay their cost and nothing else" do
    dead = owner(action_state: :dead, stats: %{current_state: %{hp: 0}})
    stub(TargetResolver, :resolve, fn {:player, @player_id} -> {:ok, self(), dead, :player} end)
    stub(SkillHeal, :amount, fn _caster, _target, _id, _rank, _magic -> 350 end)
    reject(&StatusInterpreter.apply_status/4)

    assert {:local_effects, _caster, [{:owner_item_cost, 545, 1}]} =
             HlifHeal.cast(homunculus(), :self, 5, HlifHeal.definition())

    assert {:ok, _caster} = HlifAvoid.cast(homunculus(), :self, 1, HlifAvoid.definition())
    assert {:ok, _caster} = HamiDefence.cast(homunculus(), :self, 1, HamiDefence.definition())
    refute_received {:packet, %SkillEffect{}}
  end

  describe "Bio Explosion" do
    setup do
      test_pid = self()

      caster =
        homunculus(
          class_id: 6_012,
          intimacy_hundredths: 50_000,
          hp: 1_000,
          max_hp: 1_000,
          sp: 50,
          learned_skills: %{8_016 => 1}
        )

      stub(Persistence, :load_for_character, fn @player_id ->
        %HomunculusRow{id: @homunculus_record_id}
      end)

      stub(Combat, :execute_misc_splash, fn _caster, _center, _radius, _opts ->
        send(test_pid, :splash)
      end)

      session = %{
        session(caster)
        | homunculus_runtime: %Runtime{
            private_dirty: false,
            active_deadline_ms: Clock.now_ms() + 60_000
          }
      }

      {:ok, session: session}
    end

    test "shows its effect once, after the intimacy reset is saved and before the blast", %{
      session: session
    } do
      stub(Persistence, :save_semantic, fn row, _attrs -> {:ok, row} end)

      assert {:ok, _session} = CastingHandler.begin(session, 8_016, 1, :self)

      assert [
               {:packet,
                %SkillEffect{
                  skill_id: 8_016,
                  level: 1,
                  src_id: @homunculus_id,
                  target_id: @homunculus_id
                }},
               :splash
             ] = effects_and_blasts()
    end

    test "shows nothing and does not explode when the intimacy reset is not saved", %{
      session: session
    } do
      stub(Persistence, :save_semantic, fn _row, _attrs -> {:error, :unavailable} end)

      assert {:error, :bio_explosion_settlement_failed, _session} =
               CastingHandler.begin(session, 8_016, 1, :self)

      assert effects_and_blasts() == []
    end
  end

  defp effects_and_blasts do
    {:messages, messages} = Process.info(self(), :messages)
    Enum.filter(messages, &(match?({:packet, %SkillEffect{}}, &1) or &1 == :splash))
  end

  test "Castling shows its level on the homunculus at the owner's former cell" do
    test_pid = self()
    homunculus = homunculus(hp: 100, max_hp: 100)
    owner = owner(action_state: :idle, stats: %{current_state: %{hp: 100}})

    stub(Broadcast, :to_in_range, fn @map, x, y, _range, packet ->
      send(test_pid, {:packet_at, {x, y}, packet})
      :ok
    end)

    stub(Movement, :swap_ready, fn
      :player, @player_id -> {:ok, {PlayerState, owner, test_pid}}
      :homunculus, @homunculus_id -> {:ok, {HomunculusState, homunculus, test_pid}}
    end)

    stub(Movement, :swap_positions, fn _owner, _homunculus, @map -> :ok end)

    assert {:noreply, swapped} =
             CommandHandler.local_effect(
               {:homunculus, {:castling_swap, @homunculus_id, 4}},
               session(homunculus, owner)
             )

    assert {swapped.homunculus.x, swapped.homunculus.y} == {55, 52}

    assert_received {:packet_at, {55, 52},
                     %SkillEffect{
                       skill_id: 8_005,
                       level: 4,
                       src_id: @homunculus_id,
                       target_id: @homunculus_id,
                       result: 1
                     }}
  end

  describe "Healing Touch" do
    setup do
      stub(SkillHeal, :caster, fn _caster -> :heal_caster end)
      stub(SkillHeal, :amount, fn :heal_caster, {:player, @player_id}, 8_001, 5, true -> 350 end)
      :ok
    end

    test "shows the healed amount on the owner from the homunculus once the potion is paid" do
      caster = homunculus()

      assert {:local_effects, ^caster,
              [
                {:owner_item_cost, 545, 1},
                {:homunculus, {:show_effect, {:unit, {:player, @player_id}}, 350, _}} = shown,
                {:player, {:apply_heal, 350, {:homunculus, @homunculus_id}}}
              ]} = HlifHeal.cast(caster, :self, 5, HlifHeal.definition())

      refute_received {:packet, %SkillEffect{}}

      session = session(caster)
      assert {:noreply, ^session} = CommandHandler.local_effect(shown, session)

      assert_received {:packet,
                       %SkillEffect{
                         skill_id: 8_001,
                         level: 350,
                         src_id: @homunculus_id,
                         target_id: @player_id,
                         result: 1
                       }}
    end

    test "an owner in Berserk shows 0 and is not healed" do
      stub(StatusStorage, :has_status?, fn :player, @player_id, status ->
        status == :sc_berserk
      end)

      assert {:local_effects, _caster,
              [{:owner_item_cost, 545, 1}, {:homunculus, {:show_effect, _target, 0, _}}]} =
               HlifHeal.cast(homunculus(), :self, 5, HlifHeal.definition())
    end
  end

  test "a player's Wide Curse shows its effect on the caster" do
    caster = build(:player_state, character_id: @player_id)
    stub(Combat, :splash_targets, fn _map, _center, _radius, _combatant -> [] end)

    assert {:ok, ^caster} = NpcWidecurse.cast(caster, :self, 2, NpcWidecurse.definition())

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 677,
                       level: 2,
                       src_id: @player_id,
                       target_id: @player_id,
                       result: 1
                     }}
  end

  test "Summon Slave, Call Slave, Random Move and Speed Up show nothing" do
    caster = monster()
    stub(MovementHandler, :escape, fn state, _cell, _distance -> state end)
    raw = {:unit, :mob, @mob_id}

    NpcSummonslave.mob_cast(caster, raw, 1, NpcSummonslave.definition(), %{})
    NpcCallslave.mob_cast(caster, raw, 1, NpcCallslave.definition(), %{})
    NpcRandommove.mob_cast(caster, raw, 1, NpcRandommove.definition(), %{})
    NpcSpeedup.mob_cast(caster, raw, 1, NpcSpeedup.definition(), %{})

    refute_received {:packet, %SkillEffect{}}
  end
end
