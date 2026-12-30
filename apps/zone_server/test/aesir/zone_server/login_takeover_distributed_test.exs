defmodule Aesir.ZoneServer.LoginTakeoverDistributedTest do
  @moduledoc "A login on this node for a character whose session runs on another."
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestWait

  alias Aesir.Commons.SessionManager
  alias Aesir.Net.EnterAck
  alias Aesir.Net.SessionAuth
  alias Aesir.Repo
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: UnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log

  setup :set_mimic_from_context

  setup_all do
    peer = start_peer(ServerInfo.cluster_id())
    # What a logout on the peer needs and the lightweight zone does not start.
    :ok = :erpc.call(peer, Application, :ensure_loaded, [:zone_server])
    :ok = :erpc.call(peer, StatusRegistry, :load_definitions, [])
    {:ok, _pid} = :erpc.call(peer, GenServer, :start, [UnitManager, [], [name: UnitManager]])
    %{peer: peer}
  end

  test "the login reads what the other node's session saved and can hold the character", %{
    peer: peer
  } do
    :ok = ZonePeer.use_database(peer)
    row = Aesir.Factory.build(:prontera_character)
    %{id: id} = character = :erpc.call(peer, Repo, :insert!, [row])

    player = PlayerState.new(character)
    stats = Calculator.calculate_stats(player.stats)

    session =
      ZonePeer.start_session(peer, %SessionState{
        game_state: %{player | pending_map_load: nil, stats: stats, x: 33, y: 44},
        connection_pid: self(),
        connection_monitor_ref: :erpc.call(peer, :erlang, :make_ref, [])
      })

    assert_eventually(fn -> match?({:ok, %{pid: ^session}}, Directory.whereis(id)) end, 20_000)

    stub(CharacterLoader, :load_character, fn id, account ->
      :erpc.call(peer, CharacterLoader, :load_character, [id, account])
    end)

    stub(PlayerSupervisor, :start_player, fn %{character: loaded} ->
      {:ok, _entry} = Directory.register(PlayerState.new(loaded))
      {:ok, self()}
    end)

    assert {:ok, _session, [{:enter_ack, %EnterAck{x: 33, y: 44}}]} = login(character)
    refute :erpc.call(peer, Process, :alive?, [session])
  end

  test "a connection lost before the other node's session stopped refuses the login" do
    # A peer of its own, for it ends once this node drops it. One unnamed zone per cluster.
    peer = start_peer("lost_takeover")
    id = System.unique_integer([:positive])
    character = Aesir.Factory.build(:prontera_character, id: id, account_id: id)
    holder = Node.spawn(peer, Process, :sleep, [:infinity])
    :ok = DirectoryHelpers.register_player(PlayerState.new(character), holder)
    :ok = UnitRegistry.unregister_player(id, holder)
    reject(&CharacterLoader.load_character/2)

    cut =
      Task.async(fn ->
        asked = {:message_queue_len, 1}

        assert_eventually(fn ->
          :erpc.call(peer, Process, :info, [holder, :message_queue_len]) == asked
        end)

        Node.disconnect(peer)
      end)

    assert {:error, :already_online} = login(character)
    assert Task.await(cut)
  end

  defp start_peer(cluster_id) do
    map = "takeover_#{System.unique_integer([:positive])}"
    ZonePeer.start(cluster_id: cluster_id, maps: [map])
  end

  defp login(%{id: id, account_id: account}) do
    session = %{username: "takeover", login_id1: 1, login_id2: 2, auth_code: 3}
    :ok = SessionManager.create_session(account, session)
    on_exit(fn -> SessionManager.end_session(account) end)
    {:ok, token} = SessionManager.issue_zone_token(account, id)

    ZoneServer.handle_message(
      %SessionAuth{
        account_id: account,
        char_id: id,
        login_id1: 1,
        login_id2: 2,
        zone_auth_token: token
      },
      :control,
      %{}
    )
  end
end
