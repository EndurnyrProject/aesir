defmodule Aesir.ZoneServer.Unit.Player.Handlers.InventoryStaging do
  @moduledoc """
  Drains the inventory changes a skill staged on `PlayerState` while it ran.

  A skill's `cast/4` (and `Skill.Menu.on_menu_reply/4`) only ever sees the player
  state, never the connection or the repo, so it records what it did on staging
  fields instead of acting:

    * `:pending_inventory_persist` — `{old_inventory, new_inventory, change}`
      deltas whose DB write is still owed, staged by the paths that mutate the
      inventory purely (the interpreter's catalyst consumption, ammo, and
      SA_CREATECON's material consumption).
    * `:pending_inventory_notify`: add descriptors or `{:removed, index, amount}`
      for committed rows, owing only inventory packets and no second DB write.
    * `:pending_item_add_failures` — refusal reasons staged by a grant that
      could not add, owing one `ItemAddFailed` each.

  `drain/2` settles all three and clears the fields. It runs on every path that
  commits a skill's work: `SkillHandler.commit_cast/5` for a cast, and
  `SkillMenuHandler` for a menu reply, which produces items without a cast to
  ride on. `drain_all/2` is the drain of a session that gives the player up: it
  keeps the writes that fail.

  `drain/2` is an exception to the GenServer-native dispatch contract: it takes
  and returns bare `PlayerState`, not session state, as a helper called from
  inside those handlers' dispatch bodies rather than a `handle_cast`/`handle_call`
  clause itself.
  """

  require Logger

  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @doc """
  Writes through the staged persists, emits the staged notifications and
  add-failure reasons, and returns the game state with the staging fields
  cleared.

  A failed write is logged and skipped rather than raised: the caller has already
  committed the rest of the skill's effects, and losing the session over a row
  write would cost the player more than the untracked row does.
  """
  @spec drain(pid(), PlayerState.t()) :: PlayerState.t()
  def drain(connection_pid, game_state) do
    game_state
    |> persist()
    |> notify(connection_pid)
    |> notify_failures(connection_pid)
  end

  @doc """
  Like `drain/2`, for a session about to give the player up. The first write that
  fails, or raises, stops the drain. It stays staged with the ones after it, in
  order, since a later one can hold a newer amount of the same row; the writes
  already made do not. Nothing is notified then.
  """
  @spec drain_all(pid(), PlayerState.t()) :: {:ok, PlayerState.t()} | {:error, PlayerState.t()}
  def drain_all(connection_pid, game_state) do
    staged = game_state.pending_inventory_persist

    case Enum.drop_while(staged, &written?(game_state.character_id, &1)) do
      [] -> {:ok, drain(connection_pid, %{game_state | pending_inventory_persist: []})}
      unwritten -> {:error, %{game_state | pending_inventory_persist: unwritten}}
    end
  end

  defp written?(char_id, {old_inv, new_inv, change}) do
    case InventoryOps.apply_change(char_id, old_inv, new_inv, change) do
      {:ok, _persisted} -> true
      {:error, reason} -> unwritten(char_id, change, inspect(reason))
    end
  rescue
    error -> unwritten(char_id, change, Exception.format(:error, error, __STACKTRACE__))
  end

  defp unwritten(char_id, change, reason) do
    Logger.error("Inventory write #{inspect(change)} of #{char_id} failed: #{reason}")
    false
  end

  # Each delta is persisted against the snapshot it was computed from, and the
  # persisted result is deliberately discarded: the game state already carries
  # the final inventory produced by every delta.
  #
  # Reflecting a persisted snapshot back onto that final inventory is wrong,
  # because a staged delta's snapshot predates any write-through change made
  # after it was staged. A craft that consumes a material and then stacks its
  # product onto a slot the snapshot still shows at its pre-craft amount would
  # have that stale amount written back over the final state, leaving memory and
  # the database disagreeing and silently persisting the wrong amount on the
  # next removal. Only consumption deltas are staged here, so no row can be
  # missing its database id as a result.
  defp persist(%{pending_inventory_persist: []} = game_state), do: game_state

  defp persist(%{pending_inventory_persist: deltas} = game_state) do
    char_id = game_state.character_id

    inventory =
      Enum.reduce(deltas, game_state.inventory, fn {old_inv, new_inv, change}, acc ->
        case InventoryOps.apply_change(char_id, old_inv, new_inv, change) do
          {:ok, _persisted} ->
            acc

          {:error, reason} ->
            Logger.warning("Catalyst persist failed for #{char_id}: #{inspect(reason)}")
            acc
        end
      end)

    %{game_state | inventory: inventory, pending_inventory_persist: []}
  end

  defp notify(%{pending_inventory_notify: []} = game_state, _connection_pid), do: game_state

  defp notify(%{pending_inventory_notify: changes} = game_state, connection_pid) do
    Enum.each(changes, fn
      {:removed, index, amount} ->
        MessageRouter.send_to(connection_pid, InventoryView.item_removed(index, amount, 0))

      added ->
        InventoryManager.notify_added(connection_pid, game_state.inventory, added)
    end)

    %{game_state | pending_inventory_notify: []}
  end

  defp notify_failures(%{pending_item_add_failures: []} = game_state, _connection_pid),
    do: game_state

  defp notify_failures(%{pending_item_add_failures: reasons} = game_state, connection_pid) do
    Enum.each(reasons, &InventoryManager.notify_add_failed(connection_pid, &1))
    %{game_state | pending_item_add_failures: []}
  end
end
