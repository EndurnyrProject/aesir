defmodule Aesir.ZoneServer.Unit.Player.DirectoryLifecycleTest do
  # Supervised sessions use the shared sandbox and unseeded registry.
  use Aesir.DataCase, async: false

  import Aesir.Factory
  import Aesir.TestWait
  import Ecto.Query

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.SessionAuth
  alias Aesir.Repo
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  setup do
    character = insert(:character)
    {:ok, character: character, args: [character: character, connection_pid: self()]}
  end

  test "a refused login leaves the incumbent online and unwinds the local row", %{
    character: character
  } do
    %{id: id, account_id: account} = character
    {:ok, _owner} = Directory.register(PlayerState.new(character))

    :ok =
      SessionManager.create_session(account, %{
        username: "online",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    on_exit(fn -> SessionManager.end_session(account) end)
    :ok = SessionManager.set_user_online(account, :zone_server, id, "incumbent")
    {:ok, token} = SessionManager.issue_zone_token(account, id)

    auth = %SessionAuth{
      account_id: account,
      char_id: id,
      login_id1: 1,
      login_id2: 2,
      zone_auth_token: token
    }

    assert {:error, :already_online} = ZoneServer.handle_message(auth, :control, %{})
    assert {:error, :not_found} = UnitRegistry.get_player_pid(id)
    assert {:error, :not_found} = UnitRegistry.get_char_id_by_account(account)
    assert {:ok, %{map_name: "incumbent"}} = SessionManager.get_online_user(account)
    assert {:ok, %{pid: pid}} = Directory.by_account(account)
    assert pid == self()
  end

  test "an entry crash restores delivery and obsolete monitors are ignored", %{
    args: args,
    character: character
  } do
    {:ok, session} = PlayerSupervisor.start_player(args)
    %{directory_entry: entry, directory_monitor_ref: ref} = :sys.get_state(session)
    Process.exit(entry, :kill)
    assert_eventually(fn -> :sys.get_state(session).directory_entry != entry end)
    current = :sys.get_state(session).directory_entry
    send(session, {:DOWN, ref, :process, entry, :killed})
    assert :sys.get_state(session).directory_entry == current
    assert {:ok, %{pid: ^session}} = Directory.by_account(character.account_id)
    GenServer.stop(session)

    assert_eventually(fn ->
      Directory.by_account(character.account_id) == {:error, :not_online}
    end)
  end

  test "a name conflict logs out through the normal save", %{args: args, character: character} do
    {:ok, session} = PlayerSupervisor.start_player(args)
    entry = :sys.get_state(session).directory_entry
    ref = Process.monitor(session)
    Repo.update_all(from(c in Character, where: c.id == ^character.id), set: [last_x: 1])
    Process.exit(entry, {:name_conflict, {:player, character.id}, :registry, self()})
    assert_receive {:DOWN, ^ref, :process, ^session, :normal}, 2_000
    assert Repo.get!(Character, character.id).last_x == character.last_x
  end

  test "a live replacement prevents recovery", %{args: args, character: character} do
    {:ok, session} = PlayerSupervisor.start_player(args)
    %{directory_entry: entry, game_state: player} = :sys.get_state(session)
    ref = Process.monitor(session)
    :sys.suspend(session)

    try do
      GenServer.stop(entry)
      assert {:ok, _owner} = Directory.register(player)
    after
      :sys.resume(session)
    end

    assert_receive {:DOWN, ^ref, :process, ^session, :normal}, 2_000
    assert {:ok, %{pid: owner}} = Directory.whereis(character.id)
    assert owner == self()
  end
end
