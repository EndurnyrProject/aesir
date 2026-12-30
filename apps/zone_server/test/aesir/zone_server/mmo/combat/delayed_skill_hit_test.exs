defmodule Aesir.ZoneServer.Mmo.Combat.DelayedSkillHitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: SkillUnitStorage
  alias Aesir.ZoneServer.Mmo.Skills.Clown.Tarot
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKasumikiri
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @bash 5

  @throw_stone 152

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(EquipComa, :trigger?, fn _, _ -> false end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    :ok
  end

  test "Bash leaves the target's HP untouched until amotion, then deals its damage" do
    caster = caster()
    mob = mob(9301)
    cast_at = System.monotonic_time(:millisecond)

    assert {:ok, %{hit?: true}} = bash(caster, mob)

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    amotion = PlayerState.to_combatant(caster).amotion
    assert_receive {:combat, {:land_hits, at}}, 2_000
    assert at - cast_at >= amotion

    land(caster, at)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  test "Bash drains HP and SP at cast even when the landing is discarded" do
    caster = caster()
    mob = mob(9351)
    id = caster.character_id
    DirectoryHelpers.receive_as(id)

    bonuses = %{hp_drain_rate: 1_000, hp_drain_percent: 25, sp_drain_value: 3}
    caster = put_in(caster.stats.modifiers.equipment, bonuses)
    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_received {:combat, {:apply_heal, {:passive, 5}, ^id}}
    assert_received {:combat, {:restore_sp, 3}}

    assert_receive {:combat, {:land_hits, at}}, 2_000
    land(%{caster | pending_map_load: %{map_name: "geffen"}}, at)
    refute_received {:combat, {:apply_heal, _, _}}
    refute_received {:combat, {:restore_sp, _}}
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a divided hit drains once on the total; a mixed misc hit drains but a plain one does not" do
    stub(Config, :delay_battle_damage?, fn -> false end)
    bonuses = %{hp_drain_rate: 1_000, hp_drain_percent: 10, sp_drain_value: 1}
    caster = put_in(caster().stats.modifiers.equipment, bonuses)
    mob = mob(9352)
    id = caster.character_id
    DirectoryHelpers.receive_as(id)

    assert {:ok, %{hit?: true}} = bash(caster, mob, hit_divisions: 2)
    assert_received {:combat, {:apply_heal, {:passive, 4}, ^id}}
    assert_received {:combat, {:restore_sp, 1}}
    assert :ok = throw_stone(caster, mob, weapon_flag: true)
    assert_received {:combat, {:apply_heal, {:passive, 5}, ^id}}
    assert_received {:combat, {:restore_sp, 1}}
    assert :ok = throw_stone(caster, mob, [])
    refute_received {:combat, {:apply_heal, _, _}}
    refute_received {:combat, {:restore_sp, _}}
  end

  test "a caster who warps before landing deals no damage and starts no rider" do
    caster = caster()
    mob = mob(9302)
    notice = {self(), __MODULE__, :rider}

    assert {:ok, %{hit?: true}} = bash(caster, mob, notify_on_survive: notice)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    land(%{caster | pending_map_load: %{map_name: "geffen"}}, at)
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "Vanishing Slash hides the caster at landing only when the target survives" do
    caster = caster()
    mob = mob(9303)
    {:ok, definition} = Catalog.by_id(528)

    assert {:ok, _caster} =
             NjKasumikiri.cast(caster, {:unit, {:mob, mob.instance_id}}, 1, definition)

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000

    land(caster, at)

    assert_received {:"$gen_cast",
                     {:combat,
                      {:apply_damage, _, _, %{notify_on_survive: {_pid, NjKasumikiri, notice}}}}}

    assert :ok = NjKasumikiri.deferred(notice, caster)
    assert StatusStorage.has_status?(:player, caster.character_id, :sc_hiding)
  end

  test "a misc skill lands after amotion; a trap or field hit and a ground skill land at once" do
    caster = caster()
    mob = mob(9304)

    assert :ok = throw_stone(caster, mob, [])
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    land(caster, at)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}

    assert :ok = throw_stone(caster, mob, delivery: :unit)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}

    combatant = PlayerState.to_combatant(caster)
    assert DelayedHit.delay(combatant, skill_id: 83) == 0
  end

  test "every skill hit lands at cast with the setting off" do
    stub(Config, :delay_battle_damage?, fn -> false end)
    caster = caster()
    mob = mob(9305)

    assert {:ok, %{hit?: true}} = bash(caster, mob)

    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
    refute DelayedHit.pending?({:player, caster.character_id})
  end

  test "coma rolls at landing" do
    caster = caster()
    mob = mob(9306)
    test_pid = self()

    stub(EquipComa, :trigger?, fn _, _ ->
      send(test_pid, :coma_rolled)
      false
    end)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    refute_received :coma_rolled
    assert_receive {:combat, {:land_hits, at}}, 2_000

    land(caster, at)
    assert_received :coma_rolled
  end

  test "a skill attack that misses rolls its coma when it would have landed" do
    caster = caster()
    mob = mob(9315)
    test_pid = self()
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)

    stub(EquipComa, :trigger?, fn _, _ ->
      send(test_pid, :coma_rolled)
      false
    end)

    assert {:ok, %{hit?: false}} = bash(caster, mob)
    refute_received :coma_rolled
    assert_receive {:combat, {:land_hits, at}}, 2_000
    land(caster, at)
    assert_received :coma_rolled
  end

  test "a weapon skill does not strike a target that changed maps" do
    caster = caster()
    mob = mob(9307)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    :ok = SpatialIndex.update_unit_position(:mob, mob.instance_id, 101, 100, "geffen")
    land(caster, at)
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a landing on a target killed earlier in the same batch is discarded" do
    caster = caster()
    mob = mob(9308, hp: 30)
    test_pid = self()

    stub(DelayedHit, :schedule, fn landing ->
      send(test_pid, {:scheduled, landing})
      :ok
    end)

    for _ <- 1..3, do: assert({:ok, %{hit?: true}} = bash(caster, mob))
    at = System.monotonic_time(:millisecond)

    for _ <- 1..3 do
      assert_received {:scheduled, landing}
      :ok = DelayedHit.track(%{landing | at: at})
    end

    land(caster, at)

    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a target that published an earlier landing of the batch still takes the killing hit" do
    caster = caster()
    mob = mob(9312, hp: 30)
    test_pid = self()

    stub(DelayedHit, :schedule, fn landing ->
      send(test_pid, {:scheduled, landing})
      :ok
    end)

    stub(MobSession, :apply_damage, fn _pid, damage, _attacker, _metadata ->
      {:ok, {_module, live, _pid}} = UnitRegistry.get_unit(:mob, mob.instance_id)
      :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{live | hp: live.hp - damage})
      send(test_pid, {:damaged, damage})
      :ok
    end)

    for _ <- 1..3, do: assert({:ok, %{hit?: true}} = bash(caster, mob))
    at = System.monotonic_time(:millisecond)

    for _ <- 1..3 do
      assert_received {:scheduled, landing}
      :ok = DelayedHit.track(%{landing | at: at})
    end

    land(caster, at)

    assert_received {:damaged, 20}
    assert_received {:damaged, 20}
    refute_received {:damaged, _}
  end

  test "a landing rolls with the caster and the target as they are when it lands" do
    caster = caster()
    mob = mob(9313)
    test_pid = self()

    stub(EquipComa, :trigger?, fn attacker, target ->
      send(test_pid, {:coma_roll, attacker.base_stats.str, target.position})
      false
    end)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    stronger = put_in(caster.stats.base_stats.str, caster.stats.base_stats.str + 7)
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | x: 102})
    :ok = SpatialIndex.update_unit_position(:mob, mob.instance_id, 102, 100, mob.map_name)
    land(stronger, at)

    expected = {:coma_roll, stronger.stats.base_stats.str, {102, 100}}
    assert_received ^expected
  end

  test "a misc landing reads both sides as they are when it lands" do
    caster = caster()
    mob = mob(9314)
    test_pid = self()

    stub(EquipComa, :trigger?, fn attacker, target ->
      send(test_pid, {:coma_roll, attacker.base_stats.str, target.position})
      false
    end)

    stub(OnHitEffects, :after_hit, fn %{proc: proc}, _damage ->
      send(test_pid, {:proc, proc.attacker, proc.target.position})
      :ok
    end)

    assert :ok = throw_stone(caster, mob, [])
    assert_receive {:combat, {:land_hits, at}}, 2_000

    stronger = put_in(caster.stats.base_stats.str, caster.stats.base_stats.str + 7)
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | x: 102})
    :ok = SpatialIndex.update_unit_position(:mob, mob.instance_id, 102, 100, mob.map_name)
    land(stronger, at)

    str = stronger.stats.base_stats.str
    assert_received {:coma_roll, ^str, {102, 100}}
    landing_attacker = PlayerState.to_combatant(stronger)
    assert_received {:proc, ^landing_attacker, {102, 100}}
  end

  test "a killing skill hit runs no equipment additional effect" do
    caster = caster()
    mob = mob(9309, hp: 100)
    test_pid = self()

    stub(OnHitEffects, :after_hit, fn _, _, event, _opts ->
      send(test_pid, {:attack_effects?, event.attack_effects?})
      :ok
    end)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 15})
    land(caster, at)
    assert_received {:attack_effects?, false}
  end

  test "a surviving skill hit runs it" do
    caster = caster()
    mob = mob(9310, hp: 15)
    test_pid = self()

    stub(OnHitEffects, :after_hit, fn _, _, event, _opts ->
      send(test_pid, {:attack_effects?, event.attack_effects?})
      :ok
    end)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 100})
    land(caster, at)
    assert_received {:attack_effects?, true}
  end

  test "a skill landing due while a swing is parked lands in time order" do
    caster = caster()
    mob = mob(9311)

    assert {:ok, %{hit?: true}} = bash(caster, mob)
    assert_receive {:combat, {:land_hits, at}} = timer, 2_000

    token = make_ref()
    parked = %{token: token, monitor: make_ref(), finish: &{:noreply, &1}, inputs: []}
    state = build(:session_state, game_state: caster, parked_swing: parked)

    {:noreply, waiting} = CombatActionHandler.defer_landing(state, at)
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert {:noreply, _resumed} = CombatActionHandler.resume_swing(waiting, token)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
    refute_received ^timer
  end

  describe "Devotion" do
    setup do
      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      crusader = player(9_402, 103)
      devotee = player(9_401, 101)

      for player <- [crusader, devotee] do
        :ok =
          UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())

        :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
      end

      link = make_ref()

      :ok =
        StatusStorage.apply_status(:player, 9_401, :sc_devotion,
          state: %{peer: {:player, 9_402}, link_id: link, range: 3}
        )

      :ok =
        StatusStorage.apply_status(:player, 9_402, :sc_devoted_by,
          state: %{links: %{9_401 => %{peer: {:player, 9_401}, link_id: link}}}
        )

      %{devotee: devotee}
    end

    test "Devil hits the devotee directly and reports lethal damage" do
      assert {:ok, %{damage: 6_666, target_survives?: false}} =
               SkillAttack.execute_misc_attack(caster(), {:player, 9_401},
                 skill_id: 489,
                 skill_level: 5,
                 base_damage: 6_666,
                 fix_damage: true,
                 report_hit: true
               )

      assert_received {:"$gen_cast", {:unit, {:apply_damage, 6_666, {:player, _}, hit}}}
      refute hit[:redirected]
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
      assert StatusStorage.has_status?(:player, 9_401, :sc_devotion)
    end

    test "an immediate hit drains the total before forwarding to the Crusader", %{
      devotee: devotee
    } do
      caster =
        put_in(caster().stats.modifiers.equipment, %{hp_drain_rate: 1_000, hp_drain_percent: 25})

      id = caster.character_id
      DirectoryHelpers.receive_as(id)

      assert {:ok, _report} = bash(caster, devotee, [delivery: :unit], {:player, 9_401})

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}

      assert_received {:combat, {:apply_heal, {:passive, 5}, ^id}}
      refute_received {:combat, {:apply_heal, _, _}}
    end

    test "a delayed devotee hit settles 0 as a block at landing", %{devotee: devotee} do
      caster = caster()

      assert {:ok, _report} = bash(caster, devotee, [], {:player, 9_401})

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}

      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 0, {:player, _}, %{devotion_rerouted?: true}}}}
    end

    test "a hit Devotion forwards whole reports the devotee surviving", %{devotee: devotee} do
      caster = caster()
      dying = put_in(devotee.stats.current_state.hp, 15)
      :ok = UnitRegistry.update_unit_state(:player, 9_401, dying)

      assert {:ok, %{target_survives?: true}} = bash(caster, dying, [], {:player, 9_401})
    end

    test "an immediate hit on a devotee pushed out of range reports what the devotee takes",
         %{devotee: devotee} do
      caster = caster()
      dying = put_in(devotee.stats.current_state.hp, 15)
      :ok = UnitRegistry.update_unit_state(:player, 9_401, dying)
      stub(Knockback, :skill, fn _, _, _, _, _ -> {:ok, {110, 100}} end)

      assert {:ok, %{target_survives?: false}} =
               bash(caster, dying, [base_distance: 3, delivery: :unit], {:player, 9_401})

      assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:player, _}, _}}}
    end

    test "an immediate hit on a devotee runs for nothing before its push, which still happens",
         %{devotee: devotee} do
      caster = caster()
      test_pid = self()
      dying = put_in(devotee.stats.current_state.hp, 15)
      :ok = UnitRegistry.update_unit_state(:player, 9_401, dying)

      stub(Knockback, :skill, fn _, _, _, result, _ ->
        assert_received {:"$gen_cast",
                         {:unit, {:apply_damage, 0, _, %{devotion_rerouted?: true}}}}

        send(test_pid, {:pushed, result.target_survives?})
        {:ok, {104, 100}}
      end)

      assert {:ok, _report} =
               bash(caster, dying, [base_distance: 3, delivery: :unit], {:player, 9_401})

      assert_received {:pushed, true}

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}
    end

    test "a pushed devotee in range of its Crusader forwards after the push", %{devotee: devotee} do
      caster = caster()
      test_pid = self()

      stub(Knockback, :skill, fn _, _, _, _, _ ->
        refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, %{redirected: true}}}}
        send(test_pid, :pushed)
        {:ok, {104, 100}}
      end)

      assert {:ok, _report} = bash(caster, devotee, [base_distance: 3], {:player, 9_401})

      assert_received :pushed

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}

      assert StatusStorage.has_status?(:player, 9_401, :sc_devotion)
    end

    test "a devotee pushed out of range ends Devotion and takes the hit", %{devotee: devotee} do
      caster = caster()
      stub(Knockback, :skill, fn _, _, _, _, _ -> {:ok, {110, 100}} end)

      assert {:ok, _report} = bash(caster, devotee, [base_distance: 3], {:player, 9_401})

      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, %{redirected: true}}}}
      refute StatusStorage.has_status?(:player, 9_401, :sc_devotion)
      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:player, _}, _}}}
    end
  end

  test "Plagiarism copies at cast, gated on the cast-time HP" do
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    caster = caster()
    target = player(9_501, 101)
    :ok = UnitRegistry.register_unit(:player, 9_501, PlayerState, target, self())
    :ok = SpatialIndex.add_player(9_501, 101, 100, target.map_name)

    assert {:ok, _report} = bash(caster, target, [], {:player, 9_501})
    assert_received {:"$gen_cast", {:unit, {:record_skill_hit, @bash, 1}}}

    dying = put_in(target.stats.current_state.hp, 20)
    :ok = UnitRegistry.update_unit_state(:player, 9_501, dying)
    assert {:ok, _report} = bash(caster, dying, [], {:player, 9_501})
    refute_received {:"$gen_cast", {:unit, {:record_skill_hit, _, _}}}
  end

  describe "returned damage" do
    setup do
      stub(StatusInterpreter, :damage_return, fn
        :mob, 9326, %{damage: 20} -> 7
        _type, _id, _hit -> 0
      end)

      caster = caster()
      mob = mob(9326, pid: relay())
      cast_at = System.monotonic_time(:millisecond)

      assert {:ok, %{hit?: true}} = bash(caster, mob)
      refute_received {:"$gen_cast", {:unit, {:apply_damage, 7, _, _}}}
      :ok = DelayedHit.drop_all()

      assert_receive {:relayed,
                      {:combat,
                       {:schedule_hit, %DelayedHit.Landing{caster: {:mob, 9326}} = landing}}}

      %{caster: caster, mob: mob, landing: landing, cast_at: cast_at}
    end

    test "Reflect Shield's reflected damage lands after the hit's amotion", ctx do
      assert ctx.landing.at - ctx.cast_at >= PlayerState.to_combatant(ctx.caster).amotion

      :ok = DelayedHit.track(ctx.landing)
      DelayedHit.land_due(ctx.landing.at, ctx.mob)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 7, {:mob, 9326}, %{reflected: true}}}}
    end

    test "reflected damage still lands when the reflector is gone", ctx do
      :ok = DelayedHit.track(ctx.landing)
      :ok = UnitRegistry.unregister_unit(:mob, 9326)
      :ok = DelayedHit.drop_all()

      assert_receive {:"$gen_cast",
                      {:unit, {:apply_damage, 7, {:mob, 9326}, %{reflected: true}}}},
                     2_000
    end
  end

  describe "survival notice" do
    test "names each splash target it rides on" do
      stub(Config, :delay_battle_damage?, fn -> false end)
      caster = caster()
      mob = mob(9323)

      SkillAttack.execute_splash_attack(caster, {mob.x, mob.y}, 1,
        skill_id: @bash,
        skill_level: 1,
        skill_ratio: 100,
        notify_on_survive: {self(), __MODULE__, :rider}
      )

      assert_received {:"$gen_cast",
                       {:combat,
                        {:apply_damage, 20, _,
                         %{notify_on_survive: {_pid, __MODULE__, {:rider, {:mob, 9323}}}}}}}
    end

    test "names each line target it rides on" do
      stub(Config, :delay_battle_damage?, fn -> false end)
      caster = caster()
      mob = mob(9325)

      SkillAttack.execute_line_attack(caster, {:mob, mob.instance_id},
        skill_id: @bash,
        skill_level: 1,
        skill_ratio: 100,
        notify_on_survive: {self(), __MODULE__, :rider}
      )

      assert_received {:"$gen_cast",
                       {:combat,
                        {:apply_damage, 20, _,
                         %{notify_on_survive: {_pid, __MODULE__, {:rider, {:mob, 9325}}}}}}}
    end

    test "a landing notice reaches the attacker for a connected hit, killing or not" do
      caster = caster()
      mob = mob(9324, hp: 10)
      notice = {self(), __MODULE__, :landed}

      bash(caster, mob, notify_on_landing: notice)
      refute_received {:skill, {:deferred, __MODULE__, :landed}}
      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)
      assert_received {:skill, {:deferred, __MODULE__, :landed}}

      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
      stub(Config, :delay_battle_damage?, fn -> false end)
      bash(caster, mob, notify_on_landing: notice)
      refute_received {:skill, {:deferred, __MODULE__, :landed}}
    end

    test "rides a connected hit, and a blocked one only when asked" do
      caster = caster()
      mob = mob(9320)
      notice = {self(), __MODULE__, :rider}
      stub(Config, :delay_battle_damage?, fn -> false end)

      bash(caster, mob, notify_on_survive: notice)

      assert_received {:"$gen_cast",
                       {:combat, {:apply_damage, 20, _, %{notify_on_survive: ^notice}}}}

      stub(StatusInterpreter, :absorb_hit, fn _type, _id, _damage, _hit -> {0, :block} end)
      bash(caster, mob, notify_on_survive: notice)
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 0, _, blocked}}}
      refute Map.has_key?(blocked, :notify_on_survive)

      bash(caster, mob, notify_on_survive: notice, notify_on_block: true)

      assert_received {:"$gen_cast",
                       {:combat, {:apply_damage, 0, _, %{notify_on_survive: ^notice}}}}

      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
      bash(caster, mob, notify_on_survive: notice)
      refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    end

    test "rides a connected misc hit at its landing" do
      caster = caster()
      mob = mob(9321)
      notice = {self(), __MODULE__, :rider}

      assert :ok = throw_stone(caster, mob, notify_on_survive: notice)
      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)

      assert_received {:"$gen_cast",
                       {:combat, {:apply_damage, _, _, %{notify_on_survive: ^notice}}}}
    end
  end

  test "a nearby mob's Tower hits without spending Kyrie or Safety Wall" do
    target = caster()
    id = target.character_id
    attacker = mob(9323)
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
    Process.put({Manager, :server}, manager)

    wall =
      build(:skill_unit_group,
        skill_id: 12,
        skill_name: :mg_safetywall,
        map_name: target.map_name,
        cells: [{target.x, target.y}],
        state: %{hits_remaining: 3, shield_hp: 9_000}
      )

    :ok = SkillUnitStorage.insert(wall)
    :ok = StatusInterpreter.apply_status(:player, id, :sc_safetywall, val2: wall.group_id)
    :ok = StatusInterpreter.apply_status(:player, id, :sc_kyrie, val2: 8_000, val3: 4)

    assert :ok = Tarot.apply(:tower, attacker, {:player, id}, 5)

    assert_received {:"$gen_cast", {:unit, {:apply_damage, 4_444, {:mob, 9323}, _}}}
    assert SkillUnitStorage.get(wall.group_id).state == wall.state

    assert %{state: %{shield_hp: 8_000, hits_remaining: 4}} =
             StatusStorage.get_status(:player, id, :sc_kyrie)
  end

  test "Chariot shows and deals its full damage on siege ground without equipment vanish" do
    stub(MapFlags, :gvg2?, fn "prontera" -> true end)
    flag = BattleFlags.build(:misc, :long, true)
    bonuses = %{{:hp_vanish_rate, flag} => 1_000, {:hp_vanish_percent, flag} => 10}
    attacker = put_in(caster().stats.modifiers.equipment, bonuses)
    target = mob(9324, hp: 2_000)

    assert :ok = Tarot.apply(:chariot, attacker, {:mob, target.instance_id}, 5)

    assert_received {:"$gen_cast", {:send_packet, %SkillDamage{skill_id: 489, damage: 1_000}}}
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 1_000, _, _}}}
    refute_received {:"$gen_cast", {:combat, {:apply_vanish, _, _}}}
  end

  test "fixed damage lands at cast" do
    caster = caster()
    mob = mob(9322)

    assert :ok = throw_stone(caster, mob, fix_damage: true)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 50, _, _}}}
    refute DelayedHit.pending?({:player, caster.character_id})
  end

  defp caster do
    caster =
      build(:player_state,
        character_id: System.unique_integer([:positive]),
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{atk: 50, hit: 200},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
    :ok = SpatialIndex.add_player(caster.character_id, caster.x, caster.y, caster.map_name)
    caster
  end

  defp player(id, x) do
    player =
      build(:player_state,
        character_id: id,
        x: x,
        y: 100,
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    put_in(player.stats.current_state.hp, 100)
  end

  defp mob(id, opts \\ []) do
    mob = build(:mob_state, instance_id: id, x: 101, y: 100, map_name: "prontera")
    mob = %{mob | hp: Keyword.get(opts, :hp, mob.hp)}
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, Keyword.get(opts, :pid, self()))
    :ok = SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)
    mob
  end

  # A session stand-in that forwards what it receives to the test.
  defp relay do
    test_pid = self()

    spawn_link(fn ->
      Stream.repeatedly(fn -> receive do: (message -> send(test_pid, {:relayed, message})) end)
      |> Stream.run()
    end)
  end

  defp bash(caster, target, opts \\ [], ref \\ nil) do
    ref = ref || {:mob, target.instance_id}

    SkillAttack.execute_skill_attack(
      caster,
      ref,
      [skill_id: @bash, skill_level: 1, skill_ratio: 130, skip_range: true, report_hit: true] ++
        opts
    )
  end

  defp throw_stone(caster, mob, opts) do
    SkillAttack.execute_misc_attack(
      caster,
      {:mob, mob.instance_id},
      [skill_id: @throw_stone, skill_level: 1, base_damage: 50] ++ opts
    )
  end

  defp land(caster, at) do
    {:noreply, landed} =
      CombatActionHandler.land_hits(build(:session_state, game_state: caster), at)

    landed
  end
end
