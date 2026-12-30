defmodule Aesir.ZoneServer.Unit.Player.HandoffLimboTest do
  @moduledoc """
  A player on the way to another zone node, from the ticket to the reconnect:
  its session here keeps the character, holds what the client is sent and
  leaves as any logout when the client does not arrive.
  """

  # Supervised sessions use the shared sandbox and unseeded registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestWait
  import Aesir.ZoneServer.SessionHelpers, only: [read_session_timer: 2]

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.ZoneServerInfo
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @zone "handoff_limbo_zone"
  @castle "aldeg_cas01"
  @hat 2220
  @hat_view 16
  @map_registry Aesir.ZoneServer.MapRegistry

  defmodule QuitNpc do
    use Aesir.ZoneServer.Npc, spawn: []

    @impl true
    def on_talk(ctx), do: ctx
  end

  setup :set_mimic_from_context

  setup do
    character = insert(:prontera_character, save_map: "payon", save_x: 162, save_y: 58)
    %{id: id, account_id: account} = character

    :ok =
      SessionManager.create_session(account, %{
        username: "limbo",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    :ok =
      SessionManager.register_server(@zone, :zone_server, {127, 0, 0, 1}, 5133, 10, %{
        cluster_id: ServerInfo.cluster_id()
      })

    connection = start_connection()

    {:ok, session} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: connection
      })

    # As an arrival from another node leaves it: the presence follows the connection.
    {:ok, user} = SessionManager.get_online_user(account)
    :ok = SessionManager.rebind_online(account, user, connection)

    on_exit(fn ->
      if Process.alive?(session), do: GenServer.stop(session)
      SessionManager.unregister_server(@zone)
      SessionManager.end_session(account)
    end)

    {:ok, id: id, account: account, connection: connection, session: session}
  end

  describe "prepare/3" do
    test "issues a ticket for the destination and sends nothing yet", ctx do
      %{session: session, connection: connection} = ctx

      in_session(session, fn state ->
        {:ok, state} = Handoff.prepare(state, node(), "geffen")
        state
      end)

      state = :sys.get_state(session)
      assert %Handoff{began_at: nil, ticket: %{token: token} = ticket} = state.handoff

      assert ticket == %{
               node: node(),
               ip: "127.0.0.1",
               port: 5133,
               token: token,
               map: "geffen"
             }

      assert state.connection_pid == connection
      refute_received {:client, _message}

      assert SessionManager.consume_zone_token(ctx.account, ctx.id, token) ==
               {:handoff, %{from: session, map: "geffen"}}
    end

    test "leaves the player where it stands when the destination has no online zone", ctx do
      assert refused?(ctx, :nowhere@nohost)
    end

    test "leaves the player where it stands when its account session is gone", ctx do
      SessionManager.end_session(ctx.account)
      assert refused?(ctx, node())
    end
  end

  describe "begin/1" do
    test "redirects the client, then lets its connection go without lingering", ctx do
      %{id: id, account: account, session: session} = ctx
      :ok = Lifecycle.subscribe()
      :sys.replace_state(session, &%{&1 | canlog_at: System.monotonic_time(:millisecond)})
      before = System.monotonic_time(:millisecond)

      %Handoff{ticket: %{token: token}} = handoff = redirect(ctx)

      assert_receive {:client, first}
      assert {:send, :control, {:zone_server_info, info}} = first

      assert info == %ZoneServerInfo{
               char_id: id,
               map_name: "geffen",
               ip: "127.0.0.1",
               port: 5133,
               auth_token: token
             }

      assert_receive {:client, second}
      assert second == :session_moved
      assert handoff.began_at in before..System.monotonic_time(:millisecond)
      assert read_session_timer(session, handoff.deadline) in 29_000..30_000

      presence = presence_entry(account)
      close_connection(ctx)

      state = :sys.get_state(session)
      assert state.lingering == nil
      assert state.handoff == handoff

      # Nobody left or entered the game: the account is still online with this character.
      :sys.get_state(presence)
      assert {:ok, %{character_id: ^id}} = SessionManager.get_online_user(account)
      refute_received {:unit_lifecycle, %{unit_id: ^id}}
    end

    test "keeps what the client is sent in order while the character goes on", ctx do
      %{session: session} = ctx
      %{game_state: %{zeny: zeny}} = :sys.get_state(session)
      redirect(ctx)

      PlayerSession.send_packet(session, notice("first"))
      :sys.get_state(session)
      send(session, {:send, :world, {:chat_notice, notice("from a script")}})
      :sys.get_state(session)
      PlayerSession.grant_zeny(session, 250)
      :sys.get_state(session)
      PlayerSession.send_packet(session, notice("last"))

      assert_eventually(fn -> match?([_, _, _ | _], notices(session)) end)

      assert notices(session) == ["first", "from a script", "last"]
      assert :sys.get_state(session).game_state.zeny == zeny + 250
      assert only_redirected?()
    end

    test "drops input the old connection had already forwarded", ctx do
      %{session: session} = ctx
      redirect(ctx)
      %{game_state: before} = :sys.get_state(session)

      PlayerSession.deliver_message(session, %MapLoaded{})
      PlayerSession.deliver_message(session, %MoveRequest{dest_x: 121, dest_y: 100})
      send(session, {:message, %MapLoaded{}, System.monotonic_time()})

      state = :sys.get_state(session)
      assert state.game_state == before
      assert state.handoff.outbox == []
    end

    test "holds warps asked for meanwhile, in order, for the arrival", ctx do
      %{session: session} = ctx
      redirect(ctx)
      %{game_state: before} = :sys.get_state(session)

      PlayerSession.warp(session, "payon", 100, 101)
      PlayerSession.warp_with_fee(session, :random, 0, 0, 100)
      assert {:ok, %{map_name: "geffen"}} = PlayerSession.script_apply(session, warp("izlude"))
      assert {:error, :map_not_found} = PlayerSession.script_apply(session, warp("no_such_map"))
      PlayerSession.eject_from_castle(session, 1, "geffen", 7)

      state = :sys.get_state(session)
      assert state.game_state == before

      assert state.handoff.deferred == [
               {:movement, {:warp, "payon", 100, 101}},
               {:movement, {:warp_with_fee, :random, 0, 0, 100}},
               {:movement, {:warp, "izlude", 128, 114}},
               {:movement, {:castle_ejection, 1, "geffen", 7}}
             ]
    end
  end

  describe "a client that does not arrive" do
    for ending <- [:deadline, :kick, :takeover, :script] do
      test "logs out where the move took it: #{ending}", ctx do
        assert saved_after(ctx, unquote(ending), "geffen") == {"geffen", 120, 100}
      end

      test "logs out to its save point from a map that keeps nobody: #{ending}", ctx do
        assert saved_after(ctx, unquote(ending), @castle) == {"payon", 162, 58}
      end
    end

    for {map_kind, flag?, saved, head_top} <- [
          {"an ordinary map", false, {"geffen", 120, 100}, @hat_view},
          {"a map that keeps nobody and hides costumes", true, {"payon", 162, 58}, 0}
        ] do
      test "logs out by the flags it left for when no node runs its map any more: #{map_kind}",
           ctx do
        %{id: id, session: session} = ctx
        run_map("geffen", nosave: unquote(flag?), nocostume: unquote(flag?))
        put_costume(session, @hat)

        position =
          saved_after(ctx, :deadline, "geffen", fn ->
            stop_map("geffen")
            # What walks that ended just before the departure still save.
            send(session, {:movement, :movement_completed})
            send(session, {:movement, :cast_walk_stopped})
          end)

        assert position == unquote(Macro.escape(saved))
        assert %Character{head_top: unquote(head_top)} = Repo.get!(Character, id)
        assert UnitRegistry.get_unit(:player, id) == {:error, :not_found}
      end
    end

    test "logs out by the flags it left for when its map's node fails to answer", ctx do
      stub(MapFlags, :flags, fn "geffen" -> %{nosave: true} end)
      fail = fn -> stub(MapFlags, :flags, fn "geffen" -> raise ArgumentError end) end

      assert saved_after(ctx, :deadline, "geffen", fail) == {"payon", 162, 58}
    end

    test "logs out by a flag its map gained meanwhile", ctx do
      run_map("geffen", nosave: false)
      gain = fn -> MapFlags.set_runtime("geffen", :nosave, true) end

      assert saved_after(ctx, :deadline, "geffen", gain) == {"payon", 162, 58}
    end

    test "an earlier move's deadline ends nothing", ctx do
      %Handoff{} = handoff = redirect(ctx)

      send(ctx.session, {:handoff, {:deadline, <<0::256>>}})

      assert :sys.get_state(ctx.session).handoff == handoff
    end

    test "leaves alone the token of a login made since", ctx do
      %{id: id, account: account, session: session} = ctx
      %Handoff{ticket: %{token: moved}} = redirect(ctx)
      {:ok, token} = SessionManager.issue_zone_token(account, id)

      ref = Process.monitor(session)
      send(session, {:handoff, {:deadline, moved}})

      assert_receive {:DOWN, ^ref, :process, ^session, :normal}, 2_000
      assert SessionManager.consume_zone_token(account, id, token) == :ok
    end

    test "cannot arrive any more while its last swing is still settling", ctx do
      %{id: id, account: account, session: session} = ctx
      %Handoff{ticket: %{token: token}} = redirect(ctx)
      swing = make_ref()

      in_session(session, fn state ->
        finish = &{:noreply, &1}
        parked = %{token: swing, monitor: make_ref(), finish: finish, inputs: []}
        %{state | parked_swing: parked}
      end)

      ref = Process.monitor(session)
      send(session, {:handoff, {:deadline, token}})
      :sys.get_state(session)

      assert SessionManager.consume_zone_token(account, id, token) ==
               {:error, :invalid_zone_token}

      send(session, {:combat, {:swing_resume, swing}})
      assert_receive {:DOWN, ^ref, :process, ^session, :normal}, 2_000
    end

    test "the logout script's frames are not sent round again", ctx do
      redirect(ctx)
      frame = {:send, :world, {:chat_notice, notice("bye")}}
      test = self()

      stub(NpcRegistry, :module_for_unit, fn _gid -> {:ok, {QuitNpc, nil}} end)

      stub(NpcSession, :call_home, fn _npc, _gid, _module, _function, _args ->
        script =
          spawn(fn ->
            send(test, frame)
            Process.sleep(50)
          end)

        {:ok, {:ok, script}}
      end)

      slot = %{timer: make_ref(), monitor: nil, gid: 1, npc_pid: self(), pending: [{100, "l"}]}
      state = %{:sys.get_state(ctx.session) | npc_timer: slot, connection_pid: self()}

      assert PlayerSession.terminate(:normal, state) == :ok
      refute_received ^frame
    end
  end

  # What a warp to another node does with the player's session: the ticket, the
  # departure and the redirect.
  defp redirect(%{session: session}, map \\ "geffen") do
    in_session(session, fn state ->
      {:ok, state} = Handoff.prepare(state, node(), map)
      player = PlayerState.relocate(state.game_state, map, 120, 100)
      Handoff.begin(StateCommit.commit(state, %{player | pending_map_load: :warp}))
    end)

    %{connection_pid: ^session, handoff: handoff} = :sys.get_state(session)
    handoff
  end

  defp in_session(session, fun), do: :sys.replace_state(session, fun)

  defp refused?(%{id: id, session: session}, node) do
    :ok = SpatialIndex.add_player(id, 150, 150, "prontera")
    test = self()

    before =
      in_session(session, fn state ->
        send(test, {:prepared, Handoff.prepare(state, node, "geffen")})
        state
      end)

    assert_received {:prepared, {:error, :map_unavailable}}
    assert :sys.get_state(session) == before
    assert before.handoff == nil
    assert id in SpatialIndex.get_players_on_map("prontera")
    {:ok, {_module, player, ^session}} = UnitRegistry.get_unit(:player, id)
    refute_received {:client, _message}
    player.map_name == "prontera"
  end

  # The position in the database after `ending` closed the move to `map`,
  # `meanwhile` having run on the way.
  defp saved_after(ctx, ending, map, meanwhile \\ fn -> :ok end) do
    %{id: id, account: account, session: session} = ctx
    :ok = Lifecycle.subscribe()
    %Handoff{ticket: %{token: token}} = redirect(ctx, map)
    meanwhile.()
    ref = Process.monitor(session)

    finish(ending, ctx, token)

    assert_receive {:DOWN, ^ref, :process, ^session, :normal}, 2_000

    assert SessionManager.consume_zone_token(account, id, token) ==
             {:error, :invalid_zone_token}

    assert_received {:unit_lifecycle, %{unit_id: ^id, reason: :disconnect, old_map: ^map}}
    refute_received {:unit_lifecycle, %{unit_id: ^id}}

    %Character{last_map: last_map, last_x: x, last_y: y} = Repo.get!(Character, id)
    {last_map, x, y}
  end

  # The destination as the node that runs it holds it, on this node.
  defp run_map(map, flags) do
    :ok = Placement.reload(config: [], maps: [map], castle_maps: [])
    start_supervised!({Agent, fn -> Registry.register(@map_registry, {:unit, map}, nil) end})
    for {flag, value} <- flags, do: :ok = MapFlags.set_runtime(map, flag, value)

    on_exit(fn ->
      Owner.set_guard(false)
      MapFlags.clear_map(map)
      Placement.reload(maps: [])
    end)
  end

  # The map stops everywhere, and this node refuses to answer for it.
  defp stop_map(map) do
    :ok = stop_supervised!(Agent)
    assert_eventually(fn -> Owner.lookup(map) == :down end)
    :ok = MapFlags.clear_map(map)
    :ok = Owner.set_guard(true)
  end

  defp put_costume(session, item) do
    in_session(session, &put_in(&1.game_state.stats.equipment.costume_head_top, item))
  end

  defp finish(:deadline, %{session: session}, token),
    do: send(session, {:handoff, {:deadline, token}})

  defp finish(:kick, %{account: account}, _token),
    do: PubSub.broadcast_kick_connection(account, :duplicate_login)

  defp finish(:takeover, %{session: session}, _token), do: send(session, {:logout, :taken_over})
  defp finish(:script, %{session: session}, _token), do: PlayerSession.end_session(session)

  defp presence_entry(account) do
    [{entry, _user}] = Horde.Registry.lookup(Cluster.registry(), {:online, account})
    entry
  end

  defp notice(text), do: %ChatNotice{kind: :INFO, text: text}

  defp notices(session) do
    for {_channel, {_tag, %ChatNotice{text: text}}} <- :sys.get_state(session).handoff.outbox,
        do: text
  end

  defp warp(map), do: {:warp, map, 128, 114}

  defp only_redirected? do
    assert_received {:client, {:send, :control, {:zone_server_info, _info}}}
    assert_received {:client, :session_moved}
    refute_received {:client, _message}
    true
  end

  defp close_connection(%{connection: connection}) do
    ref = Process.monitor(connection)
    Process.exit(connection, :kill)
    assert_receive {:DOWN, ^ref, :process, ^connection, :killed}
  end

  defp start_connection do
    test = self()
    spawn(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      message -> send(test, {:client, message})
    end

    forward(test)
  end
end
