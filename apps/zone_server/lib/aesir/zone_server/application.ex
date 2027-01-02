defmodule Aesir.ZoneServer.Application do
  @moduledoc false

  use Application

  require Logger

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Network.WebTransportListener
  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Config.Network, as: NetworkConfig
  alias Aesir.ZoneServer.Config.ServerInfo, as: ServerInfoConfig
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Mmo.Woe.Server, as: WoeServer
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor

  @test Mix.env() == :test

  # A supervisor's shutdown signal ends a player session without its logout,
  # so the players are logged out before the tree goes down.
  @impl true
  def prep_stop(state) do
    PlayerSupervisor.stop_all()
    state
  end

  @impl true
  def start(_type, _args) do
    children =
      [
        {Aesir.ZoneServer.EtsTable, name: EtsTables},
        {Registry, keys: :unique, name: Aesir.ZoneServer.MapRegistry},
        {Registry, keys: :unique, name: Aesir.ZoneServer.ProcessRegistry},
        {Registry, keys: :unique, name: Aesir.ZoneServer.Npc.SessionRegistry},
        {Registry, keys: :unique, name: Aesir.ZoneServer.Npc.TombRegistry},
        {Horde.DynamicSupervisor,
         name: Cluster.item_group_pool_supervisor(), strategy: :one_for_one, members: :auto},
        Aesir.ZoneServer.SaveMetrics,
        {Task.Supervisor, name: Aesir.ZoneServer.TaskSupervisor},
        {Task.Supervisor, name: Aesir.ZoneServer.Npc.InteractionSupervisor},
        Aesir.ZoneServer.Unit.Trade.Supervisor,
        Aesir.ZoneServer.Npc.SessionSupervisor,
        Aesir.ZoneServer.MechanicsSupervisor,
        {DynamicSupervisor, name: Aesir.ZoneServer.QuicConnSup, strategy: :one_for_one},
        {Aesir.Commons.Network.QuicListener,
         name: :zone_server_quic,
         port: NetworkConfig.port(),
         impl_module: Aesir.ZoneServer,
         conn_sup: Aesir.ZoneServer.QuicConnSup}
      ] ++
        WebTransportListener.children(:zone_server,
          name: :zone_server_web_transport,
          impl_module: Aesir.ZoneServer,
          conn_sup: Aesir.ZoneServer.QuicConnSup
        ) ++ dev_children()

    opts = [strategy: :one_for_one, name: Aesir.ZoneServer.Supervisor]

    # Announced before the slow static loads, so zones started together see
    # each other while they boot; the status keeps players away until
    # `Map.MapManager` has started this node's maps and switches it to online.
    unless @test, do: register_booting()

    children
    |> Supervisor.start_link(opts)
    |> tap(fn
      {:ok, _pid} ->
        Metrics.observe_sessions(&PlayerSupervisor.census/0)
        WoeServer.observe_metrics()
        ip = NetworkConfig.bind_ip()
        port = NetworkConfig.port()

        Logger.info("Aesir ZoneServer (QUIC) started at #{:inet.ntoa(ip)}:#{port}")

      {:error, reason} ->
        unless @test, do: SessionManager.unregister_server(ServerInfoConfig.server_id())
        Logger.error("Failed to start Aesir ZoneServer: #{inspect(reason)}")
    end)
  end

  @spec register_booting() :: :ok
  defp register_booting do
    # The login server shows the rates on server select; percentages, 100 = 1x.
    metadata =
      Map.put(MapManager.entry_metadata(), :rates, %{
        base_exp: Config.base_exp_rate(),
        job_exp: Config.job_exp_rate(),
        drop: Config.item_drop_rate(:common)
      })

    result =
      SessionManager.register_server(
        ServerInfoConfig.server_id(),
        :zone_server,
        NetworkConfig.bind_ip(),
        NetworkConfig.port(),
        1000,
        metadata,
        :booting
      )

    if result != :ok, do: Logger.error("Failed to register the zone server: #{inspect(result)}")
    :ok
  end

  if Mix.env() == :dev do
    defp dev_children do
      if System.get_env("TIDEWAVE_REPL") == "true" and Code.ensure_loaded?(Bandit) do
        ensure_tidewave_started()
        port = String.to_integer(System.get_env("ZONE_TIDEWAVE_PORT", "13000"))
        [{Bandit, plug: Tidewave, port: port}]
      else
        []
      end
    end

    defp ensure_tidewave_started do
      case Application.ensure_all_started(:tidewave) do
        {:ok, _} -> :ok
        {:error, _} -> :ok
      end
    end
  else
    defp dev_children, do: []
  end
end
