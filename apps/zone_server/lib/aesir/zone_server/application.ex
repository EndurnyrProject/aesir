defmodule Aesir.ZoneServer.Application do
  @moduledoc false

  use Application

  require Logger

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Config.Network, as: NetworkConfig
  alias Aesir.ZoneServer.Config.ServerInfo, as: ServerInfoConfig
  alias Aesir.ZoneServer.Placement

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
      ] ++ dev_children()

    opts = [strategy: :one_for_one, name: Aesir.ZoneServer.Supervisor]

    # Announced before the slow static loads, so zones started together see
    # each other while they boot; the status keeps players away until ready.
    register_booting()

    children
    |> Supervisor.start_link(opts)
    |> tap(fn
      {:ok, _pid} ->
        ip = NetworkConfig.bind_ip()
        port = NetworkConfig.port()

        Logger.info("Aesir ZoneServer (QUIC) started at #{:inet.ntoa(ip)}:#{port}")
        SessionManager.set_server_status(ServerInfoConfig.server_id(), :online)

      {:error, reason} ->
        SessionManager.unregister_server(ServerInfoConfig.server_id())
        Logger.error("Failed to start Aesir ZoneServer: #{inspect(reason)}")
    end)
  end

  @spec register_booting() :: :ok
  defp register_booting do
    # The login server shows the rates on server select; percentages, 100 = 1x.
    # Zone, fingerprint and start time let peers check and share map placement.
    metadata = %{
      cluster_id: ServerInfoConfig.cluster_id(),
      rates: %{
        base_exp: Config.base_exp_rate(),
        job_exp: Config.job_exp_rate(),
        drop: Config.item_drop_rate(:common)
      },
      zone: Placement.zone_name(),
      placement_fingerprint: Placement.fingerprint(),
      started_at: System.system_time(:millisecond)
    }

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
