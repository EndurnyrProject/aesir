defmodule Aesir.ZoneServer.Unit.Player.Handlers.ItemHandler do
  @moduledoc """
  Handles UseItem for card discovery and consumable effects.

  Cards open stateless target discovery without running or consuming anything.
  The existing consumable path validates other items, runs the effect
  synchronously inside the player session and commits the resulting state.
  Teleport-menu scripts only stage their helper here; the item is spent before
  the helper starts in the ordinary monitored interaction process.
  Ordinary items consume one unit on success. A `delay_consume` item stays in
  inventory until a staged skill claims it; branches that do not stage a skill
  keep it. A `no_consume` item is never consumed.
  A taming item on a `nopetcapture` map is refused with message 669 and kept;
  a script's catch or egg list starts after the item is spent.
  `ItemUseResult` acknowledges the item use and `ItemRemoved` reports the actual
  consumption. A failed item-use check leaves inventory unchanged.
  """

  require Logger

  alias Aesir.Commons.Auth
  alias Aesir.Commons.GameMode
  alias Aesir.Net.ItemUseResult
  alias Aesir.Net.ProgressBarAbort
  alias Aesir.Net.SystemNotice
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.ItemManagement.CompiledItemScripts
  alias Aesir.ZoneServer.Mmo.ItemManagement.Eligibility
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDialogs
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.ItemManagement.NoEquip
  alias Aesir.ZoneServer.Mmo.ItemManagement.UseEffect
  alias Aesir.ZoneServer.Mmo.PetManagement.Catalog, as: PetCatalog
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.ItemEffectHandler
  alias Aesir.ZoneServer.Unit.Pet.Handlers.CatchHandler
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.CardHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.ItemDialogHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit

  # CompiledItemScripts is created at runtime by ScriptCompiler.compile_all!/1, so
  # it has no source file at compile time; silence the undefined-module warning.
  @compile {:no_warn_undefined, CompiledItemScripts}

  @doc """
  Processes a use-item request for the player session.

  `client_index` is the client-side inventory index (server index + 2).

  A player blocked from using items, in a chat room, or trading or vending
  outside an NPC dialog is refused with the busy notice and no result.
  Inside an NPC dialog, a running progress bar is cancelled instead of using
  the item; otherwise the dialog refuses the item unless its script allows
  item use and no work is in progress (renewal shows the busy notice). Both
  send a failed result.
  """
  @spec handle_use_item(non_neg_integer(), map()) :: {:noreply, map()}
  def handle_use_item(client_index, %{game_state: game_state} = state) do
    server_index = PlayerState.server_index(client_index)

    with :ok <- not_busy(state),
         :ok <- item_use_enabled?(state),
         {:ok, item} <- fetch_item(game_state.inventory, server_index),
         {:ok, definition} <- fetch_definition(item.nameid),
         :ok <- item_use_allowed?(game_state),
         :ok <- seated_item_use_allowed?(definition, game_state),
         :ok <- delayed_item_use_allowed?(definition, game_state) do
      use_definition(definition, client_index, server_index, state)
    else
      :busy ->
        MessageRouter.send_to(state.connection_pid, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY})
        {:noreply, state}

      {:error, reason} ->
        reject(client_index, reason, state)
    end
  end

  defp not_busy(%{game_state: game_state} = state) do
    trading? = Map.get(state, :trade) != nil or PlayerState.vending?(game_state)

    if (trading? and not SessionState.npc_dialog?(state)) or game_state.waiting_room != nil or
         ActionBlocks.blocked?(game_state, :use_item),
       do: :busy,
       else: :ok
  end

  # A delayed-consume (or no-consume) item cannot be used while sitting, nor
  # while a skill casts. The reference also refuses one
  # while `SC_ALL_RIDING` holds the player, which Aesir does not model: its
  # `:riding` option is the Peco mount, which the reference allows.
  defp delayed_item_use_allowed?(definition, game_state) do
    if delayed_item?(definition) do
      cond do
        game_state.action_state == :sitting -> {:error, :sitting}
        game_state.casting != nil -> {:error, :busy}
        true -> :ok
      end
    else
      :ok
    end
  end

  defp seated_item_use_allowed?(
         %{no_use_sitting: true, use_override: override},
         %{action_state: :sitting, account_id: account_id}
       ) do
    if Auth.get_account!(account_id).gm_level < override,
      do: {:error, :sitting},
      else: :ok
  end

  defp seated_item_use_allowed?(_definition, _game_state), do: :ok

  defp delayed_item?(%{type: :delay_consume}), do: true
  defp delayed_item?(definition), do: Map.get(definition, :no_consume, false)

  defp use_definition(%{type: :card}, _client_index, server_index, state) do
    CardHandler.open_picker(server_index, state)
  end

  defp use_definition(definition, client_index, server_index, state) do
    context = %{
      job_id: state.game_state.stats.progression.job_id,
      base_level: state.game_state.stats.progression.base_level,
      sex: state.game_state.sex
    }

    with :ok <- usable?(definition),
         :ok <- branch_allowed?(definition, state.game_state),
         :ok <- Eligibility.check(definition, context),
         :ok <- map_allows?(definition, state.game_state),
         :ok <- pet_capture_allowed?(definition, state),
         :ok <- item_dialog_allowed?(definition, state) do
      run_effect(client_index, server_index, definition, state)
    else
      {:error, reason} -> reject(client_index, reason, state)
    end
  end

  defp item_dialog_allowed?(%{id: id}, state) do
    if CompiledItemScripts.interactive?(id) and SessionState.interaction_blocked?(state),
      do: {:error, :disabled},
      else: :ok
  end

  # A Homunculus effect commits the inventory removal and the homunculus row in
  # one DB transaction (Homunculus.Persistence.transition_with_item/5), so it
  # bypasses consume/4 and must be the only thing the script did. Every other
  # staged effect is applied to the session in script order, then consumed here.
  defp run_effect(client_index, server_index, %{id: item_id} = definition, state) do
    original = Ctx.from_session(state, {:item, item_id})
    ctx = CompiledItemScripts.on_use(item_id, original)
    state = ctx.session_state || state

    case ctx do
      %Ctx{status: {:error, :not_enough_items}, source: {:item, _}} ->
        apply_item_effects(
          ctx,
          ctx.session_effects,
          definition,
          client_index,
          server_index,
          state
        )

      %Ctx{status: {:error, reason}} ->
        reject(client_index, reason, state)

      %Ctx{session_effects: [{:item_dialog, _helper, _args}]} ->
        consume_item_dialog(ctx, original, definition, client_index, server_index, state)

      %Ctx{session_effects: [{:homunculus, effect}]} ->
        if %{ctx | session_effects: []} == original do
          ItemEffectHandler.handle(client_index, server_index, effect, state)
        else
          reject_invalid_script(client_index, item_id, state)
        end

      %Ctx{session_effects: effects} ->
        apply_item_effects(ctx, effects, definition, client_index, server_index, state)
    end
  end

  defp consume_item_dialog(
         %Ctx{session_effects: [{:item_dialog, helper, args}]} = ctx,
         original,
         %{id: item_id} = definition,
         client_index,
         server_index,
         state
       ) do
    if %{ctx | session_effects: []} == original and
         match?(%{type: :usable, no_consume: false}, definition) and
         CompiledItemScripts.interactive?(item_id) and
         match?({:ok, _}, ItemDialogs.target({helper, args})) do
      client_index
      |> remove_consumed_item(server_index, ctx, state, nil, {item_id, helper, args})
      |> settle_removal()
    else
      reject_invalid_script(client_index, item_id, state)
    end
  end

  defp apply_item_effects(
         ctx,
         effects,
         definition,
         client_index,
         server_index,
         state
       ) do
    %{id: item_id} = definition
    pending = List.last(for {:item_skill, id, level, keep?} <- effects, do: {id, level, keep?})
    effects = Enum.reject(effects, &match?({:item_skill, _, _, _}, &1))
    skill_cast = List.last(for {:unit_skill_use, id, level} <- effects, do: {id, level})
    effects = Enum.reject(effects, &match?({:unit_skill_use, _, _}, &1))
    produce_triggers = for {:produce, trigger} <- effects, do: trigger
    effects = Enum.reject(effects, &match?({:produce, _}, &1))
    pet_ops = for {:pet, op} <- effects, do: op
    effects = Enum.reject(effects, &match?({:pet, _}, &1))

    with :ok <- validate_item_skill(pending),
         :ok <- reject_exclusive_effects(effects),
         {:ok, updated} <- apply_session_effects(effects, %{state | game_state: ctx.game_state}) do
      consumed =
        if stage_before_target?(definition) and pending do
          stage_pending_item_skill(client_index, server_index, item_id, pending, updated)
        else
          consume(
            client_index,
            server_index,
            definition,
            %{ctx | game_state: updated.game_state},
            updated,
            pending
          )
        end

      # The script's follow-up effects run only once the item is spent.
      case consumed do
        {:not_removed, reply} ->
          reply

        reply ->
          reply
          |> start_script_cast(skill_cast)
          |> open_production_lists(produce_triggers)
          |> apply_pet_ops(pet_ops)
      end
    else
      {:error, :invalid_script} -> reject_invalid_script(client_index, item_id, state)
      {:error, reason} -> reject(client_index, reason, state)
    end
  end

  defp settle_removal({:not_removed, reply}), do: reply
  defp settle_removal(reply), do: reply

  # A `unitskilluseid` script cast starts once the item is spent or claimed, as
  # the reference runs the item's script after its own use acknowledgement.
  defp start_script_cast({:noreply, state}, nil), do: {:noreply, state}

  defp start_script_cast({:noreply, state}, {skill_id, level}),
    do: {:noreply, SkillHandler.start_script_cast(state, skill_id, level)}

  # A `produce` list opens after the item is spent, as the reference runs the
  # item's script after removing it.
  defp open_production_lists({:noreply, state}, triggers),
    do: {:noreply, Enum.reduce(triggers, state, &SkillMenuHandler.open_produce(&2, &1))}

  # A taming item's catch and the incubator's egg list start after the item is
  # spent, as the reference runs the item's script after removing it.
  defp apply_pet_ops({:noreply, state}, ops) do
    {:noreply,
     Enum.reduce(ops, state, fn op, acc -> op |> ScriptEffectHandler.apply_op(acc) |> elem(1) end)}
  end

  # A delayed-consume item stays until the selected target is known; a
  # no-consume item is never removed (the reference's DELAYCONSUME_NOCONSUME).
  defp stage_before_target?(%{type: :delay_consume}), do: true
  defp stage_before_target?(definition), do: Map.get(definition, :no_consume, false)

  @spec apply_session_effects([Ctx.session_effect()], map()) :: {:ok, map()} | {:error, term()}
  defp apply_session_effects(effects, state) do
    Enum.reduce_while(effects, {:ok, state}, fn
      {:falcon, enabled?}, {:ok, acc} ->
        case FalconHandler.set_falcon(acc, enabled?) do
          {:ok, updated} -> {:cont, {:ok, updated}}
          {:error, _reason} = error -> {:halt, error}
        end

      {:script_damage, damage}, {:ok, acc} ->
        {:noreply, updated} = HealthHandler.settle_script_damage(damage, acc)
        {:cont, {:ok, updated}}
    end)
  end

  # These effects own a separate consumption path and cannot be mixed.
  defp reject_exclusive_effects(effects) do
    if Enum.any?(effects, &match?({:homunculus, _}, &1)) or
         Enum.any?(effects, &match?({:item_dialog, _, _}, &1)),
       do: {:error, :invalid_script},
       else: :ok
  end

  defp reject_invalid_script(client_index, item_id, state) do
    Logger.warning("use_item item #{item_id} staged an unsupported effect combination")
    reject(client_index, :invalid_script, state)
  end

  defp validate_item_skill(nil), do: :ok

  defp validate_item_skill({id, level, keep?}) when is_boolean(keep?) do
    case Catalog.by_id(id) do
      {:ok, _definition} when is_integer(level) and level > 0 ->
        :ok

      {:ok, _definition} ->
        {:error, :invalid_level}

      :error ->
        {:error, :unknown_skill}
    end
  end

  defp validate_item_skill({_id, _level, _invalid_flag}), do: {:error, :invalid_requirement}

  defp stage_pending_item_skill(
         client_index,
         server_index,
         item_id,
         {skill_id, level, keep?},
         state
       ) do
    state = StateCommit.commit(state, state.game_state)

    MessageRouter.send_to(state.connection_pid, %ItemUseResult{
      index: client_index,
      ok: true,
      reason: 0
    })

    {{:ok, _gs}, staged} =
      ScriptEffectHandler.apply_op(
        {:stage_item_skill, skill_id, level, {server_index, item_id}, keep?},
        state
      )

    {:noreply, staged}
  end

  defp consume(client_index, server_index, definition, ctx, state, pending) do
    if delayed_item?(definition) do
      acknowledge_kept_item(client_index, ctx, state, pending)
    else
      remove_consumed_item(client_index, server_index, ctx, state, pending)
    end
  end

  defp remove_consumed_item(client_index, server_index, ctx, state, pending, dialog \\ nil) do
    char_id = state.game_state.character_id

    case InventoryOps.remove(char_id, ctx.game_state.inventory, server_index, 1) do
      {:ok, new_inventory, _change} ->
        final_gs = %{ctx.game_state | inventory: new_inventory}
        committed = commit_used_item(state, final_gs)

        MessageRouter.send_to(state.connection_pid, InventoryView.item_removed(server_index, 1))

        MessageRouter.send_to(state.connection_pid, %ItemUseResult{
          index: client_index,
          ok: true,
          reason: 0
        })

        {:item, item_id} = ctx.source
        UseEffect.play(char_id, item_id)
        PlayerEvents.inventory_changed(char_id)

        committed = SkillHandler.drain_warp(committed)

        case dialog do
          nil -> {:noreply, stage_consumed_item_skill(committed, pending)}
          {item_id, helper, args} -> ItemDialogHandler.start(committed, item_id, helper, args)
        end

      {:error, reason} ->
        Logger.warning(
          "use_item consume failed for #{char_id} (item #{ctx.source |> elem(1)}): #{inspect(reason)}"
        )

        {:not_removed, reject(client_index, reason, state)}
    end
  end

  # A no-consume item stays in the inventory after its script ran.
  defp acknowledge_kept_item(client_index, ctx, state, pending) do
    committed = commit_used_item(state, ctx.game_state)

    MessageRouter.send_to(state.connection_pid, %ItemUseResult{
      index: client_index,
      ok: true,
      reason: 0
    })

    committed = SkillHandler.drain_warp(committed)
    {:noreply, stage_consumed_item_skill(committed, pending)}
  end

  defp commit_used_item(state, game_state), do: StateCommit.commit(state, game_state)

  defp stage_consumed_item_skill(state, nil), do: state

  defp stage_consumed_item_skill(state, {skill_id, level, keep?}) do
    {{:ok, _gs}, staged} =
      ScriptEffectHandler.apply_op({:stage_item_skill, skill_id, level, keep?}, state)

    staged
  end

  defp reject(client_index, reason, %{connection_pid: connection_pid} = state) do
    if reason == :disabled and GameMode.mode() == :renewal,
      do: MessageRouter.send_to(connection_pid, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY})

    MessageRouter.send_to(connection_pid, %ItemUseResult{
      index: client_index,
      ok: false,
      reason: code(reason)
    })

    {:noreply, state}
  end

  @spec fetch_item(%{non_neg_integer() => term()}, integer()) ::
          {:ok, term()} | {:error, :not_found}
  defp fetch_item(inventory, server_index) do
    case PlayerState.get_by_index(inventory, server_index) do
      nil -> {:error, :not_found}
      item -> {:ok, item}
    end
  end

  @spec fetch_definition(integer()) :: {:ok, term()} | {:error, :not_found}
  defp fetch_definition(nameid) do
    case Items.by_id(nameid) do
      {:ok, definition} -> {:ok, definition}
      :error -> {:error, :not_found}
    end
  end

  @spec usable?(term()) :: :ok | {:error, :not_usable}
  defp usable?(%{on_use: nil}), do: {:error, :not_usable}
  defp usable?(%{on_use: _source}), do: :ok

  # A Dead Branch item is refused, without a message, on a `nobranch` or GvG map
  # and is not consumed (`pc_isUseitem`).
  @spec branch_allowed?(map(), PlayerState.t()) :: :ok | {:error, :nobranch}
  defp branch_allowed?(%{dead_branch: true}, %{map_name: map_name}) do
    if MapFlags.get(map_name, :nobranch) or MapFlags.gvg2?(map_name),
      do: {:error, :nobranch},
      else: :ok
  end

  defp branch_allowed?(_definition, _game_state), do: :ok

  # An item the map restricts is refused before its effect runs and is not
  # consumed, whatever its consumption type.
  @spec map_allows?(map(), PlayerState.t()) :: :ok | {:error, :restricted_area}
  defp map_allows?(definition, game_state) do
    if NoEquip.restricted?(definition.id, game_state.map_name),
      do: {:error, :restricted_area},
      else: :ok
  end

  # A taming item is refused with message 669 on a `nopetcapture` map and is
  # not consumed.
  @spec pet_capture_allowed?(map(), map()) :: :ok | {:error, :nopetcapture}
  defp pet_capture_allowed?(%{id: item_id}, %{game_state: game_state} = state) do
    if PetCatalog.tame_item?(item_id) and MapFlags.get(game_state.map_name, :nopetcapture) do
      CatchHandler.send_catch_refusal(state)
      {:error, :nopetcapture}
    else
      :ok
    end
  end

  # While an NPC dialog holds the player, the first item use cancels a running
  # progress bar; otherwise item use needs the script's item-use flag and no
  # held work flag.
  @spec item_use_enabled?(map()) :: :ok | {:error, :disabled | :progress_bar}
  defp item_use_enabled?(state) do
    cond do
      not SessionState.npc_dialog?(state) ->
        :ok

      Map.get(state, :progress_bar) != nil ->
        MessageRouter.send_to(state.connection_pid, %ProgressBarAbort{
          npc_id: state.progress_bar.npc_gid
        })

        {:error, :progress_bar}

      SessionState.work_in_progress?(state) or not SessionState.npc_item_flag?(state) ->
        {:error, :disabled}

      true ->
        :ok
    end
  end

  @spec item_use_allowed?(PlayerState.t()) :: :ok | {:error, :status_blocked}
  defp item_use_allowed?(%PlayerState{character_id: character_id}) do
    if Interpreter.can_use_item?(:player, character_id),
      do: :ok,
      else: {:error, :status_blocked}
  end

  # Stable uint32 reject codes mirrored by the Lifthrasir client (0 reserved for
  # ok / success, which the success path sends as ItemUseResult{ok: true}).
  @spec code(term()) :: pos_integer()
  defp code(:not_found), do: 1
  defp code(:not_usable), do: 2
  defp code(:disabled), do: 4
  defp code(:progress_bar), do: 4
  defp code(:restricted_area), do: 5
  defp code(:status_blocked), do: 3
  defp code(_reason), do: 3
end
