defmodule Aesir.Commons.OnlineLifetimeTest do
  use ExUnit.Case, async: true

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.SessionManager

  setup do
    id = System.unique_integer([:positive])
    on_exit(fn -> SessionManager.end_session(id) end)

    :ok =
      SessionManager.create_session(id, %{
        login_id1: 1,
        login_id2: 2,
        auth_code: 3,
        username: "Traveler"
      })

    [{session, _}] = Horde.Registry.lookup(Cluster.registry(), {:session, id})
    {:ok, id: id, session: session, monitor: Process.monitor(session)}
  end

  test "online play renews authentication until the first expiry after logout", %{
    id: id,
    session: session,
    monitor: monitor
  } do
    :ok = SessionManager.set_user_online(id, :zone_server, id, "source")
    [{presence, _}] = Horde.Registry.lookup(Cluster.registry(), {:online, id})
    timer = :sys.get_state(session).timer_ref
    Process.cancel_timer(timer)
    send(session, :ttl_expired)
    renewed = :sys.get_state(session).timer_ref
    assert renewed != timer
    assert Process.read_timer(renewed) in 1..3_600_000
    assert {:ok, _token} = SessionManager.issue_zone_token(id, id)

    GenServer.stop(presence)
    send(session, :ttl_expired)
    assert_receive {:DOWN, ^monitor, :process, ^session, :normal}, 1_000
  end

  test "a login without presence expires", %{session: session, monitor: monitor} do
    send(session, :ttl_expired)
    assert_receive {:DOWN, ^monitor, :process, ^session, :normal}, 1_000
  end
end
