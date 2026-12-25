defmodule Aesir.ZoneServer.Mmo.Fame.Board do
  @moduledoc """
  Owns a node-local cache of one category's top ten. Refresh requests carry no
  ranking data: each node rereads the persisted rows and keeps its last board
  if the read fails.
  """

  use GenServer

  require Logger

  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Phoenix.PubSub

  @typep board :: {module(), Fame.category()}

  @doc "Starts a board, using its registered name for the membership table."
  @spec start_link(board()) :: GenServer.on_start()
  def start_link({name, _category} = board),
    do: GenServer.start_link(__MODULE__, board, name: name)

  @doc "Reads membership from the named table without querying the database."
  @spec member?(module(), pos_integer()) :: boolean()
  def member?(name, character_id) do
    with table when table != :undefined <- :ets.whereis(name),
         [{:members, members}] <- :ets.lookup(table, :members) do
      MapSet.member?(members, character_id)
    else
      _no_board -> false
    end
  rescue
    # The board can stop after its table has been found.
    ArgumentError -> false
  end

  @doc "Asks each node to refresh only the given category."
  @spec invalidate(Fame.category()) :: :ok
  def invalidate(category) do
    PubSub.broadcast(Aesir.PubSub, topic(category), :refresh)
    :ok
  end

  @doc "Refreshes after a persisted job change if the character can enter or leave the board."
  @spec job_changed(board(), pos_integer(), integer(), integer(), non_neg_integer()) :: :ok
  def job_changed({name, category}, character_id, old_job_id, new_job_id, fame) do
    if (Fame.category(old_job_id) == category and member?(name, character_id)) or
         (fame > 0 and Fame.category(new_job_id) == category),
       do: invalidate(category),
       else: :ok
  end

  @impl true
  def init({name, category} = board) do
    :ok = PubSub.subscribe(Aesir.PubSub, topic(category))
    :ets.new(name, [:named_table, :protected, read_concurrency: true])
    refresh(board)
    {:ok, board}
  end

  @impl true
  def handle_info(:refresh, board) do
    refresh(board)
    {:noreply, board}
  end

  defp refresh({name, category}) do
    case Store.ranking(category) do
      {:ok, entries} ->
        :ets.insert(name, {:members, MapSet.new(entries, & &1.character_id)})

      {:error, reason} ->
        Logger.error("Failed to read the #{category} ranking: #{inspect(reason)}")
    end
  end

  defp topic(category), do: "fame:#{category}_board"
end
