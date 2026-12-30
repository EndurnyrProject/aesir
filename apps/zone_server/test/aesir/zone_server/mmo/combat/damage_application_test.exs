defmodule Aesir.ZoneServer.Mmo.Combat.DamageApplicationTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # The absorbers take staged status ids so the ordered damage fold dispatches
  # them; each registration shadows the real status for this test only.
  defmodule HalfDamage do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_kyrie,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]

    @impl true
    def absorb_damage(_target, instance, hit_info, _context) do
      send(instance.state.test_pid, {:absorbed, hit_info})
      {:ok, div(hit_info.damage, 2), instance}
    end
  end

  defmodule FullAbsorb do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_pneuma,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]

    @impl true
    def absorb_damage(_target, instance, _hit_info, _context) do
      send(instance.state.test_pid, :fully_absorbed)
      {:ok, 0, instance}
    end
  end

  defmodule AfterDamage do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_weapon_swing_after_damage,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]

    @impl true
    def after_damage_taken(_target, instance, hit_info, _context) do
      send(instance.state.test_pid, {:after_damage_taken, hit_info})
      :ok
    end
  end

  # Takes the final weapon stage's place and halves the hit back to the attacker.
  defmodule HalfCounter do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_rejectsword,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]

    @impl true
    def final_weapon_hit(_target, instance, damage, hit_info) do
      send(instance.state.test_pid, {:final_weapon_hit, damage, hit_info})
      {:counter, div(damage, 2), div(damage, 2)}
    end
  end

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!
  setup :setup_ets_tables

  test "reduces skill magic damage using the player target's equipment" do
    target_id = 29
    register_player_with_magic_reduction(target_id, 40)

    assert {60, %{pre_delivery_prepared?: true}} =
             DamageApplication.prepare_unit_damage(
               :player,
               target_id,
               100,
               %{dmg_type: :magic, skill_id: 19},
               20
             )
  end

  test "a hit that bypasses reductions skips magic reduction and absorb statuses" do
    target_id = 32
    register_player_with_magic_reduction(target_id, 40)
    reject(&Interpreter.absorb_damage/4)

    assert {100, %{pre_delivery_prepared?: true}} =
             DamageApplication.prepare_unit_damage(
               :player,
               target_id,
               100,
               %{dmg_type: :magic, skill_id: 19, bypass_reductions: true},
               20
             )
  end

  test "does not reduce magic damage without a skill id" do
    target_id = 30
    register_player_with_magic_reduction(target_id, 40)

    assert {100, %{pre_delivery_prepared?: true}} =
             DamageApplication.prepare_unit_damage(
               :player,
               target_id,
               100,
               %{dmg_type: :magic, skill_id: nil},
               20
             )
  end

  test "a normalized physical total reaches Energy Coat once with one SP charge" do
    target_id = 33
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)

    player_state =
      build(:player_state, character_id: target_id, stats: %{current_state: %{hp: 1_000}})

    stub(UnitRegistry, :get_unit, fn :player, ^target_id ->
      {:ok, {PlayerState, player_state, target_pid}}
    end)

    :ok = Interpreter.apply_status(:player, target_id, :sc_energycoat)

    # Full SP is the top band: a 30% soak charging 3 SP. Three divisions of 19
    # arrive as one 57 total, settling to 40 for one charge, not 3 x 14 = 42.
    expect(PlayerSession, :debit_energy_coat, fn ^target_pid, _generation, 3 -> :ok end)

    assert {40, %{pre_delivery_prepared?: true}} =
             DamageApplication.prepare_unit_damage(
               :player,
               target_id,
               57,
               %{dmg_type: :physical, is_short: true, skill_id: 7},
               20
             )
  end

  test "does not reduce physical skill damage" do
    target_id = 31
    register_player_with_magic_reduction(target_id, 40)

    assert {100, %{pre_delivery_prepared?: true}} =
             DamageApplication.prepare_unit_damage(
               :player,
               target_id,
               100,
               %{dmg_type: :physical, skill_id: 19},
               20
             )
  end

  test "absorbs each hand on its own, right hand first, and delivers once" do
    target_id = 10
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    test_pid = self()
    stub_unit_info(target_id)
    Registry.register_module(HalfDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_kyrie, state: %{test_pid: self()})

    expect(PlayerSession, :apply_damage, fn ^target_pid, 75, {:player, 20}, _metadata ->
      send(test_pid, :delivered)
      :ok
    end)

    {settled, delivery} =
      DamageApplication.apply_weapon_swing(
        :player,
        target_pid,
        target_id,
        swing(100, 50),
        melee_hit(),
        20
      )

    assert delivery == :ok
    assert settled.primary.damage == 50
    assert settled.secondary.damage == 25
    assert settled.primary.damage + settled.secondary.damage == 75
    assert_received :delivered

    assert_received {:absorbed,
                     %{
                       damage: 100,
                       components: [
                         {:primary, 100, :neutral},
                         {:secondary, 50, :neutral}
                       ]
                     }}

    assert_received {:absorbed, %{damage: 50}}
  end

  test "full absorption of each hand zeroes both components and makes one zero-damage delivery" do
    target_id = 12
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(FullAbsorb)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_pneuma, state: %{test_pid: self()})

    expect(PlayerSession, :apply_damage, fn ^target_pid, 0, {:player, 20}, _metadata -> :ok end)

    {settled, :ok} =
      DamageApplication.apply_weapon_swing(
        :player,
        target_pid,
        target_id,
        swing(100, 50),
        melee_hit(),
        20
      )

    assert settled.raw_total == 150
    assert settled.primary.damage == 0
    assert settled.secondary.damage == 0
    assert_received :fully_absorbed
    assert_received :fully_absorbed
    refute_received :fully_absorbed
  end

  test "delivers and dispatches victim post-damage once for the aggregate" do
    target_id = 14
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(AfterDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_test_weapon_swing_after_damage,
        state: %{test_pid: self()}
      )

    expect(PlayerSession, :apply_damage, fn ^target_pid, 150, {:player, 20}, _metadata -> :ok end)

    {_settled, :ok} =
      DamageApplication.apply_weapon_swing(
        :player,
        target_pid,
        target_id,
        swing(100, 50),
        melee_hit(),
        20
      )

    assert_received {:after_damage_taken, %{damage: 150}}
    refute_received {:after_damage_taken, _hit_info}
  end

  test "dispatches post-damage for positive ranged magic with a typed mob attacker" do
    # The mob instance id equals the victim character id: the delivery must
    # carry the exact {:mob, 20} ref, proving no char/mob id-space collision.
    target_id = 20
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(AfterDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_test_weapon_swing_after_damage,
        state: %{test_pid: self()}
      )

    expect(PlayerSession, :apply_damage, fn ^target_pid, 40, {:mob, 20}, _metadata -> :ok end)

    assert :ok =
             DamageApplication.apply_unit_damage(
               :player,
               target_pid,
               target_id,
               40,
               %{dmg_type: :magic, is_short: false, element: :fire},
               {:mob, 20}
             )

    assert_received {:after_damage_taken,
                     %{
                       damage: 40,
                       attacker: {:mob, 20},
                       dmg_type: :magic,
                       is_short: false
                     }}
  end

  describe "final weapon stage" do
    setup do
      target_id = 40
      attacker_id = 41
      attacker_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
      stub_unit_info(target_id)
      register_attacker(attacker_id, attacker_pid, %{reduce_damage_return: 50})
      Registry.register_module(HalfCounter)

      :ok =
        Interpreter.apply_status(:player, target_id, :sc_rejectsword, state: %{test_pid: self()})

      test_pid = self()

      stub(PlayerSession, :apply_damage, fn pid, damage, source, metadata ->
        send(test_pid, {:damage, pid, damage, source, metadata})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:broadcast, packet})
        :ok
      end)

      %{target_id: target_id, attacker_id: attacker_id, attacker_pid: attacker_pid}
    end

    test "a physical hit is cut and the owed part lands on the attacker in full", ctx do
      %{target_id: target_id, attacker_id: attacker_id, attacker_pid: attacker_pid} = ctx

      assert {50, _hit_info} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 target_id,
                 100,
                 Map.put(melee_hit(), :div, 2),
                 attacker_id
               )

      assert_received {:final_weapon_hit, 100, %{attacker: {:player, ^attacker_id}}}

      assert_received {:damage, ^attacker_pid, 50, {:player, ^target_id},
                       %{reflected: true, skill_id: 390, dmg_type: :misc, div: 2}}

      assert_received {:broadcast,
                       %DamageDealt{
                         src_id: ^target_id,
                         target_id: ^attacker_id,
                         damage: 50,
                         div: 0
                       }}
    end

    test "a Soul Destroyer misc part is added after the stage halves the weapon part", ctx do
      hit = Map.merge(melee_hit(), %{skill_id: 379, misc_part: 30})

      assert {80, _hit_info} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 ctx.target_id,
                 100,
                 hit,
                 ctx.attacker_id
               )
    end

    test "a dual-wield swing gives the stage only its right-hand part", ctx do
      %{target_id: target_id, attacker_id: attacker_id, attacker_pid: attacker_pid} = ctx
      target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

      {settled, :ok} =
        DamageApplication.apply_weapon_swing(
          :player,
          target_pid,
          target_id,
          swing(100, 50),
          melee_hit(),
          attacker_id
        )

      assert_received {:final_weapon_hit, 100, _hit_info}
      assert settled.primary.damage == 50
      assert settled.secondary.damage == 50
      assert_received {:damage, ^target_pid, 100, {:player, ^attacker_id}, _metadata}
      assert_received {:damage, ^attacker_pid, 50, {:player, ^target_id}, %{reflected: true}}
    end

    test "magic, misc, reflected and bypassing hits skip the stage", ctx do
      %{target_id: target_id, attacker_id: attacker_id} = ctx

      for hit <- [
            %{dmg_type: :magic, is_short: false, skill_id: 19, skill_level: 1},
            %{dmg_type: :misc, is_short: true, skill_id: 152, skill_level: 1},
            Map.put(melee_hit(), :reflected, true),
            Map.put(melee_hit(), :bypass_reductions, true)
          ] do
        assert {100, _hit_info} =
                 DamageApplication.prepare_unit_damage(:player, target_id, 100, hit, attacker_id)
      end

      refute_received {:final_weapon_hit, _damage, _hit_info}
    end
  end

  describe "Soul Destroyer misc part" do
    setup do
      target_id = 60
      stub_unit_info(target_id)
      %{target_id: target_id, hit: Map.merge(melee_hit(), %{skill_id: 379, misc_part: 30})}
    end

    @tag game_mode: :pre_renewal
    test "Lex Aeterna doubles both parts and ends on the misc part", ctx do
      :ok = Interpreter.apply_status(:player, ctx.target_id, :sc_aeterna, [])

      assert {260, _hit_info} =
               DamageApplication.prepare_unit_damage(:player, ctx.target_id, 100, ctx.hit, nil)

      refute StatusStorage.has_status?(:player, ctx.target_id, :sc_aeterna)
    end

    test "a status that blocks the hit blocks the misc part too", ctx do
      Registry.register_module(FullAbsorb)

      :ok =
        Interpreter.apply_status(:player, ctx.target_id, :sc_pneuma, state: %{test_pid: self()})

      assert {0, _hit_info} =
               DamageApplication.prepare_unit_damage(:player, ctx.target_id, 100, ctx.hit, nil)
    end

    test "equipment damage return reflects only the weapon part", ctx do
      stub_unit_info(ctx.target_id, %{equip_modifiers: %{short_weapon_damage_return: 30}})
      attacker_id = 61
      attacker_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
      register_attacker(attacker_id, attacker_pid, %{})
      test_pid = self()

      stub(PlayerSession, :apply_damage, fn pid, damage, source, metadata ->
        send(test_pid, {:damage, pid, damage, source, metadata})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

      {damage, hit} =
        DamageApplication.prepare_unit_damage(:player, ctx.target_id, 100, ctx.hit, attacker_id)

      assert damage == 130

      DamageApplication.apply_unit_damage(
        :player,
        target_pid,
        ctx.target_id,
        damage,
        hit,
        attacker_id
      )

      # 30 percent of the weapon part (100), not of the delivered 130
      assert_received {:damage, ^attacker_pid, 30, _source, %{reflected: true}}
    end

    test "off siege ground the misc part takes no map rate", ctx do
      assert {130, _hit_info} =
               DamageApplication.prepare_unit_damage(:player, ctx.target_id, 100, ctx.hit, nil)
    end
  end

  test "a hit is marked to stop its walking target unless the target's endure time runs" do
    target_id = 22
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    test_pid = self()

    stub(PlayerSession, :apply_damage, fn ^target_pid, 40, nil, metadata ->
      send(test_pid, {:walk_delay?, metadata.walk_delay?})
      :ok
    end)

    hit = %{dmg_type: :magic, is_short: false, element: :fire}

    DamageApplication.apply_unit_damage(:player, target_pid, target_id, 40, hit, nil)
    assert_received {:walk_delay?, true}

    Endure.put_tick(:player, target_id, 2_000)

    DamageApplication.apply_unit_damage(:player, target_pid, target_id, 40, hit, nil)
    assert_received {:walk_delay?, false}
  end

  test "delivers the skill id and level to a player victim" do
    target_id = 19
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)

    expect(PlayerSession, :apply_damage, fn ^target_pid, 40, {:player, 20}, _metadata -> :ok end)
    expect(PlayerSession, :record_skill_hit, fn ^target_pid, 21, 5 -> :ok end)

    assert :ok =
             DamageApplication.apply_unit_damage(
               :player,
               target_pid,
               target_id,
               40,
               %{skill_id: 21, skill_level: 5},
               20
             )
  end

  test "positive coma delivery preserves skill identity and post-damage hooks once" do
    target_id = 23
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(AfterDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_test_weapon_swing_after_damage,
        state: %{test_pid: self()}
      )

    reject(&PlayerSession.apply_damage/4)
    expect(PlayerSession, :apply_coma, fn ^target_pid, {:player, 20}, _metadata -> :ok end)
    expect(PlayerSession, :record_skill_hit, fn ^target_pid, 21, 5 -> :ok end)

    assert :ok =
             DamageApplication.apply_unit_damage(
               :player,
               target_pid,
               target_id,
               40,
               %{coma?: true, skill_id: 21, skill_level: 5},
               20
             )

    assert_received {:after_damage_taken, %{damage: 40, attacker: {:player, 20}}}
    refute_received {:after_damage_taken, _hit_info}
  end

  test "positive mob coma delivery preserves typed source without stale kill classification" do
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

    reject(&MobSession.note_hit_type/4)
    reject(&MobSession.apply_damage/4)
    expect(MobSession, :apply_coma, fn ^target_pid, {:mob, 20}, _metadata -> :ok end)

    assert :ok =
             DamageApplication.apply_unit_damage(
               :mob,
               target_pid,
               24,
               40,
               %{coma?: true, dmg_type: :physical, is_short: true},
               {:mob, 20}
             )
  end

  test "same-owner Homunculus coma is cast to the owner's own mailbox" do
    assert :ok =
             DamageApplication.apply_unit_damage(
               :homunculus,
               self(),
               25,
               40,
               %{coma?: true},
               {:mob, 20}
             )

    assert_receive {:"$gen_cast",
                    {:homunculus,
                     {:apply_coma, 25, {:mob, 20}, %{damage_broken: %{statuses: []}}}}}
  end

  test "zero prepared coma damage still comas the owner without a post-damage hook" do
    target_id = 26
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(AfterDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_test_weapon_swing_after_damage,
        state: %{test_pid: self()}
      )

    test_pid = self()
    reject(&PlayerSession.apply_damage/4)

    expect(PlayerSession, :apply_coma, fn ^target_pid, {:player, 20}, metadata ->
      send(test_pid, {:coma, metadata})
      :ok
    end)

    expect(PlayerSession, :record_skill_hit, fn ^target_pid, 21, 5 -> :ok end)

    assert :ok =
             DamageApplication.apply_unit_damage(
               :player,
               target_pid,
               target_id,
               0,
               %{coma?: true, pre_delivery_prepared?: true, skill_id: 21, skill_level: 5},
               20
             )

    assert_received {:coma, %{hit_damage: 0}}
    refute_received {:after_damage_taken, _hit_info}
  end

  test "a missed attack's coma is rolled and delivered for no damage" do
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    attacker = build(:player_combatant, unit_id: 20)
    target = build(:mob_combatant, unit_id: 29)
    test_pid = self()

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> true end)
    reject(&MobSession.apply_damage/4)

    expect(MobSession, :apply_coma, fn ^target_pid, {:player, 20}, metadata ->
      send(test_pid, {:coma, metadata})
      :ok
    end)

    assert DamageApplication.apply_missed_coma(attacker, target, target_pid, {:player, 20})
    assert_received {:coma, %{hit_damage: 0, coma?: true, div: 1} = metadata}
    refute Map.has_key?(metadata, :proc_event)
  end

  test "a missed attack without a coma delivers nothing" do
    attacker = build(:player_combatant, unit_id: 20)
    target = build(:mob_combatant, unit_id: 29)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    reject(&MobSession.apply_coma/3)

    refute DamageApplication.apply_missed_coma(attacker, target, self(), {:player, 20})
  end

  defp devote(devotee_id, crusader_id) do
    crusader_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

    crusader =
      build(:player_state, character_id: crusader_id, stats: %{current_state: %{hp: 100}})

    UnitRegistry.register_unit(:player, crusader_id, PlayerState, crusader, crusader_pid)
    SpatialIndex.add_player(devotee_id, 50, 50, "prontera")
    SpatialIndex.add_player(crusader_id, 51, 50, "prontera")

    link_id = make_ref()

    :ok =
      StatusStorage.apply_status(:player, devotee_id, :sc_devotion,
        state: %{peer: {:player, crusader_id}, link_id: link_id, range: 7}
      )

    :ok =
      StatusStorage.apply_status(:player, crusader_id, :sc_devoted_by,
        state: %{links: %{devotee_id => %{peer: {:player, devotee_id}, link_id: link_id}}}
      )

    crusader_pid
  end

  test "Devotion comas the devotee on its own roll and rolls afresh for the Crusader" do
    devotee_id = 27
    devotee_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    crusader_pid = devote(devotee_id, 28)

    expect(PlayerSession, :apply_damage, fn ^crusader_pid, 40, {:player, 20}, _info -> :ok end)
    expect(PlayerSession, :apply_coma, fn ^devotee_pid, {:player, 20}, _metadata -> :ok end)

    assert {0, prepared} =
             DamageApplication.prepare_unit_damage(
               :player,
               devotee_id,
               40,
               %{coma?: true},
               20
             )

    assert :ok =
             DamageApplication.apply_unit_damage(
               :player,
               devotee_pid,
               devotee_id,
               0,
               prepared,
               20
             )
  end

  test "an immediate hit never strikes the devotee, so only the Crusader rolls coma" do
    devotee_id = 30
    crusader_pid = devote(devotee_id, 31)

    expect(PlayerSession, :apply_damage, fn ^crusader_pid, 40, {:player, 20}, _info -> :ok end)
    reject(&PlayerSession.apply_coma/3)

    assert {0, %{devotion_rerouted?: true, coma?: false}} =
             DamageApplication.prepare_unit_damage(
               :player,
               devotee_id,
               40,
               %{coma?: true, proc: %{immediate?: true}},
               20
             )
  end

  describe "Devotion bypass for Gloria Domini" do
    setup do
      devotee_id = 29
      crusader_id = 30
      crusader_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

      crusader =
        build(:player_state, character_id: crusader_id, stats: %{current_state: %{hp: 100}})

      UnitRegistry.register_unit(:player, crusader_id, PlayerState, crusader, crusader_pid)
      SpatialIndex.add_player(devotee_id, 50, 50, "prontera")
      SpatialIndex.add_player(crusader_id, 51, 50, "prontera")

      link_id = make_ref()

      :ok =
        StatusStorage.apply_status(:player, devotee_id, :sc_devotion,
          state: %{peer: {:player, crusader_id}, link_id: link_id, range: 7}
        )

      :ok =
        StatusStorage.apply_status(:player, crusader_id, :sc_devoted_by,
          state: %{links: %{devotee_id => %{peer: {:player, devotee_id}, link_id: link_id}}}
        )

      %{devotee_id: devotee_id, crusader_pid: crusader_pid}
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Pressure lands on the devotee", %{devotee_id: devotee_id} do
      stub_unit_info(devotee_id)
      reject(&PlayerSession.apply_damage/4)

      assert {40, prepared} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 devotee_id,
                 40,
                 %{skill_id: 367, dmg_type: :misc},
                 20
               )

      refute Map.get(prepared, :redirected, false)
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Gravitation Field lands on the devotee", %{devotee_id: devotee_id} do
      stub_unit_info(devotee_id)
      reject(&PlayerSession.apply_damage/4)

      assert {400, prepared} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 devotee_id,
                 400,
                 %{skill_id: 484, dmg_type: :misc, bypass_reductions: true},
                 20
               )

      refute Map.get(prepared, :redirected, false)
    end

    test "a forwarded hit stays connected for the devotee's on-hit effects", %{
      devotee_id: devotee_id,
      crusader_pid: crusader_pid
    } do
      stub(PlayerSession, :apply_damage, fn ^crusader_pid, 40, {:player, 20}, _metadata -> :ok end)

      assert {0, %{devotion_rerouted?: true}} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 devotee_id,
                 40,
                 %{skill_id: 89, dmg_type: :magic},
                 20
               )
    end

    @tag game_mode: :renewal
    test "renewal Pressure is rerouted like any other hit", %{
      devotee_id: devotee_id,
      crusader_pid: crusader_pid
    } do
      expect(PlayerSession, :apply_damage, fn ^crusader_pid, 40, {:player, 20}, _metadata ->
        :ok
      end)

      assert {0, _prepared} =
               DamageApplication.prepare_unit_damage(
                 :player,
                 devotee_id,
                 40,
                 %{skill_id: 367, dmg_type: :magic},
                 20
               )
    end
  end

  test "fully absorbed zero damage does not dispatch post-damage" do
    target_id = 19
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(FullAbsorb)
    Registry.register_module(AfterDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_pneuma, state: %{test_pid: self()})

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_test_weapon_swing_after_damage,
        state: %{test_pid: self()}
      )

    expect(PlayerSession, :apply_damage, fn ^target_pid, 0, {:mob, 20}, _metadata -> :ok end)

    {_settled, :ok} =
      DamageApplication.apply_weapon_swing(
        :player,
        target_pid,
        target_id,
        swing(100, 50),
        melee_hit(),
        {:mob, 20}
      )

    refute_received {:after_damage_taken, _hit_info}
  end

  test "one aggregate delivery produces one HP and death transition" do
    target_id = 15
    test_pid = self()
    mob = build(:mob_state, hp: 100)
    target_pid = spawn_link(fn -> death_session_loop(test_pid, mob) end)

    {_settled, :ok} =
      DamageApplication.apply_weapon_swing(
        :mob,
        target_pid,
        target_id,
        swing(80, 40),
        melee_hit(),
        20
      )

    assert_receive {:transition, 0, :dead}
    refute_receive {:transition, _, _}
  end

  test "preserves the one-hit delivery error contract" do
    manager_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

    expect(SkillUnitManager, :damage_targetable_cell, fn ^manager_pid, 16, 150, {:player, 20} ->
      {:error, :not_targetable}
    end)

    {settled, delivery} =
      DamageApplication.apply_weapon_swing(
        :skill_unit,
        manager_pid,
        16,
        swing(100, 50),
        melee_hit(),
        20
      )

    assert settled.raw_total == 150
    assert delivery == {:error, :not_targetable}
  end

  test "a zero-damage miss performs no absorption or delivery" do
    target_id = 13
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(FullAbsorb)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_pneuma, state: %{test_pid: self()})

    reject(&PlayerSession.apply_damage/4)
    miss = %{swing(0, nil) | outcome: :miss}

    assert {^miss, :ok} =
             DamageApplication.apply_weapon_swing(
               :player,
               target_pid,
               target_id,
               miss,
               melee_hit(),
               20
             )

    refute_received :fully_absorbed
  end

  test "settles a primary-only swing without secondary division" do
    target_id = 17
    target_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
    stub_unit_info(target_id)
    Registry.register_module(HalfDamage)

    :ok =
      Interpreter.apply_status(:player, target_id, :sc_kyrie, state: %{test_pid: self()})

    expect(PlayerSession, :apply_damage, fn ^target_pid, 50, {:player, 20}, _metadata -> :ok end)

    {settled, :ok} =
      DamageApplication.apply_weapon_swing(
        :player,
        target_pid,
        target_id,
        swing(100, nil),
        melee_hit(),
        20
      )

    assert settled.primary.damage == 50
    assert settled.secondary == nil
    assert_received {:absorbed, %{components: [{:primary, 100, :neutral}]}}
  end

  test "sends SP restoration to the player's session" do
    id = System.unique_integer([:positive])
    DirectoryHelpers.receive_as(id)

    assert :ok = DamageApplication.apply_sp_heal(:player, id, 7)
    assert_receive {:combat, {:restore_sp, 7}}
  end

  defp death_session_loop(test_pid, mob) do
    receive do
      {:"$gen_cast", {:combat, {:apply_damage, damage, _attacker_id, _metadata}}} ->
        {mob, transition} = MobState.apply_damage(mob, damage)
        send(test_pid, {:transition, mob.hp, transition})
        death_session_loop(test_pid, mob)
    end
  end

  defp swing(primary, secondary) do
    secondary_result =
      if is_nil(secondary), do: nil, else: %{damage: secondary, is_critical: false}

    %HandedAttack{
      primary: %{damage: primary, is_critical: false},
      secondary: secondary_result,
      raw_total: primary + (secondary || 0),
      display_divisions: 1,
      outcome: :hit,
      primary_element: :neutral
    }
  end

  defp melee_hit do
    %{
      dmg_type: :physical,
      is_short: true,
      element: :neutral,
      skill_id: nil,
      skill_level: nil,
      from_caster?: true
    }
  end

  defp register_player_with_magic_reduction(target_id, percent) do
    player =
      build(:player_state,
        character_id: target_id,
        account_id: target_id,
        stats: %{
          combat_stats: %CombatStats{},
          modifiers: %{equipment: %{no_magic_damage: percent}}
        }
      )

    UnitRegistry.register_player(player, self())
  end

  defp register_attacker(attacker_id, pid, equipment) do
    player =
      build(:player_state,
        character_id: attacker_id,
        account_id: attacker_id,
        stats: %{combat_stats: %CombatStats{}, modifiers: %{equipment: equipment}}
      )

    UnitRegistry.register_player(player, pid)
  end

  defp stub_unit_info(target_id, extra \\ %{}) do
    stub(UnitRegistry, :get_unit_info, fn :player, ^target_id ->
      {:ok,
       Map.merge(
         %{
           unit_id: target_id,
           unit_type: :player,
           race: :human,
           element: :neutral,
           element_level: 1,
           boss_flag: false,
           size: :medium,
           stats: %{
             max_hp: 1_000,
             max_sp: 100,
             hp: 1_000,
             sp: 100,
             level: 50,
             base_level: 50,
             str: 10,
             agi: 10,
             vit: 10,
             int: 10,
             dex: 10,
             luk: 10,
             mdef: 5
           }
         },
         extra
       )}
    end)
  end
end
