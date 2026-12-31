defmodule Aesir.ZoneServer.Unit.Player.Directory do
  @moduledoc """
  Cluster-wide player identities. A replica can still name a relay, so operations
  check the local player row on the candidate node before touching shared state.
  """
  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @type entry :: %{
          char_id: pos_integer(),
          account_id: pos_integer(),
          name: String.t(),
          folded: String.t(),
          pid: pid()
        }
  @typep lookup :: {:ok, entry()} | {:error, :not_online}

  @doc "Registers `owner`, the calling session unless given, until it exits or transfers its entry."
  @spec register(PlayerState.t(), pid()) :: {:ok, pid()} | {:error, :already_online}
  def register(%PlayerState{} = player, owner \\ self()) do
    opts = [key: key(player.character_id), value: identity(player, owner), anchor: owner]
    start_entry(opts, 5)
  end

  @doc "Transfers the player identity and its lifetime together to the new session."
  @spec rebind(pid(), PlayerState.t(), pid()) :: :ok
  def rebind(entry, player, target), do: Entry.rebind(entry, identity(player, target), target)

  @doc """
  Gives the calling session back the identity it had handed to `dead`, whose entry
  may not have ended with it yet. Another session that came online since keeps it.
  """
  @spec take_back(PlayerState.t(), pid()) :: {:ok, pid()} | {:error, :already_online}
  def take_back(player, dead) do
    case Horde.Registry.lookup(Cluster.registry(), key(player.character_id)) do
      [{entry, _lagging}] -> take_back(entry, player, dead)
      [] -> register(player)
    end
  end

  defp take_back(entry, player, dead) do
    # The entry still names the caller when the transfer to `dead` was lost.
    case Entry.value(entry) do
      %{pid: pid} when pid in [dead, self()] ->
        :ok = rebind(entry, player, self())
        {:ok, entry}

      _another ->
        {:error, :already_online}
    end
  catch
    # Alive but stuck, it still keeps every other session out.
    :exit, {:timeout, _call} -> {:ok, entry}
    # It ended with the session it named.
    :exit, _reason -> register(player)
  end

  defp start_entry(opts, retries) do
    case DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts}) do
      {:ok, pid} ->
        {:ok, pid}

      :ignore when retries > 0 ->
        Process.sleep(50)
        start_entry(opts, retries - 1)

      :ignore ->
        {:error, :already_online}
    end
  end

  defp key(id), do: {:player, ServerInfo.cluster_id(), id}

  defp identity(player, pid) do
    name = player.character_name || ""

    %{
      char_id: player.character_id,
      account_id: player.account_id,
      name: name,
      folded: String.downcase(name, :ascii),
      pid: pid
    }
  end

  @doc "Finds an identity by id, preferring the local player over a lagging replica."
  @spec whereis(pos_integer()) :: lookup()
  def whereis(id) do
    case local(id) do
      {:ok, {player, pid}} -> {:ok, identity(player, pid)}
      :not_here -> registered(id)
    end
  end

  @doc "Checks peers before treating an absent local identity as safe to load."
  @spec for_takeover(pos_integer()) :: lookup() | {:error, :unconfirmed}
  def for_takeover(id) do
    with {:error, :not_online} <- whereis(id) do
      case Entry.find(key(id)) do
        {_owner, identity} -> {:ok, identity}
        nil -> {:error, :not_online}
        :unconfirmed -> {:error, :unconfirmed}
      end
    end
  end

  @doc "Finds a full name, preferring exact case and then the lowest character id."
  @spec by_name(String.t()) :: lookup()
  def by_name(name) do
    folded = String.downcase(name, :ascii)

    :_
    |> select([{:==, {:map_get, :folded, :"$1"}, folded}])
    |> Enum.min_by(&{&1.name != name, &1.char_id}, fn -> nil end)
    |> found()
  end

  @doc "Selects one full name and pins its registration across session handoff."
  @spec unique_login(String.t()) :: {:ok, map()} | {:error, :not_online | :ambiguous}
  def unique_login(name) do
    folded = String.downcase(name, :ascii)
    guards = [{:==, {:map_get, :folded, :"$1"}, folded}]
    query = [{{key(:_), :"$2", :"$1"}, guards, [{{:"$2", :"$1"}}]}]

    case Horde.Registry.select(Cluster.registry(), query) do
      [{login, entry}] -> {:ok, Map.put(entry, :login, login)}
      [] -> {:error, :not_online}
      _ -> {:error, :ambiguous}
    end
  end

  @doc "Matches an exact spelling or a unique case-insensitive prefix."
  @spec by_name_prefix(String.t()) :: lookup() | {:error, :ambiguous}
  def by_name_prefix(name) do
    folded = String.downcase(name, :ascii)

    case Enum.filter(list(), &String.starts_with?(&1.folded, folded)) do
      [] ->
        {:error, :not_online}

      [entry] ->
        {:ok, entry}

      many ->
        case Enum.find(many, &(&1.name == name)) do
          nil -> {:error, :ambiguous}
          entry -> {:ok, entry}
        end
    end
  end

  @doc "Finds the online character of an account."
  @spec by_account(pos_integer()) :: lookup()
  def by_account(id),
    do: :_ |> select([{:==, {:map_get, :account_id, :"$1"}, id}]) |> List.first() |> found()

  @doc "Lists this game cluster's player identities."
  @spec list() :: [entry()]
  def list, do: select(:_, [])

  defp registered(id), do: id |> select([]) |> List.first() |> found()
  defp found(nil), do: {:error, :not_online}
  defp found(entry), do: {:ok, entry}

  defp select(id, guards) do
    Horde.Registry.select(Cluster.registry(), [{{key(id), :_, :"$1"}, guards, [:"$1"]}])
  end

  @doc "Sends once to the registered session, which may be forwarding to its successor."
  @spec send(pos_integer(), term()) :: :ok | {:error, :not_online}
  def send(id, message) do
    with {:ok, entry} <- registered(id) do
      Kernel.send(entry.pid, message)
      :ok
    end
  end

  defp local(id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_, %PlayerState{} = player, pid}} when is_pid(pid) -> {:ok, {player, pid}}
      _ -> :not_here
    end
  end

  @doc "Reads the current shared player view without calling the session."
  @spec view(pos_integer()) :: {:ok, {PlayerState.t(), pid()}} | {:error, :not_online}
  def view(id) do
    case locate(id, :view) do
      {:error, :unconfirmed} -> {:error, :not_online}
      result -> result
    end
  end

  @doc "Applies an operation where the player is registered. Never replays an uncertain operation."
  @spec on_node(pos_integer(), module(), atom(), list()) ::
          {:ok, term()} | {:error, :not_online | :unconfirmed}
  def on_node(id, module, function, args), do: locate(id, {module, function, args})

  defp locate(id, operation) do
    case local(id) do
      {:ok, row} ->
        execute(operation, row)

      :not_here ->
        with {:ok, entry} <- registered(id) do
          follow(node(entry.pid), id, operation, 3, 2)
        end
    end
  end

  defp follow(peer, id, operation, hops, retries) do
    case attempt(peer, id, operation) do
      {:moved, target} when hops > 0 ->
        follow(node(target), id, operation, hops - 1, retries)

      {:moved, _} ->
        {:error, :not_online}

      :not_here when retries > 0 ->
        Process.sleep(5)
        follow(peer, id, operation, hops, retries - 1)

      :not_here ->
        {:error, :not_online}

      result ->
        result
    end
  end

  defp attempt(peer, id, operation) when peer == node(), do: check_here(id, operation)

  defp attempt(peer, id, operation) do
    args =
      case operation do
        :view -> [id, :view]
        {module, function, args} -> [id, module, function, args]
      end

    :erpc.call(peer, __MODULE__, :run_here, args, 1_000)
  catch
    :error, {:erpc, reason} when reason in [:timeout, :noconnection] -> {:error, :unconfirmed}
    :error, {:exception, reason, stack} -> :erlang.raise(:error, reason, stack)
  end

  @doc false
  @spec run_here(pos_integer(), :view) ::
          {:ok, {PlayerState.t(), pid()}} | {:moved, pid()} | :not_here
  def run_here(id, :view), do: check_here(id, :view)

  @doc "Checks for a local player or a forwarding mark before applying the operation."
  @spec run_here(pos_integer(), module(), atom(), list()) ::
          {:ok, term()} | {:moved, pid()} | :not_here
  def run_here(id, module, function, args), do: check_here(id, {module, function, args})

  defp check_here(id, operation) do
    case local(id) do
      {:ok, row} ->
        execute(operation, row)

      :not_here ->
        case UnitRegistry.moved_to(id) do
          nil -> :not_here
          target -> {:moved, target}
        end
    end
  end

  defp execute(:view, row), do: {:ok, row}
  defp execute({module, function, args}, _row), do: {:ok, apply(module, function, args)}
end
