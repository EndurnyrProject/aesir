defmodule Aesir.ZoneServer.Mmo.Combat.SkillAttackTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.CriticalHits
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack.PreparedHit
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule TestUnit do
    defstruct [:combatant, :hp, :x, :y]

    def to_combatant(%__MODULE__{combatant: combatant}), do: combatant
    def living?(%__MODULE__{hp: hp}), do: hp > 0

    # Unit requires this callback name.
    # credo:disable-for-next-line Credo.Check.Readability.PredicateFunctionNames
    def is_boss?(%__MODULE__{}), do: false
  end

  defmodule HpLessUnit do
    defstruct [:combatant]

    def to_combatant(%__MODULE__{combatant: combatant}), do: combatant
    def living?(%__MODULE__{}), do: true

    # Unit requires this callback name.
    # credo:disable-for-next-line Credo.Check.Readability.PredicateFunctionNames
    def is_boss?(%__MODULE__{}), do: false
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  defp autobonus(trigger, battle_flag, source_order) do
    %{
      trigger: trigger,
      battle_flag: battle_flag,
      rate: 1_001,
      source_order: source_order,
      source_identity: {:host, source_order + 1}
    }
  end

  describe "critical skill pre-roll" do
    setup :set_mimic_private

    setup do
      caster =
        PlayerState.new(
          Aesir.Factory.build(:character,
            id: 1001,
            account_id: 1001,
            name: "Crit caster",
            class: 0,
            sex: "M",
            last_map: "prontera",
            last_x: 100,
            last_y: 100,
            base_level: 50,
            str: 50,
            dex: 1,
            luk: 0,
            hp: 100,
            sp: 100
          )
        )

      {:ok, definition} = Mobs.by_id(1002)
      definition = %{definition | stats: %{definition.stats | agi: 9999, luk: 0}, def: 9999}

      mob = build(:mob_state, instance_id: 2001, mob_data: definition, x: 101, y: 100)
      attacker = PlayerState.to_combatant(caster)
      target = MobState.to_combatant(mob)

      stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), mob, :mob} end)
      stub(TargetResolver, :ensure_targetable, fn ^mob, :mob -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
      stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _info -> :continue end)
      stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, damage, _info -> {damage, :hit} end)
      stub(StatusInterpreter, :after_damage_taken, fn :mob, 2001, _info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _radius, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)
      stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
      stub(OnHitEffects, :after_hit, fn _attacker, _target, _result, _opts -> :ok end)
      stub(EquipVanish, :after_hit, fn _attacker, _target, _pid, _flag -> :ok end)
      stub(Knockback, :skill, fn _attacker, _target, _skill, _result, _opts -> :ok end)

      {:ok, caster: caster, attacker: attacker, target: target}
    end

    test "a target-dependent skill ratio is resolved against the struck target", %{
      caster: caster,
      target: target
    } do
      test_pid = self()

      stub(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
        send(test_pid, {:ratio, opts[:skill_ratio]})
        {:ok, %{damage: 40, is_critical: false}}
      end)

      ratio = fn struck -> 1_000 + struck.base_stats.vit end

      SkillAttack.execute_skill_attack(caster, {:mob, 2001},
        skill_id: 490,
        skill_level: 1,
        skill_ratio: {:target, ratio},
        skip_crit: true,
        ignore_flee: true
      )

      expected = 1_000 + target.base_stats.vit
      assert_received {:ratio, ^expected}

      SkillAttack.execute_skill_attack(caster, {:mob, 2001},
        skill_id: 490,
        skill_level: 1,
        skill_ratio: 250,
        skip_crit: true,
        ignore_flee: true
      )

      assert_received {:ratio, 250}
    end

    test "a target-dependent misc base is resolved against the struck target", %{
      caster: caster,
      target: target
    } do
      test_pid = self()

      stub(MiscDamageCalculator, :calculate_misc_damage, fn _attacker, _target, opts ->
        send(test_pid, {:base, opts[:base_damage]})
        {:ok, %{damage: 40, is_critical: false}}
      end)

      SkillAttack.execute_misc_attack(caster, {:mob, 2001},
        skill_id: 490,
        skill_level: 1,
        base_damage: {:target, fn struck -> 7 * struck.base_stats.vit end}
      )

      expected = 7 * target.base_stats.vit
      assert_received {:base, ^expected}
    end

    test "a missing target never resolves a target-dependent term", %{caster: caster} do
      stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:error, :target_not_found} end)
      never = fn _struck -> flunk("resolved against a missing target") end

      assert {:error, _reason} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 490,
                 skill_level: 1,
                 skill_ratio: {:target, never}
               )

      assert {:error, _reason} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 490,
                 skill_level: 1,
                 base_damage: {:target, never}
               )
    end

    test "a successful critical bypasses flee and forces the calculator", %{caster: caster} do
      stub(CriticalHits, :is_critical_hit?, fn _rate -> true end)

      expect(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
        assert opts[:force_crit]
        refute opts[:skip_crit]
        refute Keyword.has_key?(opts, :critical)
        assert opts[:critical_max_weapon] == false
        {:ok, %{damage: 40, is_critical: true}}
      end)

      assert {:ok, %{hit?: true, damage: 40}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 382,
                 skill_level: 5,
                 critical: true,
                 critical_max_weapon: false,
                 report_hit: true
               )
    end

    test "a fled Soul Destroyer weapon part still lands its INT part", %{caster: caster} do
      stub(HitCalculations, :calculate_hit_result, fn _hit, _flee -> :miss end)

      stub(DamageCalculator, :calculate_fled_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 0, is_critical: false, misc_part: 40}}
      end)

      assert {:ok, %{hit?: true, damage: 40}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 379,
                 skill_level: 5,
                 skip_crit: true,
                 report_hit: true
               )
    end

    test "a fled Soul Destroyer whose INT part settles to nothing is a miss", %{caster: caster} do
      stub(HitCalculations, :calculate_hit_result, fn _hit, _flee -> :miss end)

      stub(DamageCalculator, :calculate_fled_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 0, is_critical: false, misc_part: 40}}
      end)

      stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, _damage, _info -> {0, :hit} end)

      assert {:ok, %{hit?: false, connected?: false, damage: 0}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 379,
                 skill_level: 5,
                 skip_crit: true,
                 report_hit: true
               )
    end

    test "a critical divisor divides the chance the skill rolls", %{caster: caster} do
      test_pid = self()

      stub(CriticalHits, :is_critical_hit?, fn rate ->
        send(test_pid, {:critical_rate, rate})
        false
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      attack = fn extra ->
        SkillAttack.execute_skill_attack(
          caster,
          {:mob, 2001},
          [skill_id: 382, skill_level: 5, critical: true, ignore_flee: true] ++ extra
        )

        assert_received {:critical_rate, rate}
        rate
      end

      plain = attack.([])
      assert attack.(critical_divisor: 2) == div(plain, 2)
    end

    test "a failed critical forwards skip_crit and still allows a flee miss", %{caster: caster} do
      stub(CriticalHits, :is_critical_hit?, fn _rate -> false end)

      expect(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
        assert opts[:skip_crit]
        refute opts[:force_crit]
        refute Keyword.has_key?(opts, :critical)
        {:ok, %{damage: 40, is_critical: false}}
      end)

      assert {:ok, %{hit?: true}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 382,
                 skill_level: 5,
                 critical: true,
                 ignore_flee: true,
                 report_hit: true
               )

      expect(HitCalculations, :calculate_hit_result, fn _hit, flee ->
        assert flee.flee >= 9999
        :miss
      end)

      assert {:ok, %{hit?: false, damage: 0}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 382,
                 skill_level: 5,
                 critical: true,
                 report_hit: true
               )
    end

    @tag game_mode: :pre_renewal
    test "classic critical ignores high DEF", %{caster: caster} do
      stub(CriticalHits, :is_critical_hit?, fn _rate -> true end)

      assert {:ok, %{hit?: true, damage: damage}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 382,
                 skill_level: 5,
                 critical: true,
                 report_hit: true
               )

      assert damage > 1
    end
  end

  test "hit_rate_bonus_flat reaches the single-target hit roll" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:player_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:player, 2001} -> {:ok, self(), target_state, :player} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :player, 2001, _info -> :continue end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    expect(HitCalculations, :calculate_hit_result, fn attacker_stats, _defender_stats ->
      assert attacker_stats.hit_rate_bonus_flat == 20
      :miss
    end)

    assert :ok =
             SkillAttack.execute_skill_attack(caster_state, {:player, 2001},
               skill_id: 480,
               skill_level: 1,
               hit_rate_bonus_flat: 20
             )
  end

  test "physical skill hit dispatches matching procs once despite display divisions" do
    flag = BattleFlags.build(:weapon, :short, true)
    attacker_key = {10, 0}
    defender_key = {20, 0}
    wrong_key = {10, 1}

    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        equip_autobonuses: %{
          attacker_key => autobonus(:attack, flag, 0),
          wrong_key => autobonus(:attack, BattleFlags.build(:misc, :long, true), 1)
        }
      )

    target =
      build(:player_combatant,
        unit_id: 2001,
        position: {101, 100},
        equip_autobonuses: %{defender_key => autobonus(:when_hit, flag, 0)}
      )

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:player, 2001} ->
      {:ok, self(), target_state, :player}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :player, 2001, _info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 40, is_critical: false}}
    end)

    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(EquipVanish, :after_hit, fn ^attacker, ^target, _pid, ^flag -> :ok end)
    stub(OnHitEffects, :after_hit, fn ^attacker, ^target, _result, _opts -> :ok end)
    stub(Knockback, :skill, fn ^attacker, ^target, 7, _result, [] -> :ok end)

    stub(StatusInterpreter, :absorb_hit, fn :player, 2001, 40, hit_info ->
      assert hit_info.is_short
      {40, :hit}
    end)

    stub(StatusInterpreter, :after_damage_taken, fn :player, 2001, _hit_info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    test_pid = self()

    expect(PlayerSession, :apply_damage, fn _pid, 40, {:player, 1001}, metadata ->
      send(test_pid, {:delivered, metadata})
      :ok
    end)

    expect(UnitRegistry, :get_player_pid, fn 1001 -> {:ok, self()} end)

    assert :ok =
             SkillAttack.execute_skill_attack(caster_state, {:player, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true
             )

    assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, {:host, 1}}}}

    # The defender's side rides the delivered hit to its own handler.
    assert_received {:delivered, %{proc_event: %{attack_flag: ^flag, counter_effects?: true}}}
    refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^wrong_key, _}}}
    refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, _}}}
    refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^defender_key, _}}}
  end

  test "a dmg_type: :misc weapon skill hit is delivered as long misc to every flag consumer" do
    flag = BattleFlags.build(:misc, :long, true)
    defender_key = {40, 0}
    wrong_key = {40, 1}

    attacker = build(:mob_combatant, unit_id: 3001, position: {100, 100})

    target =
      build(:player_combatant,
        unit_id: 2001,
        position: {101, 100},
        equip_autobonuses: %{
          defender_key => autobonus(:when_hit, flag, 0),
          wrong_key => autobonus(:when_hit, BattleFlags.build(:weapon, :long, true), 1)
        }
      )

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:player, 2001} ->
      {:ok, self(), target_state, :player}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    # Swing reactions answer ordinary swings only, never a skill hit.
    reject(&StatusInterpreter.before_weapon_hit/3)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, opts ->
      assert opts[:ranged] == true
      {:ok, %{damage: 40, is_critical: false}}
    end)

    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(EquipVanish, :after_hit, fn ^attacker, ^target, _pid, ^flag -> :ok end)

    stub(OnHitEffects, :after_hit, fn ^attacker, ^target, _result, opts ->
      assert opts[:attack_flag] == flag
      :ok
    end)

    stub(Knockback, :skill, fn ^attacker, ^target, 397, _result, [] -> :ok end)

    stub(StatusInterpreter, :absorb_hit, fn :player, 2001, 40, hit_info ->
      assert hit_info.dmg_type == :misc
      refute hit_info.is_short
      {40, :hit}
    end)

    stub(StatusInterpreter, :after_damage_taken, fn :player, 2001, _hit_info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    test_pid = self()

    expect(PlayerSession, :apply_damage, fn _pid, 40, {:mob, 3001}, metadata ->
      send(test_pid, {:delivered, metadata})
      :ok
    end)

    assert :ok =
             SkillAttack.execute_skill_attack(caster_state, {:player, 2001},
               skill_id: 397,
               skill_level: 5,
               ignore_flee: true,
               dmg_type: :misc
             )

    assert_received {:delivered, %{dmg_type: :misc, is_short: false} = metadata}
    assert %{proc_event: %{attack_flag: ^flag}} = metadata
  end

  test "misc skill hit dispatches only misc attacker and defender procs" do
    flag = BattleFlags.build(:misc, :short, true)
    attacker_key = {30, 0}
    defender_key = {40, 0}
    wrong_key = {30, 1}

    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        equip_autobonuses: %{
          attacker_key => autobonus(:attack, flag, 0),
          wrong_key => autobonus(:attack, BattleFlags.build(:weapon, :short, true), 1)
        }
      )

    target =
      build(:player_combatant,
        unit_id: 2001,
        position: {101, 100},
        equip_autobonuses: %{defender_key => autobonus(:when_hit, flag, 0)}
      )

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:player, 2001} ->
      {:ok, self(), target_state, :player}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

    stub(MiscDamageCalculator, :calculate_misc_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 40, is_critical: false}}
    end)

    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(EquipVanish, :after_hit, fn ^attacker, ^target, _pid, ^flag -> :ok end)
    stub(Knockback, :skill, fn ^attacker, ^target, 122, _result, [] -> :ok end)

    stub(StatusInterpreter, :absorb_hit, fn :player, 2001, 40, hit_info ->
      assert hit_info.dmg_type == :misc
      {40, :hit}
    end)

    stub(StatusInterpreter, :after_damage_taken, fn :player, 2001, _hit_info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    test_pid = self()

    expect(PlayerSession, :apply_damage, fn _pid, 40, {:player, 1001}, metadata ->
      send(test_pid, {:delivered, metadata})
      :ok
    end)

    expect(UnitRegistry, :get_player_pid, fn 1001 -> {:ok, self()} end)

    assert :ok =
             SkillAttack.execute_misc_attack(caster_state, {:player, 2001},
               skill_id: 122,
               skill_level: 1,
               base_damage: 40
             )

    assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^attacker_key, {:host, 1}}}}
    assert_received {:delivered, %{proc_event: %{attack_flag: ^flag, counter_effects?: true}}}
    refute_received {:"$gen_cast", {:equipment, {:autobonus_activate, ^wrong_key, _}}}
  end

  test "positive divisions normalize one calculation once before delivery" do
    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        attack_range: 1
      )

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 1_000}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      send(test_pid, {:event, :calculate})
      {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target ->
      send(test_pid, {:event, :coma})
      false
    end)

    expect(EquipVanish, :after_hit, fn ^attacker, ^target, _pid, _flag ->
      send(test_pid, {:event, :vanish})
      :ok
    end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 120, _hit_info ->
      send(test_pid, {:event, :prepare})
      {120, :hit}
    end)

    expect(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:event, {:packet, packet.damage, packet.div}})
      :ok
    end)

    expect(MobSession, :apply_damage, fn _pid, 120, 1001, _metadata ->
      send(test_pid, {:event, :damage})
      :ok
    end)

    expect(StatusInterpreter, :after_damage_taken, fn :mob, 2001, _hit_info ->
      send(test_pid, {:event, :after_damage})
      0
    end)

    expect(OnHitEffects, :after_hit, fn ^attacker, ^target, %{damage: 120}, _opts ->
      send(test_pid, {:event, :on_hit})
      :ok
    end)

    expect(EquipProcDispatch, :dispatch_delivered, fn :ok, %{proc: %{attacker: ^attacker}}, 120 ->
      send(test_pid, {:event, :attacker_procs})
      :ok
    end)

    expect(Knockback, :skill, fn ^attacker, ^target, 7, result, [] ->
      assert result == %{hit?: true, target_survives?: true, coma?: false}
      send(test_pid, {:event, :knockback})
      :ok
    end)

    assert {:ok, %{hit?: true, damage: 120, target_survives?: true, coma?: false}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               hit_divisions: 3,
               ignore_flee: true,
               report_hit: true
             )

    assert event_sequence(10) == [
             :calculate,
             :coma,
             :vanish,
             :prepare,
             {:packet, 120, 3},
             :damage,
             :after_damage,
             :on_hit,
             :attacker_procs,
             :knockback
           ]
  end

  test "only a skill that declares ammunition resolves in the arrow-attack state" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100, x: 100, y: 100}
    target_state = %TestUnit{combatant: target, hp: 1_000, x: 101, y: 100}
    test_pid = self()

    stub(SpatialIndex, :get_all_units_in_range, fn "test_map", 100, 100, 2 -> [{:mob, 2001}] end)

    stub(TargetResolver, :resolve, fn
      :mob, 2001 -> {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, _hit_info -> {40, :hit} end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, 40, 1001, _metadata -> :ok end)
    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(Knockback, :skill, fn ^attacker, ^target, _skill_id, _result, _opts -> :ok end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(EquipProcDispatch, :dispatch_delivered, 2, fn :ok, hit_info, _damage ->
      send(test_pid, {:arrow_attack?, hit_info.proc.arrow_attack?})
      :ok
    end)

    # Arrow Shower is a ground cast that requires ammunition; Storm Gust is a
    # ground cast that requires none.
    for skill_id <- [47, 89] do
      assert [_target] =
               SkillAttack.execute_splash_attack(caster_state, {100, 100}, 2,
                 skill_id: skill_id,
                 skill_level: 1,
                 ignore_flee: true,
                 delivery: {:splash, nil}
               )
    end

    assert_received {:arrow_attack?, true}
    assert_received {:arrow_attack?, false}
  end

  test "negative divisions floor the total to an equal split before the target sees it" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 1_000}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 101, is_critical: false}}
    end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 96, _hit_info -> {96, :hit} end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet.damage, packet.div})
      :ok
    end)

    expect(MobSession, :apply_damage, fn _pid, 96, 1001, _metadata -> :ok end)

    assert {:ok, %{hit?: true, damage: 96}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               hit_divisions: -8,
               ignore_flee: true,
               report_hit: true
             )

    assert_received {:packet, 96, 8}
  end

  test "Stave Crasher hands one half-open MATK roll and its range class to the calculator" do
    attacker =
      build(:player_combatant, unit_id: 1001, position: {100, 100})
      |> Map.update!(:combat_stats, &Map.merge(&1, %{matk: 101, matk_min: 100, matk_max: 101}))

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 1_000}

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    expect(DamageCalculator, :calculate_stave_crasher_damage, fn ^attacker, ^target, opts ->
      assert opts[:matk] == 100
      assert opts[:ranged] == true
      {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, hit_info ->
      refute hit_info.is_short
      {40, :hit}
    end)

    expect(MobSession, :apply_damage, fn _pid, 40, 1001, _metadata -> :ok end)

    assert {:ok, %{hit?: true, damage: 40}} =
             SkillAttack.execute_stave_crasher_attack(caster_state, {:mob, 2001},
               skill_id: 365,
               skill_level: 1,
               skip_crit: true,
               ignore_flee: true,
               report_hit: true
             )
  end

  test "a monster's skill hit is short within 3 cells and long beyond, whatever it declares" do
    target = build(:mob_combatant, unit_id: 2001, position: {100, 100})
    target_state = %TestUnit{combatant: target, hp: 1_000}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn _attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, _damage, 2002, _metadata -> :ok end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, ^target, opts ->
      send(test_pid, {:calculated_ranged, opts[:ranged]})
      {:ok, %{damage: 40, is_critical: false}}
    end)

    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, hit_info ->
      send(test_pid, {:delivered_short, hit_info.is_short})
      {40, :hit}
    end)

    for {position, short?} <- [{{103, 97}, true}, {{104, 100}, false}] do
      attacker =
        build(:mob_combatant, unit_id: 2002, position: position)
        |> Map.put(:attack_range, 1)

      assert {:ok, %{hit?: true}} =
               SkillAttack.execute_skill_attack(
                 %TestUnit{combatant: attacker, hp: 100},
                 {:mob, 2001},
                 skill_id: 5,
                 skill_level: 1,
                 ignore_flee: true,
                 report_hit: true
               )

      assert_received {:calculated_ranged, ranged_result}
      assert_received {:delivered_short, ^short?}
      assert ranged_result == not short?
    end
  end

  test "a player's skill hit takes its class from the skill's range, not the weapon's reach" do
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    target_state = %TestUnit{combatant: target, hp: 1_000}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn _attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)
    stub(UnitRegistry, :get_player_pid, fn 1001 -> {:ok, self()} end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, ^target, opts ->
      send(test_pid, {:calculated_ranged, opts[:ranged]})
      {:ok, %{damage: 40, is_critical: false}}
    end)

    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, hit_info ->
      send(test_pid, {:delivered_short, hit_info.is_short})
      {40, :hit}
    end)

    # Bash (1 cell) with a bow's reach, Spear Stab (4 cells) with a fist's.
    for {skill_id, attack_range, short?} <- [{5, 9, true}, {58, 1, false}] do
      attacker =
        build(:player_combatant, unit_id: 1001, position: {100, 100}, attack_range: attack_range)

      assert {:ok, %{hit?: true}} =
               SkillAttack.execute_skill_attack(
                 %TestUnit{combatant: attacker, hp: 100},
                 {:mob, 2001},
                 skill_id: skill_id,
                 skill_level: 1,
                 ignore_flee: true,
                 skip_crit: true,
                 report_hit: true
               )

      assert_received {:calculated_ranged, ranged_result}
      assert_received {:delivered_short, ^short?}
      assert ranged_result == not short?
    end
  end

  test "equipment skill blow needs a damaging hit and floors signed totals" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    target_state = %TestUnit{combatant: target, hp: 100}
    map_name = target.map_name

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn _attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    stub(MobSession, :apply_damage, fn _pid, _damage, 1001, _metadata ->
      send(self(), :damage_delivered)
      :ok
    end)

    stub(SpatialIndex, :get_unit_position, fn :mob, 2001 ->
      {:ok, {101, 100, map_name}}
    end)

    stub(UnitRegistry, :get_unit, fn :mob, 2001 ->
      {:ok, {TestUnit, target_state, self()}}
    end)

    stub(MapCache, :get, fn ^map_name -> {:ok, :map} end)
    stub(Cell, :traversable?, fn ^map_name, _x, _y -> true end)

    # A hit below one damage per division pushes nothing, equipment blow
    # included: a total quantized to zero by negative divisions stays put while
    # a repeated positive one still pushes.
    cases = [
      {1, %{{:add_skill_blow, 7} => 2}, [], {103, 100}},
      {0, %{{:add_skill_blow, 7} => 2}, [], nil},
      {2, %{{:add_skill_blow, 7} => 2}, [hit_divisions: -5], nil},
      {1, %{{:add_skill_blow, 7} => 2}, [hit_divisions: 3], {103, 100}},
      {1, %{{:add_skill_blow, 7} => -2}, [base_distance: 1], nil},
      {1, %{{:add_skill_blow, 7} => -1}, [base_distance: 1], nil}
    ]

    for {damage, equipment, knockback_options, destination} <- cases do
      stub(DamageCalculator, :calculate_damage, fn _attacker, ^target, _opts ->
        {:ok, %{damage: damage, is_critical: false}}
      end)

      caster = %TestUnit{combatant: %{attacker | equip_modifiers: equipment}, hp: 100}

      assert :ok =
               SkillAttack.execute_skill_attack(
                 caster,
                 {:mob, 2001},
                 [skill_id: 7, skill_level: 1, ignore_flee: true] ++ knockback_options
               )

      assert_receive :damage_delivered

      if destination do
        {dst_x, dst_y} = destination

        assert_receive {
          :"$gen_cast",
          {:movement, {:knockback, 101, 100, ^map_name, ^dst_x, ^dst_y}}
        }
      else
        refute_receive {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
      end
    end
  end

  test "connected HP-less no-report attacks deliver once and retain equipment knockback" do
    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        equip_modifiers: %{{:add_skill_blow, 7} => 2}
      )

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %HpLessUnit{combatant: target}
    map_name = target.map_name

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    expect(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    expect(MobSession, :apply_damage, fn _pid, 40, 1001, _metadata ->
      send(self(), :damage_delivered)
      :ok
    end)

    stub(SpatialIndex, :get_unit_position, fn :mob, 2001 ->
      {:ok, {101, 100, map_name}}
    end)

    stub(UnitRegistry, :get_unit, fn :mob, 2001 ->
      {:ok, {HpLessUnit, target_state, self()}}
    end)

    stub(MapCache, :get, fn ^map_name -> {:ok, :map} end)
    stub(Cell, :traversable?, fn ^map_name, _x, _y -> true end)

    assert :ok =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               base_distance: 4,
               native_requires_survival: true
             )

    assert_received :damage_delivered

    assert_receive {
      :"$gen_cast",
      {:movement, {:knockback, 101, 100, ^map_name, 103, 100}}
    }

    refute_receive {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
  end

  test "staged HP-less misses and calculation errors return before delivery" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %HpLessUnit{combatant: target}
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:error, :failed}
    end)

    reject(&EquipComa.trigger?/2)
    reject(&Knockback.skill/5)
    reject(&MobSession.apply_damage/4)

    assert {:ok, :miss} =
             SkillAttack.prepare_staged_skill_attack(caster_state, {:mob, 2001},
               skill_id: 8_001,
               skill_level: 1
             )

    assert {:error, :failed} =
             SkillAttack.prepare_staged_skill_attack(caster_state, {:mob, 2001},
               skill_id: 8_001,
               skill_level: 1,
               ignore_flee: true
             )
  end

  test "one coma decision marks the whole normalized attack and guarantees survival" do
    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        attack_range: 1
      )

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 80, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> true end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 160, hit_info ->
      assert hit_info.coma?
      {160, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    reject(&MobSession.apply_damage/4)
    expect(MobSession, :apply_coma, fn _pid, {:player, 1001}, _metadata -> :ok end)

    expect(Knockback, :skill, fn ^attacker, ^target, 7, result, options ->
      assert result == %{hit?: true, target_survives?: true, coma?: true}

      assert options == [
               base_distance: 3,
               origin: {99, 100},
               native_enabled: false,
               native_target_types: [:player],
               native_requires_survival: true
             ]

      :ok
    end)

    assert {:ok, %{hit?: true, damage: 160, target_survives?: true, coma?: true}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               hit_divisions: 2,
               ignore_flee: true,
               report_hit: true,
               base_distance: 3,
               origin: {99, 100},
               native_enabled: false,
               native_target_types: [:player],
               native_requires_survival: true
             )
  end

  test "staged physical hits fix coma during preparation and retain it through delayed delivery" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}
    test_pid = self()

    stub(TargetResolver, :resolve, fn
      {:mob, 2001} -> {:ok, self(), target_state, :mob}
      {:player, 1001} -> {:ok, self(), caster_state, :player}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 60, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target ->
      send(test_pid, :coma_decided)
      true
    end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 60, hit_info ->
      assert hit_info.coma?
      {60, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    reject(&MobSession.apply_damage/4)

    expect(MobSession, :apply_coma, fn _pid, {:player, 1001}, _metadata ->
      send(test_pid, :coma_delivered)
      :ok
    end)

    expect(Knockback, :skill, fn ^attacker, ^target, 8_001, result, [] ->
      assert result == %{hit?: true, target_survives?: true, coma?: true}
      send(test_pid, :knockback_requested)
      :ok
    end)

    assert {:ok, prepared} =
             SkillAttack.prepare_staged_skill_attack(caster_state, {:mob, 2001},
               skill_id: 8_001,
               skill_level: 1,
               ignore_flee: true
             )

    assert_received :coma_decided
    refute_received :coma_delivered
    refute_received :knockback_requested
    assert :ok = SkillAttack.deliver_prepared_skill_hit(prepared)
    assert_received :coma_delivered
    assert_received :knockback_requested
  end

  test "physical splash targets make independent coma decisions" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    first = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    second = build(:mob_combatant, unit_id: 2002, position: {102, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100, x: 100, y: 100}
    first_state = %TestUnit{combatant: first, hp: 100, x: 101, y: 100}
    second_state = %TestUnit{combatant: second, hp: 100, x: 102, y: 100}
    test_pid = self()

    stub(SpatialIndex, :get_all_units_in_range, fn "test_map", 100, 100, 2 ->
      [{:mob, 2001}, {:mob, 2002}]
    end)

    stub(TargetResolver, :resolve, fn
      :mob, 2001 -> {:ok, self(), first_state, :mob}
      :mob, 2002 -> {:ok, self(), second_state, :mob}
    end)

    stub(TargetResolver, :resolve, fn
      {:mob, 2001} -> {:ok, self(), first_state, :mob}
      {:mob, 2002} -> {:ok, self(), second_state, :mob}
    end)

    stub(Targeting, :validate_enemy, fn ^attacker, target ->
      assert target.unit_id in [2001, 2002]
      :ok
    end)

    stub(StatusInterpreter, :before_weapon_hit, fn :mob, target_id, _attack_info ->
      assert target_id in [2001, 2002]
      :continue
    end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, target, _opts ->
      assert target.unit_id in [2001, 2002]
      {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, 2, fn ^attacker, target ->
      send(test_pid, {:coma_decision, target.unit_id})
      target.unit_id == 2001
    end)

    stub(StatusInterpreter, :absorb_hit, fn :mob, target_id, 40, hit_info ->
      assert hit_info.coma? == (target_id == 2001)
      {40, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    expect(MobSession, :apply_coma, fn _pid, {:player, 1001}, _metadata -> :ok end)
    expect(MobSession, :apply_damage, fn _pid, 40, 1001, _metadata -> :ok end)

    expect(Knockback, :skill, 2, fn ^attacker, target, 141, result, [] ->
      assert result == %{
               hit?: true,
               target_survives?: true,
               coma?: target.unit_id == 2001
             }

      send(test_pid, {:knockback, target.unit_id})
      :ok
    end)

    assert [2001, 2002] =
             SkillAttack.execute_splash_attack(caster_state, {100, 100}, 2,
               skill_id: 141,
               skill_level: 10,
               ignore_flee: true
             )

    assert_received {:coma_decision, 2001}
    assert_received {:coma_decision, 2002}
    assert_received {:knockback, 2001}
    assert_received {:knockback, 2002}
  end

  test "a missed attack rolls coma and delivers nothing when the roll fails" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})

    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    reject(&DamageCalculator.calculate_damage/3)
    expect(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    reject(&Knockback.skill/5)
    reject(&MobSession.apply_damage/4)
    reject(&MobSession.apply_coma/2)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    assert {:ok, %{hit?: false, damage: 0, target_survives?: true, coma?: false}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               report_hit: true
             )
  end

  describe "a fled skill attack" do
    setup do
      attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
      target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
      caster_state = %TestUnit{combatant: attacker, hp: 100}
      target_state = %TestUnit{combatant: target, hp: 100}

      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)
      stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
      stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
      stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
      reject(&DamageCalculator.calculate_damage/3)

      %{attacker: attacker, target: target, caster_state: caster_state}
    end

    test "lands the damage that follows its hit block as a hit", ctx do
      %{attacker: attacker, target: target} = ctx

      expect(DamageCalculator, :calculate_fled_damage, fn ^attacker, ^target, opts ->
        assert opts[:skill_id] == 7
        {:ok, %{damage: 7, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, 14, 1001, _metadata -> :ok end)

      assert {:ok, %{hit?: true, damage: 14}} =
               SkillAttack.execute_skill_attack(ctx.caster_state, {:mob, 2001},
                 skill_id: 7,
                 skill_level: 1,
                 hit_divisions: 2,
                 report_hit: true
               )
    end

    test "stays a miss when that damage quantizes below 1", ctx do
      stub(DamageCalculator, :calculate_fled_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 7, is_critical: false}}
      end)

      reject(&MobSession.apply_damage/4)

      assert {:ok, %{hit?: false, damage: 0}} =
               SkillAttack.execute_skill_attack(ctx.caster_state, {:mob, 2001},
                 skill_id: 7,
                 skill_level: 1,
                 hit_divisions: -8,
                 report_hit: true
               )
    end

    test "is prepared as a connected staged hit", ctx do
      stub(DamageCalculator, :calculate_fled_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 7, is_critical: false}}
      end)

      assert {:ok, %PreparedHit{damage_result: %{damage: 21}, divisions: 3}} =
               SkillAttack.prepare_staged_skill_attack(ctx.caster_state, {:mob, 2001},
                 skill_id: 7,
                 skill_level: 1,
                 hit_divisions: 3
               )
    end

    @tag game_mode: :pre_renewal
    test "a classic fled throw deals its post-element ATK once per division", ctx do
      stub(ModifierCalculator, :get_battle_modifiers, fn _type, _id -> %{} end)
      kunai = [skill_id: 524, skill_level: 5, post_element_atk: {90, :neutral}, hit_divisions: 3]

      # 3 * a 30 ATK kunai taken neutral, then three divisions: 25% to Ghost 1 is
      # div(90 * 25, 100) * 3, stepped before the divisions multiply.
      assert fled_throw(ctx, {:neutral, 1}, kunai) == {270, 3}
      assert fled_throw(ctx, {:ghost, 1}, kunai) == {66, 3}
    end

    defp fled_throw(%{attacker: attacker, caster_state: caster_state}, element, opts) do
      target = build(:mob_combatant, unit_id: 2001, position: {101, 100}, element: element)
      target_state = %TestUnit{combatant: target, hp: 100}

      stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
      stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

      {:ok, %PreparedHit{damage_result: %{damage: damage}, divisions: divisions}} =
        SkillAttack.prepare_staged_skill_attack(caster_state, {:mob, 2001}, opts)

      {damage, divisions}
    end
  end

  test "a connected attack quantized to zero still rolls coma" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, 0, 1001, _metadata -> :ok end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 7, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    reject(&MobSession.apply_coma/2)

    assert {:ok, %{hit?: false, connected?: true, damage: 0, coma?: false}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               hit_divisions: -8,
               ignore_flee: true,
               report_hit: true
             )
  end

  test "a consumed coma roll does not mutate an owner when absorption reduces final damage to zero" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 50, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> true end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, hit_info ->
      assert hit_info.coma?
      {0, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      assert packet.damage == 0
      :ok
    end)

    reject(&MobSession.apply_damage/4)
    reject(&MobSession.apply_coma/2)

    assert {:ok, %{hit?: false, connected?: true, damage: 0, target_survives?: true, coma?: true}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )
  end

  test "a hit a blocking status stops reports a block, not a hit" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, _hit_info -> {0, :block} end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, 0, 1001, _metadata -> :ok end)

    expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 50, is_critical: false}}
    end)

    assert {:ok, %{hit?: false, blocked?: true, connected?: true, damage: 0}} =
             SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )
  end

  test "a player's attack totalling below 1 shows one division" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)
    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 150, _hit_info -> {0, :hit} end)
    stub(MobSession, :apply_damage, fn _pid, 0, 1001, _metadata -> :ok end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:div, packet.div})
      :ok
    end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 50, is_critical: false}}
    end)

    SkillAttack.execute_skill_attack(caster_state, {:mob, 2001},
      skill_id: 7,
      skill_level: 1,
      hit_divisions: 3,
      ignore_flee: true
    )

    assert_received {:div, 1}
  end

  test "physical coma marker reaches a player target owner" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
    target = build(:player_combatant, unit_id: 2001, position: {101, 100})
    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}

    stub(TargetResolver, :resolve, fn {:player, 2001} ->
      {:ok, self(), target_state, :player}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :player -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :player, 2001, _info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 30, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> true end)

    expect(StatusInterpreter, :absorb_hit, fn :player, 2001, 30, hit_info ->
      assert hit_info.coma?
      {30, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    reject(&PlayerSession.apply_damage/4)
    expect(PlayerSession, :apply_coma, fn _pid, {:player, 1001}, _metadata -> :ok end)

    assert {:ok, %{coma?: true}} =
             SkillAttack.execute_skill_attack(caster_state, {:player, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )
  end

  test "physical coma marker reaches a Homunculus owner" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})

    target =
      build(:mob_combatant, unit_id: 2001, position: {101, 100}, unit_type: :homunculus)

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}
    test_pid = self()

    owner =
      spawn(fn ->
        receive do
          {:"$gen_cast", message} -> send(test_pid, {:owner_cast, message})
        end
      end)

    stub(TargetResolver, :resolve, fn {:homunculus, 2001} ->
      {:ok, owner, target_state, :homunculus}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :homunculus -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :homunculus, 2001, _info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 30, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> true end)

    expect(StatusInterpreter, :absorb_hit, fn :homunculus, 2001, 30, hit_info ->
      assert hit_info.coma?
      {30, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    assert {:ok, %{coma?: true}} =
             SkillAttack.execute_skill_attack(caster_state, {:homunculus, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )

    assert_receive {:owner_cast,
                    {:homunculus, {:apply_coma, 2001, {:player, 1001}, %{damage_broken: _}}}}
  end

  test "a targetable skill unit receives ordinary physical damage without coma" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})

    target =
      build(:mob_combatant, unit_id: 2001, position: {101, 100}, unit_type: :skill_unit)

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 100}
    test_pid = self()

    manager =
      spawn(fn ->
        receive do
          {or_call, from, {:damage_targetable_cell, 2001, 30, {:player, 1001}}}
          when or_call == :"$gen_call" ->
            send(test_pid, :skill_unit_damaged)
            GenServer.reply(from, {:ok, :cell})
        end
      end)

    stub(TargetResolver, :resolve, fn {:skill_unit, 2001} ->
      {:ok, manager, target_state, :skill_unit}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :skill_unit -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :skill_unit, 2001, _info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
      {:ok, %{damage: 30, is_critical: false}}
    end)

    expect(EquipComa, :trigger?, fn ^attacker, ^target -> false end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    assert {:ok, %{hit?: true, damage: 30, coma?: false}} =
             SkillAttack.execute_skill_attack(caster_state, {:skill_unit, 2001},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )

    assert_received :skill_unit_damaged
  end

  test "mob and Homunculus skill attackers cannot receive equipment coma" do
    target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
    target_state = %TestUnit{combatant: target, hp: 100}
    test_pid = self()

    attackers =
      for {unit_type, unit_id} <- [mob: 3001, homunculus: 3002] do
        build(:player_combatant,
          unit_id: unit_id,
          position: {100, 100},
          unit_type: unit_type,
          equip_modifiers: %{{:coma_race, target.race} => 10_000}
        )
      end

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)

    stub(AttackValidator, :validate, fn attacker, ^target, _opts ->
      assert attacker.unit_type in [:mob, :homunculus]
      :ok
    end)

    stub(Targeting, :validate_enemy, fn attacker, ^target ->
      assert attacker.unit_type in [:mob, :homunculus]
      :ok
    end)

    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _info -> :continue end)

    stub(DamageCalculator, :calculate_damage, fn attacker, ^target, _opts ->
      assert attacker.unit_type in [:mob, :homunculus]
      {:ok, %{damage: 30, is_critical: false}}
    end)

    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 30, hit_info ->
      refute hit_info.coma?
      {30, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    reject(&MobSession.apply_coma/2)

    stub(MobSession, :apply_damage, fn _pid, 30, source, _metadata ->
      send(test_pid, {:ordinary_damage, source})
      :ok
    end)

    Enum.each(attackers, fn attacker ->
      assert {:ok, %{coma?: false}} =
               SkillAttack.execute_skill_attack(
                 %TestUnit{combatant: attacker, hp: 100},
                 {:mob, 2001},
                 skill_id: 7,
                 skill_level: 1,
                 ignore_flee: true,
                 report_hit: true
               )
    end)

    assert_received {:ordinary_damage, 3001}
    assert_received {:ordinary_damage, {:homunculus, 3002}}
  end

  test "forced no-card single hits without a flee roll" do
    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        attack_range: 1
      )

    target =
      build(:mob_combatant, unit_id: 2001, position: {109, 100})
      |> Map.update!(:combat_stats, &Map.put(&1, :perfect_dodge, 1_000))

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 30}
    test_pid = self()

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

    expect(DamageCalculator, :calculate_damage_ignoring_attacker_cards, fn
      ^attacker, ^target, opts ->
        assert opts[:element] == :neutral
        assert opts[:bonus_atk] == 30
        {:ok, %{damage: 40, is_critical: false}}
    end)

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, hit_info ->
      assert hit_info.dmg_type == :physical
      assert hit_info.is_short == false
      assert hit_info.skill_id == 1004
      {35, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      assert packet.damage == 35
      :ok
    end)

    expect(MobSession, :apply_damage, fn _pid, 35, 1001, _metadata ->
      send(test_pid, :delivered)
      :ok
    end)

    expect(Knockback, :skill, fn ^attacker, ^target, 1004, result, [] ->
      assert_received :delivered
      assert result == %{hit?: true, target_survives?: false, coma?: false}
      :ok
    end)

    assert {:ok, %{hit?: true, damage: 35, target_survives?: false}} =
             SkillAttack.execute_forced_no_card_attack(caster_state, {:mob, 2001},
               skill_id: 1004,
               skill_level: 1,
               skill_ratio: 500,
               bonus_atk: 30,
               report_hit: true,
               skip_range: true
             )
  end

  test "no-card delivery omits every attacker card, Dragonology included, but retains DEF-ignore and global hooks" do
    attacker =
      build(:player_combatant,
        unit_id: 1001,
        position: {100, 100},
        weapon_type: :sword,
        dragonology_level: 5,
        equip_modifiers: %{
          {:addrace, :dragon} => 100,
          {:ignore_def_race, :dragon} => 100,
          {:skill_atk, 1004} => 20,
          long_atk_rate: 25
        }
      )

    target =
      build(:mob_combatant,
        unit_id: 2001,
        position: {109, 100},
        race: :dragon,
        def: 100,
        equip_modifiers: %{{:subrace, :human} => 10}
      )

    caster_state = %TestUnit{combatant: attacker, hp: 100}
    target_state = %TestUnit{combatant: target, hp: 10_000}

    stub(TargetResolver, :resolve, fn {:mob, 2001} ->
      {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
    stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _attack_info -> :continue end)

    stub(ModifierCalculator, :get_battle_modifiers, fn
      :player, 1001 -> %{atk_rate: 50}
      _, _ -> %{}
    end)

    # ATK +50% gives 1500. No attacker card applies; renewal adds the long-attack
    # rate (+25%) and then the skill rate (+20%) after DEF, classic the skill rate
    # before DEF. Full equipment ignore removes both defenses.
    expected_damage = if GameMode.mode() == :renewal, do: 2_250, else: 1_800

    expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, ^expected_damage, hit_info ->
      assert hit_info.is_short == false
      {1_900, :hit}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      assert packet.damage == 1_900
      :ok
    end)

    expect(MobSession, :apply_damage, fn _pid, 1_900, 1001, _metadata -> :ok end)

    assert {:ok, %{hit?: true, damage: 1_900, target_survives?: true}} =
             SkillAttack.execute_forced_no_card_attack(caster_state, {:mob, 2001},
               skill_id: 1004,
               skill_level: 1,
               base_damage: 1_000,
               skip_crit: true,
               report_hit: true,
               skip_range: true
             )
  end

  defp event_sequence(count) do
    for _ <- 1..count do
      assert_receive {:event, event}
      event
    end
  end

  test "forced no-card splash forces each hit" do
    attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})

    target =
      build(:mob_combatant, unit_id: 2001, position: {101, 100})
      |> Map.update!(:combat_stats, &Map.put(&1, :perfect_dodge, 1_000))

    caster_state = %TestUnit{combatant: attacker, hp: 100, x: 100, y: 100}
    target_state = %TestUnit{combatant: target, hp: 100, x: 101, y: 100}

    stub(SpatialIndex, :get_all_units_in_range, fn "test_map", 100, 100, 2 ->
      [{:mob, 2001}]
    end)

    stub(TargetResolver, :resolve, fn
      :mob, 2001 -> {:ok, self(), target_state, :mob}
    end)

    stub(TargetResolver, :resolve, fn
      {:mob, 2001} -> {:ok, self(), target_state, :mob}
    end)

    stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

    expect(DamageCalculator, :calculate_damage_ignoring_attacker_cards, fn
      ^attacker, ^target, opts ->
        assert opts[:skill_id] == 141
        {:ok, %{damage: 60, is_critical: false}}
    end)

    stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, damage, _hit_info -> {damage, :hit} end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    expect(MobSession, :apply_damage, fn _pid, 60, 1001, _metadata -> :ok end)

    assert [{:mob, 2001}] =
             SkillAttack.execute_forced_no_card_splash(caster_state, {100, 100}, 2,
               skill_id: 141,
               skill_level: 10,
               skill_ratio: 1_400,
               typed_results: true
             )
  end

  describe "classic Gravitation Field suppression" do
    @describetag game_mode: :pre_renewal

    @gravitation 484

    setup do
      attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
      target = build(:mob_combatant, unit_id: 2001, position: {101, 100})
      caster_state = %TestUnit{combatant: attacker, hp: 100, x: 100, y: 100}
      target_state = %TestUnit{combatant: target, hp: 100, x: 101, y: 100}

      # The held status is read by the gate only; its ASPD modifier is not under test.
      stub(ModifierCalculator, :get_battle_modifiers, fn _unit_type, _unit_id -> %{} end)

      stub(TargetResolver, :resolve, fn
        {:mob, 2001} -> {:ok, self(), target_state, :mob}
        {:player, 1001} -> {:ok, self(), caster_state, :player}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
      stub(AttackValidator, :validate, fn ^attacker, ^target, _opts -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

      stub(SpatialIndex, :get_all_units_in_range, fn "test_map", 100, 100, _r ->
        [{:mob, 2001}]
      end)

      {:ok, caster_state: caster_state, attacker: attacker, target: target}
    end

    defp channel_gravitation(unit_id) do
      :ok =
        StatusStorage.apply_status(:player, unit_id, :sc_gravitation,
          val1: 1,
          state: %{self?: true}
        )
    end

    # A suppressed hit performs no roll, calculation, packet, mutation or rider.
    defp reject_attack_work do
      reject(&HitCalculations.calculate_hit_result/2)
      reject(&DamageCalculator.calculate_damage/3)
      reject(&MiscDamageCalculator.calculate_misc_damage/3)
      reject(&StatusInterpreter.before_weapon_hit/3)
      reject(&StatusInterpreter.absorb_hit/4)
      reject(&Broadcast.to_in_range/5)
      reject(&MobSession.apply_damage/4)
      reject(&Knockback.skill/5)
      reject(&EquipProcDispatch.dispatch_hit/2)
    end

    test "a direct hit reports no hit with the target untouched", %{caster_state: caster} do
      channel_gravitation(1001)
      reject_attack_work()

      assert {:ok, %{hit?: false, damage: 0, target_survives?: true, coma?: false}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 14,
                 skill_level: 1,
                 report_hit: true
               )

      assert :ok =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 14,
                 skill_level: 1
               )
    end

    test "a splash recipient and a misc target are absent or unhit", %{caster_state: caster} do
      channel_gravitation(1001)
      reject_attack_work()

      assert [] =
               SkillAttack.execute_splash_attack(caster, {100, 100}, 2,
                 skill_id: 141,
                 skill_level: 1
               )

      assert [] =
               SkillAttack.execute_misc_splash(caster, {100, 100}, 2,
                 skill_id: 489,
                 skill_level: 1,
                 base_damage: 100
               )

      assert {:ok, %{hit?: false, damage: 0, target_survives?: true}} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 489,
                 skill_level: 1,
                 base_damage: 100,
                 report_hit: true
               )
    end

    test "a staged hit is suppressed explicitly and its delivery does nothing", %{
      caster_state: caster
    } do
      channel_gravitation(1001)
      reject_attack_work()

      assert {:ok, :suppressed} =
               SkillAttack.prepare_staged_skill_attack(caster, {:mob, 2001},
                 skill_id: 8_001,
                 skill_level: 1,
                 ignore_flee: true
               )

      assert :ok = SkillAttack.deliver_prepared_skill_hit(:suppressed)
    end

    test "a field occupant's instance, Gravitation's own tick and the autocast flag pass", %{
      caster_state: caster,
      attacker: attacker,
      target: target
    } do
      stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _info -> :continue end)
      stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, damage, _info -> {damage, :hit} end)
      stub(StatusInterpreter, :after_damage_taken, fn :mob, 2001, _info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)
      stub(Knockback, :skill, fn _attacker, _target, _skill, _result, _opts -> :ok end)
      stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
      stub(EquipVanish, :after_hit, fn _attacker, _target, _pid, _flag -> :ok end)
      stub(OnHitEffects, :after_hit, fn _attacker, _target, _result, _opts -> :ok end)

      stub(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(MiscDamageCalculator, :calculate_misc_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 400}}
      end)

      :ok =
        StatusStorage.apply_status(:player, 1001, :sc_gravitation,
          val1: 1,
          state: %{self?: false}
        )

      assert {:ok, %{hit?: true, damage: 40}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 14,
                 skill_level: 1,
                 ignore_flee: true,
                 report_hit: true
               )

      :ok = StatusStorage.remove_status(:player, 1001, :sc_gravitation)
      channel_gravitation(1001)

      assert {:ok, %{hit?: true, damage: 400}} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: @gravitation,
                 skill_level: 1,
                 base_damage: 400,
                 report_hit: true
               )

      Origin.set_autocast_flag({:player, 1001}, true)

      assert {:ok, %{hit?: true, damage: 40}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 14,
                 skill_level: 1,
                 ignore_flee: true,
                 report_hit: true
               )

      Origin.set_autocast_flag({:player, 1001}, false)

      assert {:ok, %{hit?: false}} =
               SkillAttack.execute_skill_attack(caster, {:mob, 2001},
                 skill_id: 14,
                 skill_level: 1,
                 ignore_flee: true,
                 report_hit: true
               )
    end

    test "a hit prepared before the field started still lands when delivered", %{
      caster_state: caster,
      attacker: attacker,
      target: target
    } do
      test_pid = self()
      stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, _info -> :continue end)
      stub(EquipComa, :trigger?, fn _attacker, _target -> false end)

      expect(DamageCalculator, :calculate_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 60, is_critical: false}}
      end)

      assert {:ok, prepared} =
               SkillAttack.prepare_staged_skill_attack(caster, {:mob, 2001},
                 skill_id: 8_001,
                 skill_level: 1,
                 ignore_flee: true
               )

      channel_gravitation(1001)
      stub(StatusInterpreter, :absorb_hit, fn :mob, 2001, 60, _info -> {60, :hit} end)
      stub(StatusInterpreter, :after_damage_taken, fn :mob, 2001, _info -> 0 end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(Knockback, :skill, fn ^attacker, ^target, 8_001, _result, [] -> :ok end)
      stub(EquipVanish, :after_hit, fn _attacker, _target, _pid, _flag -> :ok end)
      stub(OnHitEffects, :after_hit, fn _attacker, _target, _result, _opts -> :ok end)

      expect(MobSession, :apply_damage, fn _pid, 60, 1001, _metadata ->
        send(test_pid, :delivered)
        :ok
      end)

      assert :ok = SkillAttack.deliver_prepared_skill_hit(prepared)
      assert_received :delivered
    end
  end

  describe "misc max_damage" do
    defp expired_cell_manager do
      receive do
        {:"$gen_call", from, {:damage_targetable_cell, 2001, _amount, _source}} ->
          GenServer.reply(from, {:error, :not_found})
          expired_cell_manager()
      end
    end

    setup do
      attacker = build(:player_combatant, unit_id: 1001, position: {100, 100})
      target = build(:mob_combatant, unit_id: 2001, position: {105, 100})
      caster_state = %TestUnit{combatant: attacker, hp: 100, x: 100, y: 100}
      target_state = %TestUnit{combatant: target, hp: 10_000, x: 105, y: 100}

      stub(TargetResolver, :resolve, fn {:mob, 2001} -> {:ok, self(), target_state, :mob} end)
      stub(TargetResolver, :ensure_targetable, fn ^target_state, :mob -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)
      stub(Knockback, :skill, fn _attacker, _target, _skill, _result, _opts -> :ok end)
      stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
      stub(EquipVanish, :after_hit, fn _attacker, _target, _pid, _flag -> :ok end)

      stub(MiscDamageCalculator, :calculate_misc_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 500}}
      end)

      {:ok, caster_state: caster_state}
    end

    test "a larger hit is capped and reports the capped amount", %{caster_state: caster} do
      assert {:ok, %{hit?: true, damage: 300, calculated: 300}} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 152,
                 skill_level: 1,
                 base_damage: 500,
                 max_damage: 300,
                 report_hit: true
               )
    end

    test "a hit Pneuma blocks still reports the capped amount", %{caster_state: caster} do
      mob = build(:mob_state, instance_id: 2001)
      :ok = UnitRegistry.register_unit(:mob, 2001, MobState, mob, self())
      :ok = StatusStorage.apply_status(:mob, 2001, :sc_pneuma, duration: 30_000)

      assert {:ok, %{damage: 0, blocked?: true, calculated: 300}} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 152,
                 skill_level: 1,
                 base_damage: 500,
                 max_damage: 300,
                 report_hit: true
               )
    end

    test "a capped hit on a guardian whose siege ended before settlement is not paid",
         %{caster_state: caster} do
      stub(DamageApplication, :apply_unit_damage, fn :mob, _pid, 2001, _damage, _hit_info, _src ->
        {:error, :siege_inactive}
      end)

      assert {:error, :siege_inactive} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 152,
                 skill_level: 1,
                 base_damage: 500,
                 max_damage: 300,
                 report_hit: true
               )
    end

    test "a capped hit on a skill unit gone at delivery still reports the capped amount",
         %{caster_state: caster} do
      attacker = caster.combatant

      target =
        build(:mob_combatant, unit_id: 2001, position: {105, 100}, unit_type: :skill_unit)

      target_state = %TestUnit{combatant: target, hp: 100, x: 105, y: 100}
      manager = spawn_link(fn -> expired_cell_manager() end)

      stub(TargetResolver, :resolve, fn {:skill_unit, 2001} ->
        {:ok, manager, target_state, :skill_unit}
      end)

      stub(TargetResolver, :ensure_targetable, fn ^target_state, :skill_unit -> :ok end)
      stub(Targeting, :validate_enemy, fn ^attacker, ^target -> :ok end)

      stub(MiscDamageCalculator, :calculate_misc_damage, fn ^attacker, ^target, _opts ->
        {:ok, %{damage: 500}}
      end)

      opts = [skill_id: 152, skill_level: 1, base_damage: 500, report_hit: true]

      assert {:ok, %{hit?: false, connected?: false, damage: 0, calculated: 300}} =
               SkillAttack.execute_misc_attack(
                 caster,
                 {:skill_unit, 2001},
                 [max_damage: 300] ++ opts
               )

      assert {:error, :not_found} =
               SkillAttack.execute_misc_attack(caster, {:skill_unit, 2001}, opts)
    end

    @tag game_mode: :pre_renewal
    test "a hit the caster's own Gravitation Field suppresses calculates nothing", %{
      caster_state: caster
    } do
      stub(ModifierCalculator, :get_battle_modifiers, fn _unit_type, _unit_id -> %{} end)
      channel_gravitation(1001)
      reject(&MiscDamageCalculator.calculate_misc_damage/3)

      assert {:ok, %{hit?: false, damage: 0, calculated: 0}} =
               SkillAttack.execute_misc_attack(caster, {:mob, 2001},
                 skill_id: 152,
                 skill_level: 1,
                 base_damage: 500,
                 max_damage: 300,
                 report_hit: true
               )
    end
  end
end
