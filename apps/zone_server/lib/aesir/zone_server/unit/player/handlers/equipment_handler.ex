defmodule Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler do
  @moduledoc """
  Orchestrates equip/unequip requests for a player session.

  Runs the pure inventory core, commits the change persist-first through
  `InventoryOps` (single transaction, memory advances only after the DB commit),
  then synchronizes the result to the client (equip/takeoff acks, recomputed stat
  params, weight) and emits the per-slot appearance changes to the equipping
  player and nearby players.

  On any failure — invalid index, unmet requirement, broken item, or a DB error —
  the in-memory state is left untouched and only a failure ack is sent.
  """

  require Logger

  import Bitwise

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.EquipResult
  alias Aesir.Net.SystemNotice
  alias Aesir.Net.UnequipResult
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.Eligibility
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.StripCommon
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Pet.Handlers.AccessoryHandler
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.Costumes
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.StatusSync

  @equip_result_ok 0
  @equip_result_fail_level 1
  @equip_result_fail 2

  @unequip_result_success 0
  @unequip_result_failure 1

  @doc """
  Handles a client equip request. Dead players and out-of-range indices are
  refused before the check for a client equipment block.
  """
  @spec handle_client_equip(integer(), non_neg_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_client_equip(server_index, position, state) do
    if check_alive(state) == :ok and valid_equip_index?(server_index) and
         check_equip_block(state) == :ok do
      handle_equip(server_index, position, state)
    else
      {:noreply, state}
    end
  end

  @doc """
  Handles a client unequip request, refusing dead players before checking for
  a client equipment block. Internal unequips do not make either check.
  """
  @spec handle_client_unequip(integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_client_unequip(server_index, state) do
    if check_alive(state) == :ok and check_equip_block(state) == :ok do
      handle_unequip(server_index, state)
    else
      {:noreply, state}
    end
  end

  defp check_equip_block(%{game_state: game_state} = state) do
    if ActionBlocks.blocked?(game_state, :equip) do
      send_packet(state, %SystemNotice{id: :SYSTEM_NOTICE_ID_CAN_NOT_EQUIP_ITEM})
      :refused
    else
      :ok
    end
  end

  @doc """
  Handles an equip request for the item at `server_index` into `position`.

  The request first passes `check_equip_request/2`. A pet armor then goes to
  the pet as its accessory; any other item is equipped on the player.
  """
  @spec handle_equip(integer(), non_neg_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_equip(server_index, position, state) do
    case check_equip_request(server_index, state) do
      :ok ->
        if pet_armor?(state.game_state.inventory[server_index]),
          do: {:noreply, AccessoryHandler.equip(state, server_index)},
          else: equip(server_index, position, state)

      :refused ->
        {:noreply, state}
    end
  end

  @doc """
  Refuses a request from a dead player, resending the dead state to the area
  so the client shows it again.
  """
  @spec check_alive(map()) :: :ok | :refused
  def check_alive(%{game_state: %PlayerState{action_state: :dead} = game_state}) do
    Broadcast.to_visible_players(game_state, %UnitDespawn{
      gid: game_state.character_id,
      reason: DespawnReason.died()
    })

    :refused
  end

  def check_alive(%{game_state: %PlayerState{}}), do: :ok

  @doc """
  The checks an equip request passes before its item is equipped, in order.

  A dead player is refused by `check_alive/1`. An index outside the
  inventory is ignored. An NPC dialog whose script refuses item use gets the
  can't-equip notice. Unless a storage window is open or a body state holds
  the player, a trade, a vending stall, its setup window or an open NPC shop
  window refuses it silently. An unidentified item or an empty slot gets the
  equip failure.
  """
  @spec check_equip_request(integer(), map()) :: :ok | :refused
  def check_equip_request(server_index, %{game_state: game_state} = state) do
    cond do
      check_alive(state) == :refused ->
        :refused

      not valid_equip_index?(server_index) ->
        :refused

      request_gate(state) == :refused ->
        :refused

      not identified?(game_state.inventory[server_index]) ->
        send_packet(state, equip_failure_result(server_index, :fail))
        :refused

      true ->
        :ok
    end
  end

  defp valid_equip_index?(server_index), do: server_index in 0..(Inventory.capacity() - 1)//1

  defp identified?(%InventoryItem{} = item), do: InventoryItem.identified?(item)
  defp identified?(nil), do: false

  defp pet_armor?(%InventoryItem{nameid: nameid}),
    do: match?({:ok, %ItemDefinition{type: :pet_armor}}, ItemManagement.get_item_by_id(nameid))

  # An Arrow Vulcan cast holds equipment changes until it completes.
  defp equip_locked?(%{equip_lock_until: until}) when is_integer(until),
    do: System.monotonic_time(:millisecond) < until

  defp equip_locked?(_state), do: false

  # The checks an equip or unequip request passes before its item is looked at.
  defp request_gate(state) do
    cond do
      SessionState.npc_dialog?(state) and not SessionState.npc_item_flag?(state) ->
        send_packet(state, %SystemNotice{id: :SYSTEM_NOTICE_ID_CAN_NOT_EQUIP_ITEM})
        :refused

      storage_open?(state) or body_state(state) != 0 ->
        :ok

      busy?(state) ->
        :refused

      true ->
        :ok
    end
  end

  defp busy?(state) do
    Map.get(state, :trade) != nil or PlayerState.vending?(state.game_state) or
      Map.get(state, :vending_setup) != nil or SessionState.npc_shop_open?(state)
  end

  defp storage_open?(state),
    do: state.game_state.storage != nil or Map.get(state, :guild_storage_ctx) != nil

  defp body_state(%{game_state: %PlayerState{character_id: id}}),
    do: StatusDisplay.spawn_state(:player, id).body_state

  defp eligibility_context(game_state) do
    %{
      job_id: game_state.stats.progression.job_id,
      base_level: game_state.stats.progression.base_level,
      sex: game_state.sex,
      super_novice_link?: SoulLink.held?({:player, game_state.character_id}, :super_novice)
    }
  end

  defp equip(server_index, position, %{game_state: game_state} = state) do
    case Inventory.equip(
           game_state.inventory,
           server_index,
           position,
           eligibility_context(game_state)
         ) do
      {:ok, new_inventory, {:equipped, _index, mask, _unequipped} = change} ->
        if equip_locked?(state) or
             StatusInterpreter.equip_change_blocked?(:player, game_state.character_id) or
             any_slot_blocked?(game_state.character_id, mask) do
          send_packet(state, equip_failure_result(server_index, :fail))
          {:noreply, state}
        else
          {new_inventory, change, ammo} = unequip_incompatible_ammo(new_inventory, change)
          commit_equip(server_index, new_inventory, change, ammo, state)
        end

      {:error, reason} ->
        send_packet(state, equip_failure_result(server_index, equip_failure(reason)))
        {:noreply, state}
    end
  end

  @doc """
  Handles an unequip request for the item at `server_index`, after the same
  checks an equip request passes.
  """
  @spec handle_unequip(non_neg_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_unequip(server_index, state) do
    case request_gate(state) do
      :ok -> unequip(server_index, state)
      :refused -> {:noreply, state}
    end
  end

  defp unequip(server_index, %{game_state: game_state} = state) do
    case Inventory.unequip(game_state.inventory, server_index) do
      {:ok, _new_inventory, _change} ->
        if StatusInterpreter.equip_change_blocked?(:player, game_state.character_id) do
          send_packet(state, unequip_failure_result(server_index))
          {:noreply, state}
        else
          commit_unequip(server_index, state)
        end

      {:error, _reason} ->
        send_packet(state, unequip_failure_result(server_index))
        {:noreply, state}
    end
  end

  @doc """
  Takes off the item at `server_index` for a server-driven removal, bypassing
  client request checks and status restrictions. An unworn item is left alone.
  """
  @spec force_unequip(non_neg_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def force_unequip(server_index, %{game_state: game_state} = state) do
    case Inventory.unequip(game_state.inventory, server_index) do
      {:ok, _new_inventory, _change} ->
        commit_unequip(server_index, state)

      {:error, _reason} ->
        {:noreply, state}
    end
  end

  @doc """
  Acknowledges each item already persisted as unequipped, ends the
  statuses the removal ends and recalculates from the committed inventory.
  `indices` include the ammunition the items carried off
  (`Inventory.with_carried_ammo/2`).
  """
  @spec committed_unequip([non_neg_integer()], Inventory.t(), SessionState.t()) ::
          SessionState.t()
  def committed_unequip(indices, persisted, %{game_state: game_state} = state) do
    acknowledge = unequip_acknowledger(indices, game_state.inventory, state)
    sync_committed_inventory(game_state, persisted, indices, [], state, acknowledge)
  end

  @doc "Rechecks worn gear against the current identity and active link."
  @spec recheck_requirements(SessionState.t()) :: {:ok, SessionState.t()} | {:error, term()}
  def recheck_requirements(%{game_state: game_state} = state),
    do: recheck_requirements(eligibility_context(game_state), state)

  @doc """
  Unequips every worn item disallowed by a proposed character identity.

  The proposed context is used only for eligibility checks. The session's
  current job, level, and sex remain authoritative until the caller commits its
  separate progression change.
  """
  @spec recheck_requirements(Eligibility.context(), SessionState.t()) ::
          {:ok, SessionState.t()} | {:error, term()}
  def recheck_requirements(context, %{game_state: game_state} = state) do
    case Inventory.ineligible_equipment(game_state.inventory, context, GameMode.mode()) do
      {:ok, []} ->
        {:ok, state}

      {:ok, ineligible} ->
        indices = Inventory.with_carried_ammo(game_state.inventory, ineligible)

        with {:ok, persisted} <-
               InventoryOps.unequip_many(
                 game_state.character_id,
                 game_state.inventory,
                 indices
               ) do
          {:ok, committed_unequip(indices, persisted, state)}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Undergoes a landed Divest roll over `slots`.

  In the reference order (weapon, shield, armor, helm), a slot whose Chemical
  Protection is held is skipped; otherwise a worn piece is force-unequipped and
  its Divest status applied. A weapon strip takes a weapon from either hand; a
  shield strip needs a non-weapon in the left hand. The outcome is then shown
  and reported (`StripCommon.report_outcome/2`), `opts` carrying the status
  options and the outcome fields.
  """
  @spec handle_strip([atom()], keyword(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_strip(slots, opts, %{game_state: game_state} = state) do
    id = game_state.character_id
    status_opts = Keyword.take(opts, [:duration, :val1, :caster_id, :source_type])

    {state, stripped?} =
      Enum.reduce(StripCommon.pieces(), {state, false}, fn {slot, status, protection},
                                                           {state, stripped?} ->
        with true <- slot in slots,
             false <- StatusStorage.has_status?(:player, id, protection),
             [_ | _] = indices <- worn_indices(state.game_state.inventory, slot) do
          state = Enum.reduce(indices, state, &(&1 |> force_unequip(&2) |> elem(1)))
          {state, StripCommon.apply_status(:player, id, status, status_opts) == :ok or stripped?}
        else
          _ -> {state, stripped?}
        end
      end)

    StripCommon.report_outcome(stripped?, opts)

    if stripped?,
      do: {:noreply, StatusManager.force_recalculate(state)},
      else: {:noreply, state}
  end

  @doc """
  Worn rows affected by a break or strip. Weapon breaks and right-hand strips
  take the left weapon then the right, counting a two-handed weapon once.
  """
  @spec worn_indices(Inventory.t(), atom()) :: [non_neg_integer()]
  def worn_indices(inventory, slot) when slot in [:weapon, :right_hand] do
    [:left_hand, :right_hand]
    |> Enum.flat_map(&List.wrap(equipped_item_in_slot(inventory, &1)))
    |> Enum.filter(fn {_index, item} -> weapon?(item) end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
  end

  def worn_indices(inventory, :left_hand) do
    case equipped_item_in_slot(inventory, :left_hand) do
      {index, item} -> if weapon?(item), do: [], else: [index]
      nil -> []
    end
  end

  def worn_indices(inventory, slot) do
    case equipped_item_in_slot(inventory, slot) do
      {index, _item} -> [index]
      nil -> []
    end
  end

  defp weapon?(item),
    do: match?({:ok, %{type: :weapon}}, ItemManagement.get_item_by_id(item.nameid))

  @doc """
  Unequips whatever is worn in `slot`, without a status.

  Used by the classic Sage endows, whose failed roll unequips the target's
  weapon instead of breaking it. A slot with nothing equipped is a no-op.
  """
  @spec handle_unequip_slot(atom(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_unequip_slot(slot, %{game_state: game_state} = state) do
    case equipped_item_in_slot(game_state.inventory, slot) do
      {server_index, _item} -> force_unequip(server_index, state)
      nil -> {:noreply, state}
    end
  end

  # Also returns the ammunition the new weapon takes off, which leaves without
  # its own recalculation.
  defp unequip_incompatible_ammo(inventory, {:equipped, index, mask, removed} = change) do
    {:ok, equipped_def} = ItemManagement.get_item_by_id(inventory[index].nameid)

    with %ItemDefinition{type: :weapon, subtype: weapon} <- equipped_def,
         {ammo_index, ammo} <- equipped_item_in_slot(inventory, :ammo) do
      {:ok, ammo_def} = ItemManagement.get_item_by_id(ammo.nameid)

      case Inventory.validate_ammo_weapon(ammo_def, weapon) do
        :ok ->
          {inventory, change, []}

        {:error, :wrong_ammo} ->
          {:ok, inventory, {:unequipped, ^ammo_index}} = Inventory.unequip(inventory, ammo_index)
          {inventory, {:equipped, index, mask, [ammo_index | removed]}, [ammo_index]}
      end
    else
      _not_a_weapon_or_no_ammo -> {inventory, change, []}
    end
  end

  defp commit_equip(
         server_index,
         new_inventory,
         {:equipped, index, mask, unequipped} = change,
         ammo,
         state
       ) do
    %{game_state: game_state} = state

    case InventoryOps.apply_change(
           game_state.character_id,
           game_state.inventory,
           new_inventory,
           change
         ) do
      {:ok, persisted} ->
        persisted = maybe_bind_on_equip(persisted, index, game_state.character_id, state)

        acknowledge = fn ->
          send_packet(state, equip_success_result(server_index, mask))
          Enum.each(unequipped, &send_packet(state, unequip_success_result(&1, 0)))
        end

        state =
          sync_committed_inventory(game_state, persisted, unequipped, ammo, state, acknowledge)

        {:noreply, state}

      {:error, reason} ->
        Logger.warning("Equip persist failed for #{game_state.character_id}: #{inspect(reason)}")
        send_packet(state, equip_failure_result(server_index, :fail))
        {:noreply, state}
    end
  end

  defp commit_unequip(server_index, %{game_state: game_state} = state) do
    %{character_id: char_id, inventory: inventory} = game_state
    indices = Inventory.with_carried_ammo(inventory, [server_index])

    case persist_unequip(char_id, inventory, indices) do
      {:ok, persisted} ->
        {:noreply, committed_unequip(indices, persisted, state)}

      {:error, reason} ->
        Logger.warning(
          "Unequip persist failed for #{game_state.character_id}: #{inspect(reason)}"
        )

        send_packet(state, unequip_failure_result(server_index))
        {:noreply, state}
    end
  end

  defp persist_unequip(char_id, inventory, [index]) do
    {:ok, new_inventory, change} = Inventory.unequip(inventory, index)
    InventoryOps.apply_change(char_id, inventory, new_inventory, change)
  end

  defp persist_unequip(char_id, inventory, indices),
    do: InventoryOps.unequip_many(char_id, inventory, indices)

  defp unequip_acknowledger(indices, inventory, state) do
    fn ->
      Enum.each(indices, fn index ->
        mask = unequipped_mask(inventory, index)
        send_packet(state, unequip_success_result(index, mask))
      end)
    end
  end

  # The statuses the worn equipment grants or its cards end on removal are
  # reconciled within the change, before the session serves anything else.
  defp sync_committed_inventory(game_state, persisted, removed, carried_off, state, acknowledge) do
    old_equipment = game_state.stats.equipment

    updated_game_state = advance_unequipped(game_state, persisted, removed, carried_off)

    acknowledge.()
    sync_after_change(updated_game_state, state)
    maybe_refresh_skill_list(state, game_state.stats, updated_game_state)
    notify_appearance(state, old_equipment, updated_game_state)
    enforce_weapon_requirements(updated_game_state)

    {:noreply, state} =
      state
      |> StateCommit.commit(updated_game_state)
      |> EquipProcHandler.reconcile_inventory_change()

    PlayerEvents.inventory_changed(updated_game_state.character_id)
    state
  end

  @doc """
  Runs the local equipment lifecycle after a refine transaction commits.

  A worn item is taken off and, when it survived, put back on in memory,
  ending the statuses its removal ends before its refined contribution is
  recalculated; a destroyed one stays off. `take_off` is `:recalculate` when
  the take-off recalculates in full even while a pending landing holds
  recalculations (Upgrade Weapon, a destroying refine), `:no_recalculation`
  when only the put-on recalculates (a refine that raises or lowers the item).
  The statuses its scripts end and start are reconciled by the session when it
  commits the state. A weapon that fires ammunition carries it off for good
  (`Inventory.with_carried_ammo/2`; `persisted` already holds it unworn). No row
  is written again and no request or synchronous session call is issued: the
  owner is told by `publish_worn_change/2`. An item not worn only advances the
  inventory.
  """
  @spec committed_refine(
          PlayerState.t(),
          Inventory.t(),
          non_neg_integer(),
          :recalculate | :no_recalculation
        ) :: PlayerState.t()
  def committed_refine(previous, persisted, index, take_off) do
    if previous.inventory[index].equip == 0 do
      %{previous | inventory: persisted}
    else
      taken_off =
        case Map.get(persisted, index) do
          nil -> persisted
          item -> Map.put(persisted, index, %{item | equip: 0})
        end

      removed = Inventory.with_carried_ammo(previous.inventory, [index])
      unrecalculated = if take_off == :recalculate, do: [], else: removed
      unequipped = advance_unequipped(previous, taken_off, removed, unrecalculated)

      enforce_weapon_requirements(unequipped)

      if Map.has_key?(persisted, index), do: advance(unequipped, persisted), else: unequipped
    end
  end

  @doc """
  Tells the owner, and the players around for the looks, what a refine
  (`committed_refine/4`) changed since `previous`: the rows it only took off,
  the stat window, the granted skills and the appearance. Sends nothing when
  the worn rows are the same.
  """
  @spec publish_worn_change(map(), PlayerState.t()) :: :ok
  def publish_worn_change(%{game_state: game_state} = state, previous) do
    worn = Inventory.equipped_items(previous.inventory)
    now_worn = Inventory.equipped_items(game_state.inventory)

    if now_worn != worn do
      gone = Map.drop(worn, Map.keys(now_worn))

      for {index, %{equip: mask}} <- gone,
          Map.has_key?(game_state.inventory, index),
          do: send_packet(state, unequip_success_result(index, mask))

      sync_after_change(game_state, state)
      maybe_refresh_skill_list(state, previous.stats, game_state)

      # An item that went back on looks the same.
      if gone != %{}, do: notify_appearance(state, previous.stats.equipment, game_state)
    end

    :ok
  end

  # Taking items off recalculates in full even while a pending landing holds
  # recalculations; the rows in `carried_off` (ammunition a new weapon takes
  # off, a refined item) are taken off without a recalculation of their own. Putting
  # an item on is then recalculated like any other change, so a landing holds it.
  defp advance_unequipped(game_state, persisted, removed, carried_off) do
    if weapon_unequipped?(game_state.inventory, removed) do
      remove_statuses_with_flag(game_state.character_id, :remove_on_unequip_weapon)
    end

    if Enum.any?(removed, fn index ->
         :armor in EquipLocation.bitmask_to_location_atoms(
           unequipped_mask(game_state.inventory, index)
         )
       end) do
      remove_statuses_with_flag(game_state.character_id, :remove_on_unequip_armor)
    end

    updated =
      game_state
      |> take_off(removed -- carried_off)
      |> put_on(persisted)

    if shield_removed?(game_state.inventory, removed, updated.stats.equipment) do
      remove_statuses_with_flag(game_state.character_id, :remove_on_unequip_shield)
    end

    updated
  end

  @spec maybe_bind_on_equip(InventoryOps.inventory(), non_neg_integer(), integer(), map()) ::
          InventoryOps.inventory()
  defp maybe_bind_on_equip(inventory, index, char_id, state) do
    with %InventoryItem{bound: 0} = item <- Map.get(inventory, index),
         {:ok, %ItemDefinition{bind_on_equip: true}} <- ItemManagement.get_item_by_id(item.nameid) do
      case InventoryOps.set_slot(char_id, inventory, index, %{item | bound: 1}) do
        {:ok, bound_inventory} ->
          send_packet(state, InventoryView.item_bound(index, 1))
          bound_inventory

        {:error, reason} ->
          Logger.warning("Bind-on-equip persist failed for #{char_id}: #{inspect(reason)}")
          inventory
      end
    else
      _ -> inventory
    end
  end

  # Advances the in-memory state: install the persisted inventory, recompute
  # stats from the now-current equipped items, and refresh the walk speed, which
  # equipment can change through the `bSpeedRate` bonus.
  defp advance(game_state, persisted, recalculate \\ &StatusManager.recalculate_stats/2) do
    equipped = Map.values(Inventory.equipped_items(persisted))
    updated = recalculate.(game_state, equipped: equipped)
    %{updated | inventory: persisted, walk_speed: StatusManager.walk_speed_for(updated.stats)}
  end

  defp take_off(game_state, []), do: game_state

  defp take_off(%PlayerState{inventory: inventory} = game_state, indices) do
    taken_off =
      Enum.reduce(indices, inventory, fn index, acc ->
        Map.update!(acc, index, &%{&1 | equip: 0})
      end)

    advance(game_state, taken_off, &StatusManager.force_recalculate_stats/2)
  end

  defp put_on(%PlayerState{inventory: before} = game_state, persisted) do
    if Enum.any?(Inventory.equipped_items(persisted), fn {index, _item} ->
         match?(%{equip: 0}, Map.get(before, index, %{equip: 0}))
       end),
       do: advance(game_state, persisted),
       else: %{game_state | inventory: persisted}
  end

  # Equip/unequip can add or drop an equipment-granted skill (`skill <id>,<lv>`
  # in an `on_equip` script); when the granted set changes, resend the skill list
  # so the client can (un)cast it.
  defp maybe_refresh_skill_list(state, old_stats, game_state) do
    if Stats.granted_skills(old_stats) != Stats.granted_skills(game_state.stats) do
      send_packet(state, SkillListView.build(game_state))
    end
  end

  defp sync_after_change(game_state, %{connection_pid: connection_pid}) do
    StatusSync.send_stat_updates(connection_pid, game_state.stats)

    StatusSync.send_params(connection_pid, %{
      StatusParams.weight() => Weight.current_weight(game_state.inventory),
      StatusParams.max_weight() => Weight.max_weight(game_state.stats),
      StatusParams.speed() => StatusManager.current_walk_speed(game_state)
    })
  end

  # Diffs the pre/post equipment and emits one SpriteChange per changed look slot
  # to the equipping player (direct, independent of the spatial index) and to
  # nearby players. The equipping player is in `visible_players`, so the broadcast
  # excludes self to avoid a double delivery. Slots whose view is unchanged (e.g.
  # view-0 ammo) emit nothing.
  defp notify_appearance(state, old_equipment, game_state) do
    game_state.character_id
    |> Appearance.diff(
      Costumes.shown_equipment(old_equipment, game_state),
      Costumes.shown_equipment(game_state.stats.equipment, game_state),
      StatusDisplay.player_option(game_state)
    )
    |> Enum.each(fn change ->
      send_packet(state, change)
      Broadcast.to_visible_players(game_state, change, exclude_id: game_state.character_id)
    end)
  end

  # Ends any active status whose `require_weapon` list includes none of the
  # wielded weapon types, derived the same way `Stats` derives them.
  defp enforce_weapon_requirements(game_state) do
    weapon_types = Stats.wielded_weapon_types(game_state.stats.equipment)
    StatusInterpreter.enforce_weapon_requirements(:player, game_state.character_id, weapon_types)
  end

  defp equipped_item_in_slot(inventory, slot) do
    bit = EquipLocation.location_bit(slot)

    Enum.find(Inventory.equipped_items(inventory), fn {_index, item} ->
      (item.equip &&& bit) != 0
    end)
  end

  defp any_slot_blocked?(character_id, mask) do
    Enum.any?(EquipLocation.bitmask_to_location_atoms(mask), fn slot ->
      StatusInterpreter.equip_blocked?(:player, character_id, slot)
    end)
  end

  defp unequipped_mask(inventory, server_index) do
    case Map.get(inventory, server_index) do
      nil -> 0
      item -> item.equip
    end
  end

  defp weapon_unequipped?(inventory, unequipped_indices) do
    Enum.any?(unequipped_indices, fn index ->
      mask = unequipped_mask(inventory, index)
      right_hand?(mask) or (left_hand?(mask) and weapon?(inventory[index]))
    end)
  end

  defp right_hand?(mask) do
    :right_hand in EquipLocation.bitmask_to_location_atoms(mask)
  end

  defp left_hand?(mask) do
    :left_hand in EquipLocation.bitmask_to_location_atoms(mask)
  end

  # A shield is considered removed when a change touches the left-hand slot and no
  # shield remains equipped afterwards. This drops shield-gated toggles on a plain
  # takeoff or on a shield->weapon swap, while a shield->shield swap keeps them
  # (a shield is still equipped).
  defp shield_removed?(inventory, unequipped_indices, new_equipment) do
    left_hand_unequipped?(inventory, unequipped_indices) and not Stats.shield?(new_equipment)
  end

  defp left_hand_unequipped?(inventory, unequipped_indices) do
    Enum.any?(unequipped_indices, fn index ->
      inventory
      |> unequipped_mask(index)
      |> left_hand?()
    end)
  end

  defp remove_statuses_with_flag(character_id, flag) do
    :player
    |> StatusStorage.get_unit_statuses(character_id)
    |> Enum.each(fn status ->
      definition = StatusRegistry.get_definition(status.type)

      if definition && flag in definition.flags do
        StatusInterpreter.remove_status(:player, character_id, status.type)
      end
    end)
  end

  defp equip_failure(:level_restricted), do: :level
  defp equip_failure(_reason), do: :fail

  # Equip result: a pure ack. The server index carries the +2 client offset,
  # mirroring legacy ZcAckWearEquip. `view_id` is retained in the proto but always
  # 0 — self appearance arrives via the self-targeted SpriteChange. Result codes
  # are preserved (0 ok / 1 fail-level / 2 fail).
  defp equip_success_result(server_index, wear_location) do
    %EquipResult{
      index: PlayerState.client_index(server_index),
      wear_location: wear_location,
      view_id: 0,
      result: @equip_result_ok
    }
  end

  defp equip_failure_result(server_index, :level) do
    %EquipResult{index: PlayerState.client_index(server_index), result: @equip_result_fail_level}
  end

  defp equip_failure_result(server_index, :fail) do
    %EquipResult{index: PlayerState.client_index(server_index), result: @equip_result_fail}
  end

  # Unequip result: rAthena inverts the flag (0 = success, 1 = failure), preserved here.
  defp unequip_success_result(server_index, wear_location) do
    %UnequipResult{
      index: PlayerState.client_index(server_index),
      wear_location: wear_location,
      result: @unequip_result_success
    }
  end

  defp unequip_failure_result(server_index) do
    %UnequipResult{
      index: PlayerState.client_index(server_index),
      result: @unequip_result_failure
    }
  end

  defp send_packet(%{connection_pid: connection_pid}, packet) do
    MessageRouter.send_to(connection_pid, packet)
  end
end
