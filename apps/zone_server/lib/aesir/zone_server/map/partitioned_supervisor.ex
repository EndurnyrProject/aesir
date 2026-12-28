defmodule Aesir.ZoneServer.Map.PartitionedSupervisor do
  @moduledoc """
  The partitioned supervisors of the map units (`Aesir.ZoneServer.Map.Unit`).
  A unit goes to the partition its map name hashes to, which spreads the maps
  across CPU cores and keeps a failing partition from taking the others down.
  """

  require Logger

  @doc """
  Returns the child specification for the PartitionSupervisor.
  """
  @spec child_spec(Keyword.t()) :: Supervisor.child_spec()
  def child_spec(_opts) do
    partitions = System.schedulers_online()

    Logger.info("Configuring Map.PartitionedSupervisor with #{partitions} partitions")

    %{
      id: __MODULE__,
      start:
        {PartitionSupervisor, :start_link,
         [
           [
             child_spec: DynamicSupervisor,
             name: __MODULE__,
             partitions: partitions
           ]
         ]},
      type: :supervisor
    }
  end

  @doc """
  Starts the unit of a map (`Aesir.ZoneServer.Map.Unit`) in the partition its
  name hashes to. The unit is not restarted when it ends.
  """
  @spec start_unit(String.t()) :: DynamicSupervisor.on_start_child()
  def start_unit(map_name) when is_binary(map_name) do
    partition = :erlang.phash2(map_name, System.schedulers_online())

    DynamicSupervisor.start_child(
      {:via, PartitionSupervisor, {__MODULE__, partition}},
      {Aesir.ZoneServer.Map.Unit, map_name: map_name}
    )
  end

  @doc """
  Returns the number of coordinators in each partition.
  Useful for monitoring load distribution.
  """
  @spec partition_distribution() :: %{non_neg_integer() => non_neg_integer()}
  def partition_distribution do
    partitions = System.schedulers_online()

    0..(partitions - 1)
    |> Enum.map(fn partition ->
      children =
        DynamicSupervisor.which_children({:via, PartitionSupervisor, {__MODULE__, partition}})

      {partition, length(children)}
    end)
    |> Map.new()
  end
end
