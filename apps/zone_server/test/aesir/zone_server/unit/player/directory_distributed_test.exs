defmodule Aesir.ZoneServer.Unit.Player.DirectoryDistributedTest do
  use ExUnit.Case, async: false

  import Aesir.TestWait
  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed

  test "peer sees the identity before and after rebind and follows a stale route" do
    id = System.unique_integer([:positive])
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: ["directory_#{id}"])

    {:ok, _tables} =
      :erpc.call(peer, DynamicSupervisor, :start_child, [Cluster.owner_supervisor(), EtsTable])

    player = %PlayerState{character_id: id, account_id: id, character_name: "Traveler#{id}"}
    {:ok, entry} = Directory.register(player)
    {:ok, identity} = Directory.whereis(id)

    assert_eventually(
      fn -> :erpc.call(peer, Directory, :by_account, [id]) == {:ok, identity} end,
      20_000
    )

    target = Node.spawn(peer, Process, :sleep, [:infinity])
    :ok = :erpc.call(peer, UnitRegistry, :register_player, [player, target])
    :ok = UnitRegistry.mark_moved(id, target)
    on_exit(fn -> UnitRegistry.clear_moved(id, target) end)
    assert {:ok, {^player, ^target}} = Directory.view(id)
    assert {:ok, ^peer} = Directory.on_node(id, :erlang, :node, [])

    moved = %{identity | pid: target}
    :ok = :erpc.call(peer, Entry, :rebind, [entry, moved, target])

    assert_eventually(
      fn -> :erpc.call(peer, Directory, :by_name, [player.character_name]) == {:ok, moved} end,
      20_000
    )

    assert {:ok, ^moved} = Directory.whereis(id)
    assert {:error, :unconfirmed} = Directory.on_node(id, Process, :sleep, [1_500])
  end
end
