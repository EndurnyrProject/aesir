defmodule Aesir.ZoneServer.Map.Owner do
  @moduledoc """
  Answers where a map runs: on this node, on another node, or nowhere.

  A map running here has the key `{:unit, map}` in the node-local
  `Aesir.ZoneServer.MapRegistry`; that lookup never leaves the node. Every
  running map also has the cluster entry `cluster_key/1` with the value
  `%{node: node(), zone: zone, nosave: boolean}`, read from this node's replica
  of the cluster registry, which can lag a map that just started or stopped
  elsewhere. The char server routes a login by it, `nosave` included.

  Several game clusters (`cluster_id`) can share one registry, each with its
  own world: the entry carries the cluster id, and a map of another game
  cluster is not this cluster's map.

  The node's shared tables hold only the maps that run here, so reading them
  for another map answers as if the map were empty. `ensure_local!/1` is the
  guard against that: the stores that own those tables call it, and with the
  guard switched on it raises for a map that does not run here.
  """

  alias Aesir.Commons.Cluster
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Placement

  @registry Aesir.ZoneServer.MapRegistry
  @guard_key {__MODULE__, :guard}

  @doc "Whether `map` runs on this node."
  @spec local?(String.t()) :: boolean()
  def local?(map), do: Registry.lookup(@registry, {:unit, canonical(map)}) != []

  @doc """
  Whether `map` of the game cluster `cluster_id` runs on this node: what a
  node asks its peers before it starts a map.
  """
  @spec local?(String.t(), String.t()) :: boolean()
  def local?(map, cluster_id), do: cluster_id == ServerInfo.cluster_id() and local?(map)

  @doc "The key of the cluster entry of `map` in this node's game cluster."
  @spec cluster_key(String.t()) :: {:map, String.t(), String.t()}
  def cluster_key(map), do: {:map, ServerInfo.cluster_id(), canonical(map)}

  @doc """
  Whether this node acts for `map`: the map runs here, or the placement table
  does not know it, so no node ever runs it (a map made up after boot).

  It is the check before a player is brought onto a map and before an NPC or
  a castle of that map acts.
  """
  @spec serves?(String.t()) :: boolean()
  def serves?(map) do
    map = canonical(map)
    local?(map) or not Placement.placed?(map)
  end

  @doc """
  Runs an operation on the map's owner, or locally for unplaced maps.
  A changed owner or a lost read gets one fresh lookup. A lost write
  returns `:unconfirmed` because its effect may still happen.
  Options: `:kind` (`:write` by default, or `:read`) and `:timeout` (5_000 ms).
  """
  @spec call(String.t(), module(), atom(), list(), keyword()) ::
          {:ok, term()} | {:error, :map_unavailable | :unconfirmed}
  def call(map, module, function, args, opts \\ []) do
    if serves?(map) do
      {:ok, apply(module, function, args)}
    else
      route(map, {module, function, args}, opts, 1)
    end
  end

  defp route(map, {module, function, args} = mfa, opts, retries) do
    result =
      case lookup(map) do
        :local -> run_local(map, module, function, args)
        :down -> {:error, :map_unavailable}
        {:remote, peer} -> remote(peer, [map, module, function, args], opts)
      end

    case result do
      {:error, :not_owner} when retries > 0 -> route(map, mfa, opts, retries - 1)
      {:error, :not_owner} -> {:error, :map_unavailable}
      other -> other
    end
  end

  defp remote(peer, args, opts) do
    :erpc.call(peer, __MODULE__, :run_local, args, Keyword.get(opts, :timeout, 5_000))
  catch
    :error, {:exception, reason, stack} ->
      :erlang.raise(:error, reason, stack)

    :exit, {:exception, reason} ->
      exit(reason)

    :error, {:erpc, reason} when reason in [:timeout, :noconnection] ->
      if opts[:kind] == :read, do: {:error, :not_owner}, else: {:error, :unconfirmed}
  end

  @doc "Checks ownership on the executing node before applying the operation."
  @spec run_local(String.t(), module(), atom(), list()) :: {:ok, term()} | {:error, :not_owner}
  def run_local(map, module, function, args) do
    if still_serves?(map), do: {:ok, apply(module, function, args)}, else: {:error, :not_owner}
  end

  # The registry of a node that is stopping is gone before its cluster entries are.
  defp still_serves?(map) do
    serves?(map)
  rescue
    ArgumentError -> false
  end

  @doc "Every map that runs somewhere in the cluster, as this node sees it."
  @spec registered() :: MapSet.t(String.t())
  def registered do
    Cluster.registry()
    |> Horde.Registry.select([{{{:map, ServerInfo.cluster_id(), :"$1"}, :_, :_}, [], [:"$1"]}])
    |> MapSet.new()
  end

  @doc "Where `map` runs."
  @spec lookup(String.t()) :: :local | {:remote, node()} | :down
  def lookup(map) do
    map = canonical(map)

    if local?(map) do
      :local
    else
      # Not `Horde.Registry.lookup/2`: it calls the remote node to check the process.
      case Horde.Registry.select(Cluster.registry(), [
             {{cluster_key(map), :_, :"$1"}, [], [:"$1"]}
           ]) do
        # An entry naming this node for a map that is not local is a unit
        # that just stopped here.
        [%{node: node}] when node != node() -> {:remote, node}
        _down -> :down
      end
    end
  end

  @doc "Switches the locality guard of `ensure_local!/1` on or off for this node."
  @spec set_guard(boolean()) :: :ok
  def set_guard(on?) when is_boolean(on?), do: :persistent_term.put(@guard_key, on?)

  @doc """
  Raises when the guard is on and `map` does not run on this node. With the
  guard off, which is the default, it returns `:ok` without looking.
  """
  @spec ensure_local!(String.t()) :: :ok
  def ensure_local!(map) do
    if :persistent_term.get(@guard_key, false) and not reachable?(canonical(map)) do
      raise ArgumentError,
            "map #{inspect(map)} does not run on this node; " <>
              "its state must be reached through its owner (#{inspect(lookup(map))})"
    end

    :ok
  end

  defp reachable?(map) do
    Registry.lookup(@registry, {:unit, map}) != [] or
      Registry.lookup(@registry, {:unguarded, map}) != []
  end

  @doc """
  Runs `fun` with the guard lifted for `maps`, for every process of this node.

  It is for the code that handles a map with no unit here on purpose: what
  prepares a map before its unit starts, and what removes or reads the rows a
  map left behind on this node.
  """
  @spec unguarded([String.t()], (-> result)) :: result when result: term()
  def unguarded(maps, fun) do
    if :persistent_term.get(@guard_key, false) do
      held =
        for map <- maps,
            key = {:unguarded, canonical(map)},
            match?({:ok, _owner}, Registry.register(@registry, key, nil)),
            do: key

      try do
        fun.()
      after
        Enum.each(held, &Registry.unregister(@registry, &1))
      end
    else
      fun.()
    end
  end

  defp canonical(map), do: String.replace_suffix(map, ".gat", "")
end
