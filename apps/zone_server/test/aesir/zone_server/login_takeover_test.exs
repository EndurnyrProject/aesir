defmodule Aesir.ZoneServer.LoginTakeoverTest do
  # Supervised sessions use the shared sandbox and unseeded registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Ecto.Query

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.EnterAck
  alias Aesir.Net.SessionAuth
  alias Aesir.Repo
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  setup :set_mimic_from_context

  setup do
    %{account_id: account} = character = insert(:prontera_character)

    :ok =
      SessionManager.create_session(account, %{
        username: "takeover",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    on_exit(fn -> SessionManager.end_session(account) end)
    {:ok, character: character}
  end

  test "a login logs the live session out first and enters with what it saved", %{
    character: %{id: id} = character
  } do
    assert {:ok, %{player_session_pid: old}, [{:enter_ack, %EnterAck{x: 150, y: 150}}]} =
             login(character)

    :sys.replace_state(old, &%{&1 | game_state: %{&1.game_state | x: 33, y: 44}})
    ref = Process.monitor(old)

    assert {:ok, %{player_session_pid: new}, [{:enter_ack, %EnterAck{x: 33, y: 44}}]} =
             login(character)

    assert_received {:DOWN, ^ref, :process, ^old, :normal}
    assert {:ok, %{pid: ^new}} = Directory.whereis(id)
    GenServer.stop(new)
  end

  test "without token enforcement a login with a missing or wrong token still enters", %{
    character: %{id: id, account_id: account}
  } do
    Application.put_env(:zone_server, :enforce_zone_auth_token, false)
    on_exit(fn -> Application.put_env(:zone_server, :enforce_zone_auth_token, true) end)
    {:ok, _not_echoed} = SessionManager.issue_zone_token(account, id)

    for token <- ["", <<1>>] do
      auth = %SessionAuth{
        account_id: account,
        char_id: id,
        login_id1: 1,
        login_id2: 2,
        zone_auth_token: token
      }

      assert {:ok, %{player_session_pid: pid}, [{:enter_ack, %EnterAck{x: 150, y: 150}}]} =
               ZoneServer.handle_message(auth, :control, %{})

      GenServer.stop(pid)
    end
  end

  test "a login through a session that was left waits for the one it forwards to", %{
    character: character
  } do
    holder = spawn(fn -> save_and_stop(character, last_x: 33, last_y: 44) end)
    relay = spawn(fn -> forward(holder, Process.monitor(holder)) end)
    hold_elsewhere(character, relay)

    assert {:ok, %{player_session_pid: new}, [{:enter_ack, %EnterAck{x: 33, y: 44}}]} =
             login(character)

    refute Process.alive?(holder)
    GenServer.stop(new)
  end

  test "a dead session's local row does not hide the one that holds the character", %{
    character: character
  } do
    holder = spawn(fn -> save_and_stop(character, last_x: 33, last_y: 44) end)
    hold_elsewhere(character, holder)
    :ok = UnitRegistry.register_player(PlayerState.new(character), dead_pid())

    assert {:ok, %{player_session_pid: new}, [{:enter_ack, %EnterAck{x: 33, y: 44}}]} =
             login(character)

    refute Process.alive?(holder)
    GenServer.stop(new)
  end

  test "a login is refused when the live session saved a map this node does not run", %{
    character: character
  } do
    Placement.reload(maps: ["elsewhere"])
    on_exit(fn -> Placement.reload(maps: []) end)
    reject(&PlayerSupervisor.start_player/1)
    hold_elsewhere(character, spawn(fn -> save_and_stop(character, last_map: "elsewhere") end))

    assert {:error, :map_unavailable} = login(character)
  end

  describe "a session not known to have stopped" do
    setup do
      reject(&CharacterLoader.load_character/2)
      :ok
    end

    test "refuses the login when contact with it is lost", %{character: character} do
      hold_elsewhere(character, spawn(&lose_contact/0))

      assert {:error, :already_online} = login(character)
    end

    test "refuses the login when the session that was left loses contact with it", %{
      character: character
    } do
      holder = spawn(&lose_contact/0)
      hold_elsewhere(character, spawn(fn -> forward(holder, Process.monitor(holder)) end))

      assert {:error, :already_online} = login(character)
    end

    test "is asked once, left alive and no longer watched after the wait", %{
      character: %{id: id} = character
    } do
      test = self()
      holder = spawn(fn -> ignore_logout(test) end)
      hold_elsewhere(character, holder)

      assert {:error, :already_online} = PlayerSupervisor.take_over(id, 50)
      assert_receive {:ignored, {:logout, :taken_over}}
      refute_receive {:ignored, _again}, 50

      ref = Process.monitor(holder)
      Process.exit(holder, :kill)
      assert_receive {:DOWN, ^ref, :process, ^holder, :killed}
      refute_received {:DOWN, _ref, :process, _pid, _reason}
    end
  end

  test "a login beaten to the character is refused and leaves the winner online", %{
    character: %{id: id} = character
  } do
    stub(CharacterLoader, :load_character, fn ^id, account ->
      {:ok, _entry} = Directory.register(PlayerState.new(character))
      call_original(CharacterLoader, :load_character, [id, account])
    end)

    assert {:error, :already_online} = login(character)
    assert {:error, :not_found} = UnitRegistry.get_player_pid(id)
    assert {:ok, %{pid: winner}} = Directory.whereis(id)
    assert winner == self()
  end

  test "a login beaten by another one on this node leaves that session running", %{
    character: %{id: id} = character
  } do
    test = self()

    stub(
      CharacterLoader,
      :load_character,
      &call_original(CharacterLoader, :load_character, [&1, &2])
    )

    # Both logins found nobody online; this one read the row before the other started.
    expect(CharacterLoader, :load_character, fn ^id, account ->
      stale = call_original(CharacterLoader, :load_character, [id, account])
      {:ok, %{player_session_pid: winner}, _ack} = login(character)
      send(test, {:winner, winner})
      stale
    end)

    assert {:error, :already_online} = login(character)
    assert_received {:winner, winner}
    assert Process.alive?(winner)
    assert {:ok, ^winner} = UnitRegistry.get_player_pid(id)
    assert {:ok, %{pid: ^winner}} = Directory.whereis(id)
    GenServer.stop(winner)
  end

  defp login(%{id: id, account_id: account}) do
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

  # The cluster directory names `pid` for the character, with no row in this node's registry.
  defp hold_elsewhere(%{id: id} = character, pid) do
    :ok = DirectoryHelpers.register_player(PlayerState.new(character), pid)
    :ok = UnitRegistry.unregister_player(id, pid)
  end

  defp save_and_stop(%{id: id}, fields) do
    receive do
      {:logout, :taken_over} ->
        Repo.update_all(from(c in Character, where: c.id == ^id), set: fields)
    end
  end

  defp lose_contact do
    receive do
      {:logout, :taken_over} -> exit(:noconnection)
    end
  end

  defp ignore_logout(test) do
    receive do
      message -> send(test, {:ignored, message})
    end

    ignore_logout(test)
  end

  defp forward(target, ref) do
    receive do
      {:DOWN, ^ref, :process, ^target, reason} -> exit(reason)
      message -> send(target, message)
    end

    forward(target, ref)
  end

  defp dead_pid do
    {pid, ref} = spawn_monitor(fn -> :ok end)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    pid
  end
end
