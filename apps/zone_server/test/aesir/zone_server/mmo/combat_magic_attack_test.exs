defmodule Aesir.ZoneServer.Mmo.CombatMagicAttackTest do
  use ExUnit.Case, async: false
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  setup :set_mimic_from_context
  setup :disable_delay
  import Mimic
  import Aesir.TestEtsSetup

  @moduletag :capture_log

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillDamage
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.CombatTestHelper
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.AutoTriggerFlag
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgColdbolt
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFirebolt
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiver
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgLightningbolt
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzEarthspike
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Sightblaster
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :verify_on_exit!

  @caster_id 1000
  @target_id 2001
  @map_name "prontera"
  @center {150, 150}

  defmodule TestUnit do
    defstruct [:combatant, :x, :y]

    def to_combatant(%__MODULE__{combatant: combatant}), do: combatant
    def living?(%__MODULE__{}), do: true
  end

  defp autobonus(trigger, battle_flag, source_order) do
    %{
      trigger: trigger,
      battle_flag: battle_flag,
      rate: 1_001,
      source_order: source_order,
      source_identity: {:host, source_order + 1}
    }
  end

  defp relay_gen_casts(test_pid) do
    receive do
      {:"$gen_cast", message} ->
        send(test_pid, {:source_session, message})
        relay_gen_casts(test_pid)

      {:relay_barrier, from} ->
        send(from, :relay_drained)
        relay_gen_casts(test_pid)
    end
  end

  defp build_caster do
    stats = %Stats{
      current_state: %{hp: 100},
      base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      combat_stats: %{atk: 1, def: 1, hit: 1, flee: 1, perfect_dodge: 1, matk: 100},
      derived_stats: %{max_hp: 100, max_sp: 50, aspd: 150},
      progression: %PlayerProgression{base_level: 1, job_level: 1, learned_skills: %{}},
      equipment: %Equipment{}
    }

    %PlayerState{
      character_id: @caster_id,
      account_id: @caster_id,
      x: 150,
      y: 150,
      map_name: @map_name,
      action_state: :idle,
      stats: stats
    }
  end

  defp caster_with_band(min, max) do
    caster = build_caster()

    combat_stats =
      Map.merge(caster.stats.combat_stats, %{matk_min: min, matk_max: max, matk: max})

    put_in(caster.stats.combat_stats, combat_stats)
  end

  defp build_player(unit_id, x, equip_modifiers, equip_autobonuses) do
    PlayerStateFixture.build(%{
      character_id: unit_id,
      account_id: unit_id,
      x: x,
      y: 150,
      map_name: @map_name,
      stats: %{
        combat_stats: %CombatStats{
          atk: 1,
          matk: 100,
          matk_min: 100,
          matk_max: 100,
          heal_matk_min: 100,
          heal_matk_max: 100,
          def: 1,
          mdef: 1,
          soft_mdef: 1,
          hit: 1,
          flee: 1,
          critical: 1,
          perfect_dodge: 1
        },
        derived_stats: %{max_hp: 100, max_sp: 50, aspd: 150},
        progression: %{base_level: 1, job_level: 1, learned_skills: %{}},
        modifiers: %{equipment: equip_modifiers},
        equip_autobonuses: equip_autobonuses
      }
    })
  end

  defp build_mob_state(unit_id, x, y) do
    mob_definition = %MobDefinition{
      id: 1002,
      aegis_name: "TEST_MOB",
      name: "TestMob",
      level: 1,
      hp: 100,
      sp: 50,
      base_exp: 10,
      job_exp: 5,
      atk: 10,
      matk: 0,
      def: 5,
      mdef: 3,
      stats: %{str: 10, agi: 10, vit: 10, int: 5, dex: 10, luk: 5},
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      walk_speed: 200,
      attack_delay: 1000,
      attack_motion: 500,
      client_attack_motion: 500,
      damage_motion: 400,
      ai_type: 0,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([]),
      modes: [],
      drops: []
    }

    mob_spawn = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %MobSpawn.SpawnArea{x: x, y: y, xs: 0, ys: 0}
    }

    %MobState{
      instance_id: unit_id,
      mob_id: 1002,
      mob_data: mob_definition,
      spawn_ref: mob_spawn,
      x: x,
      y: y,
      map_name: @map_name,
      hp: 100,
      sp: 50,
      spawned_at: System.system_time(:second),
      aggro_list: %{}
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 50)
  end

  defp stub_single_target_mob(x \\ 150, y \\ 150) do
    stub(UnitRegistry, :get_unit, fn
      :mob, @target_id -> {:ok, {MobState, build_mob_state(@target_id, x, y), self()}}
      _unit_type, _unit_id -> {:error, :not_found}
    end)

    stub(SpatialIndex, :get_unit_position, fn
      :mob, @target_id -> {:ok, {x, y, @map_name}}
    end)
  end

  defp targetable_cell(attrs \\ %{}) do
    caster_type = Map.get(attrs, :caster_type, :player)
    caster_id = Map.get(attrs, :caster_id, @caster_id)
    register_cell_owner(caster_type, caster_id)

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _unit_type, _unit_id, _map_name -> true end}
      )

    cell_attrs =
      Map.merge(
        %{hp: 20, max_hp: 20, flags: [:targetable]},
        Map.drop(attrs, [:x, :y, :caster_id, :caster_type])
      )

    cell_position = {Map.get(attrs, :x, 151), Map.get(attrs, :y, 150)}

    :ok =
      Manager.register(
        manager,
        %Group{
          group_id: 1,
          skill_id: 0,
          skill_name: :fixture,
          level: 1,
          caster_id: caster_id,
          caster_type: caster_type,
          map_name: @map_name,
          center: @center,
          cells: [cell_position],
          next_tick_at: 0,
          expires_at: 1_000_000,
          interval: 1_000,
          visibility: :public,
          state: %{cell_attrs: %{cell_position => cell_attrs}}
        }
      )

    [cell] = Storage.get_cells_by_group(1)

    {manager, cell}
  end

  defp register_cell_owner(:player, caster_id) do
    caster = %{build_caster() | character_id: caster_id, account_id: caster_id}
    :ok = UnitRegistry.register_unit(:player, caster_id, PlayerState, caster, self())
  end

  defp register_cell_owner(:mob, caster_id) do
    mob = build_mob_state(caster_id, 150, 150)
    :ok = UnitRegistry.register_unit(:mob, caster_id, MobState, mob, self())
  end

  describe "execute_bolt/5" do
    test "maps every supported bolt to its canonical packet id, element, ratio, and hit count" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, opts ->
        send(test_pid, {:calculated, opts})
        {:ok, %{damage: 10, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, _damage, @caster_id, _metadata -> :ok end)

      for {bolt_id, element, ratio} <- [
            {14, :water, 100},
            {19, :fire, 100},
            {20, :wind, 100},
            {90, :earth, 200}
          ] do
        assert {:ok, {:mob, @target_id}} =
                 MagicAttack.execute_bolt(caster, @target_id, bolt_id, 3)

        # One calculation per cast, repeated for every hit.
        assert_received {:calculated, opts}
        refute_received {:calculated, _opts}
        assert opts[:skill_ratio] == ratio
        assert opts[:bonus_matk] == 0
        assert opts[:element] == element
        assert opts[:skill_id] == bolt_id
        assert opts[:ignore_mdef] == false

        assert_received {:packet, %SkillDamage{skill_id: ^bolt_id, level: 3, div: 3, damage: 30}}
      end
    end
  end

  describe "player bolt modules" do
    @tag game_mode: :renewal
    test "preserve their canonical ids and Earth Care ratio through the shared helper" do
      caster = build_caster()

      for {module, bolt_id, opts} <- [
            {MgColdbolt, 14, []},
            {MgFirebolt, 19, []},
            {MgLightningbolt, 20, []},
            {WzEarthspike, 90, [skill_ratio: 200]}
          ] do
        expect(MagicAttack, :execute_bolt, fn ^caster, @target_id, ^bolt_id, 3, actual_opts ->
          assert actual_opts == opts
          {:ok, {:mob, @target_id}}
        end)

        assert {:ok, ^caster} = module.cast(caster, {:unit, @target_id}, 3, module.definition())
      end
    end
  end

  describe "execute_magic_attack/3" do
    test "full magic immunity broadcasts a miss and only rolls coma on the target" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {70, 0}
      defender_key = {71, 0}
      test_pid = self()
      target_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)

      on_exit(fn -> Process.exit(target_pid, :kill) end)

      caster = build_player(@caster_id, 150, %{}, %{attacker_key => autobonus(:attack, flag, 0)})

      target =
        build_player(@target_id, 151, %{no_magic_damage: 100}, %{
          defender_key => autobonus(:when_hit, flag, 0)
        })

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, target_pid)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      expect(Broadcast, :to_in_range, fn @map_name, 151, 150, _range, %SkillDamage{} = packet ->
        assert packet.src_id == @caster_id
        assert packet.target_id == @target_id
        assert packet.damage == 0
        assert packet.div == 1
        :ok
      end)

      reject(&EquipVanish.after_hit/4)
      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)
      reject(&PlayerSession.apply_damage/4)
      reject(&Knockback.skill/5)

      assert {:ok, {:player, @target_id}} =
               MagicAttack.execute_magic_attack(caster, {:player, @target_id},
                 skill_id: 19,
                 skill_level: 1,
                 element: :neutral,
                 skip_range: true
               )

      send(target_pid, {:relay_barrier, self()})
      assert_receive :relay_drained
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:source_session, {:equipment, {:autobonus_activate, ^defender_key, _}}}
    end

    test "magic damage return reflects into the caster's owning session without target-side effects" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {72, 0}
      defender_key = {73, 0}
      test_pid = self()
      caster_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      target_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)

      on_exit(fn ->
        Process.exit(caster_pid, :kill)
        Process.exit(target_pid, :kill)
      end)

      caster =
        build_player(
          @caster_id,
          150,
          %{no_magic_damage: 50, magic_damage_return: 100},
          %{
            attacker_key => autobonus(:attack, flag, 0)
          }
        )

      target =
        build_player(@target_id, 151, %{magic_damage_return: 100}, %{
          defender_key => autobonus(:when_hit, flag, 0)
        })

      :ok = UnitRegistry.register_player(caster, caster_pid)
      :ok = UnitRegistry.register_player(target, target_pid)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :player, @target_id, 100, hit_info ->
        refute hit_info.reflected
        {100, :hit}
      end)

      expect(StatusInterpreter, :after_damage_taken, fn :player, @caster_id, hit_info ->
        assert hit_info.reflected
        0
      end)

      expect(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        assert packet.src_id == @target_id
        assert packet.target_id == @caster_id
        assert packet.damage == 100
        assert packet.div == 1
        :ok
      end)

      expect(PlayerSession, :apply_damage, fn pid, 100, {:player, @target_id}, _metadata ->
        assert pid == caster_pid
        :ok
      end)

      expect(EquipVanish, :after_hit, fn %{unit_id: @caster_id}, %{unit_id: @target_id}, _, _ ->
        :ok
      end)

      expect(EquipComa, :trigger?, fn %{unit_id: @target_id}, %{unit_id: @caster_id} ->
        false
      end)

      reject(&Knockback.skill/5)

      assert {:ok, {:player, @caster_id}} =
               MagicAttack.execute_magic_attack(caster, {:player, @target_id},
                 skill_id: 19,
                 skill_level: 1,
                 element: :neutral,
                 skip_range: true,
                 base_distance: 5
               )

      send(target_pid, {:relay_barrier, self()})
      assert_receive :relay_drained
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:source_session, {:equipment, {:autobonus_activate, ^defender_key, _}}}
    end

    test "a reflected hit lands on a reflecting caster exactly once" do
      test_pid = self()
      caster_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      target_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)

      on_exit(fn ->
        Process.exit(caster_pid, :kill)
        Process.exit(target_pid, :kill)
      end)

      caster = build_player(@caster_id, 150, %{magic_damage_return: 100}, %{})
      target = build_player(@target_id, 151, %{magic_damage_return: 100}, %{})

      :ok = UnitRegistry.register_player(caster, caster_pid)
      :ok = UnitRegistry.register_player(target, target_pid)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      expect(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        assert packet.target_id == @caster_id
        :ok
      end)

      expect(PlayerSession, :apply_damage, fn ^caster_pid,
                                              100,
                                              {:player, @target_id},
                                              _metadata ->
        :ok
      end)

      assert {:ok, {:player, @caster_id}} =
               MagicAttack.execute_magic_attack(caster, {:player, @target_id},
                 skill_id: 19,
                 skill_level: 1,
                 element: :neutral,
                 skip_range: true
               )

      send(target_pid, {:relay_barrier, self()})
      assert_receive :relay_drained
      refute_received {:source_session, {:unit, {:apply_damage, _damage, _attacker, _metadata}}}
    end

    test "the on-hit effect follows a damaging hit, never a magic-immune miss" do
      test_pid = self()
      caster = build_player(@caster_id, 150, %{}, %{})
      target = put_in(build_player(@target_id, 151, %{}, %{}).stats.current_state.hp, 1_000)
      immune = build_player(@target_id + 1, 151, %{no_magic_damage: 100}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, self())
      :ok = UnitRegistry.register_player(immune, self())

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

      opts = [
        skill_id: 15,
        skill_level: 1,
        element: :water,
        skip_range: true,
        additional_effect: fn source, ref -> send(test_pid, {:effect, source.unit_id, ref}) end
      ]

      MagicAttack.execute_magic_attack(caster, {:player, @target_id + 1}, opts)
      refute_received {:effect, _source, _ref}

      MagicAttack.execute_magic_attack(caster, {:player, @target_id}, opts)
      assert_received {:effect, @caster_id, {:player, @target_id}}
    end

    test "a magic hit rolls the caster's bAddEff before the on-hit effect" do
      test_pid = self()
      magic_target = Bitwise.bor(AutoTriggerFlag.id(:magic), AutoTriggerFlag.id(:target))

      caster =
        build_player(
          @caster_id,
          150,
          CombatTestHelper.equip_modifiers(%{
            {:add_eff, {:sc_stun, BattleFlags.fill_trigger(magic_target)}} => 10_000
          }),
          %{}
        )

      target = put_in(build_player(@target_id, 151, %{}, %{}).stats.current_state.hp, 1_000)
      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, self())

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

      stub(StatusInterpreter, :apply_status, fn :player, @target_id, sc, params ->
        send(test_pid, {:step, {:add_eff, sc, params[:val1]}})
        :ok
      end)

      MagicAttack.execute_magic_attack(caster, {:player, @target_id},
        skill_id: 15,
        skill_level: 1,
        element: :water,
        skip_range: true,
        additional_effect: fn _source, _ref -> send(test_pid, {:step, :rider}) end
      )

      assert_received {:step, first}
      assert_received {:step, second}
      assert [first, second] == [{:add_eff, :sc_stun, 7}, :rider]
    end

    test "the hit report carries the damage dealt, 0 for a magic-immune miss or a reflection" do
      caster = put_in(build_player(@caster_id, 150, %{}, %{}).stats.current_state.hp, 1_000)
      target = put_in(build_player(@target_id, 151, %{}, %{}).stats.current_state.hp, 1_000)
      immune = build_player(@target_id + 1, 151, %{no_magic_damage: 100}, %{})
      reflector = build_player(@target_id + 2, 151, %{magic_damage_return: 100}, %{})

      for unit <- [caster, target, immune, reflector],
          do: :ok = UnitRegistry.register_player(unit, self())

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)
      opts = [skill_id: 15, skill_level: 1, element: :water, skip_range: true, report_hit: true]

      assert {:ok, %{hit?: true, damage: 100}} =
               MagicAttack.execute_magic_attack(caster, {:player, @target_id}, opts)

      for id <- [@target_id + 1, @target_id + 2] do
        assert {:ok, %{hit?: false, damage: 0}} =
                 MagicAttack.execute_magic_attack(caster, {:player, id}, opts)
      end
    end

    test "a reflected bolt its caster's element takes to nothing still runs its on-hit effect" do
      test_pid = self()
      caster = put_in(build_player(@caster_id, 150, %{}, %{}).stats.current_state.hp, 1_000)
      target = build_player(@target_id, 151, %{magic_damage_return: 100}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, self())

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(DamageShared, :apply_element_step, fn _damage, :water, _attacker, _defender, _opts ->
        0
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, 0, _source, _metadata -> :ok end)

      MagicAttack.execute_magic_attack(caster, {:player, @target_id},
        skill_id: 15,
        skill_level: 1,
        element: :water,
        skip_range: true,
        additional_effect: fn source, ref -> send(test_pid, {:effect, source.unit_id, ref}) end
      )

      assert_received {:effect, @target_id, {:player, @caster_id}}
    end

    test "a reflected bolt runs its on-hit effect on the caster, sourced from the reflector" do
      test_pid = self()
      caster = put_in(build_player(@caster_id, 150, %{}, %{}).stats.current_state.hp, 1_000)
      target = build_player(@target_id, 151, %{magic_damage_return: 100}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, self())

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

      MagicAttack.execute_magic_attack(caster, {:player, @target_id},
        skill_id: 15,
        skill_level: 1,
        element: :water,
        skip_range: true,
        additional_effect: fn source, ref -> send(test_pid, {:effect, source.unit_id, ref}) end
      )

      assert_received {:effect, @target_id, {:player, @caster_id}}
    end

    test "dispatches matching attacker and defender procs once for a multi-division magic hit" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {10, 0}
      defender_key = {20, 0}
      wrong_key = {10, 1}

      attacker =
        build_caster()
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{
          attacker_key => autobonus(:attack, flag, 0),
          wrong_key => autobonus(:attack, BattleFlags.build(:weapon, :long, true), 1)
        })

      target =
        %{build_caster() | character_id: @target_id, account_id: @target_id, x: 151}
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{defender_key => autobonus(:when_hit, flag, 0)})

      caster_state = %TestUnit{combatant: attacker}
      target_state = %TestUnit{combatant: target}

      stub(TargetResolver, :resolve, fn {:player, @target_id} ->
        {:ok, self(), target_state, :player}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)

      stub(StatusInterpreter, :absorb_hit, fn :player, @target_id, 80, _hit_info -> {80, :hit} end)

      stub(StatusInterpreter, :after_damage_taken, fn :player, @target_id, _hit_info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      test_pid = self()

      expect(PlayerSession, :apply_damage, fn _pid, 80, {:player, @caster_id}, metadata ->
        send(test_pid, {:delivered, metadata})
        :ok
      end)

      expect(UnitRegistry, :get_player_pid, fn @caster_id -> {:ok, self()} end)

      assert {:ok, {:player, @target_id}} =
               MagicAttack.execute_magic_attack(caster_state, {:player, @target_id},
                 skill_id: 19,
                 skill_level: 2,
                 hit_divisions: 2
               )

      assert_received {:"$gen_cast",
                       {:equipment, {:autobonus_activate, ^attacker_key, {:host, 1}}}}

      # The defender's side rides the one delivered hit to its own handler.
      assert_received {:delivered,
                       %{proc_event: %{attack_flag: ^flag, divisions: 2, counter_effects?: true}}}

      refute_received {:delivered, _metadata}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^wrong_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^defender_key, _}}}
    end

    test "a magic skill with a short database range lands as a short-range hit" do
      flag = BattleFlags.build(:magic, :short, true)
      attacker = PlayerState.to_combatant(build_caster())

      target =
        %{build_caster() | character_id: @target_id, account_id: @target_id, x: 151}
        |> PlayerState.to_combatant()

      target_state = %TestUnit{combatant: target}
      test_pid = self()

      stub(TargetResolver, :resolve, fn {:player, @target_id} ->
        {:ok, self(), target_state, :player}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
      stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
      stub(StatusInterpreter, :after_damage_taken, fn :player, @target_id, _hit_info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(UnitRegistry, :get_player_pid, fn @caster_id -> {:ok, self()} end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn ^attacker, ^target, opts ->
        send(test_pid, {:calculated_flag, opts[:attack_flag]})
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(StatusInterpreter, :absorb_hit, fn :player, @target_id, 40, hit_info ->
        send(test_pid, {:delivered_short, hit_info.is_short})
        {40, :hit}
      end)

      stub(PlayerSession, :apply_damage, fn _pid, 40, {:player, @caster_id}, metadata ->
        send(test_pid, {:delivered, metadata})
        :ok
      end)

      assert {:ok, {:player, @target_id}} =
               MagicAttack.execute_magic_attack(
                 %TestUnit{combatant: attacker},
                 {:player, @target_id},
                 skill_id: 88,
                 skill_level: 10
               )

      assert_received {:calculated_flag, ^flag}
      assert_received {:delivered_short, true}
      assert_received {:delivered, %{proc_event: %{attack_flag: ^flag}}}
    end

    test "never resolves the defender's session from the attacker's process" do
      flag = BattleFlags.build(:magic, :long, true)
      defender_key = {20, 0}
      attacker = PlayerState.to_combatant(build_caster())

      target =
        %{build_caster() | character_id: @target_id, account_id: @target_id, x: 151}
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{defender_key => autobonus(:when_hit, flag, 0)})

      caster_state = %TestUnit{combatant: attacker}
      target_state = %TestUnit{combatant: target}

      stub(TargetResolver, :resolve, fn {:player, @target_id} ->
        {:ok, self(), target_state, :player}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)

      stub(StatusInterpreter, :absorb_hit, fn :player, @target_id, 40, _hit_info -> {40, :hit} end)

      stub(StatusInterpreter, :after_damage_taken, fn :player, @target_id, _hit_info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      test_pid = self()

      expect(PlayerSession, :apply_damage, fn _pid, 40, {:player, @caster_id}, metadata ->
        send(test_pid, {:delivered, metadata})
        :ok
      end)

      reject(&UnitRegistry.get_player_pid/1)

      assert {:ok, {:player, @target_id}} =
               MagicAttack.execute_magic_attack(caster_state, {:player, @target_id},
                 skill_id: 19,
                 skill_level: 1
               )

      assert_received {:delivered, %{proc_event: %{counter_effects?: true}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^defender_key, _}}}
    end

    test "splash magic dispatches attacker and defender procs once per target" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {30, 0}
      defender_key = {40, 0}
      second_target_id = 2002
      second_defender_key = {50, 0}

      attacker =
        build_caster()
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{attacker_key => autobonus(:attack, flag, 0)})

      target =
        %{build_caster() | character_id: @target_id, account_id: @target_id, x: 151}
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{defender_key => autobonus(:when_hit, flag, 0)})

      second_target =
        %{build_caster() | character_id: second_target_id, account_id: second_target_id, x: 151}
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{second_defender_key => autobonus(:when_hit, flag, 0)})

      caster_state = %TestUnit{combatant: attacker, x: 150, y: 150}
      target_state = %TestUnit{combatant: target, x: 151, y: 150}
      second_target_state = %TestUnit{combatant: second_target, x: 151, y: 150}

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 1 ->
        [{:player, @target_id}, {:player, second_target_id}]
      end)

      stub(TargetResolver, :resolve, fn
        :player, @target_id -> {:ok, self(), target_state, :player}
        :player, ^second_target_id -> {:ok, self(), second_target_state, :player}
      end)

      stub(TargetResolver, :ensure_targetable, fn
        ^target_state, :player -> :ok
        ^second_target_state, :player -> :ok
      end)

      stub(Targeting, :validate_enemy, fn ^attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn ^attacker, _target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(EquipComa, :trigger?, fn ^attacker, _target -> false end)

      stub(StatusInterpreter, :absorb_hit, fn :player, target_id, 40, _hit_info
                                              when target_id in [@target_id, second_target_id] ->
        {40, :hit}
      end)

      stub(StatusInterpreter, :after_damage_taken, fn :player, target_id, _hit_info
                                                      when target_id in [
                                                             @target_id,
                                                             second_target_id
                                                           ] ->
        0
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      test_pid = self()

      expect(PlayerSession, :apply_damage, 2, fn _pid, 40, {:player, @caster_id}, metadata ->
        send(test_pid, {:delivered, metadata})
        :ok
      end)

      expect(UnitRegistry, :get_player_pid, 2, fn @caster_id -> {:ok, self()} end)

      assert Enum.sort([{:player, @target_id}, {:player, second_target_id}]) ==
               MagicAttack.execute_magic_splash(caster_state, @center, 1,
                 skill_id: 19,
                 skill_level: 1
               )

      assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      assert_received {:delivered, %{proc_event: %{counter_effects?: true}}}
      assert_received {:delivered, %{proc_event: %{counter_effects?: true}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^defender_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^second_defender_key, _}}}
    end

    test "multi-hit magic issues one combined blow from its final logical result" do
      caster = put_in(build_caster().stats.modifiers.equipment, %{{:add_skill_blow, 19} => 3})
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, 1, fn _attacker, _target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      expect(MobSession, :apply_damage, fn _pid, 120, @caster_id, _metadata -> :ok end)

      expect(Knockback, :skill, fn attacker, target, 19, result, opts ->
        assert attacker.equip_modifiers[{:add_skill_blow, 19}] == 3
        assert target.unit_id == @target_id
        assert result == %{hit?: true, target_survives?: false, coma?: false}
        assert opts[:base_distance] == 2
        assert opts[:origin] == @center
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 3,
                 hit_divisions: 3,
                 base_distance: 2,
                 origin: @center
               )
    end

    test "damages a targetable skill-unit cell through its manager" do
      caster = build_caster()
      {_manager, cell} = targetable_cell(%{caster_type: :mob, caster_id: 5_000})

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      reject(&Knockback.skill/5)

      assert {:ok, {:skill_unit, cell.cell_id}} ==
               Combat.execute_magic_attack(caster, cell.cell_id,
                 skill_id: 19,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :fire
               )

      assert %{hp: 10} = Storage.get_cell(cell.cell_id)
    end

    test "does not activate an armed proc when a targetable skill-unit cell disappears before damage" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {11, 0}

      caster =
        put_in(build_caster().stats.equip_autobonuses, %{
          attacker_key => autobonus(:attack, flag, 0)
        })

      {manager, cell} = targetable_cell(%{caster_type: :mob, caster_id: 5_000})

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      expect(Manager, :damage_targetable_cell, fn ^manager, cell_id, 10, {:player, @caster_id} ->
        assert cell_id == cell.cell_id
        {:error, :not_found}
      end)

      reject(&Broadcast.to_in_range/5)
      stub(UnitRegistry, :get_player_pid, fn @caster_id -> {:ok, self()} end)

      assert {:error, :not_found} =
               Combat.execute_magic_attack(caster, cell.cell_id,
                 skill_id: 19,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :fire
               )

      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
    end

    test "applies explicit magic damage to a targetable skill-unit cell" do
      caster = build_caster()
      {_manager, cell} = targetable_cell(%{caster_type: :mob, caster_id: 5_000})

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      assert {:ok, {:skill_unit, cell.cell_id}} ==
               Combat.execute_magic_damage(caster, cell.cell_id, 10,
                 skill_id: 28,
                 skill_level: 1,
                 element: :neutral
               )

      assert %{hp: 10} = Storage.get_cell(cell.cell_id)
    end

    test "routes status-effect magic damage to a targetable skill-unit cell" do
      {_manager, cell} = targetable_cell()

      assert :ok = Combat.deal_damage(cell.cell_id, 10, :neutral)
      assert %{hp: 10} = Storage.get_cell(cell.cell_id)
    end

    test "Sight Blaster leaves the caster's own Ice Wall cell untouched and stays armed" do
      caster = build_caster()

      {manager, cell} =
        targetable_cell(%{
          hp: 400,
          max_hp: 400,
          flags: [:targetable, :blocks_movement, :blocks_projectiles],
          state: %{exclusive_terrain: true}
        })

      cell_id = cell.cell_id

      :ok = SpatialIndex.add_unit(:player, @caster_id, caster.x, caster.y, caster.map_name)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)

      assert {:ok, %{val1: 1}} =
               Sightblaster.on_contact(
                 {:player, @caster_id},
                 %{val1: 1},
                 {:skill_unit, cell_id},
                 %{}
               )

      assert %{hp: 400} = Storage.get_cell(cell.cell_id)
      assert :ok = Manager.tick(manager)
      assert Process.alive?(manager)
    end

    test "Sight Blaster detonates on a mob-owned ground unit and consumes the status" do
      caster = build_caster()

      {_manager, cell} =
        targetable_cell(%{
          hp: 400,
          max_hp: 400,
          caster_type: :mob,
          caster_id: 5_000,
          flags: [:targetable, :blocks_movement, :blocks_projectiles],
          state: %{exclusive_terrain: true}
        })

      :ok = UnitRegistry.register_unit(:player, @caster_id, PlayerState, caster, self())
      :ok = SpatialIndex.add_unit(:player, @caster_id, caster.x, caster.y, caster.map_name)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      instance = %StatusEntry{type: :sc_sightblaster, val1: 1, state: %{}}
      assert :remove = Sightblaster.on_tick({:player, @caster_id}, instance, %{})

      assert %{hp: 390} = Storage.get_cell(cell.cell_id)
    end

    test "rejects a dead mob before calculating or applying magic damage" do
      caster = build_caster()
      dead_mob = %{build_mob_state(@target_id, 150, 150) | hp: 0}

      stub(UnitRegistry, :get_unit, fn
        :mob, @target_id -> {:ok, {MobState, dead_mob, self()}}
      end)

      stub(SpatialIndex, :get_unit_position, fn
        :mob, @target_id -> {:ok, {150, 150, @map_name}}
      end)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&EquipComa.trigger?/2)
      reject(&Broadcast.to_in_range/5)
      reject(&MobSession.apply_damage/4)

      assert {:error, :target_dead} =
               WzEarthspike.cast(caster, {:unit, @target_id}, 1, WzEarthspike.definition())
    end

    test "final 1-point calculated magic participates in coma" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 1, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn attacker, target ->
        assert attacker.unit_type == :player
        assert target.unit_type == :mob
        true
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 1, _hit_info ->
        {1, :hit}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      reject(&MobSession.apply_damage/4)

      expect(MobSession, :apply_coma, fn _pid, {:player, @caster_id}, _metadata ->
        send(test_pid, :coma_delivered)
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :fire
               )

      assert_received {:packet, %SkillDamage{damage: 1, div: 1}}
      assert_received :coma_delivered
    end

    test "zero calculated magic rolls coma and delivers nothing on a failed roll" do
      caster = build_caster()
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 0, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)

      reject(&StatusInterpreter.absorb_hit/4)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillDamage{} = packet ->
        assert packet.damage == 0
        :ok
      end)

      expect(MobSession, :apply_damage, fn _pid, 0, @caster_id, _metadata -> :ok end)
      reject(&MobSession.apply_coma/2)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 1,
                 element: :fire
               )
    end

    test "one successful coma decision settles a multi-division magic hit once" do
      caster = build_caster()
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, 1, fn _attacker, _target, _opts ->
        {:ok, %{damage: 80, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> true end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 160, _hit_info ->
        {160, :hit}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillDamage{} -> :ok end)
      reject(&MobSession.apply_damage/4)
      expect(MobSession, :apply_coma, fn _pid, {:player, @caster_id}, _metadata -> :ok end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 2,
                 hit_divisions: 2,
                 element: :fire
               )
    end

    @tag game_mode: :renewal

    test "Earth Spike level 1 damages a live mob through the magic pipeline" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, opts ->
        assert opts[:element] == :earth
        assert opts[:skill_ratio] == 200
        {:ok, %{damage: 30, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, ^caster} =
               WzEarthspike.cast(caster, {:unit, @target_id}, 1, WzEarthspike.definition())

      assert_received {:packet, %SkillDamage{damage: 30, div: 1, skill_id: 90, level: 1}}
      assert_received {:damage, 30}
    end

    test "a multi-division cast calculates once and delivers the multiplied total" do
      caster = caster_with_band(10, 1000)
      test_pid = self()
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, opts ->
        assert opts[:skill_id] == 19
        {:ok, %{damage: 30, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 3,
                 skill_ratio: 100,
                 element: :fire,
                 hit_divisions: 3
               )

      assert_received {:packet, %SkillDamage{damage: 90, div: 3}}
      assert_received {:damage, 90}
    end

    test "negative magic divisions quantize before absorption and reflection" do
      caster = build_caster()
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 17, is_critical: false}}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 15, _hit_info -> {15, :hit} end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillDamage{} = packet ->
        assert packet.damage == 15
        assert packet.div == 5
        :ok
      end)

      expect(MobSession, :apply_damage, fn _pid, 15, @caster_id, _metadata -> :ok end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 85,
                 skill_level: 1,
                 hit_divisions: -5
               )
    end

    test "negative divisions quantize one hit's total and show the division count" do
      caster = caster_with_band(10, 1000)
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, _opts ->
        {:ok, %{damage: 91, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 367,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :holy,
                 hit_divisions: -3
               )

      assert_received {:packet, %SkillDamage{damage: 90, div: 3}}
      assert_received {:damage, 90}
    end

    test "passes flat bonus MATK into the magic damage pipeline" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, opts ->
        assert opts[:skill_ratio] == 0
        assert opts[:bonus_matk] == 100
        assert opts[:ignore_mdef] == false
        {:ok, %{damage: 30, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} -> :ok end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 54,
                 skill_level: 1,
                 skill_ratio: 0,
                 bonus_matk: 100,
                 element: :holy
               )

      assert_received {:damage, 30}
    end

    test "a pre-delivery modifier is reflected in both direct magic packet and HP loss" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, _opts ->
        {:ok, %{damage: 30, is_critical: false}}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 30, hit_info ->
        assert hit_info.dmg_type == :magic
        {60, :hit}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :fire
               )

      assert_received {:packet, %SkillDamage{damage: 60, div: 1}}
      assert_received {:damage, 60}
    end

    test "multi-division magic applies its pre-delivery modifier once to the total" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, _opts ->
        {:ok, %{damage: 30, is_critical: false}}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 60, _hit_info -> {120, :hit} end)

      stub(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 2,
                 skill_ratio: 100,
                 element: :fire,
                 hit_divisions: 2
               )

      assert_received {:packet, %SkillDamage{damage: 120, div: 2}}
      assert_received {:damage, 120}
      refute_received {:packet, %SkillDamage{div: 1}}
    end

    test "rejects direct magic damage against another player until PvP exists" do
      caster = build_caster()
      target_player = self()
      target = %{build_caster() | character_id: @target_id, x: 150, y: 150}

      stub(UnitRegistry, :get_unit, fn
        :mob, @target_id -> {:error, :not_found}
        :player, @target_id -> {:ok, {PlayerState, target, target_player}}
      end)

      stub(UnitRegistry, :get_player_pid, fn @target_id -> {:ok, target_player} end)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&Broadcast.to_in_range/5)
      reject(&PlayerSession.apply_damage/4)

      assert {:error, :invalid_target} =
               WzEarthspike.cast(caster, {:unit, @target_id}, 5, WzEarthspike.definition())
    end

    test "rejects direct magic damage against a player in the same party" do
      caster = %{build_caster() | party_id: 10}
      target_player = self()
      target = %{build_caster() | character_id: @target_id, party_id: 10}

      stub(UnitRegistry, :get_unit, fn
        :mob, @target_id -> {:error, :not_found}
        :player, @target_id -> {:ok, {PlayerState, target, target_player}}
      end)

      stub(UnitRegistry, :get_player_pid, fn @target_id -> {:ok, target_player} end)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&Broadcast.to_in_range/5)
      reject(&PlayerSession.apply_damage/4)

      assert {:error, :invalid_target} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 90,
                 skill_level: 1,
                 skill_ratio: 200,
                 element: :earth,
                 hit_divisions: 1
               )
    end

    test "Fire Bolt lands on a target inside skill range but beyond weapon range" do
      caster = build_caster()
      test_pid = self()
      stub_single_target_mob(155, 150)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, opts ->
        assert opts[:element] == :fire
        {:ok, %{damage: 30, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 155, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, ^caster} =
               MgFirebolt.cast(caster, {:unit, @target_id}, 1, MgFirebolt.definition())

      assert_received {:packet, %SkillDamage{skill_id: 19, damage: 30}}
      assert_received {:damage, 30}
    end

    test "explicit magic damage honors :skip_range and activates one matching proc" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {60, 0}

      caster =
        put_in(build_caster().stats.equip_autobonuses, %{
          attacker_key => autobonus(:attack, flag, 0)
        })

      test_pid = self()
      stub_single_target_mob(155, 150)

      stub(UnitRegistry, :get_player_pid, fn
        @caster_id -> {:ok, self()}
        @target_id -> {:error, :not_found}
      end)

      stub(Broadcast, :to_in_range, fn @map_name, 155, 150, _range, %SkillDamage{} = packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      assert {:ok, {:mob, @target_id}} =
               Combat.execute_magic_damage(caster, @target_id, 100,
                 skill_id: 28,
                 skill_level: 1,
                 element: :holy,
                 skip_range: true
               )

      assert_received {:packet, %SkillDamage{skill_id: 28}}
      assert_received {:damage, _}
      assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
    end

    test "returns an error when the target is out of range" do
      caster = build_caster()
      stub_single_target_mob(170, 170)

      assert {:error, :target_out_of_range} =
               Combat.execute_magic_attack(caster, @target_id,
                 skill_id: 19,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :fire,
                 hit_divisions: 1
               )
    end
  end

  describe "execute_self_magic_attack/2" do
    test "the plain magic attack refuses the caster as its target" do
      caster = build_player(@caster_id, 150, %{}, %{})
      :ok = UnitRegistry.register_player(caster, self())

      reject(&PlayerSession.apply_damage/4)

      assert {:error, _reason} =
               MagicAttack.execute_magic_attack(caster, {:player, @caster_id},
                 skill_id: 375,
                 skill_level: 5,
                 base_damage: 100,
                 skip_range: true
               )
    end

    test "strikes the caster itself through the magic attack, its own MDEF included" do
      test_pid = self()
      caster_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      on_exit(fn -> Process.exit(caster_pid, :kill) end)

      caster = build_player(@caster_id, 150, %{}, %{})
      :ok = UnitRegistry.register_player(caster, caster_pid)

      reject(&Targeting.validate_enemy/2)

      expect(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        assert packet.src_id == @caster_id
        assert packet.target_id == @caster_id
        assert packet.damage == 98
        :ok
      end)

      # Base 100 against the caster's own MDEF 1 and soft MDEF 1: renewal
      # 100 * 1001 / 1010 - 1, classic 100 * 99 / 100 - 1.
      expect(PlayerSession, :apply_damage, fn ^caster_pid, 98, {:player, @caster_id}, _meta ->
        :ok
      end)

      assert {:ok, {:player, @caster_id}} =
               MagicAttack.execute_self_magic_attack(caster,
                 skill_id: 375,
                 skill_level: 5,
                 base_damage: 100
               )
    end
  end

  describe "field hit defenses" do
    @direct_shots [{86, 4, :water, 220, 1}, {24, 1, :holy, 145, 10}]

    setup context do
      caster = build_player(@caster_id, 150, %{}, %{})
      target = build_player(@target_id, 151, Map.get(context, :defenses, %{}), %{})

      for unit <- [caster, target] do
        :ok = UnitRegistry.register_player(unit, self())
        :ok = SpatialIndex.add_player(unit.character_id, unit.x, unit.y, @map_name)
      end

      :ok = StatusStorage.apply_status(:player, @target_id, :sc_magicrod, val1: 5, val2: 100)
      {:ok, caster: PlayerState.to_combatant(caster)}
    end

    test "Magic Rod catches each Water Ball shot and the Ruwach reveal hit", %{caster: caster} do
      for {id, level, element, ratio, refund} <- @direct_shots do
        if GameMode.mode() == :pre_renewal do
          expect(Broadcast, :to_in_range, fn _, _, _, _, packet ->
            assert %SkillEffect{skill_id: 276, level: ^level} = packet
            :ok
          end)
        end

        expect(Broadcast, :to_in_range, fn _, _, _, _, packet ->
          assert %SkillDamage{skill_id: ^id, damage: 0, missed: true} = packet
          :ok
        end)

        assert {:ok, %{hit?: false, damage: 0}} =
                 Combat.apply_skill_unit_damage(
                   caster,
                   :player,
                   @target_id,
                   id,
                   level,
                   element,
                   ratio,
                   delivery: :direct,
                   report_hit: true
                 )

        assert_received {:"$gen_cast", {:unit, {:restore_sp, ^refund}}}
      end
    end

    @tag defenses: %{magic_damage_return: 100}
    test "reflection returns each shot once before Magic Rod", %{caster: caster} do
      for {id, level, element, ratio, _refund} <- @direct_shots do
        expect(Broadcast, :to_in_range, fn _, _, _, _, packet ->
          assert %SkillDamage{skill_id: ^id, src_id: @target_id, target_id: @caster_id} = packet
          :ok
        end)

        assert :ok =
                 Combat.apply_skill_unit_damage(
                   caster,
                   :player,
                   @target_id,
                   id,
                   level,
                   element,
                   ratio,
                   delivery: :direct
                 )

        assert_received {:"$gen_cast",
                         {:unit,
                          {:apply_damage, damage, {:player, @target_id}, %{reflected: true}}}}

        assert damage > 0
        refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
        refute_received {:"$gen_cast", {:unit, {:restore_sp, _}}}
      end
    end

    @tag defenses: %{magic_damage_return: 100}
    test "a placed Storm Gust still hits through Magic Rod and reflection", %{caster: caster} do
      assert :ok =
               Combat.apply_skill_unit_damage(caster, :player, @target_id, 89, 10, :water, 600)

      assert_received {:"$gen_cast", {:unit, {:apply_damage, damage, {:player, @caster_id}, _}}}
      assert damage > 0
      refute_received {:"$gen_cast", {:unit, {:restore_sp, _}}}
    end
  end

  describe "apply_skill_unit_damage/8" do
    test "dispatches a ground magic proc to the source player session once despite divisions" do
      flag = BattleFlags.build(:magic, :long, true)
      attacker_key = {50, 0}
      test_pid = self()

      source_session = spawn_link(fn -> relay_gen_casts(test_pid) end)

      on_exit(fn -> Process.exit(source_session, :kill) end)

      caster =
        build_caster()
        |> PlayerState.to_combatant()
        |> Map.put(:equip_autobonuses, %{attacker_key => autobonus(:attack, flag, 0)})

      target = %{caster | unit_id: @target_id, unit_type: :mob, position: {151, 150}}
      target_state = %TestUnit{combatant: target, x: 151, y: 150}

      :ok =
        UnitRegistry.register_unit(
          :player,
          @caster_id,
          PlayerState,
          build_caster(),
          source_session
        )

      stub(TargetResolver, :resolve, fn :mob, @target_id ->
        {:ok, self(), target_state, :mob}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)

      stub(SpatialIndex, :get_unit_position, fn :mob, @target_id ->
        {:ok, {151, 150, @map_name}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn ^caster, ^target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(EquipComa, :trigger?, fn ^caster, ^target -> false end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, 120, @caster_id, _metadata -> :ok end)

      assert :ok =
               MagicAttack.apply_skill_unit_damage(
                 caster,
                 :mob,
                 @target_id,
                 70,
                 1,
                 :fire,
                 100,
                 hit_divisions: 3
               )

      send(source_session, {:relay_barrier, self()})
      assert_receive :relay_drained, 100
      assert_received {:source_session, {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:source_session, {:equipment, {:autobonus_activate, ^attacker_key, _}}}
      refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
    end

    test "Fire Pillar divides only when its caster is a player" do
      stub_single_target_mob()
      test_pid = self()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 17, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillDamage{} = packet ->
        send(test_pid, {:pillar_packet, packet.damage, packet.div})
        :ok
      end)

      stub(MobSession, :apply_damage, fn _pid, damage, _source, _metadata ->
        send(test_pid, {:pillar_damage, damage})
        :ok
      end)

      for {caster, expected} <- [
            {PlayerState.to_combatant(build_caster()), 15},
            {MobState.to_combatant(build_mob_state(@caster_id, 150, 150)), 51}
          ] do
        assert :ok =
                 MagicAttack.apply_skill_unit_damage(
                   caster,
                   :mob,
                   @target_id,
                   80,
                   1,
                   :fire,
                   100,
                   hit_divisions: 3,
                   divide_hits_for_player?: true
                 )

        assert_received {:pillar_packet, ^expected, 3}
        assert_received {:pillar_damage, ^expected}
      end
    end

    test "applies explicit fixed elemental damage without invoking the MATK calculator" do
      caster = PlayerState.to_combatant(build_caster())
      stub_single_target_mob()

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      # The ground-unit tick attributes damage to its caster (kill-credit / aggro).
      expect(MobSession, :apply_damage, fn _pid, 777, @caster_id, _metadata -> :ok end)

      assert :ok =
               Combat.apply_skill_unit_damage(
                 caster,
                 :mob,
                 @target_id,
                 70,
                 7,
                 :holy,
                 0,
                 fixed_damage: 777
               )
    end
  end

  describe "classic Gravitation Field suppression" do
    @describetag game_mode: :pre_renewal

    setup do
      stub_single_target_mob()
      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, _radius ->
        [{:mob, @target_id}]
      end)

      :ok =
        StatusStorage.apply_status(:player, @caster_id, :sc_gravitation,
          val1: 1,
          state: %{self?: true}
        )

      # A suppressed hit performs no calculation, packet, mutation or rider.
      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&EquipComa.trigger?/2)
      reject(&Broadcast.to_in_range/5)
      reject(&MobSession.apply_damage/4)
      reject(&StatusInterpreter.apply_status/4)

      {:ok, caster: build_caster()}
    end

    test "a direct nuke and an explicit amount report suppression", %{caster: caster} do
      assert {:ok, :suppressed} =
               MagicAttack.execute_magic_attack(caster, @target_id,
                 skill_id: 14,
                 skill_level: 3,
                 skip_range: true
               )

      assert {:ok, :suppressed} =
               MagicAttack.execute_magic_damage(caster, @target_id, 500,
                 skill_id: 28,
                 skill_level: 1,
                 skip_range: true
               )
    end

    test "Frost Diver's freeze and Double Casting's echo follow the suppressed hit", %{
      caster: caster
    } do
      :ok =
        StatusStorage.apply_status(:player, @caster_id, :sc_doublecast,
          val1: 7,
          state: %{chance: 100}
        )

      assert {:ok, ^caster} =
               MgFrostdiver.cast(caster, {:unit, @target_id}, 1, MgFrostdiver.definition())

      assert {:ok, ^caster} =
               MgColdbolt.cast(caster, {:unit, @target_id}, 1, MgColdbolt.definition())

      refute_receive {:skill, {:deferred, _module, _payload}}, 50
    end

    test "a splash recipient is absent and a ground hit is refused", %{caster: caster} do
      assert [] =
               MagicAttack.execute_magic_splash(caster, @center, 2,
                 skill_id: 17,
                 skill_level: 1,
                 element: :neutral
               )

      combatant = PlayerState.to_combatant(caster)

      assert {:error, :damage_suppressed} =
               MagicAttack.apply_skill_unit_damage(
                 combatant,
                 :mob,
                 @target_id,
                 89,
                 1,
                 :water,
                 100,
                 report_hit: true
               )

      assert {:error, :damage_suppressed} =
               MagicAttack.prepare_skill_unit_hit(combatant, {:mob, @target_id}, 254)
    end
  end

  describe "execute_magic_line_attack/3" do
    test "returns the refs that took damage, a reflected hit under the caster" do
      test_pid = self()
      reflector_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      on_exit(fn -> Process.exit(reflector_pid, :kill) end)

      caster = build_player(@caster_id, 150, %{}, %{})
      damaged = build_player(3001, 151, %{}, %{})
      immune = build_player(3002, 152, %{}, %{})
      reflector = build_player(3003, 153, %{magic_damage_return: 100}, %{})

      for {unit, pid} <- [
            {caster, self()},
            {damaged, self()},
            {immune, self()},
            {reflector, reflector_pid}
          ] do
        :ok = UnitRegistry.register_player(unit, pid)
        :ok = SpatialIndex.add_unit(:player, unit.character_id, unit.x, unit.y, @map_name)
      end

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, target, _opts ->
        {:ok, %{damage: if(target.unit_id == 3002, do: 0, else: 10), is_critical: false}}
      end)

      assert caster
             |> MagicAttack.execute_magic_line_attack({:player, 3003},
               skill_id: 17,
               skill_level: 1,
               length: 5,
               width: 1
             )
             |> Enum.sort() == [{:player, @caster_id}, {:player, 3001}]
    end

    test "a missing target or one on another map is refused, not an empty lane" do
      caster = build_player(@caster_id, 150, %{}, %{})
      bystander = build_player(3001, 151, %{}, %{})
      warped = %{build_player(3003, 153, %{}, %{}) | map_name: "elsewhere"}

      for unit <- [caster, bystander, warped] do
        :ok = UnitRegistry.register_player(unit, self())
        :ok = SpatialIndex.add_unit(:player, unit.character_id, unit.x, unit.y, unit.map_name)
      end

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      lane = [skill_id: 17, skill_level: 1, length: 5, width: 1]

      assert MagicAttack.execute_magic_line_attack(caster, {:player, 3003}, lane) ==
               {:error, :different_map}

      assert MagicAttack.execute_magic_line_attack(caster, {:player, 3009}, lane) ==
               {:error, :target_not_found}
    end

    test "a reflection the caster's Magic Rod absorbs does not count" do
      test_pid = self()
      reflector_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      on_exit(fn -> Process.exit(reflector_pid, :kill) end)

      caster = build_player(@caster_id, 150, %{}, %{})
      reflector = build_player(3003, 151, %{magic_damage_return: 100}, %{})

      for {unit, pid} <- [{caster, self()}, {reflector, reflector_pid}] do
        :ok = UnitRegistry.register_player(unit, pid)
        :ok = SpatialIndex.add_unit(:player, unit.character_id, unit.x, unit.y, @map_name)
      end

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(StatusInterpreter, :intercept_magic, fn
        :player, @caster_id, _hit_info -> :miss
        _unit_type, _unit_id, _hit_info -> :continue
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      assert MagicAttack.execute_magic_line_attack(caster, {:player, 3003},
               skill_id: 17,
               skill_level: 1,
               length: 5,
               width: 1
             ) == []
    end

    test "a hit Devotion forwards to the Crusader counts, though the devotee takes nothing" do
      test_pid = self()
      caster = build_player(@caster_id, 150, %{}, %{})
      devotee = build_player(3001, 151, %{}, %{})
      crusader = build_player(3002, 145, %{}, %{})

      for unit <- [caster, devotee, crusader] do
        :ok = UnitRegistry.register_player(unit, self())
        :ok = SpatialIndex.add_unit(:player, unit.character_id, unit.x, unit.y, @map_name)
      end

      :ok =
        StatusStorage.apply_status(:player, 3001, :sc_devotion,
          caster_id: 3002,
          state: %{peer: {:player, 3002}, link_id: 1, range: 10}
        )

      :ok =
        StatusStorage.apply_status(:player, 3002, :sc_devoted_by,
          caster_id: 3002,
          state: %{links: %{3001 => %{peer: {:player, 3001}, link_id: 1}}}
        )

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(PlayerSession, :apply_damage, fn _pid, damage, _source, metadata ->
        send(test_pid, {:applied, damage, Map.get(metadata, :redirected, false)})
        :ok
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      assert MagicAttack.execute_magic_line_attack(caster, {:player, 3001},
               skill_id: 17,
               skill_level: 1,
               length: 5,
               width: 1
             ) == [{:player, 3001}]

      assert_received {:applied, 10, true}
      assert_received {:applied, 0, false}
    end

    test "a monster's lane strikes a trap without wearing it down; a strike the trap no longer takes does not count" do
      now = System.monotonic_time(:millisecond)

      manager =
        start_supervised!(
          {Manager,
           name: nil,
           clock: fn -> now end,
           schedule_tick: fn _, _ -> :ok end,
           unit_available?: fn _, _, _ -> true end}
        )

      Process.put({Manager, :server}, manager)

      owner =
        PlayerState.new(%Character{
          id: 3001,
          account_id: 3001,
          name: "Trapper",
          last_map: @map_name,
          last_x: 160,
          last_y: 150,
          class: 11,
          sex: "F",
          base_level: 20,
          job_level: 20,
          hp: 100,
          sp: 100
        })

      :ok = UnitRegistry.register_unit(:player, 3001, PlayerState, owner, self())
      {:ok, trap} = SkillUnit.place(owner, :ht_landmine, 1, {152, 150})
      [cell] = Storage.get_cells_by_group(trap.group_id)
      trap_ref = {:skill_unit, cell.cell_id}

      {:ok, definition} = Mobs.by_id(1002)

      mob =
        Factory.build(:mob_state,
          instance_id: 2202,
          mob_data: definition,
          map_name: @map_name,
          x: 150,
          y: 150
        )

      :ok = UnitRegistry.register_unit(:mob, 2202, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, 2202, 150, 150, @map_name)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      lane = fn ->
        MagicAttack.execute_magic_line_attack(mob, trap_ref,
          skill_id: 17,
          skill_level: 1,
          length: 5,
          width: 1,
          target_skill_units: true
        )
      end

      assert lane.() == [trap_ref]
      assert Storage.get_cell(cell.cell_id).hp == cell.hp

      stub(Manager, :damage_targetable_cell, fn _server, _cell_id, _amount, _source ->
        {:error, :target_not_found}
      end)

      assert lane.() == []
    end
  end

  describe "execute_magic_splash/4" do
    test "a distance-keyed skill ratio is resolved per target" do
      caster = build_player(@caster_id, 150, %{}, %{})
      inner = build_player(3001, 151, %{}, %{})
      outer = build_player(3002, 152, %{}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(inner, self())
      :ok = UnitRegistry.register_player(outer, self())

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, _radius ->
        [{:player, 3001}, {:player, 3002}]
      end)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      test_pid = self()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, target, opts ->
        send(test_pid, {:ratio, target.unit_id, opts[:skill_ratio]})
        {:ok, %{damage: 10, is_critical: false}}
      end)

      MagicAttack.execute_magic_splash(caster, @center, 2,
        skill_id: 17,
        skill_level: 1,
        skill_ratio: fn distance -> 100 + distance end,
        element: :neutral
      )

      assert_received {:ratio, 3001, 101}
      assert_received {:ratio, 3002, 102}
    end

    test "a reflected splash round contributes the caster ref" do
      test_pid = self()
      target_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)

      on_exit(fn -> Process.exit(target_pid, :kill) end)

      caster = build_player(@caster_id, 150, %{}, %{})
      target = build_player(@target_id, 151, %{magic_damage_return: 100}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, target_pid)

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 1 ->
        [{:player, @target_id}]
      end)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :player, @target_id, 100, hit_info ->
        refute hit_info.reflected
        {100, :hit}
      end)

      expect(StatusInterpreter, :after_damage_taken, fn :player, @caster_id, hit_info ->
        assert hit_info.reflected
        0
      end)

      expect(Broadcast, :to_in_range, fn @map_name, 150, 150, _range, %SkillDamage{} = packet ->
        assert packet.src_id == @target_id
        assert packet.target_id == @caster_id
        assert packet.damage == 100
        :ok
      end)

      expect(PlayerSession, :apply_damage, fn pid, 100, {:player, @target_id}, _metadata ->
        assert pid == self()
        :ok
      end)

      expect(EquipVanish, :after_hit, fn %{unit_id: @caster_id}, %{unit_id: @target_id}, _, _ ->
        :ok
      end)

      expect(EquipComa, :trigger?, fn %{unit_id: @target_id}, %{unit_id: @caster_id} ->
        false
      end)

      reject(&Knockback.skill/5)

      assert [{:player, @caster_id}] =
               MagicAttack.execute_magic_splash(caster, @center, 1,
                 skill_id: 17,
                 skill_level: 1,
                 skill_ratio: 100,
                 element: :neutral
               )
    end

    test "a reflected hit runs the on-hit effect on the caster, sourced from the reflector" do
      test_pid = self()
      target_pid = spawn_link(fn -> relay_gen_casts(test_pid) end)
      on_exit(fn -> Process.exit(target_pid, :kill) end)

      caster = put_in(build_player(@caster_id, 150, %{}, %{}).stats.current_state.hp, 1_000)
      target = build_player(@target_id, 151, %{magic_damage_return: 100}, %{})

      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, target_pid)

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 1 ->
        [{:player, @target_id}]
      end)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(StatusInterpreter, :absorb_hit, fn :player, @target_id, 100, _info -> {30, :hit} end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(PlayerSession, :apply_damage, fn _pid, damage, {:player, @target_id}, _metadata ->
        send(test_pid, {:taken, damage})
        :ok
      end)

      MagicAttack.execute_magic_splash(caster, @center, 1,
        skill_id: 88,
        skill_level: 1,
        element: :water,
        additional_effect: fn source, ref -> send(test_pid, {:effect, source.unit_id, ref}) end
      )

      assert_received {:taken, 30}
      assert_received {:effect, @target_id, {:player, @caster_id}}
    end

    test "a filtered unit is neither struck nor counted" do
      caster = build_player(@caster_id, 150, %{}, %{})
      target = build_player(@target_id, 151, %{}, %{})
      :ok = UnitRegistry.register_player(caster, self())
      :ok = UnitRegistry.register_player(target, self())

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 1 ->
        [{:player, @target_id}]
      end)

      stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
      reject(&MagicDamageCalculator.calculate_magic_damage/3)

      assert [] =
               MagicAttack.execute_magic_splash(caster, @center, 1,
                 skill_id: 88,
                 skill_level: 1,
                 target_filter: fn _ref -> false end
               )
    end

    test "line-of-sight splash uses rAthena's diagonal integer traversal" do
      caster = build_caster()
      visible_id = 2001
      blocked_id = 2002

      stub(Cell, :blocks_projectiles?, fn @map_name, x, y -> {x, y} == {151, 150} end)

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 3 ->
        [{:mob, visible_id}, {:mob, blocked_id}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, ^visible_id ->
          {:ok, {MobState, build_mob_state(visible_id, 150, 153), self()}}

        :mob, ^blocked_id ->
          {:ok, {MobState, build_mob_state(blocked_id, 153, 152), self()}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, defender, _opts ->
        assert defender.unit_id == visible_id
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      expect(MobSession, :apply_damage, fn _pid, 40, @caster_id, _metadata -> :ok end)

      assert [{:mob, ^visible_id}] =
               Combat.execute_magic_splash(caster, @center, 3,
                 skill_id: 88,
                 skill_level: 1,
                 skill_ratio: 110,
                 element: :water,
                 line_of_sight: true
               )
    end

    test "excludes a player target from a player-cast splash until PvP exists" do
      caster = build_caster()
      target = %{build_caster() | character_id: @target_id, x: 151}
      target_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:player, @target_id}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, @target_id -> {:error, :not_found}
        :player, @target_id -> {:ok, {PlayerState, target, target_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn @target_id -> {:ok, target_pid} end)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&PlayerSession.apply_damage/4)

      assert [] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 88,
                 skill_level: 1,
                 skill_ratio: 110,
                 element: :water
               )
    end

    test "does not exclude a mob whose numeric id matches the player caster" do
      caster = build_caster()
      target_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, @caster_id}]
      end)

      stub(UnitRegistry, :get_unit, fn :mob, @caster_id ->
        {:ok, {MobState, build_mob_state(@caster_id, 151, 150), target_pid}}
      end)

      stub(SpatialIndex, :get_unit_position, fn :mob, @caster_id ->
        {:ok, {151, 150, @map_name}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, defender, _opts ->
        assert defender.unit_type == :mob
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      expect(MobSession, :apply_damage, fn ^target_pid, 40, @caster_id, _metadata -> :ok end)

      assert [{:mob, @caster_id}] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 88,
                 skill_level: 1,
                 skill_ratio: 110,
                 element: :water
               )
    end

    test "excludes every player from a player-cast splash until PvP exists" do
      caster = %{build_caster() | party_id: 10}
      ally_id = 2002
      enemy_id = 2003
      self_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
      ally_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())
      enemy_pid = start_supervised!({Agent, fn -> nil end}, id: make_ref())

      states = %{
        self_pid => caster,
        ally_pid => %{build_caster() | character_id: ally_id, party_id: 10, x: 151},
        enemy_pid => %{build_caster() | character_id: enemy_id, party_id: 0, x: 152}
      }

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:player, @caster_id}, {:player, ally_id}, {:player, enemy_id}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, id when id in [@caster_id, ally_id, enemy_id] ->
          {:error, :not_found}

        :player, @caster_id ->
          {:ok, {PlayerState, states[self_pid], self_pid}}

        :player, ^ally_id ->
          {:ok, {PlayerState, states[ally_pid], ally_pid}}

        :player, ^enemy_id ->
          {:ok, {PlayerState, states[enemy_pid], enemy_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn
        @caster_id -> {:ok, self_pid}
        ^ally_id -> {:ok, ally_pid}
        ^enemy_id -> {:ok, enemy_pid}
      end)

      reject(&MagicDamageCalculator.calculate_magic_damage/3)
      reject(&PlayerSession.apply_damage/4)

      assert [] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 90,
                 skill_level: 1,
                 skill_ratio: 200,
                 element: :earth
               )
    end

    test "threads the cast skill id into each splash target's magic calculation" do
      caster = build_caster()
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, 2001}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, opts ->
        send(test_pid, {:skill_id, opts[:skill_id]})
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, 40, @caster_id, _metadata -> :ok end)

      assert [{:mob, 2001}] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 17,
                 skill_level: 5,
                 skill_ratio: 240,
                 element: :fire
               )

      assert_received {:skill_id, 17}
    end

    test "splash targets make independent coma decisions" do
      caster = build_caster()
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, 2001}, {:mob, 2002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
        :mob, 2002 -> {:ok, {MobState, build_mob_state(2002, 151, 150), self()}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, 2, fn _attacker, target ->
        send(test_pid, {:coma_decision, target.unit_id})
        target.unit_id == 2001
      end)

      stub(StatusInterpreter, :absorb_hit, fn :mob, _target_id, 40, _hit_info ->
        {40, :hit}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      expect(MobSession, :apply_coma, fn _pid, {:player, @caster_id}, _metadata -> :ok end)
      expect(MobSession, :apply_damage, fn _pid, 40, @caster_id, _metadata -> :ok end)

      assert [{:mob, 2001}, {:mob, 2002}] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 17,
                 skill_level: 5,
                 skill_ratio: 240,
                 element: :fire
               )

      assert_received {:coma_decision, 2001}
      assert_received {:coma_decision, 2002}
    end

    test "splash divisions resolve once per target with one coma decision" do
      caster = put_in(build_caster().stats.modifiers.equipment, %{{:add_skill_blow, 91} => 4})

      expect(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, @target_id}]
      end)

      stub(UnitRegistry, :get_unit, fn :mob, @target_id ->
        {:ok, {MobState, build_mob_state(@target_id, 150, 150), self()}}
      end)

      expect(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> true end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, @target_id, 80, _hit_info ->
        {80, :hit}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      reject(&MobSession.apply_damage/4)
      expect(MobSession, :apply_coma, fn _pid, {:player, @caster_id}, _metadata -> :ok end)

      expect(Knockback, :skill, fn attacker, target, 91, result, opts ->
        assert attacker.equip_modifiers[{:add_skill_blow, 91}] == 4
        assert target.unit_id == @target_id
        assert result == %{hit?: true, target_survives?: true, coma?: true}
        assert opts == []
        :ok
      end)

      assert [{:mob, @target_id}] =
               Combat.execute_magic_splash(caster, @center, 2,
                 skill_id: 91,
                 skill_level: 2,
                 skill_ratio: 125,
                 element: :earth,
                 hit_divisions: 2
               )
    end

    test "hits each target for full damage without :split" do
      caster = build_caster()
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, 2001}, {:mob, 2002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
        :mob, 2002 -> {:ok, {MobState, build_mob_state(2002, 151, 150), self()}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      hits =
        Combat.execute_magic_splash(caster, @center, 2,
          skill_id: 17,
          skill_level: 5,
          skill_ratio: 240,
          element: :fire
        )

      assert Enum.sort(hits) == [{:mob, 2001}, {:mob, 2002}]
      assert_received {:damage, 40}
      assert_received {:damage, 40}
    end

    test "divides total damage across targets with :split" do
      caster = build_caster()
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 1 ->
        [{:mob, 2001}, {:mob, 2002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
        :mob, 2002 -> {:ok, {MobState, build_mob_state(2002, 151, 150), self()}}
      end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _a, _t, opts ->
        assert opts[:matk_divisor] == 2
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      hits =
        Combat.execute_magic_splash(caster, @center, 1,
          skill_id: 11,
          skill_level: 1,
          skill_ratio: 80,
          element: :ghost,
          split: true
        )

      assert Enum.sort(hits) == [{:mob, 2001}, {:mob, 2002}]
      assert_received {:damage, 50}
      assert_received {:damage, 50}
    end

    test "each splash target rolls its magic damage independently (no shared roll)" do
      # Real calculator (not stubbed) with a wide MATK band; over several casts
      # the per-target damages must vary, proving each target rolls its own MATK.
      caster = caster_with_band(1, 2000)
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, 2001}, {:mob, 2002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
        :mob, 2002 -> {:ok, {MobState, build_mob_state(2002, 151, 150), self()}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      for _ <- 1..6 do
        Combat.execute_magic_splash(caster, @center, 2,
          skill_id: 17,
          skill_level: 5,
          skill_ratio: 240,
          element: :fire
        )
      end

      damages = drain_damages()

      assert length(damages) == 12
      assert Enum.all?(damages, &(&1 >= 1))
      assert length(Enum.uniq(damages)) > 1
    end

    test "a degenerate band (min == max) gives deterministic splash damage" do
      caster = caster_with_band(50, 50)
      test_pid = self()

      stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
        [{:mob, 2001}, {:mob, 2002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {MobState, build_mob_state(2001, 150, 150), self()}}
        :mob, 2002 -> {:ok, {MobState, build_mob_state(2002, 151, 150), self()}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)

      stub(MobSession, :apply_damage, fn _pid, damage, @caster_id, _metadata ->
        send(test_pid, {:damage, damage})
        :ok
      end)

      for _ <- 1..4 do
        Combat.execute_magic_splash(caster, @center, 2,
          skill_id: 17,
          skill_level: 5,
          skill_ratio: 240,
          element: :fire
        )
      end

      assert [_one] = drain_damages() |> Enum.uniq()
    end
  end

  defp drain_damages(acc \\ []) do
    receive do
      {:damage, damage} -> drain_damages([damage | acc])
    after
      0 -> acc
    end
  end
end
