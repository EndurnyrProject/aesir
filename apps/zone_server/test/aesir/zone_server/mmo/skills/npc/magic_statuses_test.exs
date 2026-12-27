defmodule Aesir.ZoneServer.Mmo.Skills.Npc.MagicStatusesTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlBlessing
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlIncagi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition(modes: [:can_move, :can_attack])
      )
      |> TestMob.publish()
      |> MobState.set_target(2001)

    mob = put_in(mob.calculated.attack_element, :wind)
    :ok = UnitRegistry.register_unit(:mob, 1001, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, 1001, 100, 100, mob.map_name)
    player(2001, 101, 100, 1000)
    %{mob: mob}
  end

  test "Demon Shock and replacement swings use weapon-element magic without renewing the timer",
       %{mob: mob} do
    stub(MagicDamageCalculator, :calculate_magic_damage, fn _, _, opts ->
      assert opts[:element] == :wind and opts[:skill_ratio] == 100
      {:ok, %{damage: 40, is_critical: false}}
    end)

    cast(mob, 192, 3, :target)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 40, _, %{skill_id: 192}}}}
    assert %{val1: 3} = held = StatusStorage.get_status(:mob, 1001, :sc_magicalattack)
    assert held.expires_at - held.started_at == 15_000
    assert :ok = Combat.execute_mob_attack(mob, {:player, 2001})
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 40, _, %{skill_id: 192}}}}
    assert StatusStorage.get_status(:mob, 1001, :sc_magicalattack) == held
    Interpreter.remove_status(:mob, 1001, :sc_magicalattack)
    assert :normal = Interpreter.attack_replacement(:mob, 1001)
  end

  test "Sacrifice spends its swings before Demon Shock replaces attacks" do
    assert :ok =
             Interpreter.apply_status(:mob, 1001, :sc_magicalattack, val1: 2, duration: 15_000)

    assert :ok = Interpreter.apply_status(:mob, 1001, :sc_sacrifice, val1: 1)

    for _ <- 1..5 do
      assert {:skill_attack, opts} = Interpreter.attack_replacement(:mob, 1001)
      assert opts[:skill_id] == 368
    end

    assert {:magic_attack, opts} = Interpreter.attack_replacement(:mob, 1001)
    assert opts[:skill_level] == 2
  end

  test "level 3 Slow Cast reaches the corner and applies the mode's cast-time penalty", %{
    mob: mob
  } do
    player(2002, 108, 108, 100)
    player(2003, 109, 108, 100)
    cast(mob, 672, 3, :self)
    refute StatusStorage.has_status?(:player, 2003, :sc_slowcast)
    refute StatusStorage.has_status?(:mob, 1001, :sc_slowcast)

    assert %{val2: 60, source_id: 1001} =
             entry = StatusStorage.get_status(:player, 2002, :sc_slowcast)

    assert entry.expires_at - entry.started_at == 30_000
    definition = build(:skill_definition, id: 83, cast_time: [1_000], fixed_cast_time: [200])
    statuses = CastTime.held_statuses([entry])
    inputs = %{dex: 0, int: 0, statuses: statuses}
    slowed = CastTime.compute(definition, 1, inputs)

    combined =
      CastTime.compute(definition, 1, %{inputs | statuses: Map.put(statuses, :suffragium, 45)})

    case GameMode.mode() do
      :renewal ->
        assert %{variable: 1_000, fixed: 200} = slowed
        assert combined == slowed

      :pre_renewal ->
        assert %{variable: 1_600, fixed: 0} = slowed
        assert combined.variable == 880
    end
  end

  test "Undead Attribute Change strips both buffs and changes defense only after survival", %{
    mob: mob
  } do
    for status <- [:sc_blessing, :sc_increaseagi],
        do: StatusStorage.apply_status(:player, 2001, status)

    stub(Combat, :execute_skill_attack, fn _, _, opts ->
      assert opts[:skill_ratio] == 100 and opts[:element] == :undead and
               opts[:hit_rate_bonus_pct] == 20

      send(self(), opts[:notify_on_survive])
      :ok
    end)

    cast(mob, 348, 2, :target)
    refute StatusStorage.has_status?(:player, 2001, :sc_changeundead)
    assert_received {_, module, payload}
    expect(Resistance, :roll_rate, fn 2000 -> false end)
    assert :ok = module.deferred(payload, mob)
    refute StatusStorage.has_status?(:player, 2001, :sc_changeundead)
    assert StatusStorage.has_status?(:player, 2001, :sc_blessing)

    expect(Resistance, :roll_rate, fn 2000 -> true end)
    assert :ok = module.deferred(payload, mob)

    assert %{val1: 2, source_type: :mob, source_id: 1001} =
             entry = StatusStorage.get_status(:player, 2001, :sc_changeundead)

    assert entry.expires_at - entry.started_at == 60_000

    for status <- [:sc_blessing, :sc_increaseagi],
        do: refute(StatusStorage.has_status?(:player, 2001, status))

    assert ModifierCalculator.get_all_modifiers(:player, 2001).element_override == {:undead, 1}
  end

  test "Undead defense outranks a later elemental change but not Benedictio" do
    assert :ok = Interpreter.apply_status(:player, 2001, :sc_benedictio, duration: 30_000)
    assert :ok = Interpreter.apply_status(:player, 2001, :sc_changeundead, duration: 60_000)

    assert :ok =
             Interpreter.apply_status(:player, 2001, :sc_elementalchange,
               val1: 3,
               val2: 3,
               duration: 60_000
             )

    assert ModifierCalculator.get_all_modifiers(:player, 2001).element_override == {:holy, 1}
    Interpreter.remove_status(:player, 2001, :sc_benedictio)
    assert ModifierCalculator.get_all_modifiers(:player, 2001).element_override == {:undead, 1}
    Interpreter.remove_status(:player, 2001, :sc_changeundead)
    assert ModifierCalculator.get_all_modifiers(:player, 2001).element_override == {:fire, 3}
  end

  for {module, id, status} <- [{AlBlessing, 34, :sc_blessing}, {AlIncagi, 29, :sc_increaseagi}] do
    test "#{status} strikes a transformed player for one instead of buffing and spares the last HP" do
      caster = player(2004, 102, 100, 500)
      player(2005, 103, 100, 1)

      for id <- [2001, 2005] do
        assert :ok = Interpreter.apply_status(:player, id, :sc_changeundead, duration: 60_000)

        assert {:ok, _} =
                 unquote(module).cast(caster, {:unit, id}, 1, unquote(module).definition())

        refute StatusStorage.has_status?(:player, id, unquote(status))
        assert StatusStorage.has_status?(:player, id, :sc_changeundead)
      end

      assert_received {:"$gen_cast", {:unit, {:apply_damage, 1, _, %{skill_id: unquote(id)}}}}
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
    end
  end

  defp cast(mob, skill, level, target) do
    row = build(:mob_skill_row, skill_id: skill, level: level, target: target)
    assert :ok = Executor.execute(mob, row)
  end

  defp player(id, x, y, hp) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Magic#{id}",
        class: 0,
        base_level: 1,
        hp: hp,
        sp: 100,
        last_map: "prontera",
        last_x: x,
        last_y: y
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
    player
  end
end
