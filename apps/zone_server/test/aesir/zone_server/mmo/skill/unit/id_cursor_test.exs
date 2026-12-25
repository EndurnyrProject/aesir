defmodule Aesir.ZoneServer.Mmo.Skill.Unit.IdCursorTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cells
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Id
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.WaterBall
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "continues from the previous visible group after its cell is removed" do
    first_group = build(:skill_unit_group, map_name: "prontera", cells: [{10, 10}])
    next_group = build(:skill_unit_group, map_name: "prontera", cells: [{11, 10}])

    assert {:ok, [first_cell]} = Cells.materialize_visible(first_group, [])
    assert :ok = Cells.remove(first_cell)
    assert {:ok, [next_cell]} = Cells.materialize_visible(next_group, [])

    assert next_cell.cell_id == first_cell.cell_id + 1
    assert next_cell.group_id == next_group.group_id
  end

  test "shares the cursor with Water Ball and skips occupied IDs after wrapping" do
    first = Id.first()
    last = Id.last()
    assert {:ok, _id} = Id.allocate(start: last - 1)

    sequence =
      build(:skill_unit_group, map_name: "prontera", caster_type: :mob, visibility: :none)

    assert {:ok, ^sequence} = WaterBall.register_sequence(sequence, [{10, 10}])
    assert [%Cell{cell_id: ^last}] = Storage.get_cells_by_group(sequence.group_id)

    occupied =
      build(:skill_unit_cell,
        cell_id: first,
        group_id: sequence.group_id,
        map_name: "prontera",
        x: 11,
        y: 10
      )

    assert :ok = Storage.insert_cell(occupied)
    assert :ok = UnitRegistry.register_unit(:player, first + 1, __MODULE__, %{})

    group = build(:skill_unit_group, map_name: "prontera", cells: [{12, 10}])
    assert {:ok, [%Cell{cell_id: id}]} = Cells.materialize_visible(group, [])
    assert id == first + 2
  end
end
