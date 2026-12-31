defmodule Aesir.ZoneServer.TwoNodeCase do
  @moduledoc """
  Two full zone applications with private placement and one committed test schema.
  Only the peers see one another as visible nodes. The test driver must never be
  eligible to host a Horde entry that writes to their database.
  """
  use ExUnit.CaseTemplate

  import Aesir.TestWait

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.GameMode
  alias Aesir.Commons.SessionManager
  alias Aesir.Factory
  alias Aesir.Net
  alias Aesir.Repo
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.Config.Network
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.SessionHelpers
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Ecto.Adapters.SQL.Sandbox

  @zones %{
    # The world unit's cooking quest initializes a different palace in each mode.
    "west" => ["prontera", "geffen", "prt_cas", "prt_castle", "@world"],
    "east" => ["prt_in", "prtg_cas01"],
    "offline" => ["payon"]
  }

  using do
    quote do
      import Aesir.ZoneServer.TwoNodeCase
      @moduletag :distributed
      @moduletag timeout: 90_000
    end
  end

  setup_all do
    :ok = LocalCluster.start()
    cluster = "journey_" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    schema("CREATE SCHEMA #{cluster}")
    on_exit(fn -> schema("DROP SCHEMA #{cluster} CASCADE") end)

    # Reserve both ports at once so the OS cannot give them the same number.
    {:ok, west} = :gen_udp.open(0, active: false)
    {:ok, east} = :gen_udp.open(0, active: false)
    a = peer(cluster, "west", west)
    b = peer(cluster, "east", east)
    true = :erpc.call(a, Node, :connect, [b])
    assert [^a] = :erpc.call(b, Node, :list, [])
    assert [^b] = :erpc.call(a, Node, :list, [])
    :erpc.call(a, Ecto.Migrator, :run, [Repo, :up, [all: true, log: false]], 20_000)

    :gen_udp.close(west)
    :gen_udp.close(east)

    requests =
      for {peer, zone} <- [{a, "west"}, {b, "east"}],
          do: :erpc.send_request(peer, __MODULE__, :boot, [zone])

    for request <- requests, do: assert(:ok == :erpc.receive_response(request, 60_000))

    for peer <- [a, b], {zone, owner} <- [{"west", a}, {"east", b}] do
      assert_eventually(
        fn ->
          match?({:ok, _}, :erpc.call(peer, Cluster, :online_zone, [cluster, owner])) and
            Enum.all?(
              @zones[zone],
              &(:erpc.call(peer, Cluster, :map_node, [cluster, &1]) == owner)
            )
        end,
        15_000
      )
    end

    assert port(a) != port(b)
    {:ok, a: a, b: b}
  end

  defp schema(sql) do
    Sandbox.unboxed_run(Repo, fn -> Repo.query!(sql) end)
  end

  defp peer(cluster, zone, socket) do
    opts = %{
      name: String.to_charlist("#{cluster}_#{zone}"),
      host: ~c"127.0.0.1",
      connection: :standard_io,
      args: [~c"-setcookie", Atom.to_charlist(Node.get_cookie()), ~c"+S", ~c"4"]
    }

    # Not linked: a controller dying with this process would race the stop below.
    {:ok, controller, peer} = :peer.start(opts)
    on_exit(fn -> if Process.alive?(controller), do: :peer.stop(controller) end)
    true = :net_kernel.hidden_connect_node(peer)
    :ok = :erpc.call(peer, :code, :add_paths, [:code.get_path()])
    {:ok, _} = :erpc.call(peer, :application, :ensure_all_started, [:elixir])

    env =
      for app <- [:commons, :zone_server, :char_server, :libcluster],
          do: {app, Application.get_all_env(app)}

    {:ok, port} = :inet.port(socket)
    :ok = :erpc.call(peer, __MODULE__, :configure, [env, cluster, port, GameMode.mode()])
    peer
  end

  @doc false
  def configure(env, cluster, port, mode) do
    {:ok, _} = Application.ensure_all_started(:mix)
    Mix.env(:test)
    {:ok, _} = Application.ensure_all_started(:logger)
    Logger.configure(level: :error)
    Application.put_all_env(env, persistent: true)

    repo =
      env[:commons][Repo]
      |> Keyword.delete(:pool)
      |> Keyword.put(:parameters, search_path: cluster)

    Application.put_env(:commons, Repo, repo, persistent: true)
    Application.put_env(:char_server, :server_info, [cluster_id: cluster], persistent: true)
    Application.put_env(:zone_server, :server_info, [cluster_id: cluster], persistent: true)
    Application.put_env(:zone_server, :placement, [], persistent: true)
    Application.put_env(:zone_server, :locality_guard, true, persistent: true)
    Application.delete_env(:zone_server, :webtransport, persistent: true)

    Application.put_env(:zone_server, :network, [bind_ip: "127.0.0.1", port: port],
      persistent: true
    )

    {:ok, _} = Application.ensure_all_started(:commons)
    ^mode = GameMode.mode()
    %{rows: [[^cluster]]} = Repo.query!("SELECT current_schema()")
    :ok
  end

  @doc false
  def boot(zone) do
    {:ok, _} = Application.ensure_all_started(:zone_server)
    Catalog.all()

    # The test build starts with an empty map list. Install the split after static loads.
    Application.put_env(:zone_server, :placement, zone: zone, zones: @zones)
    :ok = Placement.reload(maps: List.flatten(Map.values(@zones)) -- ["@world"])
    :ok = Placement.validate!()

    :ok =
      SessionManager.register_server(
        ServerInfo.server_id(),
        :zone_server,
        Network.bind_ip(),
        Network.port(),
        1000,
        MapManager.entry_metadata(),
        :booting
      )

    {:ok, _} = Supervisor.start_child(ZoneServer.MechanicsSupervisor, MapManager)
    :ok
  end

  defp port(peer), do: :erpc.call(peer, Network, :port, [])

  @doc "Creates a character and signs in through selection, zone auth and map load."
  def player(peer, {map, _, _} = point, opts \\ []) do
    peer |> character(point, opts) |> login(peer, map)
  end

  @doc "Creates the account session and its only character in the shared schema."
  def character(peer, {map, x, y}, opts) do
    {item, attrs} = Keyword.pop(opts, :item)

    defaults = [
      last_map: map,
      last_x: x,
      last_y: y,
      job_level: 50,
      sp: 100,
      max_sp: 100,
      learned_skills: %{"1" => 9}
    ]

    row = Factory.build(:castle_owner_character, Keyword.merge(defaults, attrs))
    char = :erpc.call(peer, Repo, :insert!, [row])

    if item do
      {:ok, _} =
        :erpc.call(peer, Persistence, :insert_item, [
          char.id,
          %{nameid: item, amount: 1, identify: 1}
        ])
    end

    credentials = %{login_id1: 101, login_id2: 102, auth_code: 103, username: char.name}
    :ok = :erpc.call(peer, SessionManager, :create_session, [char.account_id, credentials])

    auth = %Net.SessionAuth{
      account_id: char.account_id,
      char_id: char.id,
      login_id1: 101,
      login_id2: 102
    }

    %{id: char.id, name: char.name, auth: auth, selector: peer, observer: self()}
  end

  @doc "Selects slot zero and follows its advertised route."
  def login(client, peer, map), do: enter(client, peer, select_character(client, peer, map))

  @doc "Runs the real selection handler against the same Repo and cluster as the zones."
  def select_character(client, peer, map) do
    args = [%Net.SelectChar{slot: 0}, :control, %{account_id: client.auth.account_id}]

    assert {:ok, _, [zone_server_info: info]} =
             :erpc.call(client.selector, Aesir.CharServer, :handle_message, args)

    ticket(client, info, peer, map)
  end

  @doc "Receives a packet only from this connection, not another observer or the previous zone."
  defmacro packet(client, pattern) do
    quote do
      connection = unquote(client).connection
      assert_receive {^connection, unquote(pattern)}, 5_000
    end
  end

  @doc "Takes the ticket without connecting yet."
  def redirect(client, peer, map) do
    packet(client, %Net.ZoneServerInfo{} = info)
    packet(client, :session_moved)
    ticket(client, info, peer, map)
  end

  defp ticket(client, info, peer, map) do
    assert %Net.ZoneServerInfo{ip: "127.0.0.1", map_name: ^map} = info
    assert info.port == port(peer)
    assert info.char_id == client.id
    assert byte_size(info.auth_token) > 0
    info.auth_token
  end

  @doc "Follows a real redirect through auth and map load."
  def follow(client, peer, map), do: enter(client, peer, redirect(client, peer, map))

  defp enter(client, peer, token) do
    assert {:ok, connection, pid, ack} = authenticate(client, peer, token)
    assert node(pid) == peer
    client = Map.merge(client, %{pid: pid, connection: connection, ack: ack})
    assert %{x: x, y: y} = state(client)
    assert %Net.EnterAck{x: ^x, y: ^y} = ack
    loaded(client)
    client
  end

  @doc "Keeps the handler's calling process alive like a transport connection."
  def authenticate(client, peer, token) do
    caller = self()
    observer = client.observer
    auth = %{client.auth | zone_auth_token: token}

    {connection, ref} =
      Node.spawn_monitor(peer, fn ->
        Process.monitor(observer)

        case ZoneServer.handle_message(auth, :control, %{}) do
          {:ok, %{player_session_pid: pid}, [enter_ack: ack]} ->
            send(caller, {:ok, self(), pid, ack})
            forward(observer)

          {:error, reason} ->
            send(caller, {self(), {:error, reason}})
        end
      end)

    receive do
      {:ok, ^connection, _, _} = ok -> ok
      {^connection, error} -> error
      {:DOWN, ^ref, :process, _, reason} -> flunk(inspect(reason))
    after
      10_000 -> flunk("zone authentication timed out")
    end
  end

  defp forward(test) do
    receive do
      {:send, _, {_, message}} -> send(test, {self(), message})
      :session_moved -> send(test, {self(), :session_moved})
      {:DOWN, _, :process, ^test, _} -> exit(:normal)
    end

    forward(test)
  end

  @doc "Acknowledges loading and settles spawn and invincibility like SessionHelpers."
  def loaded(client) do
    input(client, %Net.MapLoaded{})
    player = state(client)

    if player.invincible_timer do
      SessionHelpers.cancel_session_timer(client.pid, player.invincible_timer)
      send(client.pid, {:invincibility, {:expire, player.invincible_generation}})
    end

    assert state(client).pending_map_load == nil
  end

  @doc "Delivers a client message to the owning session."
  def input(client, message), do: PlayerSession.deliver_message(client.pid, message)

  @doc "Requests a warp through the live session."
  def warp(client, {map, x, y}), do: PlayerSession.warp(client.pid, map, x, y)

  @doc "Reads the session after prior inputs."
  def state(client), do: PlayerSession.get_state(client.pid).game_state

  @doc "Runs `fun` while `peer` learns nothing new from the other zone's registry."
  def hold_registry(peer, fun) do
    :ok = :erpc.call(peer, :sys, :suspend, [Cluster.registry()])

    try do
      fun.()
    after
      :ok = :erpc.call(peer, :sys, :resume, [Cluster.registry()])
    end
  end

  @doc """
  Watches on every peer, without pause, which session holds the character's row.
  The holder is the only one that may write the character. `writers/1` ends it.
  """
  def observe_writers(peers, id),
    do: for(peer <- peers, do: Node.spawn_link(peer, __MODULE__, :observe, [self(), id, []]))

  @doc """
  Every session that held the row, in order, `since` and `until` its first and
  last sighting. The peers share the host's clock. It is read after a first and
  before a last sighting, so two holders that overlap here did overlap.
  """
  def writers(observers) do
    observers
    |> Enum.flat_map(fn observer ->
      send(observer, :stop)
      assert_receive {^observer, seen}, 5_000
      seen
    end)
    |> Enum.filter(& &1.pid)
    |> Enum.sort_by(& &1.since)
  end

  @doc false
  def observe(test, id, seen) do
    before = :os.system_time(:nanosecond)
    pid = :ets.lookup_element(EtsTable.table_for(:unit_registry), {:player, id}, 4, nil)

    seen =
      case seen do
        [%{pid: ^pid} = held | rest] -> [%{held | until: before} | rest]
        _ -> [%{pid: pid, since: :os.system_time(:nanosecond), until: before} | seen]
      end

    receive do
      :stop -> send(test, {self(), seen})
    after
      0 -> observe(test, id, seen)
    end
  end

  @doc "Waits for the remote directory to see the current session."
  def await_player(peer, %{id: id, pid: pid}) do
    assert_eventually(
      fn -> match?({:ok, %{pid: ^pid}}, :erpc.call(peer, Directory, :whereis, [id])) end,
      5_000
    )
  end
end
