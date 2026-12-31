defmodule Aesir.ZoneServer.Gm.Movement do
  @moduledoc "Resolves online movement targets and applies the issuer's policy at the moving session."
  alias Aesir.Commons.Auth
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  @type cell :: {String.t(), integer(), integer()}
  @type kind :: :jump | :recall

  @type result :: :moved | :unconfirmed | {:error, atom()}

  @doc "One correlated call from a worker, never from another session."
  @spec move(kind(), Directory.entry(), Groups.t(), cell()) :: result()
  def move(kind, entry, group, cell) do
    GenServer.call(entry.pid, {:gm_move, kind, entry, group, cell}, 4000)
  catch
    :exit, _ -> :unconfirmed
  end

  @doc "Rejects travel in progress instead of counting a queued warp as a move."
  @spec handle_move(kind(), Directory.entry(), Groups.t(), cell(), SessionState.t()) ::
          {:reply, result(), SessionState.t()}
  def handle_move(_, _, _, _, %{handoff: handoff} = state) when not is_nil(handoff),
    do: {:reply, :unconfirmed, state}

  def handle_move(kind, entry, group, {map, x, y} = cell, state) do
    player = state.game_state

    with true <-
           entry.pid == self() and entry.char_id == player.character_id and
             entry.account_id == player.account_id,
         :ok <- check(kind, group, player, cell) do
      result =
        case kind do
          :jump -> WarpHandler.warp(state, map, x, y)
          :recall -> WarpHandler.recall(state, map, x, y)
        end

      case result do
        {:ok, updated} -> {:reply, :moved, updated}
        {:error, reason, updated} -> {:reply, {:error, reason}, updated}
      end
    else
      false -> {:reply, {:error, :not_online}, state}
      {:error, _} = error -> {:reply, error, state}
    end
  end

  @doc "Name lookup precedes the numeric character fallback."
  @spec resolve(String.t()) :: {:ok, Directory.entry()} | {:error, :not_online | :ambiguous}
  def resolve(""), do: {:error, :not_online}

  def resolve(text) do
    name = binary_part(text, 0, min(23, byte_size(text)))

    found =
      if Config.partial_name_scan?(),
        do: Directory.by_name_prefix(name),
        else: Directory.by_name(name)

    with {:error, _} <- found,
         {id, _} when id > 0 <- Integer.parse(name),
         {:ok, _} = entry <- Directory.whereis(id) do
      entry
    else
      _ -> found
    end
  end

  @doc "Reads the target's current spatial row on its node."
  @spec destination(Directory.entry()) :: {:ok, cell()} | {:error, atom()}
  def destination(entry) do
    with {:ok, result} <- Directory.on_node(entry.char_id, __MODULE__, :position, [entry]),
         do: result
  end

  @doc false
  @spec position(Directory.entry()) :: {:ok, cell()} | {:error, :not_online}
  def position(%{char_id: id, account_id: account, pid: pid}) do
    with {:ok, {_, %{account_id: ^account, map_name: map}, ^pid}} <-
           UnitRegistry.get_unit(:player, id),
         {:ok, {x, y, ^map}} <- SpatialIndex.get_position(id) do
      {:ok, {map, x, y}}
    else
      _ -> {:error, :not_online}
    end
  end

  @doc "Checks fresh rank and flags before departure."
  @spec check(kind(), Groups.t(), PlayerState.t(), cell()) :: :ok | {:error, atom()}
  def check(kind, group, player, {map, _, _} = cell) do
    with :ok <- rank(kind, group, player),
         :ok <- permitted(group, map, :nowarpto),
         :ok <- permitted(group, player.map_name, :nowarp) do
      cond do
        kind == :jump and player.action_state == :dead -> {:error, :dead}
        kind == :recall and cell == {player.map_name, player.x, player.y} -> {:error, :same_cell}
        true -> :ok
      end
    end
  end

  defp rank(:jump, _, _), do: :ok

  defp rank(:recall, group, player) do
    with %{group_id: id} <- Auth.get_account(player.account_id),
         {:ok, target} <- Groups.fetch(id) do
      if target.level > group.level, do: {:error, :higher_rank}, else: :ok
    else
      _ -> {:error, :unknown_rank}
    end
  end

  @doc false
  @spec permitted(Groups.t(), String.t(), :nowarpto | :nowarp) :: :ok | {:error, atom()}
  def permitted(%Groups{any_warp: true}, _, _), do: :ok

  def permitted(%Groups{any_warp: false}, map, flag) do
    case Owner.call(map, MapFlags, :get, [map, flag], kind: :read, timeout: 1000) do
      {:ok, false} -> :ok
      {:ok, true} -> {:error, flag}
      _ -> {:error, :map_unavailable}
    end
  end

  def permitted(_, _, _), do: {:error, :unknown_policy}
end
