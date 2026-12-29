defmodule Aesir.ZoneServer.CharacterPersistence do
  @moduledoc """
  Handles persisting character data changes to the database from zone server events.

  This module provides a generic interface for updating character data in the database,
  with support for both synchronous and asynchronous updates. It's designed to be used
  by various zone server systems (movement, combat, stats, etc.) to persist character
  state changes.

  ## Features
  - Generic update function that accepts any character fields
  - Convenience functions for common update patterns
  - Async (fire-and-forget) and sync update modes
  - Only updates provided fields, leaves others unchanged
  - Proper error handling and logging
  - Writes one process makes for a character land in the order it made them: an
    asynchronous write waits for the one before it, and a synchronous write
    returns with every earlier one landed. A player's own writes all come from
    its session.

  ## Examples

      # Async position update (fire-and-forget)
      CharacterPersistence.update_position(char_id, 100, 200, "prontera", async: true)

      # Sync stats update (waits for completion)
      CharacterPersistence.update_character(char_id, %{hp: 100, sp: 50})
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Models.Character
  alias Aesir.Repo
  alias Aesir.ZoneServer.SaveMetrics

  @task_supervisor Aesir.ZoneServer.TaskSupervisor

  @type update_fields :: %{optional(atom()) => any()}
  @type update_option :: {:async, boolean()}
  @type update_options :: [update_option()]

  @doc """
  Updates character fields in the database.

  ## Parameters
  - character_id: The ID of the character to update
  - fields: Map of field names to new values
  - opts: Options for the update
    - `:async` - If true, update asynchronously (default: false)

  ## Returns
  - `{:ok, character}` - Successfully updated (sync mode only)
  - `{:error, reason}` - Failed to update (sync mode only)
  - `:ok` - Async task started (async mode only)

  ## Examples

      # Sync update
      CharacterPersistence.update_character(1, %{hp: 100, max_hp: 150})

      # Async update
      CharacterPersistence.update_character(1, %{hp: 100}, async: true)
  """
  @spec update_character(integer(), update_fields(), update_options()) ::
          {:ok, Character.t()} | {:error, term()} | :ok
  def update_character(character_id, fields, opts \\ []) when is_map(fields) do
    async = Keyword.get(opts, :async, false)

    if async do
      start = requested_at()

      run_async(character_id, fn previous ->
        do_async_update(character_id, fields, previous, start)
      end)

      :ok
    else
      write_now(character_id, fields)
    end
  end

  @doc """
  Updates character position (last_x, last_y, last_map).

  ## Parameters
  - character_id: The ID of the character
  - x: New X coordinate
  - y: New Y coordinate
  - map_name: Map name
  - opts: Options for the update (see `update_character/3`)

  ## Examples

      # Async position update
      CharacterPersistence.update_position(1, 100, 200, "prontera", async: true)

      # Sync position update
      CharacterPersistence.update_position(1, 100, 200, "prontera")
  """
  @spec update_position(integer(), integer(), integer(), String.t(), update_options()) ::
          {:ok, Character.t()} | {:error, term()} | :ok
  def update_position(character_id, x, y, map_name, opts \\ []) do
    update_character(
      character_id,
      %{
        last_x: x,
        last_y: y,
        last_map: map_name
      },
      opts
    )
  end

  @doc """
  Saves the looks a character wears (`Costumes.worn_looks/1`), which the
  character list shows.
  """
  @spec update_looks(integer(), update_fields()) :: {:ok, Character.t()} | {:error, term()}
  def update_looks(character_id, looks), do: write_now(character_id, looks)

  @doc """
  Updates character stats (HP, SP, etc.).

  ## Parameters
  - character_id: The ID of the character
  - stats: Map of stat fields to update (e.g., %{hp: 100, sp: 50})
  - opts: Options for the update (see `update_character/3`)

  ## Examples

      CharacterPersistence.update_stats(1, %{hp: 100, sp: 50, max_hp: 150})
  """
  @spec update_stats(integer(), update_fields(), update_options()) ::
          {:ok, Character.t()} | {:error, term()} | :ok
  def update_stats(character_id, stats, opts \\ []) when is_map(stats) do
    update_character(character_id, stats, opts)
  end

  defp write_now(character_id, fields) do
    write(character_id, fields, Process.delete({__MODULE__, character_id}), requested_at())
  end

  defp requested_at do
    if Metrics.enabled?(), do: System.monotonic_time()
  end

  defp write(character_id, fields, previous, nil) do
    await_write(previous)
    do_update_character(character_id, fields)
  end

  defp write(character_id, fields, previous, start) do
    SaveMetrics.track(start, fn ->
      if previous do
        waiting = System.monotonic_time()
        await_write(previous)
        Metrics.elapsed(:"aesir.save.wait", waiting)
      end

      do_update_character(character_id, fields)
    end)
  end

  defp run_async(character_id, fun) do
    if Application.get_env(:zone_server, :inline_persistence, false) do
      fun.(nil)
    else
      previous = Process.get({__MODULE__, character_id})

      {:ok, writer} =
        Task.Supervisor.start_child(@task_supervisor, fn -> fun.(previous) end)

      Process.put({__MODULE__, character_id}, writer)
    end
  end

  # Landed or failed, the write is over once its task is.
  defp await_write(nil), do: :ok

  defp await_write(writer) do
    ref = Process.monitor(writer)

    receive do
      {:DOWN, ^ref, :process, _pid, _reason} -> :ok
    end
  end

  defp do_async_update(character_id, fields, previous, start) do
    case write(character_id, fields, previous, start) do
      {:ok, _character} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "Failed to update character #{character_id}: #{inspect(reason)}, fields: #{inspect(fields)}"
        )
    end
  end

  defp do_update_character(_character_id, fields) when map_size(fields) == 0 do
    {:error, :no_fields_to_update}
  end

  defp do_update_character(character_id, fields) do
    case Repo.get(Character, character_id) do
      nil ->
        {:error, :character_not_found}

      character ->
        character
        |> Character.changeset(fields)
        |> Repo.update()
    end
  end
end
