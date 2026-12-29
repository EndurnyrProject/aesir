defmodule Aesir.ZoneServer.Map.MapManager do
  @moduledoc """
  Keeps this node running the maps it should run.

  A reconcile starts a unit (`Aesir.ZoneServer.Map.Unit`) for every map this
  node wants and that runs nowhere in the cluster. It runs as soon as the
  manager has started, then every `reconcile_interval_ms` (`config :zone_server, :placement`),
  a moment after a unit it started goes down, and about a second after a node
  joins or leaves. One loop so covers boot, a unit that died, a unit that
  failed to start and a map whose node is gone.

  What the node wants comes from `Aesir.ZoneServer.Placement`: the maps
  declared for its zone, and on an unnamed node its share of the automatic
  maps among the unnamed zone nodes.

  A reconcile never stops a unit: a map that runs here keeps running here
  whatever the placement would now prefer.

  For the maps it starts, a reconcile removes what a killed unit may have left
  (`c:Aesir.ZoneServer.Map.Unit.Contents.sweep/1`), prepares their state in one
  batch, starts the units and only then runs their NPCs' `OnInit`, so every
  map of the batch runs before any `OnInit` does.

  The first reconcile is the boot batch and ends with
  `{:map_lifecycle, :initialized}`. A unit started later is announced with
  `{:map_lifecycle, {:started, map}}`.

  ## Among several zone nodes

  Every reconcile first compares this node's entry with the other zone
  entries of its cluster (`cluster_verdict/2`). A node whose placement table
  differs from an earlier node's, or whose zone name an earlier node uses,
  stops its units and halts.

  Unnamed nodes that boot together place one after the other: before its boot
  batch, an unnamed node waits while an unnamed node that started earlier is
  still booting, for at most `boot_wait_ms` (`config :zone_server, :placement`,
  30 seconds by default). Each so finds the maps the earlier ones took.

  When a unit goes down here and its map then runs on another node, the
  players still on that map are disconnected.
  """
  use GenServer
  use TypedStruct

  require Logger

  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.InterServer.Schemas.ServerStatus
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.PartitionedSupervisor
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @registry Aesir.ZoneServer.MapRegistry
  @default_interval 5_000
  @default_boot_wait 30_000
  @release_wait 2_000
  @boot_poll 100
  # Horde needs a moment to take a node in, or to drop what a dead one owned.
  @node_change_delay 1_000
  @booted_key {__MODULE__, :booted}
  # The registries drop a dead unit's names a moment after it is down.
  @restart_delay 100

  @typedoc """
  `units` maps the monitor of each unit this manager watches to its map.
  `retrying` holds the maps whose last start failed or whose unit died since
  the last timed reconcile: only the timer tries them again, which spaces out
  the restarts of a map that cannot stay up. `orphaned` holds the maps whose
  unit went down here and that run nowhere yet. `boot_deadline` is the
  monotonic time at which the boot batch stops waiting for other nodes.
  """
  typedstruct do
    field :wanted, (-> [String.t()]), enforce: true
    field :servers, (-> [ServerStatus.t()]), enforce: true
    field :halt, (String.t() -> term()), enforce: true
    field :boot_deadline, integer(), enforce: true
    field :booted, boolean(), default: false
    field :waiting, boolean(), default: false
    field :halted, boolean(), default: false
    field :units, %{reference() => String.t()}, default: %{}
    field :recovering, %{String.t() => integer()}, default: %{}
    field :retrying, MapSet.t(String.t()), default: MapSet.new()
    field :orphaned, MapSet.t(String.t()), default: MapSet.new()
  end

  @doc """
  Starts the manager. `:wanted` replaces the function that lists the maps this
  node wants, `:servers` the one that lists the zone entries of the cluster,
  `:halt` what a node does when it must halt; `:name` the registered name
  (`nil` for none).
  """
  @spec start_link(Keyword.t()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    case Keyword.pop(opts, :name, __MODULE__) do
      {nil, opts} -> GenServer.start_link(__MODULE__, opts)
      {name, opts} -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "Runs a reconcile now and returns when it is done."
  @spec reconcile(GenServer.server()) :: :ok
  def reconcile(server \\ __MODULE__), do: GenServer.call(server, :reconcile, :infinity)

  @doc """
  Gets the coordinator PID for a specific map.
  """
  @spec get_coordinator(String.t()) :: {:ok, pid()} | {:error, :not_found}
  def get_coordinator(map_name) when is_binary(map_name) do
    case Registry.lookup(@registry, map_name) do
      [{pid, _}] -> {:ok, pid}
      [] -> {:error, :not_found}
    end
  end

  @doc """
  Gets the status of the maps of this node: whether the boot batch is done,
  how many maps run here and which wanted maps do not. It does not go through
  the manager, which can be busy starting maps.
  """
  @spec coordinator_status() :: %{
          initialized: boolean(),
          total_maps: non_neg_integer(),
          successful: non_neg_integer(),
          failed: non_neg_integer(),
          failed_maps: [String.t()]
        }
  def coordinator_status do
    maps = for {map, _pid} <- local_units(), map != Placement.world(), do: map
    failed = Enum.reject(wanted(), &(&1 in maps or &1 == Placement.world()))

    %{
      initialized: :persistent_term.get(@booted_key, false),
      total_maps: length(maps) + length(failed),
      successful: length(maps),
      failed: length(failed),
      failed_maps: failed
    }
  end

  @doc """
  The maps this node wants: those declared for its zone and, on an unnamed
  node, its share of the automatic maps among the unnamed zone nodes.
  """
  @spec wanted() :: [String.t()]
  def wanted do
    automatic =
      if Placement.automatic_node?() do
        nodes = unnamed_zone_nodes()
        Enum.filter(Placement.automatic(), &(Placement.owner_among(&1, nodes) == node()))
      else
        []
      end

    Placement.local_declared() ++ automatic
  end

  @doc """
  What this node's zone entry tells the other zone nodes: its cluster, its
  zone name, the fingerprint of its placement table and when it started.
  `cluster_verdict/2`, the wait of the boot batch and the share of the
  automatic maps read these keys from the entries.
  """
  @spec entry_metadata() :: %{
          cluster_id: String.t(),
          zone: String.t() | nil,
          placement_fingerprint: binary(),
          started_at: integer()
        }
  def entry_metadata do
    %{
      cluster_id: ServerInfo.cluster_id(),
      zone: Placement.zone_name(),
      placement_fingerprint: Placement.fingerprint(),
      started_at: System.system_time(:millisecond)
    }
  end

  @doc """
  Whether the node of entry `me` may run among the zone entries `servers`.

  `{:halt, message}` when a zone node of the same cluster has another
  placement table, or the same zone name, and started before this one: of two
  nodes in conflict the later one gives way. The message names both.
  """
  @spec cluster_verdict([ServerStatus.t()], ServerStatus.t()) :: :ok | {:halt, String.t()}
  def cluster_verdict(servers, %ServerStatus{} = me) do
    servers
    |> peers(me)
    |> Enum.filter(&started_before?(&1, me))
    |> Enum.find_value(:ok, &conflict(&1, me))
  end

  defp conflict(peer, me) do
    cond do
      peer.metadata[:placement_fingerprint] != me.metadata[:placement_fingerprint] ->
        {:halt,
         "Zone node #{me.server_node} has a placement table different from the one of " <>
           "#{peer.server_node}, which started first. Every zone node needs the same " <>
           "`zones` table. Halting #{me.server_node}."}

      me.metadata[:zone] != nil and peer.metadata[:zone] == me.metadata[:zone] ->
        {:halt,
         "Zone name #{inspect(me.metadata[:zone])} of node #{me.server_node} is already " <>
           "used by #{peer.server_node}, which started first. Halting #{me.server_node}."}

      true ->
        nil
    end
  end

  # The other zone nodes of the cluster of `me`.
  @spec peers([ServerStatus.t()], ServerStatus.t()) :: [ServerStatus.t()]
  defp peers(servers, me) do
    Enum.filter(servers, fn server ->
      server.server_type == :zone_server and server.server_node != me.server_node and
        server.metadata[:cluster_id] == me.metadata[:cluster_id]
    end)
  end

  # Two nodes never both started before the other: the node name settles a tie.
  defp started_before?(peer, me) do
    {peer.metadata[:started_at] || 0, peer.server_node} <
      {me.metadata[:started_at] || 0, me.server_node}
  end

  # GenServer Callbacks

  @impl true
  def init(opts) do
    if Metrics.enabled?() and Process.whereis(__MODULE__) == self() do
      Metrics.gauge(:"aesir.map.running", &running_count/0)
    end

    send(self(), :reconcile)
    :net_kernel.monitor_nodes(true, node_type: :visible)

    state = %__MODULE__{
      wanted: Keyword.get(opts, :wanted, &wanted/0),
      servers: Keyword.get(opts, :servers, fn -> SessionManager.get_servers(:zone_server) end),
      halt: Keyword.get(opts, :halt, fn _message -> System.stop(1) end),
      boot_deadline:
        System.monotonic_time(:millisecond) + placement_env(:boot_wait_ms, @default_boot_wait)
    }

    {:ok, take_over(state, running(opts))}
  end

  # The units a manager finds when it starts: those of the maps it was given,
  # or every unit of the node.
  @spec running(Keyword.t()) :: [{String.t(), pid()}]
  defp running(opts) do
    case Keyword.fetch(opts, :wanted) do
      {:ok, wanted} -> Enum.filter(local_units(), fn {map, _pid} -> map in wanted.() end)
      :error -> local_units()
    end
  end

  # A manager started again after the boot batch finished keeps the running
  # units and announces nothing. One started again before that cannot tell
  # which units had their `OnInit` run: it ends them and boots again.
  @spec take_over(t(), [{String.t(), pid()}]) :: t()
  defp take_over(state, []), do: state

  defp take_over(state, units) do
    if boot_finished?() do
      Enum.reduce(units, %{state | booted: true}, fn {map, pid}, state ->
        watch(state, map, pid)
      end)
    else
      Logger.warning("#{length(units)} map units of an unfinished boot found, starting over")
      maps = Enum.map(units, &elem(&1, 0))
      Enum.each(maps, &Unit.stop/1)
      await_released(MapSet.new(maps), System.monotonic_time(:millisecond) + @release_wait)
      state
    end
  end

  # The cluster drops a stopped unit's name a moment later, and a map with a
  # name is not started.
  defp await_released(maps, deadline) do
    if MapSet.disjoint?(Owner.registered(), maps) or
         System.monotonic_time(:millisecond) >= deadline do
      :ok
    else
      Process.sleep(10)
      await_released(maps, deadline)
    end
  end

  defp boot_finished? do
    Process.whereis(__MODULE__) == self() and :persistent_term.get(@booted_key, false)
  end

  @impl true
  def handle_info(:reconcile, state) do
    state = run(%{state | retrying: MapSet.new()})

    delay =
      if state.waiting,
        do: @boot_poll,
        else: placement_env(:reconcile_interval_ms, @default_interval)

    Process.send_after(self(), :reconcile, delay)
    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, %__MODULE__{halted: true} = state) do
    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.units, ref) do
      {nil, _units} ->
        {:noreply, state}

      {map, units} ->
        state = %{state | units: units, orphaned: MapSet.put(state.orphaned, map)}

        state = unavailable(state, map, "down")

        if MapSet.member?(state.retrying, map) do
          {:noreply, state}
        else
          Logger.warning("Map unit #{map} went down, starting it again")
          Process.send_after(self(), {:restart, map}, @restart_delay)
          {:noreply, retry_later(state, map)}
        end
    end
  end

  def handle_info({event, _node, _info}, state) when event in [:nodeup, :nodedown] do
    Process.send_after(self(), :node_change, @node_change_delay)
    {:noreply, state}
  end

  def handle_info(:node_change, state), do: {:noreply, run(state)}

  # One immediate attempt; the map stays in `retrying`, so a unit that dies
  # again before the next timed reconcile waits for it.
  def handle_info({:restart, map}, state), do: {:noreply, run(state, [map])}

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def handle_call(:running_count, _from, state), do: {:reply, map_size(state.units), state}

  def handle_call(:reconcile, _from, state), do: {:reply, :ok, run(state)}

  # Private Functions

  # `now` lists maps of `retrying` to try in this run all the same.
  @spec run(t(), [String.t()]) :: t()
  defp run(state, now \\ [])

  defp run(%__MODULE__{halted: true} = state, _now), do: state

  defp run(state, now) do
    servers = state.servers.()
    me = Enum.find(servers, &(&1.server_id == ServerInfo.server_id()))

    with %ServerStatus{} <- me,
         {:halt, message} <- cluster_verdict(servers, me) do
      halt(state, message)
    else
      _no_conflict -> wait_or_place(state, servers, me, now)
    end
  end

  # The other zones find this node, and this node checks itself against
  # them, through its entry: without one it does not start its first maps.
  defp wait_or_place(%__MODULE__{booted: false} = state, _servers, nil, _now) do
    Logger.error("This zone has no entry in the cluster registry: no map is started")
    state
  end

  defp wait_or_place(state, servers, me, now) do
    if wait_for_peers?(state, servers, me) do
      wait(state)
    else
      if not state.booted, do: warn_unlisted(servers, me)
      %{state | waiting: false} |> place(now) |> settle_orphans()
    end
  end

  # A node that gives way releases its maps before it stops.
  @spec halt(t(), String.t()) :: t()
  defp halt(state, message) do
    Logger.error(message)
    state.units |> Map.values() |> Enum.each(&Unit.stop/1)
    state.halt.(message)
    %{state | halted: true, waiting: false}
  end

  # The boot batch of an unnamed node waits for the unnamed nodes that started
  # before it and are still booting, so each places after the earlier ones.
  @spec wait_for_peers?(t(), [ServerStatus.t()], ServerStatus.t() | nil) :: boolean()
  defp wait_for_peers?(%__MODULE__{booted: false} = state, servers, %ServerStatus{} = me) do
    me.metadata[:zone] == nil and System.monotonic_time(:millisecond) < state.boot_deadline and
      servers |> peers(me) |> Enum.any?(&booting_before?(&1, me))
  end

  defp wait_for_peers?(_state, _servers, _me), do: false

  defp booting_before?(peer, me) do
    peer.status == :booting and peer.metadata[:zone] == nil and started_before?(peer, me)
  end

  # Only unnamed nodes run the maps no zone lists.
  @spec warn_unlisted([ServerStatus.t()], ServerStatus.t() | nil) :: :ok
  defp warn_unlisted(servers, %ServerStatus{metadata: %{zone: zone}} = me) when zone != nil do
    unlisted = Placement.automatic()
    unnamed? = servers |> peers(me) |> Enum.any?(&(&1.metadata[:zone] == nil))

    if unlisted != [] and not unnamed? do
      Logger.warning(
        "No unnamed zone node is running: the #{length(unlisted)} maps that no zone lists " <>
          "run nowhere until one starts"
      )
    end

    :ok
  end

  defp warn_unlisted(_servers, _me), do: :ok

  defp wait(%__MODULE__{waiting: true} = state), do: state

  defp wait(state) do
    Logger.info("Waiting for the zone nodes that started earlier to place their maps")
    %{state | waiting: true}
  end

  @spec place(t(), [String.t()]) :: t()
  defp place(state, now) do
    owned = Owner.registered()

    state = %{
      state
      | recovering:
          Map.reject(state.recovering, fn {map, _} ->
            MapSet.member?(owned, map) and not MapSet.member?(state.orphaned, map)
          end)
    }

    waiting = MapSet.difference(state.retrying, MapSet.new(now))

    # A map that runs here is never touched, whatever the cluster registry says.
    to_start =
      Enum.reject(state.wanted.(), fn map ->
        MapSet.member?(owned, map) or MapSet.member?(waiting, map) or Owner.local?(map)
      end)

    case start(state, to_start) do
      {:ok, state, started} -> finish_boot(state, started)
      # Nothing was started: the next reconcile tries again, and a boot batch
      # stays unannounced until then.
      {:error, state} -> state
    end
  end

  @spec start(t(), [String.t()]) :: {:ok, t(), [String.t()]} | {:error, t()}
  defp start(state, []), do: {:ok, state, []}

  defp start(state, maps) do
    retries = Enum.count(maps, &Map.has_key?(state.recovering, &1))
    if retries > 0, do: Metrics.record(:"aesir.map.events", retries, %{event: "retry"})
    contents = Unit.contents()
    Enum.each(maps, &contents.sweep/1)

    case contents.prepare(maps) do
      :ok ->
        {state, started} = Enum.reduce(maps, {state, []}, &start_unit(&1, &2, contents))
        started = Enum.reverse(started)
        :ok = contents.activate(started)
        {:ok, Enum.reduce(started, state, &activated/2), started}

      {:error, reason} ->
        Logger.error("Maps not started, their state could not be prepared: #{inspect(reason)}")
        {:error, Enum.reduce(maps, state, &unavailable(&2, &1, "prepare_failed"))}
    end
  end

  defp running_count do
    GenServer.call(__MODULE__, :running_count, 100)
  catch
    :exit, _ -> nil
  end

  defp unavailable(state, map, event) do
    if Metrics.enabled?() do
      Metrics.record(:"aesir.map.events", 1, %{event: event})
      %{state | recovering: Map.put_new(state.recovering, map, System.monotonic_time())}
    else
      state
    end
  end

  defp activated(map, state) do
    case Map.pop(state.recovering, map) do
      {nil, _} ->
        state

      {since, recovering} ->
        Metrics.elapsed(:"aesir.map.recovery", since)
        %{state | recovering: recovering}
    end
  end

  defp start_unit(map, {state, started}, contents) do
    case PartitionedSupervisor.start_unit(map) do
      {:ok, pid} ->
        {watch(state, map, pid), [map | started]}

      {:error, reason} ->
        Logger.error("Map unit #{map} did not start: #{inspect(reason)}")
        unless Owner.local?(map), do: contents.sweep(map)
        state = unavailable(state, map, "start_failed")
        {retry_later(state, map), started}
    end
  end

  # The boot batch is announced as a whole; later starts one by one.
  @spec finish_boot(t(), [String.t()]) :: t()
  defp finish_boot(%__MODULE__{booted: false} = state, _started) do
    Lifecycle.publish_initialized()
    SessionManager.set_server_status(ServerInfo.server_id(), :online)
    Logger.info("Map initialization complete: #{map_size(state.units)} map units running")
    if Process.whereis(__MODULE__) == self(), do: :persistent_term.put(@booted_key, true)
    %{state | booted: true}
  end

  defp finish_boot(state, started) do
    Enum.each(started, &Lifecycle.publish_started/1)
    state
  end

  defp watch(state, map, pid), do: put_in(state.units[Process.monitor(pid)], map)

  defp retry_later(state, map), do: %{state | retrying: MapSet.put(state.retrying, map)}

  # A map whose unit went down here and that now runs on another node has
  # moved: the players still on it are disconnected, and reach it again by
  # logging in. A map that runs nowhere yet is looked at again.
  @spec settle_orphans(t()) :: t()
  defp settle_orphans(state) do
    {waiting, settled} = Enum.split_with(state.orphaned, &still_orphaned?/1)
    %{state | orphaned: MapSet.new(waiting), recovering: Map.drop(state.recovering, settled)}
  end

  defp still_orphaned?(map) do
    case Owner.lookup(map) do
      :local ->
        false

      :down ->
        true

      {:remote, node} ->
        kick_players(map, node)
        false
    end
  end

  defp kick_players(map, node) do
    # The players a map left behind on this node.
    players = Owner.unguarded([map], fn -> SpatialIndex.get_players_on_map(map) end)

    accounts =
      for char_id <- players,
          {:ok, {_module, %{account_id: account_id}, _pid}} <-
            [UnitRegistry.get_unit(:player, char_id)],
          do: account_id

    Logger.warning("Map #{map} now runs on #{node}: disconnecting #{length(accounts)} players")
    Enum.each(accounts, &PubSub.broadcast_kick_connection(&1, :map_moved))
  end

  @spec local_units() :: [{String.t(), pid()}]
  defp local_units do
    Registry.select(@registry, [{{{:unit, :"$1"}, :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
  end

  # The unnamed zone nodes of this cluster that are booting or online. This
  # node is always one of them, whether or not its own entry is visible yet.
  @spec unnamed_zone_nodes() :: [node()]
  defp unnamed_zone_nodes do
    cluster_id = ServerInfo.cluster_id()

    peers =
      for %{status: status, server_node: node, metadata: %{zone: nil, cluster_id: ^cluster_id}} <-
            SessionManager.get_servers(:zone_server),
          status in [:booting, :online],
          do: node

    Enum.uniq([node() | peers])
  end

  defp placement_env(key, default) do
    :zone_server |> Application.get_env(:placement, []) |> Keyword.get(key, default)
  end
end
