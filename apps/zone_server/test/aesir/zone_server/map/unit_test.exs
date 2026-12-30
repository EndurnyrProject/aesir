defmodule Aesir.ZoneServer.Map.UnitTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.TestWait, only: [assert_eventually: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Map.Unit.Keeper
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Placement

  @registry Aesir.ZoneServer.MapRegistry

  setup :setup_ets_tables

  setup do
    map = "unit_test_#{System.unique_integer([:positive])}"
    :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 8, 8)})
    {:ok, map: map}
  end

  defp child(unit, id) do
    {^id, pid, _type, _modules} = List.keyfind(Supervisor.which_children(unit), id, 0)
    pid
  end

  defp worker(map) do
    case Registry.lookup(@registry, map) do
      [{pid, _value}] -> pid
      [] -> nil
    end
  end

  test "a started unit is local and has a cluster entry", %{map: map} do
    start_supervised!({Unit, map_name: map})

    assert Owner.lookup(map) == :local
    assert is_pid(worker(map))
    assert_eventually(fn -> MapSet.member?(Owner.registered(), map) end)
  end

  test "the cluster entry tells the login flow whether the map is nosave", %{map: map} do
    nosave = map <> "_nosave"
    :ets.insert(EtsTable.table_for(:map_cache), {nosave, MapData.new(nosave, 8, 8)})
    :ok = MapFlags.set_runtime(nosave, :nosave, true)

    for name <- [map, nosave], do: start_supervised!({Unit, map_name: name}, id: name)

    cluster_id = ServerInfo.cluster_id()
    assert_eventually(fn -> Cluster.nosave?(cluster_id, nosave) end)
    assert_eventually(fn -> Cluster.map_node(cluster_id, map) == node() end)
    refute Cluster.nosave?(cluster_id, map)
  end

  test "stopping a unit sweeps its map, stops its scripts and removes its entry", %{map: map} do
    :ok = Lifecycle.subscribe()
    start_supervised!({Unit, map_name: map})

    item = build(:ground_item)
    GroundItemStore.put(map, item)

    {:ok, script} =
      Task.Supervisor.start_child({:via, Registry, {@registry, {:scripts, map}}}, fn ->
        receive do: (:stop -> :ok)
      end)

    ref = Process.monitor(script)

    :ok = stop_supervised!(Unit)

    assert {:error, :gone} = GroundItemStore.get(map, item.id)
    assert_receive {:DOWN, ^ref, :process, ^script, _reason}
    assert_receive {:map_lifecycle, {:stopped, ^map}}
    # The registries drop a stopped unit's keys a moment after it is down.
    assert_eventually(fn -> Owner.lookup(map) == :down end)
    assert_eventually(fn -> not MapSet.member?(Owner.registered(), map) end)
  end

  @tag :capture_log
  test "a worker crash restarts the worker alone and keeps the map's rows", %{map: map} do
    unit = start_supervised!({Unit, map_name: map})
    keeper = child(unit, Keeper)
    crashed = worker(map)
    item = build(:ground_item)
    GroundItemStore.put(map, item)

    :ok = GenServer.stop(crashed, :crashed)

    assert_eventually(fn -> worker(map) not in [nil, crashed] end)
    assert child(unit, Keeper) == keeper
    assert {:ok, _item} = GroundItemStore.get(map, item.id)
  end

  @tag :capture_log
  test "a keeper exit ends the whole unit", %{map: map} do
    unit = start_supervised!({Unit, map_name: map})
    ref = Process.monitor(unit)

    Process.exit(child(unit, Keeper), :kill)

    assert_receive {:DOWN, ^ref, :process, ^unit, _reason}
    # The registry drops a dead unit's keys a moment after it is down.
    assert_eventually(fn -> worker(map) == nil and not Owner.local?(map) end)
  end

  test "a name conflict ends the unit and it is not restarted", %{map: map} do
    :ok = Lifecycle.subscribe()
    unit = start_supervised!({Unit, map_name: map})
    ref = Process.monitor(unit)
    item = build(:ground_item)
    GroundItemStore.put(map, item)

    assert_eventually(fn -> MapSet.member?(Owner.registered(), map) end)
    [{entry, _value}] = Horde.Registry.lookup(Cluster.registry(), Owner.cluster_key(map))

    Process.exit(
      entry,
      {:name_conflict, {Owner.cluster_key(map), %{}}, Cluster.registry(), self()}
    )

    assert_receive {:DOWN, ^ref, :process, ^unit, _reason}
    assert_receive {:map_lifecycle, {:stopped, ^map}}
    assert {:error, :gone} = GroundItemStore.get(map, item.id)
    assert_eventually(fn -> not Owner.local?(map) end)
  end

  test "the world unit starts without a worker in the test environment" do
    world = Placement.world()

    unit =
      case Registry.lookup(@registry, {:unit, world}) do
        [{pid, _value}] -> pid
        [] -> start_supervised!({Unit, map_name: world})
      end

    ids = for {id, _pid, _type, _modules} <- Supervisor.which_children(unit), do: id

    assert Keeper in ids
    assert length(ids) == 2
    assert [{_pid, _value}] = Registry.lookup(@registry, {:scripts, world})
  end

  test "a unit ends when the name is already registered", %{map: map} do
    opts = [key: Owner.cluster_key(map), value: %{node: :other@host, zone: nil}, anchor: self()]
    {:ok, _pid} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})

    unit = start_supervised!({Unit, map_name: map})
    ref = Process.monitor(unit)

    assert_receive {:DOWN, ^ref, :process, ^unit, _reason}
    assert_eventually(fn -> Owner.lookup(map) == {:remote, :other@host} end)
  end
end
