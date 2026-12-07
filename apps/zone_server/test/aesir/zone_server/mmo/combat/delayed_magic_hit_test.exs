defmodule Aesir.ZoneServer.Mmo.Combat.DelayedMagicHitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiver
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @fire_bolt 19
  @fire_wall 18
  @water_ball 86
  @heavens_drive 91

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(EquipComa, :trigger?, fn _, _ -> false end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    :ok
  end

  test "Fire Bolt lands after amotion" do
    caster = caster()
    mob = mob(9701)
    cast_at = System.monotonic_time(:millisecond)

    assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    assert at - cast_at >= PlayerState.to_combatant(caster).amotion

    land(caster, at)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  test "a ground-targeted magic skill lands at once" do
    caster = caster()
    mob = mob(9702)

    MagicAttack.execute_magic_splash(caster, {mob.x, mob.y}, 2,
      skill_id: @heavens_drive,
      skill_level: 1,
      element: :earth
    )

    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
    refute DelayedHit.pending?({:player, caster.character_id})
  end

  test "Frost Diver freezes only a target alive after the hit" do
    caster = caster()
    mob = mob(9703, hp: 100)
    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :mob, _id, :sc_freeze, _opts ->
      send(test_pid, :freeze_rolled)
      :ok
    end)

    assert {:ok, ^caster} =
             MgFrostdiver.cast(
               caster,
               {:unit, {:mob, mob.instance_id}},
               1,
               MgFrostdiver.definition()
             )

    refute_received :freeze_rolled
    assert_receive {:combat, {:land_hits, at}}, 2_000
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 15})
    land(caster, at)
    refute_received :freeze_rolled

    assert {:ok, ^caster} =
             MgFrostdiver.cast(
               caster,
               {:unit, {:mob, mob.instance_id}},
               1,
               MgFrostdiver.definition()
             )

    assert_receive {:combat, {:land_hits, at}}, 2_000
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 100})
    land(caster, at)
    assert_received :freeze_rolled
  end

  test "a killing magic hit runs no equipment additional effect" do
    caster = caster()
    mob = mob(9704, hp: 100)
    test_pid = self()

    stub(OnHitEffects, :attack_stage, fn %{proc: proc} = hit_info, damage ->
      send(test_pid, {:survives?, proc.target_hp > damage})
      call_original(OnHitEffects, :attack_stage, [hit_info, damage])
    end)

    assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)
    assert_receive {:combat, {:land_hits, at}}, 2_000
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 15})
    land(caster, at)
    assert_received {:survives?, false}
  end

  test "a surviving magic hit runs it" do
    caster = caster()
    mob = mob(9705, hp: 15)
    test_pid = self()

    stub(OnHitEffects, :attack_stage, fn %{proc: proc} = hit_info, damage ->
      send(test_pid, {:survives?, proc.target_hp > damage})
      call_original(OnHitEffects, :attack_stage, [hit_info, damage])
    end)

    assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)
    assert_receive {:combat, {:land_hits, at}}, 2_000
    :ok = UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 100})
    land(caster, at)
    assert_received {:survives?, true}
  end

  test "a Water Ball shot lands after amotion" do
    caster = caster()
    mob = mob(9709)

    MagicAttack.apply_skill_unit_damage(
      PlayerState.to_combatant(caster),
      :mob,
      mob.instance_id,
      @water_ball,
      1,
      :water,
      130,
      delivery: :direct
    )

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    land(caster, at)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, _, _}}}
  end

  test "a field strike's gates read the HP its pass's earlier strikes left, published or not" do
    caster = caster()
    test_pid = self()
    combatant = PlayerState.to_combatant(caster)

    stub(OnHitEffects, :attack_stage, fn %{proc: proc} = hit_info, damage ->
      send(test_pid, {:target_hp, proc.target_hp})
      call_original(OnHitEffects, :attack_stage, [hit_info, damage])
    end)

    mob = mob(9710, hp: 50)
    {:ok, prepared} = MagicAttack.prepare_skill_unit_hit(combatant, {:mob, 9710}, @fire_wall)

    assert {:ok, %{hp_before: 50}} =
             MagicAttack.deliver_skill_unit_hit(prepared, 20,
               skill_level: 1,
               element: :fire,
               report_hit: true
             )

    assert_received {:target_hp, 50}

    for live_hp <- [50, 30] do
      :ok = UnitRegistry.update_unit_state(:mob, 9710, %{mob | hp: live_hp})
      {:ok, prepared} = MagicAttack.prepare_skill_unit_hit(combatant, {:mob, 9710}, @fire_wall)

      MagicAttack.deliver_skill_unit_hit(prepared, 20,
        skill_level: 1,
        element: :fire,
        prior_damage: 20,
        hp_before: 50
      )

      assert_received {:target_hp, 30}
    end
  end

  test "a missed spell's coma leaves the target at 1 HP for the batch's next landing" do
    caster = caster()
    mob = mob(9711, hp: 100)
    test_pid = self()
    stub(EquipComa, :trigger?, fn _, _ -> true end)

    stub(MagicDefense, :resolve, fn _target, _hit_info ->
      if Process.put(:missed, true), do: :hit, else: :miss
    end)

    stub(DelayedHit, :schedule, fn landing ->
      send(test_pid, {:scheduled, landing})
      :ok
    end)

    stub(OnHitEffects, :attack_stage, fn %{proc: proc} = hit_info, damage ->
      send(test_pid, {:target_hp, proc.target_hp})
      call_original(OnHitEffects, :attack_stage, [hit_info, damage])
    end)

    for _ <- 1..2,
        do:
          assert(
            {:ok, _} = MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)
          )

    at = System.monotonic_time(:millisecond)

    for _ <- 1..2 do
      assert_received {:scheduled, landing}
      :ok = DelayedHit.track(%{landing | at: at})
    end

    land(caster, at)
    assert_received {:target_hp, 1}
  end

  test "a splash two targets reflect onto the caster strikes without failing" do
    caster = caster()
    mob(9706)
    second = build(:mob_state, instance_id: 9707, x: 102, y: 100, map_name: "prontera")
    :ok = UnitRegistry.register_unit(:mob, 9707, MobState, second, self())
    :ok = SpatialIndex.add_unit(:mob, 9707, 102, 100, "prontera")
    stub(MagicDefense, :resolve, fn _target, _hit_info -> :reflect end)

    hits =
      MagicAttack.execute_magic_splash(caster, {101, 100}, 2,
        skill_id: @heavens_drive,
        skill_level: 1,
        element: :earth
      )

    assert hits == [{:player, caster.character_id}, {:player, caster.character_id}]
  end

  describe "a reflected spell" do
    setup do
      stub(MagicDefense, :resolve, fn _target, _hit_info -> :reflect end)
      %{caster: caster()}
    end

    test "lands on the caster after its amotion, from the reflector's session", %{caster: caster} do
      mob = mob(9711)
      cast_at = System.monotonic_time(:millisecond)

      assert {:ok, _ref} =
               MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)

      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
      assert_receive {:combat, {:land_hits, at}}, 2_000
      assert at - cast_at >= PlayerState.to_combatant(caster).amotion

      DelayedHit.land_due(at, mob)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, damage, {:mob, 9711}, %{reflected: true}}}}

      assert damage > 0
    end

    test "is dropped when its reflector leaves the world before it lands", %{caster: caster} do
      mob = mob(9712)

      assert {:ok, _ref} =
               MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)

      assert_receive {:combat, {:land_hits, _at}}, 2_000

      :ok = DelayedHit.drop_all()
      refute_receive {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}, 100
    end

    test "rolls the reflector's coma on the caster at landing", %{caster: caster} do
      reflector = player(9713, 101)
      :ok = UnitRegistry.register_unit(:player, 9713, PlayerState, reflector, self())
      :ok = SpatialIndex.add_player(9713, reflector.x, reflector.y, reflector.map_name)
      caster_id = caster.character_id
      test_pid = self()
      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(EquipComa, :trigger?, fn %{unit_id: 9713}, %{unit_id: ^caster_id} ->
        send(test_pid, :coma_rolled)
        true
      end)

      assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:player, 9713}, @fire_bolt, 1)
      refute_received :coma_rolled
      assert_receive {:combat, {:land_hits, at}}, 2_000

      land(reflector, at)
      assert_received :coma_rolled
      assert_received {:"$gen_cast", {:unit, {:apply_coma, {:player, 9713}, _}}}
    end

    test "on a caster its Crusader covers is dealt by the caster to itself at cast; the landing deals nothing",
         %{caster: caster} do
      mob = mob(9714)
      crusader = player(9715, 99)
      caster_id = caster.character_id
      :ok = UnitRegistry.register_unit(:player, 9715, PlayerState, crusader, self())
      :ok = SpatialIndex.add_player(9715, crusader.x, crusader.y, crusader.map_name)
      link = make_ref()

      :ok =
        StatusStorage.apply_status(:player, caster_id, :sc_devotion,
          state: %{peer: {:player, 9715}, link_id: link, range: 3}
        )

      :ok =
        StatusStorage.apply_status(:player, 9715, :sc_devoted_by,
          state: %{links: %{caster_id => %{peer: {:player, caster_id}, link_id: link}}}
        )

      assert {:ok, _ref} =
               MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)

      assert_received {:"$gen_cast",
                       {:unit,
                        {:apply_damage, damage, {:player, ^caster_id}, %{walk_delay?: false}}}}

      assert damage > 0
      assert_receive {:combat, {:land_hits, at}}, 2_000

      DelayedHit.land_due(at, mob)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 0, {:mob, 9714}, %{reflected: true}}}}
    end
  end

  test "a spell magic immunity turns into a miss rolls its coma when it would have landed" do
    caster = caster()
    mob = mob(9708)
    test_pid = self()
    stub(MagicDefense, :resolve, fn _target, _hit_info -> :miss end)

    stub(EquipComa, :trigger?, fn _, _ ->
      send(test_pid, :coma_rolled)
      false
    end)

    assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:mob, mob.instance_id}, @fire_bolt, 1)
    refute_received :coma_rolled
    assert_receive {:combat, {:land_hits, at}}, 2_000
    land(caster, at)
    assert_received :coma_rolled
  end

  describe "Devotion" do
    setup do
      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      crusader = player(9_802, 103)
      devotee = player(9_801, 101)

      for player <- [crusader, devotee] do
        :ok =
          UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())

        :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
      end

      link = make_ref()

      :ok =
        StatusStorage.apply_status(:player, 9_801, :sc_devotion,
          state: %{peer: {:player, 9_802}, link_id: link, range: 3}
        )

      :ok =
        StatusStorage.apply_status(:player, 9_802, :sc_devoted_by,
          state: %{links: %{9_801 => %{peer: {:player, 9_801}, link_id: link}}}
        )

      :ok
    end

    test "a delayed devotee magic hit settles 0 as a block at landing" do
      caster = caster()

      assert {:ok, _ref} = MagicAttack.execute_bolt(caster, {:player, 9_801}, @fire_bolt, 1)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}

      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 0, {:player, _}, %{devotion_rerouted?: true}}}}
    end

    test "an immediate devotee hit whose Devotion broke on the push still rolls coma" do
      caster = caster()
      stub(EquipComa, :trigger?, fn _, _ -> true end)
      stub(Knockback, :skill, fn _, _, _, _, _ -> {:ok, {110, 100}} end)

      MagicAttack.execute_magic_splash(caster, {101, 100}, 1,
        skill_id: @heavens_drive,
        skill_level: 1,
        element: :earth,
        base_distance: 3
      )

      refute StatusStorage.has_status?(:player, 9_801, :sc_devotion)
      assert_received {:"$gen_cast", {:unit, {:apply_coma, {:player, _}, %{coma?: true}}}}
    end

    test "a fully absorbed devotee hit whose link is stale still connects, with or without coma" do
      caster = caster()
      stub(StatusInterpreter, :absorb_hit, fn _type, _id, _damage, _hit_info -> {0, :hit} end)
      :ok = SpatialIndex.update_unit_position(:player, 9_801, 110, 100, "prontera")

      MagicAttack.execute_magic_splash(caster, {110, 100}, 1,
        skill_id: @heavens_drive,
        skill_level: 1,
        element: :earth
      )

      refute StatusStorage.has_status?(:player, 9_801, :sc_devotion)

      assert_received {:"$gen_cast",
                       {:unit,
                        {:apply_damage, 0, {:player, _}, %{connected?: true, coma?: false}}}}

      stub(EquipComa, :trigger?, fn _, _ -> true end)
      link = make_ref()

      :ok =
        StatusStorage.apply_status(:player, 9_801, :sc_devotion,
          state: %{peer: {:player, 9_802}, link_id: link, range: 3}
        )

      MagicAttack.execute_magic_splash(caster, {110, 100}, 1,
        skill_id: @heavens_drive,
        skill_level: 1,
        element: :earth
      )

      assert_received {:"$gen_cast", {:unit, {:apply_coma, {:player, _}, %{coma?: true}}}}
    end

    test "a field strike whose stale-link fallback lands a coma reports the coma" do
      caster = caster()
      stub(EquipComa, :trigger?, fn _, _ -> true end)
      stub(Knockback, :skill, fn _, _, _, _, _ -> {:ok, {110, 100}} end)

      {:ok, prepared} =
        MagicAttack.prepare_skill_unit_hit(
          PlayerState.to_combatant(caster),
          {:player, 9_801},
          @heavens_drive
        )

      assert {:ok, %{damage: 99, survives?: true}} =
               MagicAttack.deliver_skill_unit_hit(prepared, 120,
                 skill_level: 1,
                 element: :earth,
                 base_distance: 3,
                 report_hit: true
               )
    end

    test "a field hit records Plagiarism only when it leaves the player alive" do
      caster = caster()
      combatant = PlayerState.to_combatant(caster)

      for {damage, prior} <- [{20, 0}, {100, 0}, {20, 80}] do
        {:ok, prepared} =
          MagicAttack.prepare_skill_unit_hit(combatant, {:player, 9_802}, @fire_wall)

        MagicAttack.deliver_skill_unit_hit(prepared, damage,
          skill_level: 1,
          element: :fire,
          prior_damage: prior
        )
      end

      assert_received {:"$gen_cast", {:unit, {:record_skill_hit, @fire_wall, 1}}}
      refute_received {:"$gen_cast", {:unit, {:record_skill_hit, _, _}}}
    end

    test "a blocked devotee magic hit reports no hit" do
      caster = caster()

      assert {:ok, %{hit?: false, damage: 20}} =
               MagicAttack.execute_bolt(caster, {:player, 9_801}, @fire_bolt, 1, report_hit: true)
    end

    test "a devotee a magic splash pushes in range forwards after the push" do
      caster = caster()
      test_pid = self()

      stub(Knockback, :skill, fn _, _, _, _, _ ->
        refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, %{redirected: true}}}}
        send(test_pid, :pushed)
        {:ok, {102, 100}}
      end)

      MagicAttack.execute_magic_splash(caster, {101, 100}, 1,
        skill_id: @fire_bolt,
        skill_level: 1,
        base_distance: 3
      )

      assert_received :pushed

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 20, {:player, _}, %{redirected: true}}}}
    end

    test "a skill unit pushes a devotee before Devotion decides from the pushed cell" do
      caster = caster()
      test_pid = self()

      stub(Knockback, :skill, fn _, _, _, result, _ ->
        assert_received {:"$gen_cast",
                         {:unit, {:apply_damage, 0, _, %{devotion_rerouted?: true}}}}

        send(test_pid, {:pushed, result.hit?})
        {:ok, {110, 100}}
      end)

      {:ok, prepared} =
        MagicAttack.prepare_skill_unit_hit(
          PlayerState.to_combatant(caster),
          {:player, 9_801},
          @heavens_drive
        )

      MagicAttack.deliver_skill_unit_hit(prepared, 20,
        skill_level: 1,
        element: :earth,
        base_distance: 3
      )

      assert_received {:pushed, true}
      refute StatusStorage.has_status?(:player, 9_801, :sc_devotion)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:player, _}, _}}}
    end

    test "a devotee a magic splash pushes out of range ends Devotion and takes the hit" do
      caster = caster()
      stub(Knockback, :skill, fn _, _, _, _, _ -> {:ok, {110, 100}} end)

      MagicAttack.execute_magic_splash(caster, {101, 100}, 1,
        skill_id: @fire_bolt,
        skill_level: 1,
        base_distance: 3
      )

      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, %{redirected: true}}}}
      refute StatusStorage.has_status?(:player, 9_801, :sc_devotion)
      assert_receive {:combat, {:land_hits, at}}, 2_000
      land(caster, at)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:player, _}, _}}}
    end
  end

  defp caster do
    caster =
      build(:player_state,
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
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp land(caster, at) do
    {:noreply, landed} =
      CombatActionHandler.land_hits(build(:session_state, game_state: caster), at)

    landed
  end
end
