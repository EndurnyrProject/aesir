defmodule Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager do
  @moduledoc """
  Handles player inventory operations including loading and state management.
  """

  require Logger

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.PetManagement.Egg
  alias Aesir.ZoneServer.Mmo.PetManagement.EggGrant
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.ItemContainer
  alias Aesir.ZoneServer.Unit.Player.Handlers.BreakOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Rental

  @doc """
  Loads inventory items for a character and sets up the initial game state.

  After building the indexed inventory map, stats are recomputed from the
  equipped items so the player's derived stats and appearance (weapon/shield
  view, ASPD, equipment bonuses) reflect their worn gear at spawn.

  ## Parameters
    - character: The character data
    - game_state: The initial game state

  ## Returns
    - `{:ok, updated_game_state}` - inventory loaded and valid equipment persisted
    - `{:error, reason}` - identity validation or equipment cleanup failed
  """
  @spec load_character_inventory(
          Aesir.Commons.Models.Character.t(),
          PlayerState.t()
        ) :: {:ok, PlayerState.t()} | {:error, term()}
  def load_character_inventory(character, game_state) do
    inventory_items = Inventory.load_inventory(character.id)
    now = NaiveDateTime.utc_now()
    {expired, active} = Enum.split_with(inventory_items, &Rental.expired?(&1, now))

    Enum.each(expired, fn item ->
      {:ok, _item} = Persistence.delete_item(item)
    end)

    inventory = PlayerState.from_list(active)
    context = %{job_id: character.class, base_level: character.base_level, sex: character.sex}

    with {:ok, ineligible} <- Inventory.ineligible_equipment(inventory, context, GameMode.mode()),
         taken_off =
           Enum.uniq(
             Inventory.with_carried_ammo(inventory, ineligible) ++
               ammo_of_expired(inventory, inventory_items, expired)
           ),
         {:ok, persisted} <- InventoryOps.unequip_many(character.id, inventory, taken_off) do
      equipped = Map.values(Inventory.equipped_items(persisted))

      stats =
        Calculator.calculate_stats(game_state.stats, character.id, equipped, game_state.map_name)

      {:ok, %{game_state | inventory: persisted, stats: stats}}
    end
  end

  # An expired rental weapon takes its ammunition off as it goes.
  defp ammo_of_expired(inventory, loaded_items, expired) do
    loaded = PlayerState.from_list(loaded_items)
    expired_indices = for {index, item} <- loaded, item in expired, do: index
    ammo = Inventory.with_carried_ammo(loaded, expired_indices) -- expired_indices
    ammo_ids = Enum.map(ammo, &loaded[&1].id)
    for {index, item} <- inventory, item.id in ammo_ids, do: index
  end

  @doc """
  Gives `amount` of `item_def` to this session's character.

  Runs the persist-first add through `InventoryOps`, advances
  `game_state.inventory`, and notifies the client with an `ItemAdded` for each
  affected slot. A skill operating on `PlayerState` stages the same notification
  for the session commit. On `{:error, :overweight}` (or any DB error) the state
  is left untouched and nothing is sent.

  Returns `{:ok, new_state}` on success and `{:error, reason, state}` (original
  state) on failure so callers can react to a lost add (e.g. re-place a claimed
  ground item).
  """
  @spec handle_give_item(ItemDefinition.t(), pos_integer(), SessionState.t() | PlayerState.t()) ::
          {:ok, SessionState.t() | PlayerState.t()}
          | {:error, term(), SessionState.t() | PlayerState.t()}
  def handle_give_item(item_def, amount, state),
    do: handle_give_item(item_def, amount, state, true, 0)

  @spec handle_give_item(
          ItemDefinition.t(),
          pos_integer(),
          SessionState.t() | PlayerState.t(),
          boolean()
        ) ::
          {:ok, SessionState.t() | PlayerState.t()}
          | {:error, term(), SessionState.t() | PlayerState.t()}
  def handle_give_item(item_def, amount, state, identified) when is_boolean(identified),
    do: handle_give_item(item_def, amount, state, identified, 0)

  @doc """
  Gives `amount` of `item_def` with the attributes in `opts`.
  """
  @spec handle_give_item(
          ItemDefinition.t(),
          pos_integer(),
          SessionState.t() | PlayerState.t(),
          map()
        ) ::
          {:ok, SessionState.t() | PlayerState.t()}
          | {:error, term(), SessionState.t() | PlayerState.t()}
  def handle_give_item(%ItemDefinition{} = item_def, amount, state, opts) when is_map(opts) do
    do_give_item(item_def, amount, state, Map.merge(%{identify: 1}, opts))
  end

  @spec handle_give_item(
          ItemDefinition.t(),
          pos_integer(),
          SessionState.t() | PlayerState.t(),
          boolean(),
          non_neg_integer()
        ) ::
          {:ok, SessionState.t() | PlayerState.t()}
          | {:error, term(), SessionState.t() | PlayerState.t()}
  def handle_give_item(
        %ItemDefinition{} = item_def,
        amount,
        state,
        identified,
        bound
      ) do
    do_give_item(item_def, amount, state, %{
      identify: if(identified, do: 1, else: 0),
      bound: bound
    })
  end

  defp do_give_item(%ItemDefinition{} = item_def, amount, %{game_state: game_state} = state, opts) do
    case InventoryOps.add(
           game_state.character_id,
           game_state.inventory,
           game_state.stats,
           item_def,
           amount,
           opts
         ) do
      {:ok, persisted, change} ->
        notify_added(state.connection_pid, persisted, change)
        PlayerEvents.inventory_changed(game_state.character_id)

        {:ok, %{state | game_state: %{game_state | inventory: persisted}}}

      {:error, reason} ->
        log_give_failure(game_state.character_id, item_def.id, amount, reason)
        notify_add_failed(state.connection_pid, reason)
        {:error, reason, state}
    end
  end

  defp do_give_item(%ItemDefinition{} = item_def, amount, %PlayerState{} = state, opts) do
    case InventoryOps.add(
           state.character_id,
           state.inventory,
           state.stats,
           item_def,
           amount,
           opts
         ) do
      {:ok, persisted, change} ->
        {:ok,
         %{
           state
           | inventory: persisted,
             pending_inventory_notify: state.pending_inventory_notify ++ [change]
         }}

      {:error, reason} ->
        log_give_failure(state.character_id, item_def.id, amount, reason)

        {:error, reason,
         %{state | pending_item_add_failures: state.pending_item_add_failures ++ [reason]}}
    end
  end

  @doc """
  GenServer-native entry point for the session's `{:inventory, {:give_item, ...}}` cast.

  Runs the source's per-unit grant: a stackable item is added in one call, a
  non-stackable one unit at a time with every refusal reported and the loop
  continuing, as `atcommand_item` does. The untouched state is returned on a
  refusal, so a lost add never crashes or stalls the session. `PickupHandler`
  calls `handle_give_item/3` directly instead: it needs the error reason, and
  it always adds one unit at a time.
  """
  @spec handle_give_item_cast(ItemDefinition.t(), pos_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_give_item_cast(item_def, amount, state),
    do: handle_give_item_cast(item_def, amount, state, [])

  @spec handle_give_item_cast(ItemDefinition.t(), pos_integer(), SessionState.t(), keyword()) ::
          {:noreply, SessionState.t()}
  def handle_give_item_cast(item_def, amount, state, opts) do
    give_opts = %{identify: 1, bound: Keyword.get(opts, :bound, 0)}

    state =
      if ItemDefinition.stackable?(item_def) do
        settle_give(handle_give_item(item_def, amount, state, give_opts))
      else
        Enum.reduce(1..max(amount, 1), state, fn _unit, current ->
          settle_give(give_unit(item_def, current, give_opts))
        end)
      end

    {:noreply, state}
  end

  # The reference's item grant command tries to grant a pet egg for each unit
  # and adds the plain item only when the egg grant refuses.
  defp give_unit(item_def, state, opts) do
    case grant_egg(item_def.id, state) do
      {:error, reason, state} when reason in [:not_egg, :no_slot] ->
        handle_give_item(item_def, 1, state, opts)

      {:ok, state} ->
        PlayerEvents.inventory_changed(state.game_state.character_id)
        {:ok, state}

      error ->
        error
    end
  end

  @doc """
  Grants one fresh pet egg to this session's player through `EggGrant`.

  `:not_egg` and `:no_slot` are the reference's pre-checks and send nothing, so
  the caller decides whether to add the plain item. A later refusal
  (`:overweight`) sends the add failure, as the reference's egg delivery does.
  The untouched state comes back on every error.
  """
  @spec grant_egg(pos_integer(), SessionState.t()) ::
          {:ok, SessionState.t()} | {:error, term(), SessionState.t()}
  def grant_egg(item_id, %{game_state: gs} = state) do
    room = Inventory.weight_room(gs.inventory, gs.stats)

    case EggGrant.grant(item_id, gs.account_id, gs.character_id, gs.inventory, room) do
      {:ok, inventory} ->
        notify_new_rows(state.connection_pid, gs.inventory, inventory)
        {:ok, %{state | game_state: %{gs | inventory: inventory}}}

      {:error, reason} when reason in [:not_egg, :no_slot] ->
        {:error, reason, state}

      {:error, reason} ->
        notify_add_failed(state.connection_pid, reason)
        {:error, reason, state}
    end
  end

  @doc "Emits an `ItemAdded` for every slot of `new` that `old` did not have."
  @spec notify_new_rows(pid(), Inventory.t(), Inventory.t()) :: :ok
  def notify_new_rows(connection_pid, old, new) do
    new
    |> Enum.reject(fn {index, _item} -> Map.has_key?(old, index) end)
    |> Enum.each(fn {index, item} ->
      MessageRouter.send_to(connection_pid, InventoryView.item_added(item, index))
    end)
  end

  @doc """
  Removes the Crystal Fragment a Wizard link claimed under `generation`, from the
  first slot holding one, and counts it in `fragment_debits` in the same commit,
  so no other hit sees the one without the other.

  The hit is already cancelled. When the fragment left the inventory meanwhile,
  the claim is counted as paid and nothing is removed. When the removal cannot be
  stored the fragment stays, still claimed, so it cancels no other hit.
  """
  @spec consume_link_fragment(pos_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def consume_link_fragment(generation, %{game_state: game_state} = state) do
    index = Inventory.stackable_index(game_state.inventory, SoulLink.crystal_fragment())

    case remove_fragment(game_state, index) do
      {:ok, inventory} ->
        state = StateCommit.commit(state, pay_fragment(game_state, inventory, generation))
        if index, do: notify_fragment_spent(state, index)
        {:noreply, state}

      {:error, reason} ->
        Logger.error(
          "Crystal Fragment removal failed for #{game_state.character_id}: #{inspect(reason)}"
        )

        {:noreply, state}
    end
  end

  defp remove_fragment(game_state, nil), do: {:ok, game_state.inventory}

  defp remove_fragment(game_state, index) do
    with {:ok, inventory, _change} <-
           InventoryOps.remove(game_state.character_id, game_state.inventory, index, 1),
         do: {:ok, inventory}
  end

  defp pay_fragment(game_state, inventory, generation) do
    paid = %{game_state | inventory: inventory}

    update_in(paid.stats.current_state.fragment_debits, &Stats.record_debit(&1, generation, 1))
  end

  defp notify_fragment_spent(state, index) do
    MessageRouter.send_to(state.connection_pid, InventoryView.item_removed(index, 1, 1))
    PlayerEvents.inventory_changed(state.game_state.character_id)
  end

  defp settle_give({:ok, new_state}), do: new_state
  defp settle_give({:error, _reason, unchanged_state}), do: unchanged_state

  @doc """
  Takes off the items broken by one successful roll and notifies the owner
  of each broken item. An empty or invalid slot leaves state untouched.
  """
  @spec handle_break_equip(atom(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_break_equip(slot, %{game_state: game_state} = state) do
    case BreakOps.break(game_state, slot) do
      {:ok, inventory, indices} ->
        taken_off = Inventory.with_carried_ammo(game_state.inventory, indices)
        state = EquipmentHandler.committed_unequip(taken_off, inventory, state)

        Enum.each(indices, fn index ->
          item = inventory[index]
          announce_break(game_state.character_id, item)
          MessageRouter.send_to(state.connection_pid, InventoryView.item_added(item, index))
        end)

        {:noreply, state}

      {:error, _reason} ->
        {:noreply, state}
    end
  end

  @doc """
  Repairs one broken row and reports whether this session actually changed it.
  """
  @spec handle_repair_item(non_neg_integer(), SessionState.t()) ::
          {:reply, :ok | {:error, term()}, SessionState.t()}
  def handle_repair_item(index, %{game_state: game_state} = state) do
    case BreakOps.repair(game_state, index) do
      {:ok, ^game_state} ->
        {:reply, {:error, :repair_failed}, state}

      {:ok, new_game_state} ->
        push_repaired_items(state.connection_pid, new_game_state, [index])
        {:reply, :ok, StateCommit.commit(state, new_game_state)}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @doc """
  Clears every broken item on this session and re-syncs the affected rows to
  the client. The GM `@repairall` command casts this to the resolved target
  session; the DSL `repairall` op reaches repair via the script-apply seam.
  """
  @spec handle_repair_all(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_repair_all(%{game_state: game_state} = state) do
    broken_indices =
      for {index, %InventoryItem{attribute: 1} = item} <- game_state.inventory,
          not Egg.hatched?(item),
          do: index

    case BreakOps.repair_all(game_state) do
      {:ok, new_game_state} ->
        push_repaired_items(state.connection_pid, new_game_state, broken_indices)
        {:noreply, StateCommit.commit(state, new_game_state)}

      {:error, _reason} ->
        {:noreply, state}
    end
  end

  @doc """
  Stages an inventory add refusal on a skill's bare `PlayerState`.

  The session commits the cast and `InventoryStaging` drains the reason into an
  `ItemAddFailed`; a reason the inventory recipe never produces stages nothing.
  """
  @spec stage_add_failure(map(), atom()) :: map()
  def stage_add_failure(state, reason) do
    if InventoryView.item_add_failed(reason) do
      Map.update(state, :pending_item_add_failures, [reason], &(&1 ++ [reason]))
    else
      state
    end
  end

  @doc """
  Emits the `ItemAddFailed` an inventory add refusal reports.

  A reason the inventory recipe never produces sends nothing, so a DB failure
  or another subsystem's error is never reported as a "cannot carry".
  """
  @spec notify_add_failed(pid(), atom()) :: :ok
  def notify_add_failed(connection_pid, reason) do
    case InventoryView.item_add_failed(reason) do
      nil -> :ok
      message -> MessageRouter.send_to(connection_pid, message)
    end
  end

  @doc """
  Emits an `ItemAdded` to `connection_pid` for every slot `change` touched,
  reading each affected item from `inventory`.

  Shared by the give-item flow and any session-side commit that needs to notify
  the client of an inventory add it staged earlier (e.g. a skill that produces
  an item).
  """
  @spec notify_added(pid(), Inventory.t(), Inventory.change()) :: :ok
  def notify_added(connection_pid, inventory, change) do
    Enum.each(affected_indices(change), fn index ->
      item = PlayerState.get_by_index(inventory, index)
      MessageRouter.send_to(connection_pid, InventoryView.item_added(item, index))
    end)
  end

  @doc "Returns the session indices an add-type `change` touched."
  @spec affected_indices(Inventory.change()) :: [non_neg_integer()]
  defdelegate affected_indices(change), to: ItemContainer

  defp log_give_failure(character_id, item_id, amount, reason) do
    Logger.warning(
      "give_item failed for #{character_id} (#{item_id} x#{amount}): #{inspect(reason)}"
    )
  end

  defp announce_break(character_id, %InventoryItem{nameid: nameid}) do
    {:ok, definition} = Items.by_id(nameid)

    Announcement.to_self(character_id, %{
      text: "Your #{definition.name} has broken!",
      color: 0xFF0000,
      style: :LOCAL,
      source_name: ""
    })
  end

  defp push_repaired_items(connection_pid, game_state, indices) do
    Enum.each(indices, fn index ->
      item = Map.get(game_state.inventory, index)
      MessageRouter.send_to(connection_pid, InventoryView.item_added(item, index))
    end)
  end
end
