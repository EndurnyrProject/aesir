defmodule Aesir.ZoneServer.StandInZone do
  @moduledoc """
  The map placement part of a zone node, for the peer nodes of the distributed
  placement tests: the zone entry, the shared tables, the map registry, the
  tomb registry a player's first look around reads, the task supervisor of the
  background saves, the unit supervisors and the real
  `Aesir.ZoneServer.Map.MapManager`, over `Aesir.ZoneServer.StandInUnitContents`.

  A peer announces itself with `register/1` and starts placing with `start/0`,
  as the zone application does at the two ends of its boot. Every function
  runs on the peer, called through `:rpc`.
  """

  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Map.PartitionedSupervisor
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.StandInUnitContents

  @registry Aesir.ZoneServer.MapRegistry
  @halted_key {__MODULE__, :halted}

  @doc """
  Loads the placement table and registers this node's zone entry as booting.
  `opts`: `:cluster_id`, `:maps`, and optionally `:zone` and `:zones`.
  """
  @spec register(keyword()) :: :ok
  def register(opts) do
    placement = [
      zone: opts[:zone],
      zones: Keyword.get(opts, :zones, %{}),
      reconcile_interval_ms: 300
    ]

    Application.put_env(:zone_server, :unit_contents, StandInUnitContents)
    Application.put_env(:zone_server, :server_info, cluster_id: Keyword.fetch!(opts, :cluster_id))
    Application.put_env(:zone_server, :placement, placement)
    :ok = Placement.reload(config: placement, maps: Keyword.fetch!(opts, :maps), castle_maps: [])
    :ok = Placement.validate!()
    announce(0, :booting)
  end

  @doc "Announces this node's zone as open to players at `port`, as at the end of its boot."
  @spec open(non_neg_integer()) :: :ok
  def open(port), do: announce(port, :online)

  defp announce(port, status) do
    SessionManager.register_server(
      ServerInfo.server_id(),
      :zone_server,
      {127, 0, 0, 1},
      port,
      1000,
      MapManager.entry_metadata(),
      status
    )
  end

  @doc """
  Starts the shared tables, the map, process and tomb registries, the task supervisor,
  the unit supervisors and the reconciler. A node that must halt records the reason
  instead of stopping, so the test can ask for it with `halted/0`.
  """
  @spec start() :: :ok
  def start do
    halt = fn message -> :persistent_term.put(@halted_key, message) end

    children = [
      EtsTable,
      {Registry, keys: :unique, name: @registry},
      {Registry, keys: :unique, name: Aesir.ZoneServer.ProcessRegistry},
      {Registry, keys: :unique, name: Aesir.ZoneServer.Npc.TombRegistry},
      {Task.Supervisor, name: Aesir.ZoneServer.TaskSupervisor},
      PartitionedSupervisor,
      {MapManager, halt: halt}
    ]

    {:ok, supervisor} = Supervisor.start_link(children, strategy: :one_for_one)
    # The caller is a short-lived `:rpc` process.
    Process.unlink(supervisor)
    :ok
  end

  @doc "The maps that run on this node."
  @spec maps() :: [String.t()]
  def maps do
    @registry
    |> Registry.select([{{{:unit, :"$1"}, :_, :_}, [], [:"$1"]}])
    |> Enum.sort()
  rescue
    # No registry: the node has not started placing.
    ArgumentError -> []
  end

  @doc "Whether this node finished its boot batch."
  @spec booted?() :: boolean()
  def booted?, do: MapManager.coordinator_status().initialized

  @doc "The reason this node had to halt, or `nil`."
  @spec halted() :: String.t() | nil
  def halted, do: :persistent_term.get(@halted_key, nil)
end
