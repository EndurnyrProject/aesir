defmodule Aesir.Commons.Cluster do
  @moduledoc """
  Names and helpers for the Horde-backed coordination layer.
  """

  alias Aesir.Commons.InterServer.Schemas.ServerStatus

  @registry Aesir.Commons.Cluster.Registry
  @owner_supervisor Aesir.Commons.Cluster.OwnerSupervisor
  @item_group_pool_supervisor Aesir.Commons.Cluster.ItemGroupPoolSupervisor

  @spec registry() :: module()
  def registry, do: @registry

  @spec owner_supervisor() :: module()
  def owner_supervisor, do: @owner_supervisor

  @doc """
  Returns the Horde supervisor for item-group pools. Only zone nodes start it,
  so its automatic membership places pools on zone nodes alone.
  """
  @spec item_group_pool_supervisor() :: module()
  def item_group_pool_supervisor, do: @item_group_pool_supervisor

  @doc "Returns the registered owner node of a map in the game cluster."
  @spec map_node(term(), String.t()) :: node() | nil
  def map_node(cluster_id, map) do
    case map_entry(cluster_id, map) do
      %{node: owner} -> owner
      nil -> nil
    end
  end

  @doc """
  Whether the owner of a map flags it `nosave`: a character last seen there
  comes back at its save point.
  """
  @spec nosave?(term(), String.t()) :: boolean()
  def nosave?(cluster_id, map), do: match?(%{nosave: true}, map_entry(cluster_id, map))

  defp map_entry(cluster_id, map) do
    map = String.replace_suffix(map, ".gat", "")

    case Horde.Registry.select(@registry, [
           {{{:map, :"$1", map}, :_, :"$2"}, [{:"=:=", :"$1", {:const, cluster_id}}], [:"$2"]}
         ]) do
      [entry] -> entry
      [] -> nil
    end
  end

  @doc "Returns the online zone endpoint for a node in the game cluster."
  @spec online_zone(term(), node()) :: {:ok, ServerStatus.t()} | {:error, :map_unavailable}
  def online_zone(cluster_id, owner) do
    zones = Horde.Registry.select(@registry, [{{{:server, :_}, :_, :"$1"}, [], [:"$1"]}])

    case Enum.find(zones, fn
           %ServerStatus{
             server_type: :zone_server,
             server_node: ^owner,
             status: :online,
             metadata: %{cluster_id: ^cluster_id}
           } ->
             true

           _ ->
             false
         end) do
      nil -> {:error, :map_unavailable}
      zone -> {:ok, zone}
    end
  end
end
