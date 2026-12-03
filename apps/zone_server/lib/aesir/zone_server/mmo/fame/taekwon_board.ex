defmodule Aesir.ZoneServer.Mmo.Fame.TaekwonBoard do
  @moduledoc """
  The node-local TaeKwon top ten, read by rank checks without querying the database.

  The board loads when the process starts and rereads the persisted ranking on
  every refresh request `invalidate/0` publishes from any node. A request
  carries no board of its own, so a refresh always reflects committed rows. A
  failed reread keeps the last board. Replacing the board changes nothing
  else: a player sees the new board at its next check or recalculation.
  """

  use GenServer

  require Logger

  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Phoenix.PubSub

  @topic "fame:taekwon_board"

  @doc "Starts the board, loading the persisted ranking before it returns."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Whether the character is on the current board (false while no board is loaded)."
  @spec member?(pos_integer()) :: boolean()
  def member?(character_id) do
    with table when table != :undefined <- :ets.whereis(__MODULE__),
         [{:members, members}] <- :ets.lookup(table, :members) do
      MapSet.member?(members, character_id)
    else
      _no_board -> false
    end
  end

  @doc "Asks every node's board to reread the ranking after a durable fame or job change."
  @spec invalidate() :: :ok
  def invalidate do
    PubSub.broadcast(Aesir.PubSub, @topic, :refresh)
    :ok
  end

  @doc """
  Requests a refresh after a persisted job change that can change the board:
  the character was on it under its old job, or has fame and its new job is
  ranked on it.
  """
  @spec job_changed(pos_integer(), integer(), integer(), non_neg_integer()) :: :ok
  def job_changed(character_id, old_job_id, new_job_id, fame) do
    if (Fame.category(old_job_id) == :taekwon and member?(character_id)) or
         (fame > 0 and Fame.category(new_job_id) == :taekwon),
       do: invalidate(),
       else: :ok
  end

  @impl true
  def init(:ok) do
    :ok = PubSub.subscribe(Aesir.PubSub, @topic)
    table = :ets.new(__MODULE__, [:named_table, :protected, read_concurrency: true])
    {:ok, refresh(table)}
  end

  @impl true
  def handle_info(:refresh, table), do: {:noreply, refresh(table)}

  defp refresh(table) do
    case Store.ranking(:taekwon) do
      {:ok, entries} ->
        :ets.insert(table, {:members, MapSet.new(entries, & &1.character_id)})

      {:error, reason} ->
        Logger.error("Failed to read the TaeKwon ranking: #{inspect(reason)}")
    end

    table
  end
end
