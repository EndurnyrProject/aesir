defmodule Aesir.ZoneServer.Mmo.ItemManagement.EligibilityTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.Eligibility
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Unit.Inventory

  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "invalid identity never becomes unrestricted access" do
    item = build(:item_definition)

    for context <- [
          %{},
          %{job_id: 1, base_level: 0, sex: "M"},
          %{job_id: 99_999, base_level: 1, sex: "M"},
          %{job_id: 1, base_level: 1, sex: "X"}
        ] do
      assert {:error, :invalid_identity} = Eligibility.check(item, context, :renewal)
    end
  end

  test "admits an item when level, gender, family, and class all match" do
    item =
      build(:item_definition,
        jobs: [:swordman],
        classes: [:normal],
        gender: :male,
        equip_level_min: 10,
        equip_level_max: 50
      )

    assert :ok =
             Eligibility.check(
               item,
               %{job_id: job_id(:swordman), base_level: 25, sex: "M"},
               :renewal
             )
  end

  test "reports each restriction independently" do
    swordman = %{job_id: job_id(:swordman), base_level: 25, sex: "M"}

    assert {:error, :level_restricted} =
             Eligibility.check(build(:item_definition, equip_level_min: 30), swordman, :renewal)

    assert {:error, :level_restricted} =
             Eligibility.check(build(:item_definition, equip_level_max: 20), swordman, :renewal)

    assert {:error, :gender_restricted} =
             Eligibility.check(build(:item_definition, gender: :female), swordman, :renewal)

    assert {:error, :job_restricted} =
             Eligibility.check(build(:item_definition, jobs: [:mage]), swordman, :renewal)

    assert {:error, :class_restricted} =
             Eligibility.check(build(:item_definition, classes: [:upper]), swordman, :renewal)
  end

  test "checks restrictions in level, gender, family, then class order" do
    item =
      build(:item_definition,
        equip_level_min: 99,
        gender: :female,
        jobs: [:mage],
        classes: [:upper]
      )

    context = %{job_id: job_id(:swordman), base_level: 1, sex: "M"}
    assert {:error, :level_restricted} = Eligibility.check(item, context, :renewal)
  end

  test "explicit empty jobs and classes deny while :all allows every family" do
    context = %{job_id: job_id(:swordman), base_level: 1, sex: "M"}

    assert {:error, :job_restricted} =
             Eligibility.check(build(:item_definition, jobs: []), context, :renewal)

    assert {:error, :class_restricted} =
             Eligibility.check(
               build(:item_definition, jobs: :all, classes: []),
               context,
               :renewal
             )

    assert :ok = Eligibility.check(build(:item_definition, jobs: :all), context, :renewal)
  end

  test "the Super Novice link opens regular head slots at base level 90" do
    context = %{job_id: job_id(:super_novice), base_level: 90, sex: "M", super_novice_link?: true}

    for slot <- [:head_top, :head_mid, :head_low],
        bounds <- [[equip_level_min: 91], [equip_level_max: 88]] do
      helm =
        build(
          :item_definition,
          [type: :armor, locations: [slot], jobs: [:mage], classes: [:upper], gender: :female] ++
            bounds
        )

      assert :ok = Eligibility.check(helm, context, :renewal)

      assert {:error, :level_restricted} =
               Eligibility.check(helm, %{context | base_level: 89}, :renewal)

      assert {:error, :invalid_identity} =
               Eligibility.check(helm, %{context | job_id: 99_999}, :renewal)
    end
  end

  test "the Super Novice link opens only the permitted level four hand weapons at base level 96" do
    context = %{job_id: job_id(:super_novice), base_level: 96, sex: "M", super_novice_link?: true}

    for {subtype, slot} <- [
          dagger: :right_hand,
          one_handed_sword: :right_hand,
          one_handed_axe: :right_hand,
          two_handed_axe: :both_hand,
          mace: :right_hand,
          staff: :right_hand,
          two_handed_staff: :both_hand
        ] do
      weapon =
        build(:item_definition,
          type: :weapon,
          subtype: subtype,
          locations: [slot],
          weapon_level: 4,
          jobs: [:mage]
        )

      assert :ok = Eligibility.check(weapon, context, :renewal)

      assert {:error, :job_restricted} =
               Eligibility.check(weapon, %{context | base_level: 95}, :renewal)
    end

    for {type, subtype, slot, level} <- [
          {:weapon, :dagger, :right_hand, 3},
          {:weapon, :two_handed_mace, :both_hand, 4},
          {:weapon, :bow, :both_hand, 4},
          {:weapon, :dagger, :shadow_weapon, 4},
          {:armor, nil, :armor, nil},
          {:armor, nil, :costume_head_top, nil}
        ] do
      item =
        build(:item_definition,
          type: type,
          subtype: subtype,
          locations: [slot],
          weapon_level: level,
          jobs: [:mage]
        )

      assert {:error, :job_restricted} = Eligibility.check(item, context, :renewal)
    end
  end

  describe "ineligible_equipment/3" do
    test "returns sorted indices for permission failures only" do
      definitions = %{
        10 => build(:item_definition),
        11 => build(:item_definition, jobs: [:mage]),
        12 => build(:item_definition, classes: [:upper]),
        13 => build(:item_definition, gender: :female),
        14 => build(:item_definition, equip_level_min: 99)
      }

      stub(ItemManagement, :get_item_by_id, fn id -> {:ok, Map.fetch!(definitions, id)} end)

      inventory = %{
        10 => inventory_item(10, 1),
        8 => inventory_item(14, 1),
        6 => inventory_item(13, 1),
        4 => inventory_item(12, 1),
        2 => inventory_item(11, 1),
        0 => inventory_item(11, 0)
      }

      context = %{job_id: job_id(:swordman), base_level: 50, sex: "M"}
      assert {:ok, [2, 4, 6, 8]} = Inventory.ineligible_equipment(inventory, context, :renewal)
    end

    test "validates identity even for an empty inventory" do
      reject(&ItemManagement.get_item_by_id/1)

      assert {:error, :invalid_identity} =
               Inventory.ineligible_equipment(
                 %{},
                 %{job_id: 1, base_level: 1, sex: "X"},
                 :renewal
               )
    end

    test "aborts when equipped item definition is missing" do
      stub(ItemManagement, :get_item_by_id, fn 999 -> {:error, :not_found} end)
      inventory = %{3 => inventory_item(999, 1)}
      context = %{job_id: job_id(:swordman), base_level: 50, sex: "M"}

      assert {:error, {:missing_definition, 999}} =
               Inventory.ineligible_equipment(inventory, context, :renewal)
    end
  end

  defp inventory_item(nameid, equip), do: %InventoryItem{nameid: nameid, amount: 1, equip: equip}

  defp job_id(name) do
    {:ok, id} = AvailableJobs.job_name_to_id(name)
    id
  end
end
