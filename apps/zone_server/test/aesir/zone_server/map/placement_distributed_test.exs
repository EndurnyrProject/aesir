defmodule Aesir.ZoneServer.Map.PlacementDistributedTest do
  @moduledoc """
  Map placement across real peer nodes: each peer runs the real reconciler,
  units and keepers (`Aesir.ZoneServer.StandInZone`) with units that hold no
  map state, so a peer needs neither the NPC corpus nor a database.

  Excluded from the default run, because it boots peer BEAM nodes:

      ERL_FLAGS="-kernel prevent_overlapping_partitions false" mix test --only distributed

  The node running the tests is a zone node of another cluster id; the peers
  use made-up map names so that it never answers for one of their maps.
  """
  use ExUnit.Case

  import Aesir.TestWait

  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.StandInZone

  @moduletag :distributed
  @moduletag timeout: 180_000
  # Peer nodes and registry replication: visibility is seconds away.
  @cluster_wait 20_000
  @world "@world"

  setup do
    :ok = LocalCluster.start()
    {:ok, cluster} = LocalCluster.start_link(2, applications: [:commons])
    {:ok, [n1, n2]} = LocalCluster.nodes(cluster)

    on_exit(fn ->
      if Process.alive?(cluster), do: LocalCluster.stop(cluster)
    end)

    id = System.unique_integer([:positive])
    maps = for n <- 1..24, do: "placement_#{id}_#{n}"

    {:ok, cluster: cluster, n1: n1, n2: n2, cluster_id: "placement_#{id}", maps: maps}
  end

  # Zone options of a peer: the cluster, the maps and, when given, the table.
  defp zone(ctx, opts \\ []), do: [cluster_id: ctx.cluster_id, maps: ctx.maps] ++ opts

  defp register(node, opts), do: :ok = :rpc.call(node, StandInZone, :register, [opts])
  defp start(node), do: :ok = :rpc.call(node, StandInZone, :start, [])
  defp maps(node), do: :rpc.call(node, StandInZone, :maps, [])
  defp booted?(node), do: :rpc.call(node, StandInZone, :booted?, []) == true
  defp all_maps(ctx), do: Enum.sort([@world | ctx.maps])

  # Every node sees `count` zone entries of the test's cluster.
  defp await_entries(nodes, count, ctx) do
    assert_eventually(
      fn ->
        Enum.all?(nodes, fn node ->
          entries = :rpc.call(node, SessionManager, :get_servers, [:zone_server])

          is_list(entries) and
            Enum.count(entries, &(&1.metadata[:cluster_id] == ctx.cluster_id)) == count
        end)
      end,
      @cluster_wait
    )
  end

  # Announces and starts one zone, and waits for its boot batch.
  defp boot(node, opts) do
    register(node, opts)
    start(node)
    assert_eventually(fn -> booted?(node) end, @cluster_wait)
  end

  # Announces the zones, then starts them at the same moment.
  defp boot_together(zones, ctx) do
    for {node, opts} <- zones, do: register(node, opts)
    nodes = Enum.map(zones, &elem(&1, 0))
    await_entries(nodes, length(nodes), ctx)
    Enum.each(nodes, &start/1)
    assert_eventually(fn -> Enum.all?(nodes, &booted?/1) end, @cluster_wait)
  end

  defp new_peer(cluster) do
    {:ok, before} = LocalCluster.nodes(cluster)
    {:ok, _members} = LocalCluster.start(cluster, 1)
    {:ok, now} = LocalCluster.nodes(cluster)
    [node] = now -- before
    node
  end

  test "nodes started together share the automatic maps and each map has one owner",
       %{n1: n1, n2: n2} = ctx do
    boot_together([{n1, zone(ctx)}, {n2, zone(ctx)}], ctx)

    assert_eventually(fn -> Enum.sort(maps(n1) ++ maps(n2)) == all_maps(ctx) end, @cluster_wait)
    assert maps(n1) != []
    assert maps(n2) != []
  end

  test "a declared map runs only on its zone", %{n1: n1, n2: n2} = ctx do
    declared = Enum.take(ctx.maps, 2)
    table = [zones: %{"castles" => declared}]

    boot_together([{n1, zone(ctx, table)}, {n2, zone(ctx, [zone: "castles"] ++ table)}], ctx)

    assert_eventually(fn -> maps(n2) == Enum.sort(declared) end, @cluster_wait)
    assert_eventually(fn -> maps(n1) == all_maps(ctx) -- declared end, @cluster_wait)
  end

  test "an unnamed node's maps restart on the survivor when it dies",
       %{cluster: cluster, n1: n1, n2: n2} = ctx do
    boot_together([{n1, zone(ctx)}, {n2, zone(ctx)}], ctx)
    assert_eventually(fn -> Enum.sort(maps(n1) ++ maps(n2)) == all_maps(ctx) end, @cluster_wait)
    assert maps(n2) != []

    :ok = LocalCluster.stop(cluster, n2)

    assert_eventually(fn -> maps(n1) == all_maps(ctx) end, @cluster_wait)
  end

  test "a named zone's maps stay down when it dies and come back when it returns",
       %{cluster: cluster, n1: n1, n2: n2} = ctx do
    declared = Enum.take(ctx.maps, 2)
    table = [zones: %{"castles" => declared}]
    castles = zone(ctx, [zone: "castles"] ++ table)

    boot_together([{n1, zone(ctx, table)}, {n2, castles}], ctx)
    assert_eventually(fn -> maps(n2) == Enum.sort(declared) end, @cluster_wait)

    :ok = LocalCluster.stop(cluster, n2)

    assert_eventually(
      fn -> Enum.all?(declared, &(:rpc.call(n1, Owner, :lookup, [&1]) == :down)) end,
      @cluster_wait
    )

    # Several reconciles of the survivor pass.
    refute_eventually(fn -> Enum.any?(declared, &(&1 in maps(n1))) end, 2_500)

    n3 = new_peer(cluster)
    boot(n3, castles)

    assert_eventually(fn -> maps(n3) == Enum.sort(declared) end, @cluster_wait)
    assert maps(n1) == all_maps(ctx) -- declared
  end

  test "a newcomer does not take a map an established node runs", %{n1: n1, n2: n2} = ctx do
    boot(n1, zone(ctx))
    assert_eventually(fn -> maps(n1) == all_maps(ctx) end, @cluster_wait)

    boot(n2, zone(ctx))

    # Several reconciles of both nodes pass.
    refute_eventually(fn -> maps(n2) != [] end, 2_500)
    assert maps(n1) == all_maps(ctx)
  end

  test "a node that rejoins takes no map", %{cluster: cluster, n1: n1, n2: n2} = ctx do
    boot_together([{n1, zone(ctx)}, {n2, zone(ctx)}], ctx)
    assert_eventually(fn -> Enum.sort(maps(n1) ++ maps(n2)) == all_maps(ctx) end, @cluster_wait)

    :ok = LocalCluster.stop(cluster, n2)
    assert_eventually(fn -> maps(n1) == all_maps(ctx) end, @cluster_wait)

    n3 = new_peer(cluster)
    boot(n3, zone(ctx))

    refute_eventually(fn -> maps(n3) != [] end, 2_500)
    assert maps(n1) == all_maps(ctx)
  end

  test "a node with a different placement table halts", %{n1: n1, n2: n2} = ctx do
    boot(n1, zone(ctx))
    assert_eventually(fn -> maps(n1) == all_maps(ctx) end, @cluster_wait)

    register(n2, zone(ctx, zones: %{"castles" => Enum.take(ctx.maps, 2)}))
    await_entries([n1, n2], 2, ctx)
    start(n2)

    assert_eventually(fn -> is_binary(:rpc.call(n2, StandInZone, :halted, [])) end, @cluster_wait)
    message = :rpc.call(n2, StandInZone, :halted, [])
    assert message =~ "#{n1}"
    assert message =~ "#{n2}"
    assert_eventually(fn -> maps(n2) == [] end, @cluster_wait)
    assert :rpc.call(n1, StandInZone, :halted, []) == nil
    assert maps(n1) == all_maps(ctx)
  end
end
