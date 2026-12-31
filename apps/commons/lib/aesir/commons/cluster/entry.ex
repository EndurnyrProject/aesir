defmodule Aesir.Commons.Cluster.Entry do
  @moduledoc """
  Owner process for a single Horde.Registry entry. Registering `{key, value}` from
  this process ties the entry's existence to this process's liveness: when the
  process (or its node) dies, Horde removes the entry cluster-wide.

  When a partition heals, Horde drops the entries owned by the formerly-absent
  node from the CRDT (a tombstone that wins causally), so a live entry would
  otherwise vanish cluster-wide after a netsplit. To keep `liveness == presence`,
  the entry monitors node topology and re-asserts its registration on `:nodeup`,
  restoring itself once the cluster reconnects.

  On a netsplit heal where the same key was registered on both sides, Horde
  terminates the losing owner with a `{:name_conflict, ...}` exit; the loser is
  not restarted (it is `:temporary`). This is intentional — registry operations
  from any node resolve the surviving owner via a fresh `Horde.Registry.lookup`,
  so no local owner process is required for correctness.

  Options:
    * `:key`    - required registry key (any term)
    * `:value`  - required initial value
    * `:anchor` - optional pid to monitor; entry stops when the anchor goes down
    * `:ttl`    - optional inactivity timeout (ms); reset on update/replace
    * `:renew_while` - predicate checked at expiry to renew the TTL
  """
  use GenServer, restart: :temporary
  use TypedStruct

  alias Aesir.Commons.Cluster

  # Re-assertion is delayed so it lands AFTER Horde re-establishes cluster
  # membership on :nodeup (otherwise the re-register would race the membership
  # sync). Jitter spreads the burst when many entries re-assert at once.
  @reassert_base_delay 500
  @reassert_jitter 500

  @peer_timeout 1_000

  typedstruct do
    field :key, term()
    field :value, term()
    field :anchor_ref, reference()
    field :ttl, pos_integer()
    field :timer_ref, reference()
    field :renew_while, (-> boolean())
  end

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc """
  Finds the owner of `key` and the value it published, on any node.

  A new entry takes a moment to reach the registry copies of the other nodes, so
  a key missing here is looked up on each of them. Starting the entry again
  instead would leave two of them until the copies meet and one is killed.

  `:unconfirmed` means no entry was found but a node failed to answer within 1 s:
  it can own one, so do not start another.
  """
  @spec find(term()) :: {pid(), term()} | nil | :unconfirmed
  def find(key) do
    case Horde.Registry.lookup(Cluster.registry(), key) do
      [found] -> found
      [] -> find_on_peers(key)
    end
  end

  defp find_on_peers(key) do
    args = [Cluster.registry(), key]
    answers = :erpc.multicall(Node.list(), Horde.Registry, :lookup, args, @peer_timeout)

    case for {:ok, [found]} <- answers, do: found do
      [found | _] -> found
      [] -> if Enum.all?(answers, &(&1 == {:ok, []})), do: nil, else: :unconfirmed
    end
  end

  @doc """
  Finds the owner of `key`, as `find/1` does, or answers `named` when this node
  does not know the key yet. What this node knows comes first: `named` can be an
  owner that was lost since, its entry started again on another node.
  """
  @spec owner(term(), pid() | nil) :: {:ok, pid()} | {:error, :not_found | :unconfirmed}
  def owner(key, named \\ nil)

  def owner(key, nil) do
    case find(key) do
      {pid, _value} -> {:ok, pid}
      nil -> {:error, :not_found}
      :unconfirmed -> {:error, :unconfirmed}
    end
  end

  def owner(key, named) when is_pid(named) do
    case Horde.Registry.lookup(Cluster.registry(), key) do
      [{pid, _value}] -> {:ok, pid}
      [] -> {:ok, named}
    end
  end

  @doc """
  Reads the value from the owner process. The registry copy on another node can
  lag behind it, so use this when acting on an old value would be wrong.
  """
  @spec value(pid()) :: term()
  def value(pid), do: GenServer.call(pid, :value)

  @spec update(pid(), (term() -> term())) :: {:ok, term()}
  def update(pid, fun), do: GenServer.call(pid, {:update, fun})

  @doc """
  Atomically transforms the value and returns a caller-chosen reply.

  `fun.(value)` must return `{reply, new_value}`; `new_value` is stored and
  `reply` is returned. Runs inside the owner process, so the read-decide-write is
  serialized against other updates (used for single-use token consumption).
  """
  @spec get_and_update(pid(), (term() -> {reply, term()})) :: reply when reply: term()
  def get_and_update(pid, fun), do: GenServer.call(pid, {:get_and_update, fun})

  @spec replace(pid(), term()) :: {:ok, term()}
  def replace(pid, value), do: GenServer.call(pid, {:replace, value})

  @doc "Transfers the entry to a new anchor without unregistering its key."
  @spec rebind(pid(), term(), pid()) :: :ok
  def rebind(pid, value, anchor) when is_pid(anchor),
    do: GenServer.call(pid, {:rebind, value, anchor})

  @impl true
  def init(opts) do
    key = Keyword.fetch!(opts, :key)
    value = Keyword.fetch!(opts, :value)
    anchor = Keyword.get(opts, :anchor)
    ttl = Keyword.get(opts, :ttl)

    case Horde.Registry.register(Cluster.registry(), key, value) do
      {:ok, _pid} ->
        await_locally_visible(key)
        :net_kernel.monitor_nodes(true, node_type: :visible)
        anchor_ref = if is_pid(anchor), do: Process.monitor(anchor), else: nil

        state = %__MODULE__{
          key: key,
          value: value,
          anchor_ref: anchor_ref,
          ttl: ttl,
          renew_while: opts[:renew_while]
        }

        {:ok, schedule_ttl(state)}

      {:error, {:already_registered, _pid}} ->
        :ignore
    end
  end

  # Horde.Registry.register/3 replies once the CRDT accepts the put, but the
  # local read-path ETS table is only populated afterwards, asynchronously,
  # when the registry process handles the resulting `:crdt_update` diff. A
  # lookup right after register can still return `[]`. Block here until this
  # entry's own key is locally visible, so callers (e.g. Manager.create/2)
  # never race their own registration.
  defp await_locally_visible(key, attempts \\ 100)

  defp await_locally_visible(_key, 0), do: :ok

  defp await_locally_visible(key, attempts) do
    case Horde.Registry.lookup(Cluster.registry(), key) do
      [] ->
        Process.sleep(1)
        await_locally_visible(key, attempts - 1)

      _ ->
        :ok
    end
  end

  @impl true
  def handle_call(:value, _from, state), do: {:reply, state.value, state}

  def handle_call({:update, fun}, _from, %{key: key, value: value} = state) do
    new = fun.(value)
    put_value(key, new)
    {:reply, {:ok, new}, reset_ttl(%{state | value: new})}
  end

  def handle_call({:rebind, value, anchor}, _from, state) do
    if state.anchor_ref, do: Process.demonitor(state.anchor_ref, [:flush])
    ref = Process.monitor(anchor)
    put_value(state.key, value)
    {:reply, :ok, reset_ttl(%{state | value: value, anchor_ref: ref})}
  end

  def handle_call({:replace, value}, _from, %{key: key} = state) do
    put_value(key, value)
    {:reply, {:ok, value}, reset_ttl(%{state | value: value})}
  end

  def handle_call({:get_and_update, fun}, _from, %{key: key, value: value} = state) do
    {reply, new} = fun.(value)
    put_value(key, new)
    {:reply, reply, reset_ttl(%{state | value: new})}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{anchor_ref: ref} = state) do
    {:stop, :normal, state}
  end

  def handle_info({:nodeup, _node, _node_type}, %{key: key} = state) do
    Process.send_after(
      self(),
      {:reassert, key},
      @reassert_base_delay + :rand.uniform(@reassert_jitter)
    )

    {:noreply, state}
  end

  def handle_info({:nodedown, _node, _node_type}, state), do: {:noreply, state}

  def handle_info({:reassert, key}, %{key: key, value: value} = state) do
    reassert(key, value)
    {:noreply, state}
  end

  def handle_info(:ttl_expired, state) do
    if state.renew_while && state.renew_while.() do
      {:noreply, schedule_ttl(state)}
    else
      {:stop, :normal, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{key: key}) do
    Horde.Registry.unregister(Cluster.registry(), key)
    :ok
  end

  defp put_value(key, value) do
    case Horde.Registry.update_value(Cluster.registry(), key, fn _ -> value end) do
      {_new, _old} -> :ok
      :error -> reassert(key, value)
    end
  end

  defp reassert(key, value) do
    case Horde.Registry.register(Cluster.registry(), key, value) do
      {:ok, _pid} -> :ok
      {:error, {:already_registered, _pid}} -> :ok
    end
  end

  defp schedule_ttl(%{ttl: nil} = state), do: state

  defp schedule_ttl(%{ttl: ttl} = state),
    do: %{state | timer_ref: Process.send_after(self(), :ttl_expired, ttl)}

  defp reset_ttl(%{ttl: nil} = state), do: state

  defp reset_ttl(%{timer_ref: ref} = state) do
    if ref, do: Process.cancel_timer(ref)
    schedule_ttl(%{state | timer_ref: nil})
  end
end
