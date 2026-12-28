defmodule Aesir.ZoneServer.Config.ServerInfo do
  def cluster_id(), do: Keyword.fetch!(application_env(), :cluster_id)

  @doc "The id this zone node registers under in the cluster."
  @spec server_id() :: String.t()
  def server_id, do: "zone_server_#{cluster_id()}_#{Node.self()}"

  defp application_env() do
    Application.fetch_env!(:zone_server, :server_info)
  end
end
