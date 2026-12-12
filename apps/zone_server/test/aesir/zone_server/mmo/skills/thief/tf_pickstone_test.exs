defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfPickstoneTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfPickstone
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster %PlayerState{
    character_id: 1000,
    map_name: "prontera",
    x: 10,
    y: 10,
    inventory: %{},
    stats: %{},
    pending_inventory_notify: []
  }

  test "SP cost and cast timing split by mode" do
    assert {:ok, definition} = Catalog.by_id(151)
    assert definition.max_level == 1
    assert definition.target_type == :self
    assert TfPickstone.definition(:renewal).sp_cost == [2]
    assert TfPickstone.definition(:renewal).fixed_cast_time == [500]
    assert TfPickstone.definition(:renewal).cast_time == []
    assert TfPickstone.definition(:pre_renewal).sp_cost == [3]
    assert TfPickstone.definition(:pre_renewal).fixed_cast_time == []
    assert TfPickstone.definition(:pre_renewal).cast_time == [500]
  end

  test "cast/4 grants 1x Stone (id 7049) and stages the change for client notify" do
    {:ok, definition} = Catalog.by_id(151)
    item_def = %{id: 7049, weight: 10}
    new_inventory = %{0 => %{nameid: 7049, amount: 1}}
    change = {:added, 0, %{nameid: 7049, amount: 1}}

    expect(ItemManagement, :get_item_by_id, fn 7049 -> {:ok, item_def} end)

    expect(InventoryOps, :add, fn 1000, _inventory, _stats, ^item_def, 1 ->
      {:ok, new_inventory, change}
    end)

    assert {:ok, updated} = TfPickstone.cast(@caster, :self, 1, definition)
    assert updated.inventory == new_inventory
    assert updated.pending_inventory_notify == [change]
  end

  test "keeps the cast when the stone cannot be added" do
    {:ok, definition} = Catalog.by_id(151)
    item_def = %{id: 7049, weight: 10}

    expect(ItemManagement, :get_item_by_id, fn 7049 -> {:ok, item_def} end)

    expect(InventoryOps, :add, fn 1000, _inventory, _stats, ^item_def, 1 ->
      {:error, :overweight}
    end)

    assert {:ok, updated} = TfPickstone.cast(@caster, :self, 1, definition)
    assert updated.inventory == @caster.inventory
    assert updated.pending_item_add_failures == [:overweight]
  end
end
