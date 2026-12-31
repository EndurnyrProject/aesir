defmodule Aesir.ZoneServer.Unit.Player.PlayerSupervisor do
  @moduledoc """
  DynamicSupervisor for managing player session processes.
  Each player gets their own supervised process for fault isolation.

  A session saves and leaves the world in its `terminate/2`, and it does not
  trap exits, so a supervisor's shutdown signal ends it without that logout.
  Whoever ends a live session on purpose goes through `stop_all/0`, a re-entry
  in `start_player/1` or `take_over/2`, which ask the session to stop instead.
  """
  use DynamicSupervisor

  require Logger

  alias Aesir.ZoneServer.Unit.Player.Directory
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
  Starts a player session. On a re-entry it replaces the character's current
  session, unless another connection wins the retry.

  An `entry: :login` never replaces one: `take_over/2` already logged out the
  session it found, so one running now belongs to another login, and will save
  over what this one loaded. An incoming handoff also refuses a local incumbent
  with `{:error, :already_online}`, and takes over before its `:deadline`, in
  monotonic ms and 34 s from its start unless given, or not at all.
  """
  def start_player(%{handoff: _, char_id: id, connection_pid: _} = args) do
    start_session(:login, {Aesir.ZoneServer.Unit.Player.PlayerSession, args}, id)
  end

  def start_player(args) do
    character = args[:character] || args["character"]
    connection_pid = args[:connection_pid] || args["connection_pid"]

    child_spec = {
      Aesir.ZoneServer.Unit.Player.PlayerSession,
      [
        character: character,
        entry: args[:entry],
        connection_pid: connection_pid
      ]
    }

    case start_session(args[:entry], child_spec, character.id) do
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
  Logs out whichever session holds the character, on any node, and answers `:ok`
  once it has stopped, so that a login then reads what it saved.

  The request is an ordinary message: a session the player left forwards it and
  goes down after the one that took over, with the same reason. A session that
  is still up after `timeout` ms, or whose end is only known as a lost
  connection, may still write, so the character stays refused.
  """
  @spec take_over(pos_integer(), non_neg_integer()) :: :ok | {:error, :already_online}
  def take_over(char_id, timeout \\ @stop_timeout),
    do: take_over(char_id, System.monotonic_time(:millisecond) + timeout, nil)

  # The directory can name a stopped session for a moment.
  defp take_over(char_id, deadline, stopped) do
    case Directory.for_takeover(char_id) do
      {:ok, %{pid: pid}} when pid != stopped ->
        with :ok <- await_logout(char_id, pid, deadline) do
          # The row of a session that was killed would hide a later one elsewhere.
          UnitRegistry.unregister_player(char_id, pid)
          take_over(char_id, deadline, pid)
        end

      {:ok, %{pid: ^stopped}} ->
        :ok

      {:error, :not_online} ->
        :ok

      {:error, :unconfirmed} ->
        {:error, :already_online}
    end
  end

  defp await_logout(char_id, pid, deadline) do
    Logger.warning(
      "Logging out player session #{inspect(pid)} of char_id #{char_id} for a new login"
    )

    ref = Process.monitor(pid)
    send(pid, {:logout, :taken_over})

    receive do
      # Its source still owes the rollback save.
      {:DOWN, ^ref, :process, ^pid, :handoff_failed} ->
        {:error, :already_online}

      {:DOWN, ^ref, :process, ^pid, :noconnection} ->
        Logger.warning("Lost contact with player session #{inspect(pid)} during its logout")
        {:error, :already_online}

      {:DOWN, ^ref, :process, ^pid, _reason} ->
        :ok
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        Process.demonitor(ref, [:flush])
        Logger.warning("Player session #{inspect(pid)} did not finish its logout in time")
        {:error, :already_online}
    end
  end

  @doc """
  Gets a player session PID by character ID.
  """
  def get_player_pid(char_id) do
    UnitRegistry.get_player_pid(char_id)
  end

  defp start_session(:login, child_spec, _char_id) do
    with {:error, {:already_started, _winner}} <-
           DynamicSupervisor.start_child(__MODULE__, child_spec),
         do: {:error, :already_online}
  end

  defp start_session(_re_entry, child_spec, char_id) do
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

  @doc """
  Counts the sessions here that write a character, and apart from them the
  relays of players that moved away.

  Only a session with its player's row writes: a departure removes the row
  before the arrival adds its own, so a move never counts twice. An arrival
  still waiting for its player is in neither count.
  """
  @spec census() :: %{sessions: non_neg_integer(), relays: non_neg_integer()} | nil
  def census do
    if Process.whereis(__MODULE__) do
      writers = MapSet.new(UnitRegistry.player_sessions())
      {sessions, others} = Enum.split_with(list_players(), &(&1 in writers))
      %{sessions: length(sessions), relays: Enum.count(others, &relay?/1)}
    end
  end

  # A session holds its character's name from its start until its end, unless an
  # export gave it up. The check that it has not ended comes last.
  defp relay?(pid) do
    Registry.keys(Aesir.ZoneServer.ProcessRegistry, pid) == [] and Process.alive?(pid)
  end
end
