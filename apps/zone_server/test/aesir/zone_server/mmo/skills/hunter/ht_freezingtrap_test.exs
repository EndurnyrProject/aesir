defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtFreezingtrapTest do
  use ExUnit.Case, async: true
  import Mimic
  import Aesir.ZoneServer.TrapTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtFreezingtrap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @cell {50, 50}
  @now 10_000

  setup :set_mimic_private
  setup :verify_on_exit!

  setup do
    Mimic.copy(SkillAttack)
    :ok
  end

  test "Water damage overrides a Fire endow and cannot crit at maximum CRI" do
    attacker = build(:player_combatant, luk: 0, flat_atk: 100)
    attacker = put_in(attacker.combat_stats.critical_rate, 1_000)
    defender = build(:mob_combatant, element: {:fire, 1}, def: 0)

    stub(ModifierCalculator, :get_all_modifiers, fn
      :player, 1001 -> %{attack_element: :fire}
      _, _ -> %{}
    end)

    :rand.seed(:exsss, {1, 2, 3})

    assert {:ok, %{damage: fire_damage}} =
             DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

    :rand.seed(:exsss, {1, 2, 3})

    assert {:ok, %{damage: water_damage, is_critical: false}} =
             DamageCalculator.calculate_damage(attacker, defender,
               element: :water,
               skip_crit: true
             )

    assert water_damage > fire_damage
  end

  defp group(attrs \\ []) do
    struct(
      %Group{
        group_id: 1,
        skill_id: 121,
        skill_name: :ht_freezingtrap,
        level: 3,
        caster_id: 1000,
        caster_type: :player,
        map_name: "prontera",
        center: {50, 50},
        cells: [{50, 50}],
        next_tick_at: 0,
        expires_at: 90_000,
        interval: 1_000,
        state: %{trap: armed_trap()}
      },
      attrs
    )
  end

  @tag game_mode: :renewal
  test "declares the exact definition and typed lifecycle" do
    definition = HtFreezingtrap.definition()
    assert definition.max_level == 5
    assert definition.sp_cost == [10, 10, 10, 10, 10]
    assert definition.item_cost == [%{id: 1065, amount: 2}]
    assert HtFreezingtrap.definition(:pre_renewal).item_cost == [%{id: 1065, amount: 1}]
    assert definition.unit_duration == [150_000, 120_000, 90_000, 60_000, 30_000]

    assert {:ok, placement} = HtFreezingtrap.on_place(group())
    assert placement.visibility == :party_only
    assert placement.cells == [{50, 50}]

    assert %TrapState{phase: :armed, natural_expiry: :drop_item, claymore_spendable?: true} =
             placement.state.trap
  end

  @tag game_mode: :renewal
  test "damages an activator-centered 3x3 area before freezing connected targets" do
    test_pid = self()

    caster = %PlayerState{
      character_id: 1000,
      map_name: "prontera",
      x: 50,
      y: 50,
      stats: %Stats{derived_stats: %{aspd: 150}}
    }

    target = %{instance_id: 2001, map_name: "prontera", hp: 100}

    stub(UnitRegistry, :get_unit, fn
      :player, 1000 -> {:ok, {PlayerState, caster, self()}}
      :mob, 2001 -> {:ok, {Map, target, self()}}
    end)

    expect(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {60, 70, "prontera"}} end)

    expect(SkillAttack, :execute_field_splash_attack, fn ^caster, {60, 70}, 1, %Group{}, opts ->
      assert opts[:skill_id] == 121
      assert opts[:skill_level] == 3
      assert opts[:skill_ratio] == 100
      assert opts[:element] == :water
      assert opts[:ignore_flee]
      assert opts[:skip_crit]
      assert opts[:typed_results]
      assert opts[:notify_on_survive] == {test_pid, HtFreezingtrap, 3}
      send(test_pid, :damage_connected)
      [{:mob, 2001}, {:mob, 2002}]
    end)

    expect(StatusInterpreter, :apply_status, 2, fn :mob, id, :sc_freeze, params ->
      send(test_pid, {:freeze_attempt, id})
      assert id in [2001, 2002]
      assert params[:duration] == 9_000
      assert params[:caster_id] == 1000
      assert params[:source_type] == :player
      assert params[:start_delay] == 600
      :ok
    end)

    assert {:ok, %Group{expires_at: 11_500, state: %{trap: %TrapState{phase: :used}}}} =
             HtFreezingtrap.on_unit_hit(group(), @cell, {:mob, 2001}, @now)

    assert_received :damage_connected
    refute_received {:freeze_attempt, _id}

    for target <- [{:mob, 2001}, {:mob, 2002}],
        do: assert(:ok = HtFreezingtrap.deferred({3, target}, caster))

    assert_received {:freeze_attempt, 2001}
    assert_received {:freeze_attempt, 2002}
  end

  test "same-number mob and Homunculus collision freezes only the typed surviving hit" do
    caster = %PlayerState{
      character_id: 1000,
      map_name: "prontera",
      x: 50,
      y: 50,
      stats: %Stats{derived_stats: %{aspd: 150}}
    }

    target = %{instance_id: 2001, map_name: "prontera", hp: 100}

    stub(UnitRegistry, :get_unit, fn
      :player, 1000 -> {:ok, {PlayerState, caster, self()}}
      :mob, 2001 -> {:ok, {Map, target, self()}}
    end)

    stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {51, 50, "prontera"}} end)

    expect(SkillAttack, :execute_field_splash_attack, fn ^caster, {51, 50}, 1, %Group{}, opts ->
      assert opts[:typed_results]
      [{:mob, 2001}]
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, 2001, :sc_freeze, _params -> :ok end)

    assert {:ok, %Group{state: %{trap: %TrapState{phase: :used}}}} =
             HtFreezingtrap.on_unit_hit(group(), @cell, {:mob, 2001}, @now)

    assert :ok = HtFreezingtrap.deferred({3, {:mob, 2001}}, caster)
  end

  test "mob-owned trap damages players and freezes only surviving hits" do
    caster =
      %MobState{
        instance_id: 1000,
        mob_id: 1002,
        mob_data:
          Aesir.TestMob.definition(
            element: {:neutral, 1},
            race: :formless,
            modes: [],
            attack_motion: 500
          ),
        spawn_ref: nil,
        map_name: "prontera",
        x: 50,
        y: 50,
        hp: 100,
        sp: 10,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 10)

    stub(UnitRegistry, :get_unit, fn :mob, 1000 -> {:ok, {MobState, caster, self()}} end)
    stub(SpatialIndex, :get_unit_position, fn :player, 2001 -> {:ok, {51, 50, "prontera"}} end)

    stub(SkillAttack, :execute_splash_attack, fn ^caster, {51, 50}, 1, opts ->
      assert opts[:typed_results]
      [{:player, 2002}]
    end)

    expect(StatusInterpreter, :apply_status, fn :player, 2002, :sc_freeze, params ->
      assert params[:source_type] == :mob
      :ok
    end)

    assert {:ok, %Group{state: %{trap: %TrapState{phase: :used}}}} =
             HtFreezingtrap.on_unit_hit(
               group(caster_type: :mob, level: 5),
               @cell,
               {:player, 2001},
               @now
             )

    assert :ok = HtFreezingtrap.deferred({5, {:player, 2002}}, caster)
  end

  @tag game_mode: :pre_renewal
  test "a pre-renewal strike can be dodged" do
    caster = player(1000)
    stub_units([caster])
    stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {51, 50, "prontera"}} end)

    expect(SkillAttack, :execute_field_splash_attack, fn ^caster, {51, 50}, 1, %Group{}, opts ->
      refute opts[:ignore_flee]
      []
    end)

    assert {:ok, %Group{state: %{trap: %TrapState{phase: :used}}}} =
             HtFreezingtrap.on_unit_hit(group(), @cell, {:mob, 2001}, @now)
  end

  test "same-side contact and unavailable combatants leave the trap armed" do
    reject(&SkillAttack.execute_field_splash_attack/5)
    reject(&SkillAttack.execute_splash_attack/4)
    reject(&StatusInterpreter.apply_status/4)

    stub_units([player(1000), player(2001), mob(2002)])

    assert [{:mob, 2002}] =
             HtFreezingtrap.unit_targets(group(), @cell, [{:player, 2001}, {:mob, 2002}])

    stub_units([])
    armed = group()
    assert {:ok, ^armed} = HtFreezingtrap.on_unit_hit(armed, @cell, {:mob, 2001}, @now)
  end
end
