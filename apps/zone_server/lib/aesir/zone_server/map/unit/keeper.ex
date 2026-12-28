defmodule Aesir.ZoneServer.Map.Unit.Keeper do
  @moduledoc """
  Holds a map unit's place in the cluster and cleans up after it.

  Before the unit runs, the keeper asks every connected node whether the map
  runs there and refuses to start when one says yes. The cluster registry
  alone cannot be trusted for this: it lags, and it settles two registrations
  of one map by an arbitrary winner, so a newcomer could displace a map with
  players on it. It then registers `{:map, map}` in the cluster registry
  through an `Aesir.Commons.Cluster.Entry`, which re-asserts the registration
  after a netsplit heals.

  When the registration is lost (two nodes started the map at the same
  moment and this one lost), the keeper stops its unit. When the unit stops,
  the keeper is the last child to end and removes the map's state
  (`c:Aesir.ZoneServer.Map.Unit.Contents.sweep/1`).
  """

  use GenServer

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Placement

  @peer_timeout 2_000

  @typep state :: %{map: String.t(), entry: reference()}

  @doc "Starts the keeper of `map`'s unit."
  @spec start_link(String.t()) :: GenServer.on_start()
  def start_link(map), do: GenServer.start_link(__MODULE__, map)

  @impl GenServer
  def init(map) do
    # Trapping exits makes the supervisor's shutdown run `terminate/2`.
    Process.flag(:trap_exit, true)

    with false <- running_on_peer?(map),
         {:ok, entry} <- register(map) do
      {:ok, %{map: map, entry: Process.monitor(entry)}}
    else
      _taken -> {:stop, {:shutdown, :already_running}}
    end
  end

  @impl GenServer
  @spec handle_info(term(), state()) :: {:noreply, state()}
  def handle_info({:DOWN, ref, :process, _entry, _reason}, %{map: map, entry: ref} = state) do
    # Stopped from outside the unit: the supervisor cannot stop while a child
    # waits on it, and its shutdown ends the worker before the sweep.
    {:ok, _pid} = Task.start(fn -> Unit.stop(map) end)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, %{map: map}) do
    Unit.contents().sweep(map)
    Lifecycle.publish_stopped(map)
  end

  # A node that is not a zone node, or is still booting, answers with an error.
  @spec running_on_peer?(String.t()) :: boolean()
  defp running_on_peer?(map) do
    Node.list()
    |> :erpc.multicall(Owner, :local?, [map], @peer_timeout)
    |> Enum.any?(&match?({:ok, true}, &1))
  end

  @spec register(String.t()) :: {:ok, pid()} | :ignore | {:error, term()}
  defp register(map) do
    opts = [
      key: {:map, map},
      value: %{node: node(), zone: Placement.zone_name()},
      anchor: self()
    ]

    DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
  end
end
