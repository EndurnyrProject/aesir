defmodule Aesir.ZoneServer.Map.MapManagerClusterTest do
  # Adds maps to the shared map cache and replaces the node-wide placement.
  use ExUnit.Case, async: false

  import Aesir.TestWait, only: [assert_eventually: 1, refute_eventually: 1]
  import ExUnit.CaptureLog

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.InterServer.Schemas.ServerStatus
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @registry Aesir.ZoneServer.MapRegistry
  @a "map_cluster_a"
  @b "map_cluster_b"
  @peer :peer@host

  setup do
    for map <- [@a, @b] do
      :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 8, 8)})
    end

    # Registered first, so it runs last: a placement reloaded while the maps of
    # this test are in the map cache would make the node want them.
    on_exit(fn -> Placement.reload(maps: []) end)

    on_exit(fn ->
      for map <- [@a, @b] do
        Unit.stop(map)
        :ets.delete(EtsTable.table_for(:map_cache), map)
      end

      # The cluster drops a stopped unit's name a moment later; the next test
      # must not find these maps owned.
      Aesir.TestWait.eventually(fn ->
        MapSet.disjoint?(Owner.registered(), MapSet.new([@a, @b]))
      end)
    end)

    :ok
  end

  # A zone entry as a node registers it. This node's own entry is `entry(node())`.
  defp entry(node, opts \\ []) do
    %ServerStatus{
      server_id: if(node == node(), do: ServerInfo.server_id(), else: "zone_#{node}"),
      server_type: :zone_server,
      server_node: node,
      status: Keyword.get(opts, :status, :online),
      metadata: %{
        cluster_id: Keyword.get(opts, :cluster_id, "main"),
        zone: Keyword.get(opts, :zone),
        placement_fingerprint: Keyword.get(opts, :fingerprint, "table"),
        started_at: Keyword.get(opts, :started_at, 1_000)
      }
    }
  end

  # Starts a manager that sees the zone entries held by the returned agent.
  # Halting sends the test a message instead of stopping the node.
  defp start_manager(wanted, entries) do
    test = self()
    {:ok, servers} = Agent.start_link(fn -> entries end)

    opts = [
      name: nil,
      wanted: fn -> wanted end,
      servers: fn -> Agent.get(servers, & &1) end,
      halt: fn message -> send(test, {:halted, message}) end
    ]

    {start_supervised!({MapManager, opts}), servers}
  end

  defp unit(map) do
    case Registry.lookup(@registry, {:unit, map}) do
      [{pid, _value}] -> pid
      [] -> nil
    end
  end

  defp add_player(map, account_id) do
    char_id = System.unique_integer([:positive])
    player = %PlayerState{character_id: char_id, account_id: account_id, map_name: map}
    :ok = SpatialIndex.add_player(char_id, 4, 4, map)
    :ok = UnitRegistry.register_unit(:player, char_id, PlayerState, player, self())

    on_exit(fn ->
      SpatialIndex.remove_player(char_id)
      UnitRegistry.unregister_unit(:player, char_id)
    end)

    char_id
  end

  defp set_placement(key, value) do
    placement = Application.get_env(:zone_server, :placement, [])
    Application.put_env(:zone_server, :placement, Keyword.put(placement, key, value))
    on_exit(fn -> Application.put_env(:zone_server, :placement, placement) end)
  end

  describe "cluster_verdict/2" do
    test "nodes with the same table and different zone names pass" do
      me = entry(node(), zone: "castles", started_at: 2_000)
      peers = [entry(@peer, zone: "fields"), entry(:other@host)]

      assert MapManager.cluster_verdict([me | peers], me) == :ok
    end

    test "a different table halts the node that started later and not the earlier one" do
      later = entry(node(), started_at: 2_000)
      earlier = entry(node(), started_at: 500)
      peer = entry(@peer, fingerprint: "other table", started_at: 1_000)

      assert {:halt, message} = MapManager.cluster_verdict([later, peer], later)
      assert message =~ "#{node()}"
      assert message =~ "#{@peer}"
      assert MapManager.cluster_verdict([earlier, peer], earlier) == :ok
    end

    test "a zone name used twice halts the node that started later and not the earlier one" do
      later = entry(node(), zone: "castles", started_at: 2_000)
      earlier = entry(node(), zone: "castles", started_at: 500)
      peer = entry(@peer, zone: "castles", started_at: 1_000)

      assert {:halt, message} = MapManager.cluster_verdict([later, peer], later)
      assert message =~ "castles"
      assert message =~ "#{node()}"
      assert message =~ "#{@peer}"
      assert MapManager.cluster_verdict([earlier, peer], earlier) == :ok
    end

    test "two unnamed nodes pass" do
      me = entry(node(), started_at: 2_000)

      assert MapManager.cluster_verdict([me, entry(@peer)], me) == :ok
    end

    test "a node of another cluster is ignored" do
      me = entry(node(), zone: "castles", started_at: 2_000)
      peer = entry(@peer, zone: "castles", fingerprint: "other table", cluster_id: "other")

      assert MapManager.cluster_verdict([me, peer], me) == :ok
    end

    test "nodes started at the same instant do not both halt" do
      me = entry(node(), zone: "castles")
      peer = entry(@peer, zone: "castles")

      verdicts = [
        MapManager.cluster_verdict([me, peer], me),
        MapManager.cluster_verdict([me, peer], peer)
      ]

      assert [:ok, {:halt, _message}] = Enum.sort(verdicts)
    end
  end

  describe "the first reconcile" do
    test "waits while an unnamed peer that started earlier is booting, and places once it is online" do
      me = entry(node(), status: :booting, started_at: 2_000)
      booting = entry(@peer, status: :booting, started_at: 1_000)
      {manager, servers} = start_manager([@a], [me, booting])

      assert :ok = MapManager.reconcile(manager)
      refute Owner.local?(@a)

      Agent.update(servers, fn _entries -> [me, %{booting | status: :online}] end)

      assert_eventually(fn -> Owner.local?(@a) end)
    end

    test "stops waiting when the limit passes" do
      set_placement(:boot_wait_ms, 150)
      me = entry(node(), status: :booting, started_at: 2_000)
      {manager, _servers} = start_manager([@a], [me, entry(@peer, status: :booting)])

      assert :ok = MapManager.reconcile(manager)
      refute Owner.local?(@a)

      assert_eventually(fn -> Owner.local?(@a) end)
    end

    test "of the earliest of the nodes booting together does not wait" do
      me = entry(node(), status: :booting, started_at: 1_000)

      {manager, _servers} =
        start_manager([@a], [me, entry(@peer, status: :booting, started_at: 2_000)])

      assert :ok = MapManager.reconcile(manager)

      assert Owner.local?(@a)
    end

    @tag :capture_log
    test "of a node with no zone entry places nothing until the entry is there" do
      {manager, servers} = start_manager([@a], [entry(@peer)])

      assert :ok = MapManager.reconcile(manager)
      refute Owner.local?(@a)

      Agent.update(servers, fn entries -> [entry(node(), status: :booting) | entries] end)
      assert :ok = MapManager.reconcile(manager)

      assert Owner.local?(@a)
    end

    test "of a lone node does not wait" do
      {manager, _servers} = start_manager([@a], [entry(node(), status: :booting)])

      assert :ok = MapManager.reconcile(manager)

      assert Owner.local?(@a)
    end

    test "of a named zone does not wait, and the zone wants only its declared maps" do
      Placement.reload(
        config: [zone: "castles", zones: %{"castles" => ["@castles"]}],
        maps: ~w(prontera aldeg_cas01 aldeg_cas02),
        castle_maps: ~w(aldeg_cas01 aldeg_cas02)
      )

      me = entry(node(), status: :booting, zone: "castles", started_at: 2_000)
      {manager, _servers} = start_manager([@a], [me, entry(@peer, status: :booting)])

      assert :ok = MapManager.reconcile(manager)

      assert Owner.local?(@a)
      assert Enum.sort(MapManager.wanted()) == ~w(aldeg_cas01 aldeg_cas02)
    end
  end

  describe "a named zone booting" do
    setup do
      Placement.reload(
        config: [zone: "castles", zones: %{"castles" => ["@castles"]}],
        maps: ~w(prontera aldeg_cas01),
        castle_maps: ~w(aldeg_cas01)
      )
    end

    test "with no unnamed node warns that the maps no zone lists run nowhere" do
      me = entry(node(), status: :booting, zone: "castles")

      log =
        capture_log(fn ->
          {manager, _servers} = start_manager([@a], [me, entry(@peer, zone: "fields")])
          assert :ok = MapManager.reconcile(manager)
        end)

      # prontera and the world unit.
      assert log =~ "the 2 maps that no zone lists run nowhere"
    end

    test "beside an unnamed node does not warn" do
      me = entry(node(), status: :booting, zone: "castles")

      log =
        capture_log(fn ->
          {manager, _servers} = start_manager([@a], [me, entry(@peer)])
          assert :ok = MapManager.reconcile(manager)
        end)

      refute log =~ "run nowhere"
    end
  end

  describe "a node whose table differs from an earlier node's" do
    test "starts no map and halts" do
      me = entry(node(), status: :booting, started_at: 2_000)
      peer = entry(@peer, fingerprint: "other table")

      log =
        capture_log(fn ->
          {manager, _servers} = start_manager([@a], [me, peer])
          assert :ok = MapManager.reconcile(manager)
        end)

      assert_receive {:halted, message}
      assert log =~ message
      refute Owner.local?(@a)
      refute_receive {:halted, _again}
    end

    test "stops the maps it runs when the other node shows up after it placed" do
      me = entry(node(), started_at: 2_000)
      {manager, servers} = start_manager([@a], [me])
      :ok = MapManager.reconcile(manager)
      assert Owner.local?(@a)

      Agent.update(servers, fn _entries -> [me, entry(@peer, fingerprint: "other table")] end)

      capture_log(fn ->
        assert :ok = MapManager.reconcile(manager)
        assert_receive {:halted, _message}
        assert_eventually(fn -> not Owner.local?(@a) end)
      end)

      # A halted manager starts nothing again.
      refute_eventually(fn -> Owner.local?(@a) end)
    end
  end

  test "a reconcile follows a node joining or leaving" do
    # Only the node event can run the reconcile this test waits for.
    set_placement(:reconcile_interval_ms, 60_000)
    {:ok, wanted} = Agent.start_link(fn -> [@a] end)

    opts = [
      name: nil,
      wanted: fn -> Agent.get(wanted, & &1) end,
      servers: fn -> [entry(node())] end
    ]

    manager = start_supervised!({MapManager, opts})
    :ok = MapManager.reconcile(manager)

    Agent.update(wanted, fn _maps -> [@a, @b] end)
    send(manager, {:nodedown, @peer, %{node_type: :visible}})

    refute Owner.local?(@b)
    assert_eventually(fn -> Owner.local?(@b) end)
  end

  @tag :capture_log
  test "players on a map that moved elsewhere are kicked" do
    {:ok, wanted} = Agent.start_link(fn -> [@a] end)

    opts = [
      name: nil,
      wanted: fn -> Agent.get(wanted, & &1) end,
      servers: fn -> [entry(node())] end
    ]

    manager = start_supervised!({MapManager, opts})
    :ok = MapManager.reconcile(manager)

    account_id = System.unique_integer([:positive])
    add_player(@a, account_id)
    :ok = PubSub.subscribe_to_kicks(account_id)

    # The unit ends and the map, which another node now wants, runs nowhere
    # for a while.
    Agent.update(wanted, fn _maps -> [] end)
    Process.exit(unit(@a), :kill)
    assert_eventually(fn -> Owner.lookup(@a) == :down end)
    assert :ok = MapManager.reconcile(manager)
    refute_receive {:player_event, _kick}

    remote = [key: Owner.cluster_key(@a), value: %{node: @peer, zone: nil}, anchor: self()]

    assert_eventually(fn ->
      match?(
        {:ok, _pid},
        DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, remote})
      )
    end)

    assert :ok = MapManager.reconcile(manager)

    assert_receive {:player_event,
                    %{event: "kick_connection", account_id: ^account_id, reason: :map_moved}}

    assert :ok = MapManager.reconcile(manager)
    refute_receive {:player_event, _again}
  end

  @tag :capture_log
  test "players stay when their map's unit dies and is started again here" do
    {manager, _servers} = start_manager([@a], [entry(node())])
    :ok = MapManager.reconcile(manager)

    account_id = System.unique_integer([:positive])
    char_id = add_player(@a, account_id)
    :ok = PubSub.subscribe_to_kicks(account_id)

    unit = unit(@a)
    Process.exit(unit, :kill)

    assert_eventually(fn -> Owner.local?(@a) and unit != unit(@a) end)
    refute_receive {:player_event, _kick}
    assert SpatialIndex.get_players_on_map(@a) == [char_id]
  end
end
