defmodule Aesir.ZoneServer.Unit.Player.PlayerSupervisor do
  @moduledoc """
  DynamicSupervisor for managing player session processes.
  Each player gets their own supervised process for fault isolation.

  A session saves and leaves the world in its `terminate/2`, and it does not
  trap exits, so a supervisor's shutdown signal ends it without that logout.
  Whoever ends a live session on purpose goes through `stop_all/0` or a
  re-entry in `start_player/1`, which ask the session to stop instead.
  """
  use DynamicSupervisor

  require Logger

  alias Aesir.ZoneServer.Unit.UnitRegistry

  # A logout waits up to 5 s for an `OnTimerQuit` handler before it saves.
  @stop_timeout 10_000

  def start_link(init_arg) do
    DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    DynamicSupervisor.init(
      strategy: :one_for_one,
      max_restarts: 3,
      max_seconds: 5
    )
  end

  @doc """
  Starts a player session, replacing the current owner on re-entry.
  If another connection wins the retry, leave its session alone.

  `return_to_save_point?: true` sends the player to the save point on its first
  map load.
  """
  def start_player(args) do
    character = args[:character] || args["character"]
    connection_pid = args[:connection_pid] || args["connection_pid"]

    child_spec = {
      Aesir.ZoneServer.Unit.Player.PlayerSession,
      [
        character: character,
        entry: args[:entry],
        connection_pid: connection_pid,
        return_to_save_point?: args[:return_to_save_point?] || false
      ]
    }

    case start_or_replace(child_spec, character.id) do
      {:ok, pid} ->
        Logger.info(
          "Started player session for #{character.name} (#{character.id}) with PID #{inspect(pid)}"
        )

        {:ok, pid}

      {:error, reason} = error ->
        Logger.error("Failed to start player session for #{character.id}: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Gets a player session PID by character ID.
  """
  def get_player_pid(char_id) do
    UnitRegistry.get_player_pid(char_id)
  end

  defp start_or_replace(child_spec, char_id) do
    with {:error, {:already_started, pid}} <-
           DynamicSupervisor.start_child(__MODULE__, child_spec) do
      Logger.warning(
        "Logging out existing player session #{inspect(pid)} for char_id #{char_id} before re-entry"
      )

      stop_session(pid)
      DynamicSupervisor.start_child(__MODULE__, child_spec)
    end
  end

  @doc """
  Logs every player out, each through its session's own logout, so nothing a
  session holds is lost. For the application's stop.
  """
  @spec stop_all() :: :ok
  def stop_all do
    if Process.whereis(__MODULE__) do
      list_players()
      |> Task.async_stream(&stop_session/1,
        max_concurrency: 32,
        timeout: :infinity,
        ordered: false
      )
      |> Stream.run()
    end

    :ok
  end

  # A session that is already gone, or that does not finish its logout in
  # time, is ended by the supervisor as a last resort.
  defp stop_session(pid) do
    GenServer.stop(pid, :shutdown, @stop_timeout)
  catch
    :exit, _reason -> DynamicSupervisor.terminate_child(__MODULE__, pid)
  end

  @doc """
  Lists all active player sessions.
  """
  def list_players do
    __MODULE__
    |> DynamicSupervisor.which_children()
    |> Enum.map(fn {_, pid, _, _} -> pid end)
  end
end
