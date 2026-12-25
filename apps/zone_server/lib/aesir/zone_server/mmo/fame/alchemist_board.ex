defmodule Aesir.ZoneServer.Mmo.Fame.AlchemistBoard do
  @moduledoc "The node-local Alchemist top ten, read without querying the database."

  alias Aesir.ZoneServer.Mmo.Fame.Board

  @board {__MODULE__, :alchemist}

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @doc "Starts the board, loading the persisted ranking before it returns."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: Board.start_link(@board)

  @doc "Whether the character is on the current board (false while no board is loaded)."
  @spec member?(pos_integer()) :: boolean()
  def member?(character_id), do: Board.member?(__MODULE__, character_id)

  @doc "Asks every node's board to reread the ranking after a durable fame or job change."
  @spec invalidate() :: :ok
  def invalidate, do: Board.invalidate(:alchemist)

  @doc "Refreshes after a persisted job change if the character can enter or leave the board."
  @spec job_changed(pos_integer(), integer(), integer(), non_neg_integer()) :: :ok
  def job_changed(character_id, old_job_id, new_job_id, fame),
    do: Board.job_changed(@board, character_id, old_job_id, new_job_id, fame)
end
