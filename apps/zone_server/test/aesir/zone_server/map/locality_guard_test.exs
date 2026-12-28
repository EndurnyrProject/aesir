defmodule Aesir.ZoneServer.Map.LocalityGuardTest do
  # Flips the node-wide locality guard.
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit.Contents
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.SpatialIndex

  setup :setup_ets_tables

  setup do
    map = "guard_test_#{System.unique_integer([:positive])}"
    :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 20, 20)})
    on_exit(fn -> Owner.set_guard(false) end)
    {:ok, map: map}
  end

  defp run_here(map) do
    {:ok, _owner} = Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, map}, nil)
    :ok
  end

  # Every guarded entry point, as a call for `map`.
  defp guarded(map) do
    id = System.unique_integer([:positive])
    item = build(:ground_item)

    [
      {"SpatialIndex.add_unit/5", fn -> SpatialIndex.add_unit(:mob, id, 1, 1, map) end},
      {"SpatialIndex.update_unit_position/5",
       fn -> SpatialIndex.update_unit_position(:mob, id, 2, 2, map) end},
      {"SpatialIndex.get_units_in_range/5",
       fn -> SpatialIndex.get_units_in_range(:mob, map, 5, 5, 3) end},
      {"SpatialIndex.get_units_in_area/6",
       fn -> SpatialIndex.get_units_in_area(:mob, map, 0, 0, 5, 5) end},
      {"SpatialIndex.get_all_units_in_range/4",
       fn -> SpatialIndex.get_all_units_in_range(map, 5, 5, 3) end},
      {"SpatialIndex.units_in_cell/3", fn -> SpatialIndex.units_in_cell(map, 1, 1) end},
      {"SpatialIndex.units_in_area/5", fn -> SpatialIndex.units_in_area(map, 0, 0, 5, 5) end},
      {"SpatialIndex.get_units_on_map/2", fn -> SpatialIndex.get_units_on_map(:mob, map) end},
      {"SpatialIndex.count_units_on_map/2", fn -> SpatialIndex.count_units_on_map(:mob, map) end},
      {"SpatialIndex.get_homunculi_in_range/4",
       fn -> SpatialIndex.get_homunculi_in_range(map, 5, 5, 3) end},
      {"SpatialIndex.get_pets_in_range/4",
       fn -> SpatialIndex.get_pets_in_range(map, 5, 5, 3) end},
      {"SpatialIndex.add_player/4", fn -> SpatialIndex.add_player(id, 1, 1, map) end},
      {"SpatialIndex.update_position/4", fn -> SpatialIndex.update_position(id, 2, 2, map) end},
      {"SpatialIndex.get_players_in_range/4",
       fn -> SpatialIndex.get_players_in_range(map, 5, 5, 3) end},
      {"SpatialIndex.get_players_in_area/5",
       fn -> SpatialIndex.get_players_in_area(map, 0, 0, 5, 5) end},
      {"SpatialIndex.get_players_on_map/1", fn -> SpatialIndex.get_players_on_map(map) end},
      {"SpatialIndex.count_players_on_map/1", fn -> SpatialIndex.count_players_on_map(map) end},
      {"Cell.put/6", fn -> Cell.put(map, 3, 3, :guard_test, id, blocks_movement: true) end},
      {"Cell.put_traits/6", fn -> Cell.put_traits(map, 3, 3, :guard_test, id, icewall: true) end},
      {"Cell.remove_traits/6",
       fn -> Cell.remove_traits(map, 3, 3, :guard_test, id, [:icewall]) end},
      {"Cell.delete/5", fn -> Cell.delete(map, 3, 3, :guard_test, id) end},
      {"Cell.traversable?/3", fn -> Cell.traversable?(map, 1, 1) end},
      {"Cell.blocks_projectiles?/3", fn -> Cell.blocks_projectiles?(map, 1, 1) end},
      {"Cell.step_traversable?/3", fn -> Cell.step_traversable?(map, {1, 1}, {1, 2}) end},
      {"Cell.placeable?/3", fn -> Cell.placeable?(map, 1, 1) end},
      {"Cell.random_traversable/2", fn -> Cell.random_traversable(map) end},
      {"Cell.random_traversable_inland/1", fn -> Cell.random_traversable_inland(map) end},
      {"Cell.random_traversable_near/4", fn -> Cell.random_traversable_near(map, {5, 5}, 2) end},
      {"Cell.dynamically_blocked?/3", fn -> Cell.dynamically_blocked?(map, 1, 1) end},
      {"Cell.icewall?/3", fn -> Cell.icewall?(map, 1, 1) end},
      {"Cell.water_source/3", fn -> Cell.water_source(map, 1, 1) end},
      {"Cell.exclusive_contribution?/3", fn -> Cell.exclusive_contribution?(map, 1, 1) end},
      {"GroundItemStore.put/2", fn -> GroundItemStore.put(map, item) end},
      {"GroundItemStore.query_in_range/4",
       fn -> GroundItemStore.query_in_range(map, 5, 5, 3) end},
      {"GroundItemStore.get/2", fn -> GroundItemStore.get(map, item.id) end},
      {"GroundItemStore.claim/2", fn -> GroundItemStore.claim(map, item.id) end},
      {"GroundItemStore.expire_due/3", fn -> GroundItemStore.expire_due(map, 0, 1_000) end},
      {"Skill.Unit.Storage.get_visible_groups_in_range/4",
       fn -> Storage.get_visible_groups_in_range(map, 5, 5, 3) end},
      {"Skill.Unit.Storage.get_groups_at_cell/3",
       fn -> Storage.get_groups_at_cell(map, 1, 1) end},
      {"Skill.Unit.Storage.land_protected?/3", fn -> Storage.land_protected?(map, 1, 1) end},
      {"Skill.Unit.Storage.basilica?/3", fn -> Storage.basilica?(map, 1, 1) end},
      {"MapFlags.get/2", fn -> MapFlags.get(map, :gvg) end},
      {"MapFlags.set_runtime/3", fn -> MapFlags.set_runtime(map, :gvg, true) end},
      {"MapFlags.clear_runtime/2", fn -> MapFlags.clear_runtime(map, :gvg) end},
      {"MobSupervisor.get_mob_processes/1", fn -> MobSupervisor.get_mob_processes(map) end},
      {"MobSupervisor.sleep_all_mobs/1", fn -> MobSupervisor.sleep_all_mobs(map) end},
      {"MobSupervisor.wake_all_mobs/1", fn -> MobSupervisor.wake_all_mobs(map) end},
      {"MobSupervisor.drive_hard_ai/2", fn -> MobSupervisor.drive_hard_ai(map, [id]) end},
      {"MobSupervisor.terminate_all_mobs/1", fn -> MobSupervisor.terminate_all_mobs(map) end},
      {"MobSupervisor.kill_by_event/2", fn -> MobSupervisor.kill_by_event(map, :all) end},
      {"MobSupervisor.kill_where/2",
       fn -> MobSupervisor.kill_where(map, fn _mob -> true end) end},
      {"MobSupervisor.kill_all/1", fn -> MobSupervisor.kill_all(map) end},
      {"MobSupervisor.count_by_event/2", fn -> MobSupervisor.count_by_event(map, :all) end}
    ]
  end

  # These two reach the map's mob supervisor, which a made-up map does not have.
  defp guarded_with_supervisor(map) do
    [
      {"MobSupervisor.spawn_mob/3", fn -> MobSupervisor.spawn_mob(map, build(:mob_state)) end},
      {"MobSupervisor.terminate_mob/2", fn -> MobSupervisor.terminate_mob(map, self()) end}
    ]
  end

  defp raises?(call) do
    call.()
    false
  rescue
    error in ArgumentError -> Exception.message(error) =~ "does not run on this node"
  end

  @tag :capture_log
  test "with the guard on, each guarded entry point raises for a map with no local unit",
       %{map: map} do
    :ok = Owner.set_guard(true)

    silent =
      for {name, call} <- guarded(map) ++ guarded_with_supervisor(map),
          not raises?(call),
          do: name

    assert silent == []
  end

  @tag :capture_log
  test "with the guard on, each guarded entry point works for a map with a local unit",
       %{map: map} do
    run_here(map)
    :ok = Owner.set_guard(true)

    for {name, call} <- guarded(map) do
      refute raises?(call), "#{name} raised for a map that runs here"
    end
  end

  @tag :capture_log
  test "with the guard off, a map with no local unit is answered as today", %{map: map} do
    for {name, call} <- guarded(map) do
      refute raises?(call), "#{name} raised with the guard off"
    end

    assert SpatialIndex.get_players_on_map(map) != nil
    assert Cell.traversable?(map, 1, 1)
    refute MapFlags.get(map, :nosave)
  end

  describe "unguarded/2" do
    test "lets the calling code, and what it calls in other processes, reach the given maps only",
         %{map: map} do
      other = map <> "_other"
      :ok = Owner.set_guard(true)

      result =
        Owner.unguarded([map], fn ->
          assert :ok = Owner.ensure_local!(map)
          assert :ok = Task.await(Task.async(fn -> Owner.ensure_local!(map) end))
          assert_raise ArgumentError, fn -> Owner.ensure_local!(other) end
          :done
        end)

      assert result == :done
      assert_raise ArgumentError, fn -> Owner.ensure_local!(map) end
    end

    test "ends when its function raises", %{map: map} do
      :ok = Owner.set_guard(true)

      assert_raise RuntimeError, fn -> Owner.unguarded([map], fn -> raise "boom" end) end
      assert_raise ArgumentError, fn -> Owner.ensure_local!(map) end
    end
  end

  test "a map with no unit is swept and prepared with the guard on", %{map: map} do
    SpatialIndex.add_unit(:mob, 77, 1, 1, map)
    GroundItemStore.put(map, build(:ground_item))
    :ok = Owner.set_guard(true)

    assert Contents.sweep(map)
    assert :ok = Contents.prepare([map])

    :ok = Owner.set_guard(false)
    assert SpatialIndex.get_units_on_map(:mob, map) == []
  end
end
