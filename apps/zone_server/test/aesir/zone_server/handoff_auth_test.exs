defmodule Aesir.ZoneServer.HandoffAuthTest do
  # Supervised sessions use the shared sandbox and unseeded registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestWait

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.Network.QuicConnection
  alias Aesir.Commons.Network.QuinnetCodec
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.EnterAck
  alias Aesir.Net.Envelope
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.SessionAuth
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @names Aesir.ZoneServer.ProcessRegistry

  defmodule FakeTransport do
    @moduledoc false

    alias Aesir.Commons.Network.QuinnetCodec
    alias Aesir.Net.Envelope

    def open_unidirectional_stream(_conn), do: {:ok, 200}

    def send_data(conn, _sid, frame, _fin) do
      {:ok, _channel, payload, ""} = QuinnetCodec.decode_reliable(frame)
      {:ok, %Envelope{body: body}} = Envelope.decode(payload)
      send(conn, {:frame, body})
      :ok
    end

    def close(_conn, :normal), do: :ok
  end

  setup :set_mimic_from_context

  setup do
    %{id: id, account_id: account} = character = insert(:prontera_character)

    :ok =
      SessionManager.create_session(account, %{
        username: "arrival",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    {:ok, source} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: self()
      })

    reject(&CharacterLoader.load_character/2)
    reject(&PlayerSupervisor.take_over/1)

    on_exit(fn ->
      if Process.alive?(source), do: GenServer.stop(source)
      SessionManager.end_session(account)
    end)

    {:ok, id: id, account: account, source: source}
  end

  test "the client enters at the imported cell, ahead of what was held for it", ctx do
    %{id: id, account: account, source: source} = ctx
    token = redirect(ctx)
    {:ok, user} = SessionManager.get_online_user(account)
    :ok = SessionManager.rebind_online(account, %{user | server_node: :left@node}, source)
    send(source, {:send, :world, {:chat_notice, %ChatNotice{text: "held"}}})

    connection = connect()
    send_message(connection, :control, {:session_auth, auth(ctx, token)})

    assert_receive {:frame, first}, 2_000
    assert {:enter_ack, %EnterAck{account_id: ^account, x: 120, y: 100}} = first
    assert_receive {:frame, {:chat_notice, %{text: "held"}}}

    {:ok, %{pid: target}} = Directory.whereis(id)
    assert target != source

    assert {:ok, %{character_id: ^id, server_node: here}} =
             SessionManager.get_online_user(account)

    assert here == node()

    assert :sys.get_state(target).game_state.pending_map_load == :warp
    assert SpatialIndex.get_position(id) == {:error, :not_found}
    send_message(connection, :gameplay, {:map_loaded, %MapLoaded{}})
    assert_eventually(fn -> SpatialIndex.get_position(id) == {:ok, {120, 100, "prontera"}} end)
    assert :sys.get_state(target).game_state.pending_map_load == nil

    end_with(connection, target)
  end

  test "only its account and character use the token, and only once", ctx do
    %{id: id} = ctx
    auth = auth(ctx, redirect(ctx))

    assert {:error, :invalid_credentials} = enter(%{auth | login_id2: 9})
    assert {:error, :invalid_zone_token} = enter(%{auth | char_id: id + 1})

    assert {:ok, %{player_session_pid: target}, [{:enter_ack, %EnterAck{}}]} = enter(auth)

    assert {:error, :invalid_zone_token} = enter(auth)
    assert Process.alive?(target)
    assert {:ok, %{pid: ^target}} = Directory.whereis(id)
    GenServer.stop(target)
  end

  test "without token enforcement a move is still finished only by its token, once", ctx do
    %{id: id, account: account} = ctx
    Application.put_env(:zone_server, :enforce_zone_auth_token, false)
    on_exit(fn -> Application.put_env(:zone_server, :enforce_zone_auth_token, true) end)
    auth = auth(ctx, redirect(ctx))

    for wrong <- [%{char_id: id + 1}, %{zone_auth_token: <<1>>}, %{zone_auth_token: ""}] do
      assert {:error, :invalid_zone_token} = enter(Map.merge(auth, wrong))
    end

    assert {:ok, %{player_session_pid: target}, [{:enter_ack, %EnterAck{}}]} = enter(auth)
    assert {:error, :invalid_zone_token} = enter(auth)

    {:ok, _selected} = SessionManager.issue_zone_token(account, id)
    assert {:error, :invalid_zone_token} = enter(auth)

    assert Process.alive?(target)
    assert {:ok, %{pid: ^target}} = Directory.whereis(id)
    GenServer.stop(target)
  end

  test "a map this node does not run leaves the player with the session it left", ctx do
    Placement.reload(maps: ["elsewhere"])
    on_exit(fn -> Placement.reload(maps: []) end)
    token = redirect(ctx, "elsewhere")
    reject(&PlayerSupervisor.start_player/1)

    assert {:error, :map_unavailable} = enter(auth(ctx, token))
    assert %Handoff{waiting: nil} = :sys.get_state(ctx.source).handoff
  end

  test "a character that already has a session here is not taken over", ctx do
    token = redirect(ctx)
    {:ok, _} = Registry.register(@names, {:player_session, ctx.id}, nil)

    assert {:error, :already_online} = enter(auth(ctx, token))
    assert %Handoff{waiting: nil} = :sys.get_state(ctx.source).handoff
  end

  test "a player whose session died on the way is refused", %{id: id, source: source} = ctx do
    token = redirect(ctx)
    ref = Process.monitor(source)
    Process.exit(source, :kill)
    assert_receive {:DOWN, ^ref, :process, ^source, :killed}

    assert {:error, :handoff_failed} = enter(auth(ctx, token))
    assert_eventually(fn -> Registry.lookup(@names, {:player_session, id}) == [] end)
    UnitRegistry.unregister_player(id, source)
  end

  test "a presence lost to another login leaves no session here and the save to the source",
       ctx do
    %{id: id, account: account, source: source} = ctx
    test = self()
    token = redirect(ctx)
    :ok = SessionManager.set_user_online(account, :char_server)

    stub(CharacterPersistence, :update_position, fn char, x, y, map ->
      send(test, {:position, self(), {map, x, y}})
      call_original(CharacterPersistence, :update_position, [char, x, y, map])
    end)

    ref = Process.monitor(source)
    assert {:error, :handoff_failed} = enter(auth(ctx, token))
    assert_receive {:DOWN, ^ref, :process, ^source, :handoff_failed}, 2_000

    # One write before the move and one for the logout.
    for _ <- 1..2, do: assert_received({:position, ^source, {"prontera", 120, 100}})
    refute_received {:position, _, _}

    assert_eventually(fn -> Registry.lookup(@names, {:player_session, id}) == [] end)
    assert {:ok, %{server_type: :char_server}} = SessionManager.get_online_user(account)
  end

  test "an arrival completed after its client was refused logs out", ctx do
    %{account: account, source: source} = ctx
    test = self()
    token = redirect(ctx)
    :sys.suspend(source)

    stub(PlayerSession, :await_import, fn pid ->
      send(test, {:gave_up, pid})
      {:error, :handoff_failed}
    end)

    connection = connect()
    closed = Process.monitor(connection)
    send_message(connection, :control, {:session_auth, auth(ctx, token)})
    assert_receive {:gave_up, target}, 2_000
    ref = Process.monitor(target)
    assert_receive {:DOWN, ^closed, :process, ^connection, :normal}
    :sys.resume(source)

    assert_receive {:DOWN, ^ref, :process, ^target, :normal}, 2_000
    refute_received {:frame, _}
    assert_eventually(fn -> SessionManager.get_online_user(account) == {:error, :not_found} end)
  end

  test "an arrived player keeps its presence through a combat logout it hears of late", ctx do
    %{id: id, account: account} = ctx
    connection = connect()
    send_message(connection, :control, {:session_auth, auth(ctx, redirect(ctx))})
    assert_receive {:frame, {:enter_ack, _}}, 2_000
    {:ok, %{pid: target}} = Directory.whereis(id)
    :sys.replace_state(target, &%{&1 | canlog_at: System.monotonic_time(:millisecond)})
    [{presence, _user}] = Horde.Registry.lookup(Cluster.registry(), {:online, account})

    :sys.suspend(target)
    GenServer.stop(connection)
    assert %{character_id: ^id} = Entry.value(presence)
    :sys.resume(target)

    assert_eventually(fn -> is_reference(:sys.get_state(target).lingering) end)
    GenServer.stop(target)
  end

  # Gives the session a client on its way here, and answers the token it carries.
  defp redirect(%{id: id, account: account, source: source}, map \\ "prontera") do
    {:ok, token} = SessionManager.issue_zone_token(account, id, %{from: source, map: map})

    :sys.replace_state(source, fn state ->
      # Only the source VM would have this local name.
      Registry.unregister(@names, {:player_session, id})
      ticket = %{node: node(), map: map, ip: "127.0.0.1", port: 5133, token: token}
      player = %{state.game_state | map_name: map, x: 120, y: 100, pending_map_load: :warp}
      Handoff.begin(%{state | game_state: player, handoff: %Handoff{ticket: ticket}})
    end)

    token
  end

  defp auth(%{id: id, account: account}, token) do
    %SessionAuth{
      account_id: account,
      char_id: id,
      login_id1: 1,
      login_id2: 2,
      zone_auth_token: token
    }
  end

  # Enters with the test process as the connection.
  defp enter(auth), do: ZoneServer.handle_message(auth, :control, %{})

  defp connect do
    {:ok, connection} =
      GenServer.start(QuicConnection,
        conn: self(),
        transport: FakeTransport,
        impl_module: ZoneServer
      )

    connection
  end

  defp send_message(connection, channel, body) do
    {:ok, payload, _size} = Envelope.encode(%Envelope{body: body})

    frame =
      QuinnetCodec.encode_reliable(
        QuinnetCodec.channel_id(channel),
        IO.iodata_to_binary(payload)
      )

    send(connection, {:quic, self(), {:stream_data, 0, frame, false}})
  end

  defp end_with(connection, target) do
    ref = Process.monitor(target)
    GenServer.stop(connection)
    assert_receive {:DOWN, ^ref, :process, ^target, :normal}, 2_000
  end
end
