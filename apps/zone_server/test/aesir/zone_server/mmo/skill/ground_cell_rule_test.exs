defmodule Aesir.ZoneServer.Mmo.Skill.GroundCellRuleTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoBodyrelocation
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "ground range accepts walls and cliffs but not a cell behind a wall" do
    map =
      MapData.new("ground_rule", 20, 20)
      |> MapData.set_cell(6, 5, GatType.wall())
      |> MapData.set_cell(5, 10, GatType.wall())
      |> MapData.set_cell(4, 5, GatType.cliff())

    :ets.insert(EtsTable.table_for(:map_cache), {"ground_rule", map})
    caster = %PlayerState{map_name: "ground_rule", x: 5, y: 5}
    definition = MoBodyrelocation.definition()

    assert :ok = CastConditions.check_use_range(caster, {:ground, 6, 5}, definition, 1, [])
    assert :ok = CastConditions.check_use_range(caster, {:ground, 5, 10}, definition, 1, [])

    assert {:error, :out_of_range} =
             CastConditions.check_use_range(caster, {:ground, 7, 5}, definition, 1, [])

    assert :ok = CastConditions.check_use_range(caster, {:ground, 4, 5}, definition, 1, [])
  end

  test "Snap pays for a wall destination without moving" do
    map = MapData.new("prontera", 20, 20) |> MapData.set_cell(10, 12, GatType.wall())
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    {spheres, _} = SpiritSpheres.summon(SpiritSpheres.new(), 60_000, 5)

    caster =
      build(:player_state,
        x: 10,
        y: 10,
        spirit_spheres: spheres,
        stats: %{progression: %{learned_skills: %{264 => 1}}}
      )

    assert {:ok, updated} = Interpreter.cast(caster, 264, 1, {:ground, 10, 12})
    assert updated.stats.current_state.sp == 86
    assert SpiritSpheres.count(updated.spirit_spheres) == 0
    assert {updated.x, updated.y} == {10, 10}
    assert updated.pending_forced_movement == nil
  end

  test "Fire Wall pays and places only its walkable cells" do
    map = MapData.new("prontera", 20, 20) |> MapData.set_cell(10, 12, GatType.wall())
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})

    caster =
      build(:player_state, x: 10, y: 10, stats: %{progression: %{learned_skills: %{18 => 1}}})

    test_pid = self()

    stub(Manager, :register, fn group ->
      send(test_pid, {:placed, group.cells})
      :ok
    end)

    assert {:ok, updated} = Interpreter.cast(caster, 18, 1, {:ground, 10, 12})
    assert updated.stats.current_state.sp == 60
    assert_received {:placed, cells}
    assert Enum.sort(cells) == [{9, 12}, {11, 12}]
  end
end
