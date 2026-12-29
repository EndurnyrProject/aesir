defmodule Aesir.ZoneServer.Unit.Player.Handlers.RefineOps do
  @moduledoc """
  Single-writer transaction orchestrator for a single refine attempt.

  Mirrors `Aesir.ZoneServer.Unit.Player.Handlers.StorageOps`/`CartOps`: a pure
  pre-validation step guards every failure mode before any write, then one
  `Aesir.ZoneServer.Unit.Inventory.Persistence.transaction/1` consumes the ore
  (plus zeny, plus a Blacksmith Blessing when requested) **regardless of
  outcome** and applies the roll's effect on the target item. `apply/6` is the
  ordinary-refine entry; `weapon_skill/5` keeps Upgrade Weapon's distinct
  percent roll, ore-only cost and binary outcome. Callers pass the authoritative
  `PlayerState` and get back the advanced state plus a tagged result.

  ## Offsets

  The process lookup reads `RefineDatabase.level_info(group, item_level, refine
  + 1)` (the chances offset - see `RefineDatabase`'s moduledoc, "Off-by-one"):
  attempting `+N -> +N+1` consults the yml Level `N+1` node.

  ## Consumption order

  Ore, then (optionally) the Blacksmith Blessing, then zeny, then the outcome
  itself, all inside one transaction: a failure anywhere rolls back everything,
  leaving the player's inventory and zeny exactly as they were.

  ## Equip handling

  A broken worn item is destroyed via `InventoryOps.remove/4` (the same path
  a full-stack removal takes), which deletes the row outright - there is no
  separate "clear the bitmask" write because the row, bitmask included, ceases
  to exist. A worn item whose refine changed or that broke is taken off (and
  put back on when it survived) in memory by `EquipmentHandler.committed_refine/4`,
  as the reference's refine commands unequip and re-equip it. The ammunition of a
  worn weapon goes off with it and stays off, in the same transaction. Broadcasting the
  result and re-sending the item view are the caller's job (DSL routing,
  `ScriptEffectHandler`), not this module's.
  """

  import Bitwise

  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Refine.Refine
  alias Aesir.ZoneServer.Mmo.Refine.RefineDatabase
  alias Aesir.ZoneServer.Mmo.Refine.WeaponSkill
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Zeny

  @ore_amount 1
  @blessing_aegis "Blacksmith_Blessing"

  @typedoc "Why a refine attempt was rejected before any write."
  @type reason :: :no_item | :not_refinable | :max_refine | :no_ore | :no_zeny | :no_blessing

  @typedoc "The tagged outcome of a refine attempt."
  @type result ::
          {:ok, :success, non_neg_integer()}
          | {:ok, :broke}
          | {:ok, :downgrade, non_neg_integer()}
          | {:ok, :fail}
          | {:error, reason()}

  @typedoc "Injectable rolls for deterministic tests; both default to a fresh `0..9999` roll."
  @type opt :: {:success_roll, 0..9999} | {:break_roll, 0..9999}

  @doc """
  Attempts to refine the item at inventory `index` using `cost_type`.

  `nameid` is the item identity the caller observed when it decided to refine
  (e.g. from `refine_targets/1`); this guards the TOCTOU window between that
  read and this call arriving at the single-writer session - the item at
  `index` is re-read here and, if its `nameid` no longer matches, the attempt
  is rejected with `{:error, :no_item}` before anything else is validated.

  Pre-validates the whole attempt (item present and identity-matched,
  refineable, below the mode's refine cap, the process `level_info` exists for
  `cost_type`, enough ore, enough zeny, and - when `use_blessing?` - enough
  Blacksmith Blessings) before rolling or writing anything; any miss returns
  `{state, {:error, reason}}` with nothing consumed. On a resolvable attempt,
  `Refine.outcome/6` decides the result and the whole consume-and-apply step
  commits in one transaction.

  `opts` accepts `:success_roll`/`:break_roll` (`0..9999`) to make the attempt
  deterministic in tests; in production both default to a fresh roll.
  """
  @spec apply(
          PlayerState.t(),
          non_neg_integer(),
          integer(),
          RefineDatabase.cost_type(),
          boolean(),
          [opt()]
        ) :: {PlayerState.t(), result()}
  def apply(state, index, nameid, cost_type, use_blessing? \\ false, opts \\ [])

  def apply(%PlayerState{} = state, index, nameid, cost_type, use_blessing?, opts)
      when is_integer(index) and index >= 0 and is_integer(nameid) and is_boolean(use_blessing?) do
    case validate(state, index, nameid, cost_type, use_blessing?) do
      {:ok, ctx} -> commit(state, index, cost_type, use_blessing?, ctx, opts)
      {:error, reason} -> {state, {:error, reason}}
    end
  end

  @typedoc "The binary result of a committed Upgrade Weapon skill attempt, or a rejection."
  @type weapon_skill_result ::
          {:ok, :success, non_neg_integer()} | {:ok, :broke} | {:error, term()}

  @doc """
  Attempts Upgrade Weapon against the current persisted row identity at `index`.

  Revalidates the captured learned rank and next normal process, then draws a
  0..99 roll (`:success_roll` may inject it). One transaction consumes one ore
  and increments or destroys one weapon, without ordinary-refine currency,
  protection, downgrade or broadcast policies. Only a committed attempt runs
  the equipment lifecycle and stages inventory notifications and qualifying fame.
  Rejection or rollback returns the original post-opening state, including SP.
  """
  @spec weapon_skill(PlayerState.t(), non_neg_integer(), integer(), non_neg_integer(), keyword()) ::
          {PlayerState.t(), weapon_skill_result()}
  def weapon_skill(state, index, expected_item_id, learned_rank, opts \\ []) do
    case WeaponSkill.prepare(state, index, expected_item_id, learned_rank) do
      {:ok, ctx} -> commit_weapon_skill(state, index, ctx, opts)
      {:error, reason} -> {state, {:error, reason}}
    end
  end

  defp commit_weapon_skill(state, index, ctx, opts) do
    roll = Keyword.get_lazy(opts, :success_roll, fn -> :rand.uniform(100) - 1 end)
    progression = state.stats.progression
    {:ok, third_flag} = JobMapid.constant("EAJL_THIRD")
    mapid = JobMapid.from_job(progression.job_id)
    third? = mapid >= 0 and band(mapid, third_flag) != 0
    chance = WeaponSkill.chance(ctx.normal_rate, progression.job_level, third?)
    outcome = WeaponSkill.outcome(ctx.item.refine, chance, roll)

    case persist_weapon_skill(state, index, ctx, outcome) do
      {:ok, inventory} ->
        advanced = EquipmentHandler.committed_refine(state, inventory, index, :recalculate)
        PlayerEvents.inventory_changed(state.character_id)
        {finish_weapon_skill(advanced, index, ctx, outcome), tag(outcome)}

      {:error, reason} ->
        {state, {:error, reason}}
    end
  end

  defp persist_weapon_skill(state, index, ctx, outcome) do
    Persistence.transaction(fn ->
      with {:ok, inventory, _change} <-
             InventoryOps.remove(state.character_id, state.inventory, ctx.ore_index, 1) do
        state.character_id
        |> apply_weapon_skill_outcome(inventory, index, ctx.item, outcome)
        |> carry_off_ammo(state, index)
      end
    end)
  end

  defp apply_weapon_skill_outcome(_char_id, inventory, index, item, {:success, level}),
    do: update_refine(inventory, index, item, level)

  defp apply_weapon_skill_outcome(char_id, inventory, index, _item, {:break}) do
    with {:ok, inventory, _change} <- InventoryOps.remove(char_id, inventory, index, 1),
         do: {:ok, inventory}
  end

  defp finish_weapon_skill(state, index, ctx, outcome) do
    {notification, points} =
      case outcome do
        {:success, level} ->
          {{:added, index, state.inventory[index]},
           Fame.refine_points(ctx.item, ctx.definition, state.character_id, level)}

        {:break} ->
          {{:removed, index, 1}, 0}
      end

    %{
      state
      | pending_inventory_notify:
          state.pending_inventory_notify ++
            [{:removed, ctx.ore_index, 1}, notification]
    }
    |> Fame.award(points)
  end

  @doc """
  Script-driven forced refine success (rAthena `successrefitem`): raises the
  equipped item at `index` by `up` levels (default `1`), clamped to the mode's
  refine cap, consuming no ore/zeny. Re-reads `index` under the single-writer
  against the expected `nameid` (TOCTOU guard). Returns the new refine level; an
  item already at or above the cap is left unchanged and returns the cap. When
  the item is equipped and the level changed, combat stats are recalculated in
  place (like a normal refine success); broadcasting the new item view is the
  caller's job.
  """
  @spec success(PlayerState.t(), non_neg_integer(), integer(), pos_integer()) ::
          {PlayerState.t(), {:ok, non_neg_integer()} | {:error, reason()}}
  def success(%PlayerState{} = state, index, nameid, up \\ 1)
      when is_integer(index) and index >= 0 and is_integer(nameid) and is_integer(up) and up > 0 do
    case Map.get(state.inventory, index) do
      %InventoryItem{nameid: ^nameid} = item ->
        max_refine = RefineDatabase.max_refine()

        if item.refine >= max_refine do
          {state, {:ok, max_refine}}
        else
          new_refine = min(item.refine + up, max_refine)
          apply_success(state, index, item, new_refine)
        end

      _other ->
        {state, {:error, :no_item}}
    end
  end

  @spec apply_success(PlayerState.t(), non_neg_integer(), InventoryItem.t(), non_neg_integer()) ::
          {PlayerState.t(), {:ok, non_neg_integer()} | {:error, reason()}}
  defp apply_success(state, index, item, new_refine) do
    case Persistence.transaction(fn ->
           state.inventory
           |> update_refine(index, item, new_refine)
           |> carry_off_ammo(state, index)
         end) do
      {:ok, inventory} ->
        advanced = advance_state(state, inventory, state.zeny, index, {:success, new_refine})
        {award_script_refine(advanced, item, new_refine), {:ok, new_refine}}

      {:error, reason} ->
        {state, {:error, reason}}
    end
  end

  defp award_script_refine(state, item, new_refine) do
    case ItemManagement.get_item_by_id(item.nameid) do
      {:ok, definition} ->
        Fame.award(state, Fame.refine_points(item, definition, state.character_id, new_refine))

      {:error, _reason} ->
        state
    end
  end

  @doc """
  Script-driven forced refine failure (rAthena `failedrefitem`): destroys the
  equipped item at `index` outright (rAthena zeros its refine before deleting
  it). Re-reads `index` under the single-writer against the expected
  `nameid` (TOCTOU guard). Removing an equipped item recalculates combat stats
  in place; broadcasting the removal is the caller's job.
  """
  @spec fail(PlayerState.t(), non_neg_integer(), integer()) ::
          {PlayerState.t(), {:ok, :destroyed} | {:error, reason()}}
  def fail(%PlayerState{} = state, index, nameid)
      when is_integer(index) and index >= 0 and is_integer(nameid) do
    case Map.get(state.inventory, index) do
      %InventoryItem{nameid: ^nameid} = item ->
        apply_fail(state, index, item)

      _other ->
        {state, {:error, :no_item}}
    end
  end

  @spec apply_fail(PlayerState.t(), non_neg_integer(), InventoryItem.t()) ::
          {PlayerState.t(), {:ok, :destroyed} | {:error, reason()}}
  defp apply_fail(state, index, item) do
    char_id = state.character_id

    case Persistence.transaction(fn ->
           char_id
           |> destroy_item(state.inventory, index, item)
           |> carry_off_ammo(state, index)
         end) do
      {:ok, inventory} ->
        {advance_state(state, inventory, state.zeny, index, {:break}), {:ok, :destroyed}}

      {:error, reason} ->
        {state, {:error, reason}}
    end
  end

  @spec destroy_item(integer(), Inventory.t(), non_neg_integer(), InventoryItem.t()) ::
          {:ok, Inventory.t()} | {:error, term()}
  defp destroy_item(char_id, inventory, index, item) do
    case InventoryOps.remove(char_id, inventory, index, item.amount) do
      {:ok, inventory, _change} -> {:ok, inventory}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec validate(
          PlayerState.t(),
          non_neg_integer(),
          integer(),
          RefineDatabase.cost_type(),
          boolean()
        ) :: {:ok, map()} | {:error, reason()}
  defp validate(
         %PlayerState{inventory: inventory, zeny: zeny},
         index,
         nameid,
         cost_type,
         use_blessing?
       ) do
    with {:ok, item} <- fetch_item(inventory, index, nameid),
         {:ok, item_def} <- fetch_definition(item),
         :ok <- ensure_refinable(item_def),
         :ok <- ensure_below_max(item.refine),
         {:ok, group, item_level} <- group_and_level(item_def),
         {:ok, level_info} <- fetch_level_info(group, item_level, item.refine + 1),
         {:ok, chance} <- fetch_chance(level_info, cost_type),
         {:ok, ore_index} <- ensure_ore(inventory, chance),
         :ok <- ensure_zeny(zeny, chance.price),
         {:ok, blessing_index} <- ensure_blessing(inventory, level_info, use_blessing?) do
      {:ok,
       %{
         item: item,
         level_info: level_info,
         chance: chance,
         ore_index: ore_index,
         blessing_index: blessing_index
       }}
    end
  end

  @spec fetch_item(Inventory.t(), non_neg_integer(), integer()) ::
          {:ok, InventoryItem.t()} | {:error, :no_item}
  defp fetch_item(inventory, index, nameid) do
    case Map.get(inventory, index) do
      %InventoryItem{nameid: ^nameid} = item -> {:ok, item}
      _stale_or_missing -> {:error, :no_item}
    end
  end

  @spec fetch_definition(InventoryItem.t()) ::
          {:ok, ItemDefinition.t()} | {:error, :not_refinable}
  defp fetch_definition(%InventoryItem{nameid: nameid}) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, item_def} -> {:ok, item_def}
      {:error, _reason} -> {:error, :not_refinable}
    end
  end

  @spec ensure_refinable(ItemDefinition.t()) :: :ok | {:error, :not_refinable}
  defp ensure_refinable(%ItemDefinition{refineable: true}), do: :ok
  defp ensure_refinable(%ItemDefinition{}), do: {:error, :not_refinable}

  @spec ensure_below_max(non_neg_integer()) :: :ok | {:error, :max_refine}
  defp ensure_below_max(refine) do
    if refine < RefineDatabase.max_refine(), do: :ok, else: {:error, :max_refine}
  end

  @spec group_and_level(ItemDefinition.t()) ::
          {:ok, RefineDatabase.group(), integer()} | {:error, :not_refinable}
  defp group_and_level(item_def) do
    case RefineDatabase.group_and_level(item_def) do
      {:ok, group, level} -> {:ok, group, level}
      :error -> {:error, :not_refinable}
    end
  end

  @spec fetch_level_info(RefineDatabase.group(), integer(), integer()) ::
          {:ok, RefineDatabase.level_info()} | {:error, :not_refinable}
  defp fetch_level_info(group, item_level, process_level) do
    case RefineDatabase.level_info(group, item_level, process_level) do
      nil -> {:error, :not_refinable}
      level_info -> {:ok, level_info}
    end
  end

  @spec fetch_chance(RefineDatabase.level_info(), RefineDatabase.cost_type()) ::
          {:ok, RefineDatabase.chance()} | {:error, :not_refinable}
  defp fetch_chance(%{chances: chances}, cost_type) do
    case Map.fetch(chances, cost_type) do
      {:ok, chance} -> {:ok, chance}
      :error -> {:error, :not_refinable}
    end
  end

  @spec ensure_ore(Inventory.t(), RefineDatabase.chance()) ::
          {:ok, non_neg_integer()} | {:error, :no_ore}
  defp ensure_ore(_inventory, %{material_nameid: nil}), do: {:error, :no_ore}

  defp ensure_ore(inventory, %{material_nameid: nameid}) do
    if Inventory.held_amount(inventory, nameid) >= @ore_amount do
      {:ok, Inventory.stackable_index(inventory, nameid)}
    else
      {:error, :no_ore}
    end
  end

  @spec ensure_zeny(integer(), non_neg_integer()) :: :ok | {:error, :no_zeny}
  defp ensure_zeny(zeny, price) when zeny >= price, do: :ok
  defp ensure_zeny(_zeny, _price), do: {:error, :no_zeny}

  @spec ensure_blessing(Inventory.t(), RefineDatabase.level_info(), boolean()) ::
          {:ok, non_neg_integer() | nil} | {:error, :no_blessing}
  defp ensure_blessing(_inventory, _level_info, false), do: {:ok, nil}
  defp ensure_blessing(_inventory, %{blessing_amount: 0}, true), do: {:error, :no_blessing}

  defp ensure_blessing(inventory, %{blessing_amount: amount}, true) do
    with {:ok, %ItemDefinition{id: blessing_nameid}} <-
           ItemManagement.get_item_by_aegis(@blessing_aegis),
         index when not is_nil(index) <- Inventory.stackable_index(inventory, blessing_nameid),
         true <- inventory[index].amount >= amount do
      {:ok, index}
    else
      _ -> {:error, :no_blessing}
    end
  end

  @spec commit(
          PlayerState.t(),
          non_neg_integer(),
          RefineDatabase.cost_type(),
          boolean(),
          map(),
          [opt()]
        ) :: {PlayerState.t(), result()}
  defp commit(state, index, cost_type, use_blessing?, ctx, opts) do
    %{item: item, level_info: level_info, chance: chance} = ctx
    char_id = state.character_id
    new_zeny = state.zeny - chance.price

    success_roll = Keyword.get_lazy(opts, :success_roll, &default_roll/0)
    break_roll = Keyword.get_lazy(opts, :break_roll, &default_roll/0)

    outcome =
      Refine.outcome(item.refine, level_info, cost_type, use_blessing?, success_roll, break_roll)

    result =
      Persistence.transaction(fn ->
        with {:ok, inv1, _change} <-
               InventoryOps.remove(char_id, state.inventory, ctx.ore_index, @ore_amount),
             {:ok, inv2} <-
               consume_blessing(char_id, inv1, use_blessing?, ctx.blessing_index, level_info),
             {:ok, _character} <-
               CharacterPersistence.update_character(char_id, %{zeny: new_zeny}) do
          apply_outcome(state, inv2, index, item, outcome)
        end
      end)

    case result do
      {:ok, final_inventory} ->
        Zeny.record(:refine, -chance.price)
        announce(level_info, item, outcome)
        {advance_state(state, final_inventory, new_zeny, index, outcome), tag(outcome)}

      {:error, reason} ->
        {state, {:error, reason}}
    end
  end

  @spec default_roll() :: 0..9999
  defp default_roll, do: :rand.uniform(10_000) - 1

  @spec consume_blessing(
          integer(),
          Inventory.t(),
          boolean(),
          non_neg_integer() | nil,
          RefineDatabase.level_info()
        ) :: {:ok, Inventory.t()} | {:error, term()}
  defp consume_blessing(_char_id, inventory, false, _index, _level_info), do: {:ok, inventory}

  defp consume_blessing(char_id, inventory, true, index, %{blessing_amount: amount}) do
    with {:ok, persisted, _change} <- InventoryOps.remove(char_id, inventory, index, amount) do
      {:ok, persisted}
    end
  end

  @spec apply_outcome(
          PlayerState.t(),
          Inventory.t(),
          non_neg_integer(),
          InventoryItem.t(),
          Refine.result()
        ) ::
          {:ok, Inventory.t()} | {:error, term()}
  defp apply_outcome(state, inventory, index, item, {raised_or_lowered, new_level})
       when raised_or_lowered in [:success, :downgrade] do
    inventory |> update_refine(index, item, new_level) |> carry_off_ammo(state, index)
  end

  defp apply_outcome(state, inventory, index, item, {:break}) do
    state.character_id
    |> destroy_item(inventory, index, item)
    |> carry_off_ammo(state, index)
  end

  defp apply_outcome(_state, inventory, _index, _item, {:fail}), do: {:ok, inventory}

  # Refining a worn weapon takes it off, and the ammunition it fires with it;
  # only the weapon goes back on.
  @spec carry_off_ammo({:ok, Inventory.t()} | {:error, term()}, PlayerState.t(), integer()) ::
          {:ok, Inventory.t()} | {:error, term()}
  defp carry_off_ammo({:ok, inventory}, state, index) do
    ammo = Inventory.with_carried_ammo(state.inventory, [index]) -- [index]
    InventoryOps.unequip_many(state.character_id, inventory, ammo)
  end

  defp carry_off_ammo({:error, _reason} = error, _state, _index), do: error

  @spec update_refine(Inventory.t(), non_neg_integer(), InventoryItem.t(), non_neg_integer()) ::
          {:ok, Inventory.t()} | {:error, term()}
  defp update_refine(inventory, index, item, new_level) do
    with {:ok, updated_row} <- Persistence.update_item(item, %{refine: new_level}) do
      {:ok, PlayerState.put_item(inventory, index, updated_row)}
    end
  end

  # A refine that changes a worn item takes it off and puts it back on, as the
  # reference's refine commands do: a destroyed item's take-off recalculates at
  # once, a raised or lowered one is recalculated as it goes back on.
  @spec advance_state(
          PlayerState.t(),
          Inventory.t(),
          integer(),
          non_neg_integer(),
          Refine.result()
        ) :: PlayerState.t()
  defp advance_state(state, final_inventory, new_zeny, _index, {:fail}),
    do: %{state | inventory: final_inventory, zeny: new_zeny}

  defp advance_state(state, final_inventory, new_zeny, index, {:break}),
    do:
      EquipmentHandler.committed_refine(
        %{state | zeny: new_zeny},
        final_inventory,
        index,
        :recalculate
      )

  defp advance_state(state, final_inventory, new_zeny, index, _raised_or_lowered) do
    EquipmentHandler.committed_refine(
      %{state | zeny: new_zeny},
      final_inventory,
      index,
      :no_recalculation
    )
  end

  @spec tag(Refine.result()) :: result()
  defp tag({:success, new_level}), do: {:ok, :success, new_level}
  defp tag({:break}), do: {:ok, :broke}
  defp tag({:downgrade, new_level}), do: {:ok, :downgrade, new_level}
  defp tag({:fail}), do: {:ok, :fail}

  # Emits a server-wide announce once the transaction has committed - never
  # from inside `Persistence.transaction/1`, so a rollback never broadcasts.
  # Only the outcome family the level actually flags is announced.
  @spec announce(RefineDatabase.level_info(), InventoryItem.t(), Refine.result()) :: :ok
  defp announce(%{broadcast_success: true}, item, {:success, new_level}) do
    PubSub.server_announce(%{nameid: item.nameid, refine: new_level})
  end

  defp announce(%{broadcast_failure: true}, item, {:downgrade, new_level}) do
    PubSub.server_announce(%{nameid: item.nameid, refine: new_level})
  end

  defp announce(%{broadcast_failure: true}, item, outcome) when outcome in [{:break}, {:fail}] do
    PubSub.server_announce(%{nameid: item.nameid, refine: item.refine})
  end

  defp announce(_level_info, _item, _outcome), do: :ok
end
