defmodule Aesir.ZoneServer.LoginReplicationDistributedTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.SessionAuth
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log

  setup :set_mimic_from_context

  setup_all do
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: ["lagged_login"])
    %{peer: peer}
  end

  test "an unanswered peer refuses login before character load", %{peer: peer} do
    id = System.unique_integer([:positive])
    session = %{username: "lag", login_id1: 1, login_id2: 2, auth_code: 3}
    :ok = SessionManager.create_session(id, session)
    on_exit(fn -> SessionManager.end_session(id) end)
    {:ok, token} = SessionManager.issue_zone_token(id, id)

    auth = %SessionAuth{
      account_id: id,
      char_id: id,
      login_id1: 1,
      login_id2: 2,
      zone_auth_token: token
    }

    reject(&CharacterLoader.load_character/2)

    os_pid = to_string(:erpc.call(peer, :os, :getpid, []))
    {_, 0} = System.cmd("kill", ["-STOP", os_pid])

    try do
      assert {:error, :already_online} = ZoneServer.handle_message(auth, :control, %{})
    after
      {_, 0} = System.cmd("kill", ["-CONT", os_pid])
    end
  end

  test "takeover waits for logout before the peer's registration replicates", %{peer: peer} do
    id = System.unique_integer([:positive])
    player = %PlayerState{character_id: id, account_id: id, character_name: "Traveler"}
    holder = Node.spawn(peer, ZonePeer, :report, [self(), :holder])

    :sys.suspend(Cluster.registry())

    try do
      {:ok, _} = :erpc.call(peer, Directory, :register, [player, holder])
      assert {:error, :not_online} = Directory.whereis(id)
      login = Task.async(fn -> PlayerSupervisor.take_over(id) end)
      assert_receive {:holder, {:logout, :taken_over}}, 2_000
      assert Task.yield(login, 0) == nil
      Process.exit(holder, :kill)
      assert :ok = Task.await(login)
    after
      :sys.resume(Cluster.registry())
    end
  end
end
