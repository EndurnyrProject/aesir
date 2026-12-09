defmodule Aesir.ZoneServer.Mmo.Skills.Archer.AcShowerTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Archer.AcShower
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers

  setup :set_mimic_from_context
  setup :verify_on_exit!

  defp caster(equipment \\ %{}) do
    %PlayerState{
      character_id: 1_000,
      stats: %Stats{modifiers: %Modifiers{equipment: equipment}}
    }
  end

  defp definition do
    {:ok, definition} = Catalog.by_name(:ac_shower)
    definition
  end

  test "skill_ratio/2 is stronger in renewal and weaker pre-renewal at every level" do
    assert AcShower.skill_ratio(:renewal, 1) == 160
    assert AcShower.skill_ratio(:renewal, 10) == 250
    assert AcShower.skill_ratio(:pre_renewal, 1) == 80
    assert AcShower.skill_ratio(:pre_renewal, 10) == 125
  end

  test "splash_radius/2 widens at level six in renewal but is always wide pre-renewal" do
    assert AcShower.splash_radius(:renewal, 1) == 1
    assert AcShower.splash_radius(:renewal, 5) == 1
    assert AcShower.splash_radius(:renewal, 6) == 2
    assert AcShower.splash_radius(:renewal, 10) == 2
    assert AcShower.splash_radius(:pre_renewal, 1) == 2
    assert AcShower.splash_radius(:pre_renewal, 10) == 2
  end

  test "the caster is locked for a tenth of a second after the cast only in renewal" do
    assert AcShower.definition(:renewal).after_cast_delay == List.duplicate(100, 10)
    assert AcShower.definition(:pre_renewal).after_cast_delay == []
  end

  test "the skill is bow-only in both modes" do
    assert AcShower.definition(:renewal).require_weapon == [:bow]
    assert AcShower.definition(:pre_renewal).require_weapon == [:bow]
  end

  @tag game_mode: :renewal
  test "level five rains on the chosen cell, hitting traps, with mob-native and equipment blow" do
    caster = caster(%{{:add_skill_blow, 47} => 3})

    expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 1, opts ->
      assert caster.stats.modifiers.equipment[{:add_skill_blow, 47}] == 3
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 5
      assert opts[:skill_ratio] == 200
      assert opts[:skip_crit] == true
      assert opts[:base_distance] == 2
      assert opts[:origin] == {15, 25}
      refute Keyword.has_key?(opts, :native_target_types)
      assert opts[:target_skill_units]
      [101, 102]
    end)

    reject(&Combat.knockback/5)

    assert {:ok, ^caster} = AcShower.cast(caster, {:ground, 15, 25}, 5, definition())
  end

  @tag game_mode: :pre_renewal
  test "level five splashes the wide radius at the classic ratio" do
    caster = caster(%{{:add_skill_blow, 47} => 3})

    expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 5
      assert opts[:skill_ratio] == 100
      assert opts[:skip_crit] == true
      assert opts[:base_distance] == 2
      assert opts[:origin] == {15, 25}
      refute Keyword.has_key?(opts, :native_target_types)
      [101, 102]
    end)

    reject(&Combat.knockback/5)

    assert {:ok, ^caster} = AcShower.cast(caster, {:ground, 15, 25}, 5, definition())
  end

  test "cast/4 at level >= 6 splashes radius 2" do
    caster = caster()

    expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
      assert opts[:base_distance] == 2
      []
    end)

    reject(&Combat.knockback/5)

    assert {:ok, ^caster} = AcShower.cast(caster, {:ground, 15, 25}, 6, definition())
  end
end
