defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.EsStatusTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.AtkPercent
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Stats, as: MobStats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @eswoo 470
  @eske 471
  @eska 472

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    :ok
  end

  test "Eswoo slows even a status-immune monster, for a fifth of the usual time" do
    caster = player()

    for {modes, duration} <- [{[], 7_000}, {[:status_immune], 1_400}] do
      mob = mob(caster, modes: modes)
      assert {:ok, paid} = cast(caster, @eswoo, 7, mob)
      assert paid.stats.current_state.sp == 485
      assert %{val1: 7} = held(:mob, mob.instance_id, :sc_swoo, duration)
      assert %{movement_speed: 300} = ModifierCalculator.get_all_modifiers(:mob, mob.instance_id)
      assert recalculate(mob).speed == 800
      assert_received %SkillEffect{skill_id: @eswoo, result: 1}
      refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
    end
  end

  test "Eske raises attack percent, cuts both defenses and opens Esma Ready" do
    caster = player()
    mob = mob(caster, def: 17)
    assert {:ok, paid} = cast(caster, @eske, 1, mob)
    assert paid.stats.current_state.sp == if(GameMode.mode() == :renewal, do: 455, else: 445)
    assert %{val1: 1} = held(:mob, mob.instance_id, :sc_ske, 10_000)
    assert %{val1: 1} = held(:player, caster.character_id, :sc_sma, 3_000)

    assert AtkPercent.percent(
             :mob,
             nil,
             ModifierCalculator.get_battle_modifiers(:mob, mob.instance_id)
           ) == 400

    assert %{def: 8, def2: soft} = recalculate(mob)
    assert soft == if(GameMode.mode() == :renewal, do: 3, else: 5)
    assert_received %SkillEffect{skill_id: @eske, result: 1}
  end

  test "Eska fixes soft magic defense and adds flat soft defense only in renewal" do
    caster = player()
    mob = mob(caster, [])
    assert {:ok, paid} = cast(caster, @eska, 3, mob)
    assert paid.stats.current_state.sp == 440
    assert %{val1: 3} = held(:mob, mob.instance_id, :sc_ska, 30_000)
    assert %{def2: soft, mdef2: 90} = recalculate(mob)
    assert soft == if(GameMode.mode() == :renewal, do: 85, else: 10)
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "repeats stun the caster with duration defense and end Eswoo, never Eska" do
    stub(Resistance, :roll_rate, fn _rate -> false end)

    for skill <- [@eswoo, @eska] do
      caster = player()
      mob = mob(caster, [])
      assert {:ok, _paid} = cast(caster, @eswoo, 7, mob)
      if skill == @eska, do: assert({:ok, _paid} = cast(caster, @eska, 3, mob))
      eska = StatusStorage.get_status(:mob, mob.instance_id, :sc_ska)

      assert {:failed, paid, :skill_failed} = cast(caster, skill, 2, mob)
      assert paid.stats.current_state.sp == if(skill == @eswoo, do: 435, else: 420)
      duration = if GameMode.mode() == :renewal, do: 6_500, else: 5_950
      assert %{val1: 2} = held(:player, caster.character_id, :sc_stun, duration)
      refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_swoo)
      assert StatusStorage.get_status(:mob, mob.instance_id, :sc_ska) == eska
    end
  end

  test "Eske and Eska on the Emperium refuse silently before payment" do
    caster = player()
    emperium = mob(caster, id: 1_288)

    for skill <- [@eske, @eska] do
      assert {:error, {:not_ok, :silent}} = cast(caster, skill, 3, emperium)
      refute_received %SkillEffect{skill_id: ^skill}
    end

    refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
  end

  test "an enemy player triggers the half-second monster-only refusal and no Esma Ready" do
    caster = player()
    enemy = player()
    :ok = MapFlags.set_runtime(caster.map_name, :pvp, true)

    assert {:failed, paid, :skill_failed} =
             Interpreter.cast(caster, @eske, 3, {:unit, {:player, enemy.character_id}})

    assert paid.stats.current_state.sp == 485
    assert %{val1: 3} = held(:player, caster.character_id, :sc_stun, 500)
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
    refute StatusStorage.has_status?(:player, enemy.character_id, :sc_ske)
    refute_received %SkillEffect{skill_id: @eske}
  end

  test "a monster can put Eswoo and Eska on a player" do
    target = player()
    caster = %{mob(target, []) | target_ref: {:player, target.character_id}}

    for {skill, status, duration} <- [{@eswoo, :sc_swoo, 1_000}, {@eska, :sc_ska, 10_000}] do
      row = build(:mob_skill_row, skill_id: skill, level: 1, target: :target)
      assert :ok = Executor.execute(caster, row)
      assert %{source_type: :mob} = held(:player, target.character_id, status, duration)
    end

    assert :ok =
             StatusInterpreter.apply_status(:player, target.character_id, :sc_mdefset,
               val1: 19,
               duration: 10_000
             )

    stats = Calculator.calculate_stats(target.stats, target.character_id)
    assert DamageInputs.status_window_magic_defense(stats) == {19, 90}
  end

  defp recalculate(mob) do
    entries = StatusStorage.get_unit_statuses(:mob, mob.instance_id)
    MobStats.recalculate(mob, entries, ["Def", "Def2", "Mdef2", "Speed"])
  end

  defp cast(caster, skill, level, mob),
    do: Interpreter.cast(caster, skill, level, {:unit, {:mob, mob.instance_id}})

  defp held(type, id, status, duration) do
    assert %{started_at: start, expires_at: expiry} =
             entry = StatusStorage.get_status(type, id, status)

    assert expiry - start == duration
    entry
  end

  defp mob(caster, attrs) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition(Keyword.merge([hp: 100_000], attrs)),
        x: caster.x + 1,
        y: caster.y,
        map_name: caster.map_name
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp player do
    player =
      build(:player_state,
        stats: %{
          progression: %{
            job_id: 4049,
            base_level: 90,
            job_level: 1,
            learned_skills: %{@eswoo => 7, @eske => 3, @eska => 3}
          },
          base_stats: %{vit: 40, luk: 5}
        }
      )

    stats = Calculator.calculate_stats(player.stats, player.character_id)
    player = %{player | stats: stats}
    player = put_in(player.stats.current_state.sp, 500)
    player = put_in(player.stats.derived_stats.max_sp, 500)
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
