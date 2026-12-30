defmodule Aesir.ZoneServer.Map.Unit.Keeper do
  @moduledoc """
  Holds a map unit's place in the cluster and cleans up after it.

  Before the unit runs, the keeper asks every connected node whether the map
  runs there and refuses to start when one says yes. The cluster registry
  alone cannot be trusted for this: it lags, and it settles two registrations
  of one map by an arbitrary winner, so a newcomer could displace a map with
  players on it. Once the unit runs it registers the map (`Map.Owner.cluster_key/1`) in the cluster
  registry through an `Aesir.Commons.Cluster.Entry` linked to it, which
  re-asserts the registration after a netsplit heals. The registration is
  not part of the unit's start, so a batch of units does not wait for each
  entry to become visible in turn.

  When the registration is refused or lost (two nodes started the map at the
  same moment and this one lost), the keeper stops its unit. When the unit stops,
  the keeper is the last child to end and removes the map's state
  (`c:Aesir.ZoneServer.Map.Unit.Contents.sweep/1`).
  """

  use GenServer

  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.Lifecycle
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Map.Unit
  alias Aesir.ZoneServer.Placement

  @peer_timeout 2_000

  @typep state :: %{map: String.t(), entry: pid() | nil}

  @doc "Starts the keeper of `map`'s unit."
  @spec start_link(String.t()) :: GenServer.on_start()
  def start_link(map), do: GenServer.start_link(__MODULE__, map)

  @impl GenServer
  def init(map) do
    # Trapping exits makes the supervisor's shutdown run `terminate/2`.
    Process.flag(:trap_exit, true)

    if running_on_peer?(map),
      do: {:stop, {:shutdown, :already_running}},
      else: {:ok, %{map: map, entry: nil}, {:continue, :register}}
  end

  @impl GenServer
  def handle_continue(:register, %{map: map} = state) do
    case register(map) do
      {:ok, entry} ->
        {:noreply, %{state | entry: entry}}

      _taken ->
        stop_unit(map)
        {:noreply, state}
    end
  end

  @impl GenServer
  @spec handle_info(term(), state()) :: {:noreply, state()}
  def handle_info({:EXIT, entry, _reason}, %{map: map, entry: entry} = state)
      when is_pid(entry) do
    stop_unit(map)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, %{map: map}) do
    Unit.contents().sweep(map)
    Lifecycle.publish_stopped(map)
  end

  # Stopped from outside the unit: the supervisor cannot stop while a child
  # waits on it, and its shutdown ends the worker before the sweep.
  defp stop_unit(map) do
    {:ok, _pid} = Task.start(fn -> Unit.stop(map) end)
    :ok
  end

  # A node that is not a zone node, or is still booting, answers with an
  # error; a zone node of another game cluster answers no.
  @spec running_on_peer?(String.t()) :: boolean()
  defp running_on_peer?(map) do
    Node.list()
    |> :erpc.multicall(Owner, :local?, [map, ServerInfo.cluster_id()], @peer_timeout)
    |> Enum.any?(&match?({:ok, true}, &1))
  end

  # Linked, not started under the cluster's owner supervisor: the entry lives
  # and dies with this keeper and with nothing else.
  # NOTE: `nosave` is read once, as nothing sets it on a running map; a command
  # that does must also update the entry.
  @spec register(String.t()) :: {:ok, pid()} | :ignore | {:error, term()}
  defp register(map) do
    Entry.start_link(
      key: Owner.cluster_key(map),
      value: %{
        node: node(),
        zone: Placement.zone_name(),
        nosave: MapFlags.get(map, :nosave)
      }
    )
  end
end
