defmodule Aesir.ZoneServer.Map.MapManagerTest do
  # Replaces the node-wide NPC registry and adds maps to the shared map cache.
  use ExUnit.Case, async: false

  import Aesir.TestWait, only: [assert_eventually: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.InterServer.Schemas.ServerStatus
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @registry Aesir.ZoneServer.MapRegistry
  @a "map_manager_a"
  @b "map_manager_b"

  defmodule InitNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "map_manager_a", x: 1, y: 1, sprite: 58, name: "ManagerInit"}]

    alias Aesir.ZoneServer.Map.Owner

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnInit", ctx) do
      maps_running? = Owner.local?("map_manager_a") and Owner.local?("map_manager_b")
      send(:map_manager_probe, {:on_init, maps_running?})
      summon_mob(ctx, mob_id: 1002, map: "map_manager_b", at: {3, 3})
    end
  end

  setup do
    for map <- [@a, @b] do
      :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 8, 8)})
    end

    Aesir.TestProbe.register!(:map_manager_probe)
    NpcRegistry.reload([InitNpc])
    :ok = Lifecycle.subscribe()

    on_exit(fn ->
      maps = [@a, @b, Placement.world()]
      Enum.each(maps, &Unit.stop/1)

      for map <- [@a, @b] do
        :ets.delete(EtsTable.table_for(:map_cache), map)
      end

      # The cluster drops a stopped unit's name a moment later; the next test
      # must not find these maps owned.
      assert_eventually(fn -> MapSet.disjoint?(Owner.registered(), MapSet.new(maps)) end)

      :persistent_term.erase(NpcRegistry)
    end)

    :ok
  end

  # A manager places only once its node has a zone entry.
  defp start_manager(wanted, name \\ nil) do
    entry = %ServerStatus{
      server_id: ServerInfo.server_id(),
      server_type: :zone_server,
      server_node: node(),
      status: :booting,
      metadata: %{cluster_id: "test", zone: nil, placement_fingerprint: "test", started_at: 0}
    }

    start_supervised!(
      {MapManager, name: name, wanted: fn -> wanted end, servers: fn -> [entry] end}
    )
  end

  defmodule GatedContents do
    @moduledoc "The real contents, whose `prepare/1` fails while the gate is closed."
    @behaviour Aesir.ZoneServer.Map.Unit.Contents

    alias Aesir.ZoneServer.Map.Unit.Contents

    @impl true
    def prepare(maps) do
      if :persistent_term.get(__MODULE__, :closed) == :open,
        do: Contents.prepare(maps),
        else: {:error, :database_down}
    end

    @impl true
    defdelegate worker(map), to: Contents
    @impl true
    defdelegate activate(maps), to: Contents
    @impl true
    defdelegate sweep(map), to: Contents
  end

  defp unit(map) do
    case Registry.lookup(@registry, {:unit, map}) do
      [{pid, _value}] -> pid
      [] -> nil
    end
  end

  defp kill_unit(map) do
    pid = unit(map)
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end

  test "starts the wanted maps that run nowhere, with every map running before OnInit" do
    manager = start_manager([@a, @b])

    assert :ok = MapManager.reconcile(manager)

    assert Owner.local?(@a)
    assert Owner.local?(@b)
    assert_receive {:on_init, true}
    assert_receive {:map_lifecycle, :initialized}
    refute_receive {:on_init, _again}
  end

  test "an OnInit handler that summons a monster on another map gets the monster" do
    manager = start_manager([@a, @b])

    assert :ok = MapManager.reconcile(manager)

    assert_receive {:on_init, true}
    assert_eventually(fn -> length(MobSupervisor.get_mob_processes(@b)) == 1 end)
  end

  @tag :capture_log
  test "a unit that dies is started and activated again" do
    manager = start_manager([@a, @b])
    :ok = MapManager.reconcile(manager)
    assert_receive {:on_init, true}

    dead = kill_unit(@a)

    assert_receive {:map_lifecycle, {:started, @a}}, 2_000
    assert_receive {:on_init, true}
    assert unit(@a) not in [nil, dead]
    assert unit(@b) != nil
  end

  @tag :capture_log
  test "a unit whose worker fails to start leaves no row and is started by the next reconcile" do
    manager = start_manager([@a])
    {:ok, _owner} = Registry.register(@registry, @a, :name_taken)
    item = build(:ground_item)
    GroundItemStore.put(@a, item)

    assert :ok = MapManager.reconcile(manager)

    refute Owner.local?(@a)
    assert {:error, :gone} = GroundItemStore.get(@a, item.id)
    assert_eventually(fn -> not MapSet.member?(Owner.registered(), @a) end)

    :ok = Registry.unregister(@registry, @a)

    # A failed start is tried again by the timed reconcile only.
    assert :ok = MapManager.reconcile(manager)
    refute Owner.local?(@a)
    send(manager, :reconcile)
    assert :ok = MapManager.reconcile(manager)

    assert Owner.local?(@a)
  end

  @tag :capture_log
  test "players survive their map's unit being ended and started again" do
    manager = start_manager([@a, @b])
    :ok = MapManager.reconcile(manager)

    char_id = System.unique_integer([:positive])
    player = %PlayerState{character_id: char_id, map_name: @a}
    :ok = SpatialIndex.add_player(char_id, 4, 4, @a)
    :ok = UnitRegistry.register_unit(:player, char_id, PlayerState, player, self())

    on_exit(fn ->
      SpatialIndex.remove_player(char_id)
      UnitRegistry.unregister_unit(:player, char_id)
    end)

    kill_unit(@a)

    assert_receive {:map_lifecycle, {:started, @a}}, 2_000
    assert SpatialIndex.get_players_on_map(@a) == [char_id]
    assert {:ok, _player} = UnitRegistry.get_unit(:player, char_id)
  end

  @tag :capture_log
  test "a boot batch whose maps cannot be prepared is not announced until they can" do
    Application.put_env(:zone_server, :unit_contents, GatedContents)

    on_exit(fn ->
      Application.delete_env(:zone_server, :unit_contents)
      :persistent_term.erase(GatedContents)
    end)

    manager = start_manager([@a])

    assert :ok = MapManager.reconcile(manager)
    refute Owner.local?(@a)
    refute_receive {:map_lifecycle, :initialized}

    :persistent_term.put(GatedContents, :open)
    assert :ok = MapManager.reconcile(manager)

    assert Owner.local?(@a)
    assert_receive {:map_lifecycle, :initialized}
  end

  @tag :capture_log
  test "a manager that takes over before the boot batch was finished starts the batch over" do
    first = start_manager([@a, @b])
    :ok = MapManager.reconcile(first)
    assert_receive {:on_init, true}
    assert_receive {:map_lifecycle, :initialized}
    units = [unit(@a), unit(@b)]

    # A manager with no record of a finished boot, as after a crash in the middle of one.
    :ok = stop_supervised!(MapManager)
    second = start_manager([@a, @b])
    :ok = MapManager.reconcile(second)

    assert_receive {:on_init, true}
    assert_receive {:map_lifecycle, :initialized}
    assert unit(@a) not in [nil | units]
    assert unit(@b) not in [nil | units]
  end

  test "a reconcile requested during a reconcile does not start a map twice" do
    manager = start_manager([@a, @b])

    tasks = for _n <- 1..3, do: Task.async(fn -> MapManager.reconcile(manager) end)
    send(manager, :reconcile)

    assert Enum.map(tasks, &Task.await/1) == [:ok, :ok, :ok]
    assert_receive {:on_init, true}
    assert_receive {:map_lifecycle, :initialized}
    refute_receive {:on_init, _again}
    refute_receive {:map_lifecycle, _again}
  end

  test "a map with an owner elsewhere is not started" do
    opts = [key: Owner.cluster_key(@a), value: %{node: :other@host, zone: nil}, anchor: self()]
    {:ok, _pid} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
    manager = start_manager([@a, @b])

    assert :ok = MapManager.reconcile(manager)

    refute Owner.local?(@a)
    assert Owner.local?(@b)
  end

  describe "the node's manager" do
    setup do
      :ok = Placement.reload(maps: [@a, @b])
      maps = Placement.automatic()

      on_exit(fn ->
        :persistent_term.erase({MapManager, :booted})
        Placement.reload(maps: [])
      end)

      manager = start_manager(maps, MapManager)
      :ok = MapManager.reconcile(manager)
      assert_receive {:map_lifecycle, :initialized}
      {:ok, manager: manager}
    end

    @tag :capture_log
    test "a restarted manager keeps the running units and does not announce a boot again", %{
      manager: manager
    } do
      first = unit(@a)
      assert is_pid(first)

      Process.exit(manager, :kill)
      assert_eventually(fn -> Process.whereis(MapManager) not in [nil, manager] end)
      assert :ok = MapManager.reconcile()

      assert unit(@a) == first
      refute_receive {:map_lifecycle, :initialized}
    end

    test "every map is a local unit after boot" do
      assert Enum.all?([Placement.world(), @a, @b], &Owner.local?/1)
      assert %{initialized: true, successful: 2, failed: 0} = MapManager.coordinator_status()
    end
  end
end
