defmodule Aesir.ZoneServer.Mmo.Skills.LordKnight.LkJointbeatTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.LordKnight.LkJointbeat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Jointbeat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok
  end

  test "choose_break preserves an existing neck break and otherwise chooses one of six" do
    :rand.seed(:exsss, {2, 3, 4})
    assert LkJointbeat.choose_break({:mob, 6_150}) in Jointbeat.breaks()

    :ok = StatusStorage.apply_status(:mob, 6_150, :sc_jointbeat, val2: Jointbeat.flag(:neck))
    assert LkJointbeat.choose_break({:mob, 6_150}) == Jointbeat.flag(:neck)
  end

  test "a new wound strikes for 150 percent at level ten; an existing neck for 300" do
    caster = spear_caster()
    {:ok, definition} = Catalog.by_name(:lk_jointbeat)

    stub(Combat, :resolve_combatant, fn 6_150 ->
      {:ok, build(:mob_combatant, unit_id: 6_150)}
    end)

    expect(Combat, :execute_skill_attack, 2, fn ^caster, 6_150, opts ->
      strike = Process.get(:jointbeat_strike, 0) + 1
      Process.put(:jointbeat_strike, strike)
      assert {:running, ratio} = opts[:skill_ratio]
      assert ratio.(100) == if(strike == 1, do: 150, else: 300)
      # (130 + 10 * 10 - 50), doubled on the neck
      assert ratio.(130) == if(strike == 1, do: 180, else: 360)
      assert opts[:skip_crit] == true
      assert opts[:skip_range] == true
      assert opts[:report_hit] == true
      {:ok, %{hit?: true, damage: 0}}
    end)

    :rand.seed(:exsss, {2, 3, 4})
    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 10, definition)
    :ok = StatusStorage.apply_status(:mob, 6_150, :sc_jointbeat, val2: Jointbeat.flag(:neck))
    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 10, definition)
  end

  @tag game_mode: :renewal
  test "Renewal's level five delay is 1000 ms" do
    assert {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    assert Enum.at(definition.after_cast_delay, 4) == 1_000
    assert Enum.at(definition.after_cast_delay, 9) == 1_000
  end

  @tag game_mode: :pre_renewal
  test "classic's level five delay is 800 ms while level ten is 1000 ms" do
    assert {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    assert Enum.at(definition.after_cast_delay, 4) == 800
    assert Enum.at(definition.after_cast_delay, 9) == 1_000
  end

  test "a forced landed hit wounds the target with the cast level and chosen break" do
    target =
      PlayerStateFixture.build(%{
        character_id: 6_150,
        stats: %{combat_stats: %CombatStats{}}
      })

    :ok = UnitRegistry.register_player(target, self())
    caster = spear_caster()
    {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    combatant = build(:player_combatant, unit_id: 6_150)
    combatant = %{combatant | base_stats: %{combatant.base_stats | str: 0}}
    stub(Combat, :resolve_combatant, fn 6_150 -> {:ok, combatant} end)

    stub(Combat, :execute_skill_attack, fn _caster, 6_150, _opts ->
      {:ok, %{hit?: true, damage: 1}}
    end)

    :rand.seed(:exsss, {2, 3, 4})
    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 10, definition)
    assert %{val1: 10, val2: break} = StatusStorage.get_status(:player, 6_150, :sc_jointbeat)
    assert break in Jointbeat.breaks()
  end

  test "a player's total STR reduces the wound chance" do
    target = PlayerStateFixture.build(%{character_id: 6_150, stats: %{}})
    target = put_in(target.stats.base_stats.str, 20)

    target =
      put_in(target.stats.modifiers, %{
        target.stats.modifiers
        | job_bonuses: %{str: 3},
          equipment: %{str: 5},
          status_effects: %{str: 7}
      })

    :ok = UnitRegistry.register_player(target, self())
    caster = spear_caster()
    {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    combatant = PlayerState.to_combatant(target)
    stub(Combat, :resolve_combatant, fn 6_150 -> {:ok, combatant} end)

    stub(Combat, :execute_skill_attack, fn _caster, 6_150, _opts ->
      {:ok, %{hit?: true, damage: 1}}
    end)

    expect(StatusInterpreter, :apply_status, fn :player, 6_150, :sc_jointbeat, params ->
      assert params[:success_rate] == 45.6
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 10, definition)
  end

  test "forwards a non-positive break chance" do
    caster = spear_caster()
    {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    combatant = build(:mob_combatant, unit_id: 6_150, str: 40)
    stub(Combat, :resolve_combatant, fn 6_150 -> {:ok, combatant} end)

    stub(Combat, :execute_skill_attack, fn _caster, 6_150, _opts ->
      {:ok, %{hit?: true, damage: 1}}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, 6_150, :sc_jointbeat, params ->
      assert params[:success_rate] == -0.8
      {:error, :resisted}
    end)

    :rand.seed(:exsss, {2, 3, 4})
    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 1, definition)
  end

  test "a connected strike with zero damage leaves an eligible target unwounded" do
    caster = spear_caster()
    {:ok, definition} = Catalog.by_name(:lk_jointbeat)
    combatant = build(:mob_combatant, unit_id: 6_150, str: 0)
    stub(Combat, :resolve_combatant, fn 6_150 -> {:ok, combatant} end)

    stub(Combat, :execute_skill_attack, fn _caster, 6_150, _opts ->
      {:ok, %{hit?: true, damage: 0}}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = LkJointbeat.cast(caster, {:unit, 6_150}, 10, definition)
  end

  test "a one-handed sword cannot cast Vital Strike but a spear can" do
    assert {:ok, definition} = Catalog.by_name(:lk_jointbeat)

    swordsman = %PlayerState{
      character_id: 5_150,
      stats: %Stats{equipment: %Equipment{right_hand: 1101}}
    }

    assert {:error, :wrong_weapon} =
             PlayerCaster.check_weapon(swordsman, definition)

    spearman = %{swordsman | stats: %Stats{equipment: %Equipment{right_hand: 1401}}}
    assert :ok = PlayerCaster.check_weapon(spearman, definition)
  end

  defp spear_caster do
    %PlayerState{character_id: 5_150, stats: %Stats{equipment: %Equipment{right_hand: 1401}}}
  end
end
