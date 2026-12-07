defmodule Aesir.ZoneServer.Mmo.Skills.Swordsman.SmBashTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmBash
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 2000
  @sword 1101
  @right_hand 2

  # Chance to stun is (bash_level - 5) * base_level * 10, out of 10_000.
  # base_level 1000 at bash level 6 yields 10_000 => a guaranteed roll.
  # base_level 0 yields 0 => the roll can never succeed.
  defp build_caster(learned_skills, base_level \\ 1000) do
    stats = %Stats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 10, int: 10, dex: 1, luk: 1},
      derived_stats: %DerivedStats{max_hp: 1000, max_sp: 100},
      progression: %PlayerProgression{
        base_level: base_level,
        job_level: 30,
        learned_skills: learned_skills
      },
      equipment:
        Stats.equipment_from_inventory([
          %InventoryItem{nameid: @sword, amount: 1, equip: @right_hand, identify: 1}
        ])
    }

    %PlayerState{character_id: 1000, stats: stats}
  end

  setup do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_name(:sm_bash)
    definition
  end

  test "cast/4 hits the target for 100% + 30% per level, without crit" do
    caster = build_caster(%{})

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 7
      assert opts[:skill_ratio] == 100 + 30 * 7
      assert opts[:skip_crit] == true
      assert opts[:skip_range] == true
      assert definition().range == 1
      assert opts[:notify_on_survive] == {self(), SmBash, {{:mob, @target_id}, 7}}
      :ok
    end)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 7, definition())
  end

  test "connected mob Bash dispatches ordinary damage without a learned Fatal Blow rider" do
    caster =
      %MobState{
        instance_id: 3000,
        mob_id: 1002,
        mob_data: Aesir.TestMob.definition(element: {:neutral, 1}, race: :formless, modes: []),
        spawn_ref: nil,
        map_name: "bash",
        x: 50,
        y: 50,
        hp: 100,
        sp: 10,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 10)

    expect(Combat, :execute_skill_attack, fn ^caster, {:homunculus, @target_id}, opts ->
      assert opts[:skill_ratio] == 280
      assert opts[:notify_on_survive] == {self(), SmBash, {{:homunculus, @target_id}, 6}}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} =
             SmBash.cast(caster, {:unit, {:homunculus, @target_id}}, 6, definition())

    assert :ok = SmBash.deferred({{:homunculus, @target_id}, 6}, caster)
  end

  test "the notice does not apply stun when SM_FATALBLOW is not learned" do
    caster = build_caster(%{})

    expect_notice(caster, {{:mob, @target_id}, 6})
    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = SmBash.deferred({{:mob, @target_id}, 6}, caster)
  end

  test "the notice never applies stun at level 5 even with SM_FATALBLOW learned" do
    caster = build_caster(%{145 => 1})

    expect_notice(caster, {{:mob, @target_id}, 5})
    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 5, definition())
    assert :ok = SmBash.deferred({{:mob, @target_id}, 5}, caster)
  end

  @tag game_mode: :renewal
  test "the notice applies sc_stun to a mob target at level 6 with SM_FATALBLOW and a 100 percent source chance" do
    caster = build_caster(%{145 => 1})

    expect_notice(caster, {{:mob, @target_id}, 6})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:duration] == 4_500
      assert params[:success_rate] == 100.0
      :ok
    end)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = SmBash.deferred({{:mob, @target_id}, 6}, caster)
  end

  test "Fatal Blow's stun carries Bash's level" do
    caster = build_caster(%{145 => 1})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:val1] == 8
      :ok
    end)

    assert :ok = SmBash.deferred({{:mob, @target_id}, 8}, caster)
  end

  @tag game_mode: :pre_renewal
  test "the notice applies the longer classic sc_stun at level 6 with SM_FATALBLOW" do
    caster = build_caster(%{145 => 1})

    expect_notice(caster, {{:mob, @target_id}, 6})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:duration] == 5_000
      assert params[:success_rate] == 100.0
      :ok
    end)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = SmBash.deferred({{:mob, @target_id}, 6}, caster)
  end

  test "the notice applies stun to a player target when the mob lookup misses" do
    caster = build_caster(%{145 => 1})

    expect_notice(caster, {{:player, @target_id}, 6})
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> false end)

    expect(StatusInterpreter, :apply_status, fn :player, @target_id, :sc_stun, _params ->
      :ok
    end)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = SmBash.deferred({{:player, @target_id}, 6}, caster)
  end

  test "the notice forwards the basis-point stun chance as a percentage" do
    caster = build_caster(%{145 => 1}, 99)

    expect_notice(caster, {{:mob, @target_id}, 6})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:success_rate] == 9.9
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = SmBash.deferred({{:mob, @target_id}, 6}, caster)
  end

  test "cast/4 returns {:ok, caster} without applying stun before the notice" do
    caster = build_caster(%{145 => 1})

    expect_notice(caster, {{:mob, @target_id}, 6})

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, 6, definition())
  end

  test "cast/4 propagates an attack error without applying riders" do
    caster = build_caster(%{145 => 1})

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), SmBash, {{:mob, @target_id}, 6}}
      {:error, :target_out_of_range}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :target_out_of_range} =
             SmBash.cast(caster, {:unit, @target_id}, 6, definition())
  end

  test "restricts casting to every weapon class except bows in both modes" do
    for mode <- [:renewal, :pre_renewal] do
      allowed = SmBash.definition(mode).require_weapon

      assert length(allowed) == 22
      refute :bow in allowed
    end
  end

  test "asks the combat layer for five percent more accuracy per level in both modes" do
    caster = build_caster(%{})

    for level <- [1, 5, 10] do
      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:hit_rate_bonus_pct] == 5 * level
        assert opts[:notify_on_survive] == {self(), SmBash, {{:mob, @target_id}, level}}
        :ok
      end)

      assert {:ok, ^caster} = SmBash.cast(caster, {:unit, @target_id}, level, definition())
    end
  end

  defp expect_notice(caster, payload) do
    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), SmBash, payload}
      :ok
    end)
  end
end
