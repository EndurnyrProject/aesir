defmodule Aesir.ZoneServer.Map.OwnerCallDistributedTest do
  use ExUnit.Case, async: false

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed

  setup_all do
    map = "call_#{System.unique_integer([:positive])}"
    stale = map <> "_stale"
    opts = [cluster_id: map, maps: [map, stale], zones: %{"absent" => [stale]}]
    peer = ZonePeer.start(opts)
    on_exit(fn -> Placement.reload(maps: []) end)
    :ok = Placement.reload(config: [], maps: [map, stale], castle_maps: [])

    for name <- [map, stale] do
      entry = [key: Owner.cluster_key(name), value: %{node: peer, zone: nil}, anchor: self()]
      {:ok, _pid} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, entry})
    end

    {:ok, peer: peer, map: map, stale: stale}
  end

  test "runs on the owner and preserves its exception stack", %{peer: peer, map: map} do
    assert {:ok, ^peer} = Owner.call(map, :erlang, :node, [])

    try do
      Owner.call(map, Map, :fetch!, [%{}, :missing])
      flunk("expected a missing key")
    rescue
      KeyError -> assert [{:erlang, :map_get, _, _} | _] = __STACKTRACE__
    end
  end

  test "ownership changes twice before execution", %{stale: map} do
    trace = :trace.session_create(:owner_calls, self(), [])
    :trace.function(trace, {Owner, :lookup, 1}, true, [:local, :call_count])
    assert {:error, :map_unavailable} = Owner.call(map, :erlang, :error, [:ran])
    assert {:call_count, 2} = :trace.info(trace, {Owner, :lookup, 1}, :call_count)
    :trace.session_destroy(trace)
  end

  test "a timed out write runs once and a read gets one retry", %{map: map} do
    assert {:error, :unconfirmed} =
             Owner.call(map, ZonePeer, :late_effect, [self(), :write], timeout: 100)

    assert {:error, :map_unavailable} =
             Owner.call(map, ZonePeer, :late_effect, [self(), :read], kind: :read, timeout: 100)

    assert_receive :write, 1_000
    assert_receive :read, 1_000
    assert_receive :read, 1_000
    refute_receive :write, 300
    refute_received :read
  end
end
