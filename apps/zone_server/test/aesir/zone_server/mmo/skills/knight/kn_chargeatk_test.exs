defmodule Aesir.ZoneServer.Mmo.Skills.Knight.KnChargeatkTest do
  use ExUnit.Case, async: false

  import Mimic

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnChargeatk
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @target_id 6001

  setup :verify_on_exit!

  setup do
    Mimic.copy(Cell)
    Mimic.copy(Combat)
    Mimic.copy(SpatialIndex)
    Mimic.copy(UnitRegistry)
    :ok
  end

  defp caster(x, y, equipment \\ %{}) do
    %PlayerState{
      character_id: 4000,
      map_name: "prontera",
      x: x,
      y: y,
      stats: %Stats{modifiers: %Modifiers{equipment: equipment}}
    }
  end

  defp stub_target_at(x, y) do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    stub(SpatialIndex, :get_unit_position, fn :mob, @target_id -> {:ok, {x, y, "prontera"}} end)
  end

  defp stub_clear_terrain do
    stub(Cell, :blocks_projectiles?, fn "prontera", _x, _y -> false end)
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)
    stub(Cell, :step_traversable?, fn "prontera", _prev, _cell -> true end)
  end

  defp expect_recording_strike do
    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      send(self(), {:strike, opts})
      :ok
    end)

    reject(&Combat.knockback/5)
  end

  defp stub_strike_guard do
    stub(Combat, :execute_skill_attack, fn _caster, _target_id, _opts ->
      send(self(), :struck)
      :ok
    end)
  end

  test "declares Charge Attack id, cost, range and knockback" do
    {:ok, definition} = Catalog.by_id(1001)

    assert definition.max_level == 1
    assert definition.target_type == :target_enemy
    assert definition.range == 14
    assert definition.sp_cost == [40]
    assert KnChargeatk.definition(:renewal).knockback == 2
    assert KnChargeatk.definition(:renewal).cooldown == [500]
    assert KnChargeatk.definition(:renewal).cast_time == []
    assert KnChargeatk.definition(:pre_renewal).knockback == 0
    assert KnChargeatk.definition(:pre_renewal).cooldown == []
    assert KnChargeatk.definition(:pre_renewal).cast_time == [500]
  end

  test "classic damage and push grow with the distance charged" do
    assert KnChargeatk.classic_ratio(1) == 100
    assert KnChargeatk.classic_ratio(3) == 100
    assert KnChargeatk.classic_ratio(4) == 200
    assert KnChargeatk.classic_ratio(7) == 300
    assert KnChargeatk.classic_ratio(14) == 500
  end

  test "the classic charge distance is the straight-line distance, truncated" do
    assert KnChargeatk.charge_distance(10, 10) == 14
    assert KnChargeatk.charge_distance(3, 0) == 3
  end

  @tag game_mode: :pre_renewal
  test "classic cast time grows by its own length per three cells beyond the first, up to three times" do
    for {target_x, expected} <- [
          {100, 500},
          {103, 500},
          {104, 1_000},
          {106, 1_000},
          {107, 1_500},
          {114, 1_500}
        ] do
      stub_target_at(target_x, 100)

      assert KnChargeatk.scale_cast_time(caster(100, 100), {:unit, @target_id}, 1, 500) ==
               expected
    end
  end

  @tag game_mode: :renewal
  test "renewal keeps the cast time whatever the distance" do
    stub_target_at(110, 100)
    assert KnChargeatk.scale_cast_time(caster(100, 100), {:unit, @target_id}, 1, 500) == 500
  end

  @tag game_mode: :renewal
  test "ordinary executor :ok preserves the prepared caster movement" do
    stub_clear_terrain()
    stub_target_at(15, 10)
    expect_recording_strike()

    {:ok, definition} = Catalog.by_id(1001)
    caster = caster(5, 10, %{{:add_skill_blow, 1001} => 2})

    assert {:ok, updated} = KnChargeatk.cast(caster, {:unit, @target_id}, 1, definition)

    assert %ForcedMovement{map_name: "prontera", x: 14, y: 10} = updated.pending_forced_movement

    assert_received {:strike, opts}
    assert caster.stats.modifiers.equipment[{:add_skill_blow, 1001}] == 2
    assert opts[:skill_ratio] == 700
    assert opts[:skip_range] == true
    assert opts[:base_distance] == 2
    assert opts[:origin] == {14, 10}
    assert opts[:native_target_types] == [:player, :mob]
  end

  test "charges along a clear diagonal line and lands adjacent to the target" do
    stub_clear_terrain()
    stub_target_at(15, 15)
    expect_recording_strike()

    {:ok, definition} = Catalog.by_id(1001)

    assert {:ok, updated} = KnChargeatk.cast(caster(5, 5), {:unit, @target_id}, 1, definition)

    assert %ForcedMovement{map_name: "prontera", x: 14, y: 14} = updated.pending_forced_movement

    assert_received {:strike, opts}
    assert opts[:origin] == {14, 14}
  end

  test "lands and pushes along the target's eight-way sector toward the caster" do
    stub_clear_terrain()
    {:ok, definition} = Catalog.by_id(1001)

    for {target, landing} <- [{{16, 11}, {15, 11}}, {{10, 10}, {11, 10}}] do
      {tx, ty} = target
      stub_target_at(tx, ty)
      expect_recording_strike()

      assert {:ok, updated} =
               KnChargeatk.cast(caster(10, 10), {:unit, @target_id}, 1, definition)

      assert {updated.pending_forced_movement.x, updated.pending_forced_movement.y} == landing
      assert_received {:strike, opts}
      assert opts[:origin] == landing
    end
  end

  test "an ordinary attack validation error returns without caster movement" do
    stub_clear_terrain()
    stub_target_at(15, 10)

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      assert opts[:origin] == {14, 10}
      {:error, :invalid_target}
    end)

    {:ok, definition} = Catalog.by_id(1001)

    assert {:error, :invalid_target} =
             KnChargeatk.cast(caster(5, 10), {:unit, @target_id}, 1, definition)
  end

  test "Charge around a wall is allowed" do
    stub_clear_terrain()

    stub(Cell, :traversable?, fn
      "prontera", 10, 10 -> false
      "prontera", _x, _y -> true
    end)

    stub_target_at(15, 10)
    expect_recording_strike()

    {:ok, definition} = Catalog.by_id(1001)

    assert {:ok, updated} = KnChargeatk.cast(caster(5, 10), {:unit, @target_id}, 1, definition)

    assert %ForcedMovement{map_name: "prontera", x: 14, y: 10} = updated.pending_forced_movement
    assert_received {:strike, opts}
    assert opts[:origin] == {14, 10}
  end

  test "Charge on a castle or a battleground strikes but leaves the caster in place" do
    stub_clear_terrain()
    stub_target_at(15, 10)
    {:ok, definition} = Catalog.by_id(1001)

    for siege_flag <- [:gvg_castle, :battleground] do
      stub(MapFlags, :get, fn "prontera", flag -> flag == siege_flag end)
      stub(MapFlags, :gvg2?, fn "prontera" -> siege_flag == :gvg_castle end)
      expect_recording_strike()

      assert {:ok, updated} =
               KnChargeatk.cast(caster(5, 10), {:unit, @target_id}, 1, definition)

      assert updated.pending_forced_movement == nil
      assert_received {:strike, opts}
      assert opts[:origin] == {14, 10}
    end
  end

  test "a cell wall on the line still moves the Knight but skips the strike" do
    stub_clear_terrain()

    stub(Cell, :blocks_projectiles?, fn
      "prontera", 10, 10 -> true
      "prontera", _x, _y -> false
    end)

    stub_target_at(15, 10)
    stub_strike_guard()

    {:ok, definition} = Catalog.by_id(1001)

    assert :ok = KnChargeatk.validate(caster(5, 10), {:unit, @target_id}, 1, definition)

    assert {:ok, updated} =
             KnChargeatk.cast(caster(5, 10), {:unit, @target_id}, 1, definition)

    assert %ForcedMovement{map_name: "prontera", x: 14, y: 10} = updated.pending_forced_movement
    refute_received :struck
  end

  test "an unreachable landing cell leaves the caster in place but still strikes" do
    stub_clear_terrain()

    stub(Cell, :traversable?, fn
      "prontera", 14, 10 -> false
      "prontera", _x, _y -> true
    end)

    stub_target_at(15, 10)
    expect_recording_strike()

    {:ok, definition} = Catalog.by_id(1001)

    assert {:ok, updated} = KnChargeatk.cast(caster(5, 10), {:unit, @target_id}, 1, definition)

    assert updated.pending_forced_movement == nil
    assert_received {:strike, opts}
    assert opts[:origin] == {14, 10}
  end
end
