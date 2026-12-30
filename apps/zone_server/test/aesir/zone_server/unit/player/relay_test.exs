defmodule Aesir.ZoneServer.Unit.Player.RelayTest do
  # PlayerSupervisor children use the shared sandbox.
  use Aesir.DataCase, async: false

  import Aesir.Factory

  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "passes calls with their original reply address, casts and info in order" do
    relay = relay_to(self())
    assert_receive :session_moved
    timer = {SessionTimers, make_ref()}
    answered = {:social, {:answered, make_ref(), :ok}}
    send(relay, timer)
    GenServer.cast(relay, {:movement, {:warp, "geffen", 120, 100}})
    send(relay, answered)
    caller = Task.async(fn -> GenServer.call(relay, :get_state) end)
    pid = caller.pid
    assert_receive {:send, :control, _}
    assert_receive first
    assert first == timer
    assert_receive second
    assert {:"$gen_cast", {:movement, _}} = second
    assert_receive third
    assert third == answered
    assert_receive fourth
    assert {:"$gen_call", {^pid, _} = from, :get_state} = fourth
    GenServer.reply(from, :arrived)
    assert Task.await(caller) == :arrived
    :sys.get_state(relay)
    refute_received ^timer
    refute_received ^answered
    refute_received {:"$gen_cast", _}
    refute_received {:"$gen_call", _, _}
  end

  test "a Tumbling block is passed on with the node its time was read on" do
    first = relay_to(self())
    second = relay_to(first)
    PlayerSession.tumble_block(second, {:mob, 9}, 1_000)
    here = node()
    assert_receive {:"$gen_cast", {:combat, {:tumble_block, {:mob, 9}, {1_000, ^here}}}}
  end

  @tag :capture_log
  test "a confirmed relay mirrors lost contact and cannot erase a newer move or log out" do
    target =
      spawn(fn ->
        receive do
          :stop -> exit(:noconnection)
        end
      end)

    relay = relay_to(target)
    %{pending: nil, character_id: id} = :sys.get_state(relay)
    Lifecycle.subscribe()
    UnitRegistry.mark_moved(id, self())
    ref = Process.monitor(relay)
    send(target, :stop)
    assert_receive {:DOWN, ^ref, :process, ^relay, :noconnection}, 1000
    refute_received {:unit_lifecycle, %{unit_id: ^id}}
    assert UnitRegistry.moved_to(id) == self()
    UnitRegistry.clear_moved(id, self())
  end

  test "only a confirmed, idle relay with no observers or extra links retires" do
    relay = relay_to(self(), :pending)
    old = check_idle(relay)
    assert :sys.get_state(relay).pending != nil
    GenServer.cast(relay, :handoff_confirmed)
    ref = Process.monitor(relay)
    check_idle(relay)
    assert :sys.get_state(relay).pending == nil
    Process.demonitor(ref, [:flush])
    Process.link(relay)
    check_idle(relay)
    :sys.get_state(relay)
    Process.unlink(relay)
    send(relay, :traffic)
    assert_receive :traffic
    assert :sys.get_state(relay).last_message_at > old
    check(relay)
    check_idle(relay)
    Aesir.TestWait.assert_eventually(fn -> not Process.alive?(relay) end)
  end

  test "a relay does not retire over a message queued behind its check" do
    relay = relay_to(self())
    old = System.monotonic_time(:millisecond) - 31_000
    :sys.replace_state(relay, &Map.put(&1, :last_message_at, old))
    timer = {SessionTimers, :sys.get_state(relay).reclaim}
    :erlang.suspend_process(relay)
    send(relay, timer)
    send(relay, :traffic)
    :erlang.resume_process(relay)
    assert_receive :traffic
    check_idle(relay)
    Aesir.TestWait.assert_eventually(fn -> not Process.alive?(relay) end)
  end

  test "a failed arrival takes back a directory entry that still names it" do
    target = spawn(fn -> receive(do: (:stop -> :ok)) end)
    relay = relay_to(target, :pending)
    %{directory_entry: entry, game_state: %{character_id: id}} = pending_session(relay)
    # The entry never hears that the arriving session ended.
    :sys.replace_state(entry, &%{&1 | anchor_ref: make_ref()})
    Lifecycle.subscribe()
    ref = Process.monitor(relay)
    ended = Process.monitor(entry)
    send(target, :stop)
    assert_receive {:DOWN, ^ref, :process, ^relay, :normal}, 2000
    assert_received {:unit_lifecycle, %{unit_id: ^id}}
    assert_receive {:DOWN, ^ended, :process, ^entry, :normal}
    assert Directory.whereis(id) == {:error, :not_online}
  end

  @tag :capture_log
  test "a failed arrival leaves a session that came online meanwhile alone" do
    me = self()
    target = spawn(fn -> receive(do: (:stop -> :ok)) end)
    relay = relay_to(target, :pending)
    %{directory_entry: entry, game_state: player} = pending_session(relay)
    id = player.character_id
    GenServer.stop(entry)
    {:ok, _entry} = Directory.register(player)
    UnitRegistry.register_player(player, me)
    on_exit(fn -> UnitRegistry.unregister_player(id, me) end)
    Lifecycle.subscribe()
    ref = Process.monitor(relay)
    send(target, :stop)
    assert_receive {:DOWN, ^ref, :process, ^relay, :normal}, 2000
    refute_received {:unit_lifecycle, %{unit_id: ^id}}
    assert UnitRegistry.get_player_pid(id) == {:ok, me}
    assert {:ok, %{pid: ^me}} = Directory.by_account(player.account_id)
    assert UnitRegistry.moved_to(id) == nil
  end

  test "an older relay keeps the next hop alive and a takeover reaches the end" do
    newer = relay_to(self())
    older = relay_to(newer, :pending)
    %{pending: %{session: session}} = :sys.get_state(older)
    Directory.rebind(session.directory_entry, session.game_state, self())
    GenServer.cast(older, :handoff_confirmed)
    check_idle(newer)
    send(older, {:logout, :taken_over})
    assert_receive {:logout, :taken_over}
    check_idle(older)
    Aesir.TestWait.assert_eventually(fn -> not Process.alive?(older) end)
    check_idle(newer)
    Aesir.TestWait.assert_eventually(fn -> not Process.alive?(newer) end)
  end

  defp pending_session(relay), do: :sys.get_state(relay).pending.session

  defp check_idle(relay) do
    old = System.monotonic_time(:millisecond) - 31_000
    :sys.replace_state(relay, &Map.put(&1, :last_message_at, old))
    check(relay)
    old
  end

  defp check(relay), do: send(relay, {SessionTimers, :sys.get_state(relay).reclaim})

  defp relay_to(target, phase \\ :confirmed) do
    character = insert(:prontera_character)

    :ok =
      SessionManager.create_session(character.account_id, %{
        username: "relay",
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

    on_exit(fn ->
      ref = Process.monitor(source)
      assert_receive {:DOWN, ^ref, :process, ^source, _}, 2000
      SessionManager.end_session(character.account_id)
    end)

    :sys.replace_state(source, fn state ->
      ticket = %{node: node(), map: "prontera", ip: "127.0.0.1", port: 5133, token: "token"}
      state = Handoff.begin(%{state | handoff: %Handoff{ticket: ticket}})
      {_export, relay} = Handoff.export(state, target)
      relay
    end)

    {:ok, user} = SessionManager.get_online_user(character.account_id)
    SessionManager.rebind_online(character.account_id, user, self())
    if phase == :confirmed, do: GenServer.cast(source, :handoff_confirmed)
    source
  end
end
