defmodule Aesir.ZoneServer.Map.MapManager do
  @moduledoc """
  Keeps this node running the maps it should run.

  A reconcile starts a unit (`Aesir.ZoneServer.Map.Unit`) for every map this
  node wants and that runs nowhere in the cluster. It runs as soon as the
  manager has started, then every `reconcile_interval_ms` (`config :zone_server, :placement`),
  and a moment after a unit it started goes down. One loop so covers boot, a
  unit that died, a unit that failed to start and a map whose node is gone.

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
  """
  use GenServer
  use TypedStruct

  require Logger

  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.PartitionedSupervisor
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Placement

  @registry Aesir.ZoneServer.MapRegistry
  @default_interval 5_000
  @booted_key {__MODULE__, :booted}
  # The registries drop a dead unit's names a moment after it is down.
  @restart_delay 100

  @typedoc """
  `units` maps the monitor of each unit this manager watches to its map.
  `retrying` holds the maps whose last start failed or whose unit died since
  the last timed reconcile: only the timer tries them again, which spaces out
  the restarts of a map that cannot stay up.
  """
  typedstruct do
    field :wanted, (-> [String.t()]), enforce: true
    field :booted, boolean(), default: false
    field :units, %{reference() => String.t()}, default: %{}
    field :retrying, MapSet.t(String.t()), default: MapSet.new()
  end

  @doc """
  Starts the manager. `:wanted` replaces the function that lists the maps this
  node wants; `:name` the registered name (`nil` for none).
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

  # GenServer Callbacks

  @impl true
  def init(opts) do
    send(self(), :reconcile)

    # A restarted manager finds the units the previous one started, and does
    # not announce a boot that already happened.
    units = if Keyword.has_key?(opts, :wanted), do: [], else: local_units()
    state = %__MODULE__{wanted: Keyword.get(opts, :wanted, &wanted/0), booted: units != []}

    {:ok, Enum.reduce(units, state, fn {map, pid}, state -> watch(state, map, pid) end)}
  end

  @impl true
  def handle_info(:reconcile, state) do
    Process.send_after(self(), :reconcile, interval())
    {:noreply, run(%{state | retrying: MapSet.new()})}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.units, ref) do
      {nil, _units} ->
        {:noreply, state}

      {map, units} ->
        state = %{state | units: units}

        if MapSet.member?(state.retrying, map) do
          {:noreply, state}
        else
          Logger.warning("Map unit #{map} went down, starting it again")
          Process.send_after(self(), {:restart, map}, @restart_delay)
          {:noreply, retry_later(state, map)}
        end
    end
  end

  # One immediate attempt; the map stays in `retrying`, so a unit that dies
  # again before the next timed reconcile waits for it.
  def handle_info({:restart, map}, state), do: {:noreply, run(state, [map])}

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def handle_call(:reconcile, _from, state), do: {:reply, :ok, run(state)}

  # Private Functions

  # `now` lists maps of `retrying` to try in this run all the same.
  @spec run(t(), [String.t()]) :: t()
  defp run(state, now \\ []) do
    owned = Owner.registered()
    waiting = MapSet.difference(state.retrying, MapSet.new(now))

    # A map that runs here is never touched, whatever the cluster registry says.
    to_start =
      Enum.reject(state.wanted.(), fn map ->
        MapSet.member?(owned, map) or MapSet.member?(waiting, map) or Owner.local?(map)
      end)

    {state, started} = start(state, to_start)
    finish_boot(state, started)
  end

  @spec start(t(), [String.t()]) :: {t(), [String.t()]}
  defp start(state, []), do: {state, []}

  defp start(state, maps) do
    contents = Unit.contents()
    Enum.each(maps, &contents.sweep/1)

    case contents.prepare(maps) do
      :ok ->
        {state, started} = Enum.reduce(maps, {state, []}, &start_unit(&1, &2, contents))
        started = Enum.reverse(started)
        :ok = contents.activate(started)
        {state, started}

      {:error, reason} ->
        Logger.error("Maps not started, their state could not be prepared: #{inspect(reason)}")
        {state, []}
    end
  end

  defp start_unit(map, {state, started}, contents) do
    case PartitionedSupervisor.start_unit(map) do
      {:ok, pid} ->
        {watch(state, map, pid), [map | started]}

      {:error, reason} ->
        Logger.error("Map unit #{map} did not start: #{inspect(reason)}")
        unless Owner.local?(map), do: contents.sweep(map)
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

  defp interval do
    :zone_server
    |> Application.get_env(:placement, [])
    |> Keyword.get(:reconcile_interval_ms, @default_interval)
  end
end
