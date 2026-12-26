defmodule Aesir.ZoneServer.Unit.Player.Handlers.BreakOps do
  @moduledoc """
  Single-writer owner of equipment break and repair mutations.

  Mirrors `Aesir.ZoneServer.Unit.Player.Handlers.RefineOps`: each entry point
  runs its row write inside one `Aesir.ZoneServer.Unit.Inventory.Persistence.transaction/1`
  and reflects the persisted row back into the `PlayerState` inventory map so
  memory and the database never diverge.

  ## Break

  Breaking an equipped item flags its row broken (`attribute = 1`) and unequips
  it (`equip = 0`) in the same transaction, together with the ammunition a
  broken weapon carries off (unequipped, never broken). The caller then runs the unequip
  lifecycle (`EquipmentHandler.committed_unequip/3`): a break takes the item off
  as an unequip does. This module does not message the client or recalculate.

  ## Repair

  Repair clears `attribute` but **never re-equips** (matching rAthena: the player
  re-wears manually and stats return through the normal equip recalc). Because a
  broken row is always unequipped (`equip = 0`), repair normally changes nothing
  the stat calc reads and skips the recalc. Repair of a missing or already-normal
  row is an idempotent no-op success.

  > This skip-recalc-on-repair invariant relies on
  > `Aesir.ZoneServer.Unit.Inventory.equip/4` (which rejects broken items via
  > `validate_not_broken/1`) remaining the sole path that writes a non-zero
  > `equip`. A new force-equip path that bypassed it could persist a
  > broken-but-equipped row and would require repair to recalc.
  """

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.PetManagement.Egg
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @typedoc "Why a break was rejected."
  @type reason :: :no_item | term()

  @doc """
  Breaks and unequips all matching items in one transaction, returning the
  committed inventory and the broken indices, or `{:error, :no_item}` if empty.
  """
  @spec break(PlayerState.t(), atom()) ::
          {:ok, Inventory.t(), [non_neg_integer()]} | {:error, reason()}
  def break(%PlayerState{inventory: inventory} = state, slot) when is_atom(slot) do
    case EquipmentHandler.worn_indices(inventory, slot) do
      [] -> {:error, :no_item}
      indices -> do_break(state.character_id, inventory, indices)
    end
  end

  @doc """
  Clears the broken flag on the row at `index`.

  Idempotent no-op success when the row is missing or already normal. Never
  re-equips: the repaired row keeps `equip = 0`, so no stat recalc is needed.
  """
  @spec repair(PlayerState.t(), non_neg_integer()) ::
          {:ok, PlayerState.t()} | {:error, term()}
  def repair(%PlayerState{inventory: inventory} = state, index) when is_integer(index) do
    case Map.get(inventory, index) do
      %InventoryItem{attribute: 1} = item ->
        if Egg.hatched?(item), do: {:ok, state}, else: clear_broken(state, index, item)

      _missing_or_normal ->
        {:ok, state}
    end
  end

  @doc """
  Clears the broken flag on every broken row in one transaction.

  Idempotent no-op success when nothing is broken. Never re-equips.
  """
  @spec repair_all(PlayerState.t()) :: {:ok, PlayerState.t()} | {:error, term()}
  def repair_all(%PlayerState{inventory: inventory} = state) do
    case for {index, %InventoryItem{attribute: 1} = item} <- inventory,
             not Egg.hatched?(item),
             do: {index, item} do
      [] -> {:ok, state}
      broken_rows -> do_repair_all(state, broken_rows)
    end
  end

  @spec do_break(integer(), Inventory.t(), [non_neg_integer()]) ::
          {:ok, Inventory.t(), [non_neg_integer()]} | {:error, reason()}
  defp do_break(char_id, inventory, indices) do
    carried_ammo = Inventory.with_carried_ammo(inventory, indices) -- indices

    result =
      Persistence.transaction(fn ->
        with {:ok, broken} <- Enum.reduce_while(indices, {:ok, inventory}, &break_row/2),
             do: InventoryOps.unequip_many(char_id, broken, carried_ammo)
      end)

    with {:ok, persisted} <- result, do: {:ok, persisted, indices}
  end

  @spec break_row(non_neg_integer(), {:ok, Inventory.t()}) ::
          {:cont, {:ok, Inventory.t()}} | {:halt, {:error, term()}}
  defp break_row(index, {:ok, inventory}) do
    case Persistence.update_item(inventory[index], %{attribute: 1, equip: 0}) do
      {:ok, broken} -> {:cont, {:ok, PlayerState.put_item(inventory, index, broken)}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  @spec clear_broken(PlayerState.t(), non_neg_integer(), InventoryItem.t()) ::
          {:ok, PlayerState.t()} | {:error, term()}
  defp clear_broken(state, index, item) do
    result =
      Persistence.transaction(fn ->
        Persistence.update_item(item, %{attribute: 0})
      end)

    case result do
      {:ok, repaired_row} ->
        {:ok, %{state | inventory: PlayerState.put_item(state.inventory, index, repaired_row)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec do_repair_all(PlayerState.t(), [{non_neg_integer(), InventoryItem.t()}]) ::
          {:ok, PlayerState.t()} | {:error, term()}
  defp do_repair_all(state, broken_rows) do
    result =
      Persistence.transaction(fn ->
        Enum.reduce_while(broken_rows, {:ok, state.inventory}, &repair_row/2)
      end)

    case result do
      {:ok, inventory} -> {:ok, %{state | inventory: inventory}}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec repair_row({non_neg_integer(), InventoryItem.t()}, {:ok, Inventory.t()}) ::
          {:cont, {:ok, Inventory.t()}} | {:halt, {:error, term()}}
  defp repair_row({index, item}, {:ok, inventory}) do
    case Persistence.update_item(item, %{attribute: 0}) do
      {:ok, repaired_row} -> {:cont, {:ok, PlayerState.put_item(inventory, index, repaired_row)}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end
end
