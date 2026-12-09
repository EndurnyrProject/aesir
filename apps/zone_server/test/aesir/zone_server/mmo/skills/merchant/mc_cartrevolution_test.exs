defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McCartrevolutionTest do
  use ExUnit.Case, async: true
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McCartrevolution
  alias Aesir.ZoneServer.Unit.Cart.Weight
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 5000
  @item_weight 100

  defp definition do
    {:ok, definition} = Catalog.by_name(:mc_cartrevolution)
    definition
  end

  defp cart(amount), do: %{0 => %InventoryItem{nameid: 501, amount: amount}}

  defp stub_item_weight do
    stub(ItemManagement, :get_item_by_id, fn _nameid -> {:ok, %{weight: @item_weight}} end)
  end

  describe "skill_ratio/1 (scales with cart weight)" do
    test "an empty cart yields the 150% floor" do
      assert McCartrevolution.skill_ratio(%{}) == 150
    end

    test "a full cart yields the 250% ceiling" do
      stub_item_weight()

      full_amount = div(Weight.max_weight(), @item_weight)

      assert McCartrevolution.skill_ratio(cart(full_amount)) == 250
    end

    test "a heavier cart yields a strictly higher ratio than a lighter one" do
      stub_item_weight()

      light = McCartrevolution.skill_ratio(cart(10))
      heavy = McCartrevolution.skill_ratio(cart(40))

      assert heavy > light
      assert light == 150 + div(100 * 10 * @item_weight, Weight.max_weight())
      assert heavy == 150 + div(100 * 40 * @item_weight, Weight.max_weight())
    end
  end

  describe "cast/4" do
    test "a caster without a cart (a mob) hits at the 250% ceiling" do
      caster = %{mob_id: 77, x: 1, y: 1}

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 1, opts ->
        assert opts[:skill_ratio] == 250
        refute Keyword.has_key?(opts, :element)
        []
      end)

      assert {:ok, ^caster} = McCartrevolution.cast(caster, {:unit, @target_id}, 1, definition())
    end

    # skill.cpp ST_CART castbegin row: USESKILL_FAIL_CART before anything is spent.
    test "without a mounted cart the cast cannot begin and deals no damage" do
      reject(&Combat.execute_splash_attack/4)
      reject(&Combat.knockback/5)

      caster = %{cart_type: 0, cart: %{}}

      assert {:error, :cart} =
               McCartrevolution.begin_attempt(caster, {:unit, @target_id}, 1, definition())
    end

    test "passes target-centered mob-native and equipment blow with the cart-scaled splash" do
      stub_item_weight()

      caster = %PlayerState{
        character_id: 1_000,
        cart_type: 1,
        cart: cart(40),
        stats: %Stats{modifiers: %Modifiers{equipment: %{{:add_skill_blow, 153} => 3}}}
      }

      expected_ratio = McCartrevolution.skill_ratio(caster.cart)

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 1, opts ->
        assert caster.stats.modifiers.equipment[{:add_skill_blow, 153}] == 3
        assert opts[:skill_id] == definition().id
        assert opts[:skill_level] == 1
        assert opts[:skill_ratio] == expected_ratio
        assert opts[:skip_crit] == true
        refute Keyword.has_key?(opts, :element)
        assert opts[:base_distance] == 2
        assert opts[:knockback_direction] == 2
        refute Keyword.has_key?(opts, :native_target_types)
        [101, 102]
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = McCartrevolution.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "a heavier cart produces a higher splash ratio than a lighter cart" do
      stub_item_weight()
      light = %{cart_type: 1, cart: cart(10)}
      heavy = %{cart_type: 1, cart: cart(40)}

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {0, 0}}}
      end)

      reject(&Combat.knockback/5)

      test_pid = self()

      stub(Combat, :execute_splash_attack, fn _caster, _center, _radius, opts ->
        send(test_pid, {:ratio, opts[:skill_ratio]})
        []
      end)

      McCartrevolution.cast(light, {:unit, @target_id}, 1, definition())
      assert_received {:ratio, light_ratio}

      McCartrevolution.cast(heavy, {:unit, @target_id}, 1, definition())
      assert_received {:ratio, heavy_ratio}

      assert heavy_ratio > light_ratio
    end

    test "propagates a target resolution error" do
      caster = %{cart_type: 1, cart: %{}}

      reject(&Combat.execute_splash_attack/4)
      reject(&Combat.knockback/5)
      stub(Combat, :resolve_combatant, fn @target_id -> {:error, :target_not_found} end)

      assert {:error, :target_not_found} =
               McCartrevolution.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end

  describe "knockback" do
    setup :setup_ets_tables

    test "pushes every target west, whichever side of the centre it stands on" do
      map = "cart_revo_west"
      true = :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 40, 40)})
      {:ok, mob_data} = Mobs.by_id(1002)

      for {id, x} <- [{3001, 15}, {3002, 16}] do
        mob = build(:mob_state, instance_id: id, mob_data: mob_data, map_name: map, x: x, y: 10)
        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
        :ok = SpatialIndex.add_unit(:mob, id, x, 10, map)
      end

      caster =
        PlayerState.new(%Character{
          id: 4001,
          account_id: 4001,
          name: "Pusher",
          last_map: map,
          last_x: 15,
          last_y: 9,
          class: 5,
          sex: "M",
          base_level: 20,
          job_level: 20,
          hp: 100,
          sp: 100,
          str: 20,
          dex: 20,
          vit: 10,
          agi: 10,
          int: 10,
          luk: 0
        })

      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

      assert {:ok, _caster} = McCartrevolution.cast(caster, {:unit, 3001}, 1, definition())
      assert_received {:"$gen_cast", {:movement, {:knockback, 15, 10, ^map, 13, 10}}}
      assert_received {:"$gen_cast", {:movement, {:knockback, 16, 10, ^map, 14, 10}}}
    end
  end
end
