defmodule Aesir.ZoneServer.Unit.Player.AppearanceTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  @gid 1001

  # Real equip.yml ids with known view values.
  @sword 1101
  @guard 2101
  @wedding_veil 2206
  @sunglasses 2201
  @flu_mask 2218
  @muffler 2501
  @muramasa 1173
  @goggle 2224
  @mr_smile 2278
  @munak_turban 2264
  @sandals 2401

  # Known views: wedding_veil => 44, sunglasses => 12, flu_mask => 8,
  # guard => 1, Muramasa's two-handed-sword class => 3, sword => 0.

  # EQP position bitmasks.
  @right_hand 2
  @left_hand 32
  @both_hand 34
  @head_top_pos 256
  @head_mid_pos 512
  @head_low_pos 1
  @garment_pos 4
  @shoes_pos 64
  @head_top_mid_pos 768
  @head_mid_low_pos 513
  @head_all_pos 769

  defp equipped(nameid, equip) do
    %InventoryItem{nameid: nameid, amount: 1, equip: equip, identify: 1}
  end

  describe "look_views/1" do
    test "weapon slot carries weapon_view in val and shield_view in val2" do
      equipment =
        Stats.equipment_from_inventory([
          equipped(@sword, @right_hand),
          equipped(@guard, @left_hand)
        ])

      views = Appearance.look_views(equipment)

      assert views.weapon == {2, 1}
      assert views.head_top == {0, 0}
      assert views.robe == {0, 0}
    end

    test "a headgear covering several slots shows only in its highest slot" do
      turban = Stats.equipment_from_inventory([equipped(@munak_turban, @head_all_pos)])
      smile = Stats.equipment_from_inventory([equipped(@mr_smile, @head_mid_low_pos)])

      goggle_and_mask =
        Stats.equipment_from_inventory([
          equipped(@goggle, @head_top_mid_pos),
          equipped(@flu_mask, @head_low_pos)
        ])

      assert %{head_top: {51, 0}, head_mid: {0, 0}, head_bottom: {0, 0}} =
               Appearance.look_views(turban)

      assert %{head_top: {0, 0}, head_mid: {65, 0}, head_bottom: {0, 0}} =
               Appearance.look_views(smile)

      assert %{head_top: {1, 0}, head_mid: {0, 0}, head_bottom: {8, 0}} =
               Appearance.look_views(goggle_and_mask)
    end

    test "shoes slot carries the worn shoes' item id" do
      equipment = Stats.equipment_from_inventory([equipped(@sandals, @shoes_pos)])

      assert Appearance.look_views(equipment).shoes == {@sandals, 0}
      assert Appearance.look_views(%Equipment{}).shoes == {0, 0}
    end
  end

  describe "diff/3" do
    test "emits a single head_top SpriteChange when only the head-top view changes" do
      old = %Equipment{}
      new = Stats.equipment_from_inventory([equipped(@wedding_veil, @head_top_pos)])

      assert [%SpriteChange{gid: @gid, type: type, val: 44, val2: 0}] =
               Appearance.diff(@gid, old, new)

      assert type == LookType.head_top()
    end

    test "returns an empty list when nothing changes" do
      equipment = Stats.equipment_from_inventory([equipped(@wedding_veil, @head_top_pos)])

      assert Appearance.diff(@gid, equipment, equipment) == []
    end

    test "emits val 0 when a slot is cleared by unequip" do
      old = Stats.equipment_from_inventory([equipped(@wedding_veil, @head_top_pos)])
      new = %Equipment{}

      assert [%SpriteChange{gid: @gid, type: type, val: 0, val2: 0}] =
               Appearance.diff(@gid, old, new)

      assert type == LookType.head_top()
    end

    test "weapon and shield changes collapse into a single weapon SpriteChange" do
      old = %Equipment{}

      new =
        Stats.equipment_from_inventory([
          equipped(@sword, @right_hand),
          equipped(@guard, @left_hand)
        ])

      assert [%SpriteChange{gid: @gid, type: type, val: 2, val2: 1}] =
               Appearance.diff(@gid, old, new)

      assert type == LookType.weapon()
    end

    test "equipping shoes emits a shoes SpriteChange with the item id" do
      new = Stats.equipment_from_inventory([equipped(@sandals, @shoes_pos)])

      assert [%SpriteChange{gid: @gid, type: type, val: @sandals, val2: 0}] =
               Appearance.diff(@gid, %Equipment{}, new)

      assert type == LookType.shoes()
    end

    test "a two-handed weapon emits one weapon SpriteChange with shield val 0" do
      old = %Equipment{}
      new = Stats.equipment_from_inventory([equipped(@muramasa, @both_hand)])

      assert [%SpriteChange{gid: @gid, type: type, val: 3, val2: 0}] =
               Appearance.diff(@gid, old, new)

      assert type == LookType.weapon()
    end
  end

  describe "equipment_looks/2" do
    test "lists every equipment look, empty slots included, weapon first and head top before mid" do
      {:ok, muffler} = ItemManagement.get_item_by_id(@muffler)

      stub(ItemManagement, :get_item_by_id, fn
        @muffler -> {:ok, %{muffler | view: 2}}
        item_id -> Mimic.call_original(ItemManagement, :get_item_by_id, [item_id])
      end)

      equipment =
        Stats.equipment_from_inventory([
          equipped(@sword, @right_hand),
          equipped(@guard, @left_hand),
          equipped(@goggle, @head_top_mid_pos),
          equipped(@flu_mask, @head_low_pos),
          equipped(@muffler, @garment_pos)
        ])

      looks =
        for %SpriteChange{gid: @gid} = change <- Appearance.equipment_looks(@gid, equipment),
            do: {change.type, change.val, change.val2}

      assert looks == [
               {LookType.weapon(), 2, 1},
               {LookType.shoes(), 0, 0},
               {LookType.head_bottom(), 8, 0},
               {LookType.head_top(), 1, 0},
               {LookType.head_mid(), 0, 0},
               {LookType.robe(), 2, 0}
             ]
    end
  end

  describe "a costume option" do
    test "hides the weapon and shield in every look and the spawn, and only them" do
      equipment =
        Stats.equipment_from_inventory([
          equipped(@sword, @right_hand),
          equipped(@guard, @left_hand),
          equipped(@wedding_veil, @head_top_pos)
        ])

      summer = Option.id(:summer)

      assert %{weapon: {0, 0}, head_top: {44, 0}} = Appearance.look_views(equipment, summer)
      assert %{weapon: 0, shield: 0, accessory3: 44} = Appearance.spawn_fields(equipment, summer)

      assert [%SpriteChange{val: 0, val2: 0} | _rest] =
               Appearance.equipment_looks(@gid, equipment, summer)

      assert Appearance.diff(@gid, %Equipment{}, equipment, summer) == [
               %SpriteChange{gid: @gid, type: LookType.head_top(), val: 44, val2: 0}
             ]

      assert Appearance.look_views(equipment, Option.id(:riding)).weapon == {2, 1}
    end
  end

  describe "spawn_fields/1" do
    test "maps each equipment slot to the matching spawn field" do
      {:ok, muffler} = ItemManagement.get_item_by_id(@muffler)

      stub(ItemManagement, :get_item_by_id, fn
        @muffler -> {:ok, %{muffler | view: 2}}
        item_id -> Mimic.call_original(ItemManagement, :get_item_by_id, [item_id])
      end)

      equipment =
        Stats.equipment_from_inventory([
          equipped(@wedding_veil, @head_top_pos),
          equipped(@sunglasses, @head_mid_pos),
          equipped(@flu_mask, @head_low_pos),
          equipped(@muffler, @garment_pos),
          equipped(@guard, @left_hand)
        ])

      assert Appearance.spawn_fields(equipment) == %{
               weapon: 0,
               shield: 1,
               accessory: 8,
               accessory2: 12,
               accessory3: 44,
               robe: 2
             }
    end
  end
end
