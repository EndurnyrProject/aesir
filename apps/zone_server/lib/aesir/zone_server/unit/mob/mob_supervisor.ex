defmodule Aesir.ZoneServer.Unit.Mob.MobSupervisor do
  @moduledoc """
  Dynamic supervisor for managing mob session processes.

  Each map has its own MobSupervisor instance that manages all mobs on that map.
  This provides fault tolerance and automatic restart capabilities for mob processes.
  """

  use DynamicSupervisor
  require Logger

  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Starts the mob supervisor for a specific map.
  """
  @spec start_link(String.t()) :: Supervisor.on_start()
  def start_link(map_name, opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, via_tuple(map_name))

    case name do
      nil -> DynamicSupervisor.start_link(__MODULE__, map_name, opts)
      _ -> DynamicSupervisor.start_link(__MODULE__, map_name, Keyword.put(opts, :name, name))
    end
  end

  @doc """
  Spawns a new mob session under supervision.

  Pass `awake: false` to start the mob dormant (no AI tick loop) when its map
  currently has no players; the coordinator wakes it on player arrival.
  """
  @spec spawn_mob(String.t(), MobState.t(), keyword()) :: {:ok, pid()} | {:error, term()}
  def spawn_mob(map_name, mob_state, opts \\ []) do
    Owner.ensure_local!(map_name)

    child_spec = %{
      id: MobSession,
      start:
        {MobSession, :start_link,
         [
           %{
             state: mob_state,
             awake: Keyword.get(opts, :awake, true),
             lifetime_ms: Keyword.get(opts, :lifetime_ms)
           }
         ]},
      restart: :temporary,
      type: :worker
    }

    case DynamicSupervisor.start_child(server(map_name), child_spec) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, reason} = error ->
        Logger.error(
          "Failed to spawn mob #{mob_state.mob_data.name} (ID: #{mob_state.instance_id}): #{inspect(reason)}"
        )

        error
    end
  end

  @doc """
  Terminates a mob session.
  """
  @spec terminate_mob(String.t(), pid()) :: :ok | {:error, :not_found}
  def terminate_mob(map_name, pid) when is_pid(pid) do
    Owner.ensure_local!(map_name)
    DynamicSupervisor.terminate_child(server(map_name), pid)
  end

  @doc """
  Gets all running mob processes for a map. Returns `[]` when the map has no
  running mob supervisor.
  """
  @spec get_mob_processes(String.t()) :: [pid()]
  def get_mob_processes(map_name) do
    Owner.ensure_local!(map_name)

    case GenServer.whereis(server(map_name)) do
      nil ->
        []

      _pid ->
        DynamicSupervisor.which_children(server(map_name))
        |> Enum.map(fn {_, pid, _, _} -> pid end)
        |> Enum.filter(&is_pid/1)
    end
  end

  @doc """
  Suspends the AI loop of every mob on a map (see `MobSession.sleep/1`).
  """
  @spec sleep_all_mobs(String.t()) :: :ok
  def sleep_all_mobs(map_name) do
    map_name
    |> get_mob_processes()
    |> Enum.each(&MobSession.sleep/1)
  end

  @active_ai_range 18

  @doc """
  The map's per-player hard AI pass (`MobSession.hard_think/2`): for each of
  `player_ids` on `map_name`, every mob within the square of the visual area
  plus the active range (14 + 4 cells) around the player gets one hard think
  from that player.
  A mob near several players thinks once per player.
  """
  @spec drive_hard_ai(String.t(), [integer()]) :: :ok
  def drive_hard_ai(map_name, player_ids) do
    Owner.ensure_local!(map_name)

    Enum.each(player_ids, fn player_id ->
      case SpatialIndex.get_unit_position(:player, player_id) do
        {:ok, {x, y, ^map_name}} ->
          :mob
          |> SpatialIndex.get_units_in_area(
            map_name,
            x - @active_ai_range,
            y - @active_ai_range,
            x + @active_ai_range,
            y + @active_ai_range
          )
          |> Enum.each(&hard_think(&1, player_id))

        _other ->
          :ok
      end
    end)
  end

  defp hard_think(instance_id, player_id) do
    case UnitRegistry.get_unit(:mob, instance_id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) -> MobSession.hard_think(pid, player_id)
      _other -> :ok
    end
  end

  @doc """
  Resumes the AI loop of every mob on a map (see `MobSession.wake/1`).
  """
  @spec wake_all_mobs(String.t()) :: :ok
  def wake_all_mobs(map_name) do
    map_name
    |> get_mob_processes()
    |> Enum.each(&MobSession.wake/1)
  end

  @doc """
  Terminates all mob processes on a map.
  """
  @spec terminate_all_mobs(String.t()) :: :ok
  def terminate_all_mobs(map_name) do
    get_mob_processes(map_name)
    |> Enum.each(fn pid ->
      DynamicSupervisor.terminate_child(server(map_name), pid)
    end)

    Logger.info("Terminated all mobs on #{map_name}")
    :ok
  end

  @doc """
  Kills every mob on `map_name` matching `filter` (rAthena `killmonster`):
  `:all` kills every script-summoned mob (a `respawn_time`-0 spawn ref), and a
  binary event label kills mobs summoned with that owner event. Matching mobs
  are removed without firing their death event or scheduling a respawn, through
  `MobSession.script_kill/1`: their death and removal end their statuses, and
  the session's `terminate/2` drops the spatial index entry and notifies nearby
  players.

  Runs in the caller's process; a mob that dies concurrently is skipped.
  """
  @spec kill_by_event(String.t(), :all | String.t()) :: :ok
  def kill_by_event(map_name, filter), do: kill_where(map_name, &kill_match?(&1, filter))

  @doc """
  Kills every mob on `map_name` whose state satisfies `kill?`, exactly as
  `kill_by_event/2` does: no death event, no respawn.

  Runs in the caller's process; a mob that dies concurrently is skipped.
  """
  @spec kill_where(String.t(), (MobState.t() -> boolean())) :: :ok
  def kill_where(map_name, kill?) do
    map_name
    |> get_mob_processes()
    |> Enum.each(fn pid ->
      try do
        mob = MobSession.get_state(pid)

        if kill?.(mob), do: MobSession.script_kill(pid)
      catch
        :exit, _ -> :ok
      end
    end)

    :ok
  end

  # `:all` spares spawn-table mobs (rAthena `!md->spawn`), approximated by the
  # never-respawning ref a script summon carries.
  defp kill_match?(%MobState{spawn_ref: %{respawn_time: 0}}, :all), do: true
  defp kill_match?(%MobState{}, :all), do: false
  defp kill_match?(%MobState{owner_event: event}, event) when is_binary(event), do: true
  defp kill_match?(%MobState{}, _filter), do: false

  @doc """
  Kills every mob on `map_name`, spawn-table mobs included (rAthena
  `killmonsterall`), without firing their death event or scheduling a
  respawn, exactly as `kill_by_event/2` but with no spawn-type filter. A map
  without a running
  mob supervisor kills nothing.

  Runs in the caller's process; a mob that dies concurrently is skipped.
  """
  @spec kill_all(String.t()) :: :ok
  def kill_all(map_name) do
    map_name
    |> get_mob_processes()
    |> Enum.each(fn pid ->
      try do
        MobSession.script_kill(pid)
      catch
        :exit, _ -> :ok
      end
    end)

    :ok
  end

  @doc """
  Counts the living mobs on `map_name` matching `filter` (rAthena `mobcount`):
  `:all` counts every living mob, and a binary event label counts mobs
  summoned with that owner event. A map without a running mob supervisor
  counts 0.

  Runs in the caller's process; a mob that dies concurrently is skipped.
  """
  @spec count_by_event(String.t(), :all | String.t()) :: non_neg_integer()
  def count_by_event(map_name, filter) do
    map_name
    |> get_mob_processes()
    |> Enum.count(fn pid ->
      try do
        mob = MobSession.get_state(pid)
        not mob.is_dead and count_match?(mob, filter)
      catch
        :exit, _ -> false
      end
    end)
  end

  defp count_match?(%MobState{}, :all), do: true
  defp count_match?(%MobState{owner_event: event}, event) when is_binary(event), do: true
  defp count_match?(%MobState{}, _filter), do: false

  @doc """
  Stops the mob supervisor for a map, if running.
  """
  @spec stop(String.t()) :: :ok
  def stop(map_name) do
    case GenServer.whereis(server(map_name)) do
      nil -> :ok
      pid -> DynamicSupervisor.stop(pid)
    end
  end

  # GenServer Callbacks

  @impl DynamicSupervisor
  def init(_map_name) do
    DynamicSupervisor.init(
      strategy: :one_for_one,
      max_restarts: 5,
      max_seconds: 60
    )
  end

  # Private Functions

  defp via_tuple(map_name) do
    {:via, Registry, {Aesir.ZoneServer.ProcessRegistry, {:mob_supervisor, map_name}}}
  end

  defp server(map_name) do
    ProcessTree.get({__MODULE__, map_name}) || via_tuple(map_name)
  end
end
