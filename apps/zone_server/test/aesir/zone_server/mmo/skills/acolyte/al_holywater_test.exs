defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHolywaterTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.TestEtsSetup
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHolywater
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster %PlayerState{
    character_id: 1000,
    map_name: "morocc",
    x: 100,
    y: 100,
    inventory: %{},
    stats: %{},
    pending_inventory_notify: []
  }

  describe "Catalog" do
    @tag game_mode: :renewal
    test "renewal splits the cast into variable and fixed parts" do
      assert {:ok, defn} = Catalog.by_id(31)
      assert defn.max_level == 1
      assert defn.target_type == :self
      assert defn.item_cost == []
      assert defn.sp_cost == [10]
      assert defn.cast_time == [800]
      assert defn.fixed_cast_time == [200]
      assert defn.after_cast_delay == [500]
    end

    @tag game_mode: :pre_renewal
    test "by_id/1 resolves the classic one-second cast with no fixed component" do
      assert {:ok, defn} = Catalog.by_id(31)
      assert defn.sp_cost == [10]
      assert defn.cast_time == [1_000]
      assert defn.fixed_cast_time == []
      assert defn.after_cast_delay == [500]
    end
  end

  describe "Acolyte skill tree" do
    test "AL_HOLYWATER appears in the Acolyte tree" do
      {:ok, acolyte_id} = AvailableJobs.job_name_to_id(:acolyte)
      tree = SkillTree.tree_for(acolyte_id)
      assert Map.has_key?(tree, 31)
    end
  end

  describe "begin_attempt/4" do
    setup do
      deluge(false)
      stub(Storage, :land_protected?, fn "morocc", 100, 100 -> false end)
      :ok
    end

    defp deluge(held?) do
      stub(StatusStorage, :has_status?, fn
        :player, 1000, :sc_deluge -> held?
        :player, 1000, :sc_suiton -> false
      end)
    end

    defp empty_handed,
      do: %PlayerState{character_id: 1000, map_name: "morocc", x: 100, y: 100, inventory: %{}}

    defp bottle_holder,
      do: %{empty_handed() | inventory: %{0 => %InventoryItem{nameid: 713, amount: 1}}}

    defp water(on_water?) do
      map_data = %{}
      stub(MapCache, :get, fn "morocc" -> {:ok, map_data} end)
      stub(MapData, :check_cell, fn ^map_data, 100, 100, :chk_water -> on_water? end)
    end

    test "starts on a water cell while the caster holds an Empty Bottle" do
      {:ok, definition} = Catalog.by_id(31)
      water(true)
      holder = bottle_holder()

      assert {:ok, ^holder} = AlHolywater.begin_attempt(holder, :self, 1, definition)
    end

    test "checks the Empty Bottle before the water cell" do
      {:ok, definition} = Catalog.by_id(31)
      water(false)

      assert {:error, :no_empty_bottle} =
               AlHolywater.begin_attempt(empty_handed(), :self, 1, definition)
    end

    test "refuses off water and when the map is not found" do
      {:ok, definition} = Catalog.by_id(31)
      water(false)

      assert {:error, :not_on_water} =
               AlHolywater.begin_attempt(bottle_holder(), :self, 1, definition)

      stub(MapCache, :get, fn "morocc" -> {:error, :not_found} end)

      assert {:error, :not_on_water} =
               AlHolywater.begin_attempt(bottle_holder(), :self, 1, definition)
    end

    test "refuses a Land Protected water cell" do
      {:ok, definition} = Catalog.by_id(31)
      water(true)
      stub(Storage, :land_protected?, fn "morocc", 100, 100 -> true end)

      assert {:error, :not_on_water} =
               AlHolywater.begin_attempt(bottle_holder(), :self, 1, definition)
    end

    test "Deluge lets the brew start away from water" do
      {:ok, definition} = Catalog.by_id(31)
      water(false)
      deluge(true)
      holder = bottle_holder()

      assert {:ok, ^holder} = AlHolywater.begin_attempt(holder, :self, 1, definition)
    end
  end

  describe "cast/4" do
    defp holder(bottles, extra \\ %{}) do
      inventory = Map.merge(%{0 => %InventoryItem{nameid: 713, amount: bottles}}, extra)
      Map.merge(@caster, %{inventory: inventory, pending_inventory_persist: []})
    end

    test "consumes one Empty Bottle and adds one Holy Water (id 523)" do
      {:ok, definition} = Catalog.by_id(31)
      item_def = %{id: 523, weight: 30}
      caster = holder(2)
      change = {:added, 1, %{nameid: 523, amount: 1}}

      expect(ItemManagement, :get_item_by_id, fn 523 -> {:ok, item_def} end)

      expect(InventoryOps, :add, fn 1000, inventory, _stats, ^item_def, 1 ->
        assert %{0 => %InventoryItem{nameid: 713, amount: 1}} = inventory
        {:ok, Map.put(inventory, 1, %{nameid: 523, amount: 1}), change}
      end)

      assert {:ok, updated} = AlHolywater.cast(caster, :self, 1, definition)
      assert %{0 => %InventoryItem{amount: 1}, 1 => %{nameid: 523}} = updated.inventory
      assert [{_before, _after, {:reduced, 0, 1}}] = updated.pending_inventory_persist
      assert updated.pending_inventory_notify == [change]
    end

    test "a Holy Water that cannot be carried is lost with its bottle" do
      {:ok, definition} = Catalog.by_id(31)
      item_def = %{id: 523, weight: 30}

      expect(ItemManagement, :get_item_by_id, fn 523 -> {:ok, item_def} end)

      expect(InventoryOps, :add, fn 1000, _inventory, _stats, ^item_def, 1 ->
        {:error, :overweight}
      end)

      assert {:ok, updated} = AlHolywater.cast(holder(1), :self, 1, definition)
      assert updated.inventory == %{}
      assert updated.pending_inventory_notify == []
    end

    test "fails after the requirement when no Empty Bottle is left" do
      {:ok, definition} = Catalog.by_id(31)
      reject(&InventoryOps.add/5)

      assert {:failed, @caster, :brew_failed} = AlHolywater.cast(@caster, :self, 1, definition)
    end

    test "takes the bottle and reports the full stack when the Holy Water stack is full" do
      {:ok, definition} = Catalog.by_id(31)
      caster = holder(1, %{1 => %InventoryItem{nameid: 523, amount: 30_000}})

      expect(InventoryOps, :add, fn 1000, _inventory, _stats, %{id: 523}, 1 ->
        {:error, :over_amount}
      end)

      assert {:ok, updated} = AlHolywater.cast(caster, :self, 1, definition)
      assert %{1 => %InventoryItem{nameid: 523, amount: 30_000}} = updated.inventory
      assert updated.pending_item_add_failures == [:over_amount]
    end
  end

  describe "Hidden Water" do
    setup context do
      TestEtsSetup.setup_ets_tables(context)

      manager =
        start_supervised!(
          {Manager,
           [
             name: nil,
             schedule_tick: fn _pid, _interval -> :ok end,
             unit_available?: fn _unit_type, _unit_id, _map_name -> true end
           ]}
        )

      Process.put({Manager, :server}, manager)
      %{manager: manager}
    end

    defp brewer(bottles) do
      %PlayerState{
        character_id: 1_001,
        map_name: "morocc",
        x: 100,
        y: 100,
        inventory: %{0 => %InventoryItem{nameid: 713, amount: bottles}},
        pending_inventory_persist: [],
        pending_inventory_notify: []
      }
    end

    defp place_suiton(manager, group_id, cells) do
      :ok =
        Manager.register(manager, %Group{
          group_id: group_id,
          skill_id: 538,
          skill_name: :nj_suiton,
          level: 1,
          caster_id: 1_002,
          caster_type: :player,
          map_name: "morocc",
          center: {100, 100},
          cells: cells,
          interval: 1_000,
          expires_at: 1_000_000,
          visibility: :public,
          next_tick_at: nil,
          state: %{cell_attrs: Map.new(cells, &{&1, %{flags: [:consumable_water]}})}
        })
    end

    defp brew(caster) do
      stub(ItemManagement, :get_item_by_id, fn 523 -> {:ok, %{id: 523, weight: 30}} end)

      stub(InventoryOps, :add, fn 1_001, inventory, _stats, _item_def, 1 ->
        {:ok, inventory, {:added, 1, %{nameid: 523, amount: 1}}}
      end)

      {:ok, definition} = Catalog.by_id(31)
      AlHolywater.cast(caster, :self, 1, definition)
    end

    test "begins on Hidden Water away from map water" do
      {:ok, definition} = Catalog.by_id(31)
      :ok = StatusStorage.apply_status(:player, 1_001, :sc_suiton, val1: 1)
      caster = brewer(1)

      assert {:ok, ^caster} = AlHolywater.begin_attempt(caster, :self, 1, definition)
    end

    test "a brew removes the Hidden Water cell under the caster and ends its occupants' status",
         %{manager: manager} do
      place_suiton(manager, 21, [{100, 100}, {101, 100}])
      :ok = SpatialIndex.add_unit(:mob, 9_601, 100, 100, "morocc")
      :ok = StatusStorage.apply_status(:mob, 9_601, :sc_suiton, val1: 1)

      assert {:ok, _caster} = brew(brewer(1))

      assert Storage.get(21).cells == [{101, 100}]
      refute StatusStorage.has_status?(:mob, 9_601, :sc_suiton)
    end

    test "only the newest of two overlapping Hidden Water cells is removed",
         %{manager: manager} do
      place_suiton(manager, 21, [{100, 100}, {101, 100}])
      place_suiton(manager, 22, [{100, 100}, {101, 100}])

      assert {:ok, _caster} = brew(brewer(1))

      assert Storage.get(21).cells == [{100, 100}, {101, 100}]
      assert Storage.get(22).cells == [{101, 100}]
    end

    test "a failed brew keeps the Hidden Water cell", %{manager: manager} do
      place_suiton(manager, 21, [{100, 100}])
      caster = %{brewer(1) | inventory: %{}}

      assert {:failed, ^caster, :brew_failed} = brew(caster)
      assert Storage.get(21).cells == [{100, 100}]
    end
  end
end
