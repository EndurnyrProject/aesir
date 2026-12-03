defmodule Aesir.ZoneServer.Mmo.ItemManagement.ItemGroupsTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.Entry
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.Group
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.Loader

  @group_yaml """
  - key: test_group
    subgroups:
      - algorithm: random
        number: 2
        entries:
          - item_id: 12345
            rate: 10
            amount: 3
            identify: true
            duration: 60
            bound: account
            unique_id: true
            refine_minimum: 4
            refine_maximum: 7
            grade_minimum: 1
            grade_maximum: 3
            named: true
            announced: true
  """

  setup context do
    :persistent_term.erase(ItemGroups)
    on_exit(fn -> :persistent_term.erase(ItemGroups) end)
    Aesir.ZoneServer.DbTestSetup.configure_root(context, "item_groups")
  end

  @tag game_mode: :renewal
  test "Renewal keeps ORE pooled, GiftBox subgroup 6, and Old Ore Box" do
    assert {:ok, %Group{key: :ore, subgroups: [subgroup]}} = ItemGroups.fetch(:ore)
    assert subgroup.number == 1
    assert subgroup.algorithm == :shared_pool
    assert Enum.any?(subgroup.entries, &(&1.item_id == 1002 and &1.rate == 30))

    assert {:ok, %Group{subgroups: [%{number: 6, algorithm: :random}]}} =
             ItemGroups.fetch(:giftbox)

    assert {:ok, %Group{key: :old_ore_box}} = ItemGroups.fetch(:old_ore_box)
    assert :error = ItemGroups.fetch(:does_not_exist)
  end

  @tag game_mode: :pre_renewal
  test "pre-renewal keeps ORE random, GiftBox subgroup 1, and omits Old Ore Box" do
    assert {:ok, %Group{key: :ore, subgroups: [subgroup]}} = ItemGroups.fetch(:ore)
    assert subgroup.number == 1
    assert subgroup.algorithm == :random
    assert Enum.any?(subgroup.entries, &(&1.item_id == 1002 and &1.rate == 30))

    assert {:ok, %Group{subgroups: [%{number: 1, algorithm: :random}]}} =
             ItemGroups.fetch(:giftbox)

    assert :error = ItemGroups.fetch(:old_ore_box)
    assert :error = ItemGroups.fetch(:does_not_exist)
  end

  test "a numeric group id resolves the reference group of that id" do
    assert {:ok, %Group{key: :bluebox}} = ItemGroups.fetch(1)
    assert {:ok, %Group{key: :ore}} = ItemGroups.fetch(17)
    assert :error = ItemGroups.fetch(0)
    assert :error = ItemGroups.fetch(-1)
  end

  test "reload replaces the persistent catalog" do
    :persistent_term.put(ItemGroups, %{})
    assert :error = ItemGroups.fetch(:ore)

    assert :ok = ItemGroups.reload()
    assert {:ok, %Group{key: :ore}} = ItemGroups.fetch(:ore)
  end

  @tag :tmp_dir
  test "loader maps every supported entry attribute and defaults", %{tmp_dir: dir} do
    write_yaml(dir, @group_yaml)

    assert %{
             test_group: %Group{
               subgroups: [
                 %{
                   entries: [
                     %Entry{
                       item_id: 12_345,
                       rate: 10,
                       amount: 3,
                       identify?: true,
                       duration_min: 60,
                       bound: :account,
                       unique_id?: true,
                       refine_min: 4,
                       refine_max: 7,
                       grade_min: 1,
                       grade_max: 3,
                       named?: true,
                       announced?: true
                     }
                   ]
                 }
               ]
             }
           } = Loader.load()

    write_yaml(dir, """
    - key: defaults
      subgroups:
        - algorithm: all
          number: 0
          entries:
            - item_id: 501
    """)

    File.rm_rf!(Path.join(dir, ".cache"))

    assert %{defaults: %Group{subgroups: [%{entries: [%Entry{} = entry]}]}} = Loader.load()
    assert entry.rate == 0
    assert entry.amount == 1
    refute entry.identify?
    assert entry.duration_min == 0
  end

  defp write_yaml(dir, contents), do: File.write!(Path.join(dir, "item_groups.yml"), contents)
end
