defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtRemovetrap do
  @moduledoc """
  Remove Trap (HT_REMOVETRAP). Picks up a placed trap.

  Renewal and pre-renewal agree: picks up a trap within 2 cells for 5 SP, returning the trap item.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 124,
    name: :ht_removetrap,
    shows_own_effect: true,
    effect_source: :caster,
    display_name: "Remove Trap",
    max_level: 1,
    target_type: :ground,
    target_trap: true,
    skill_unit_target: true,
    damage_type: :no_damage,
    range: 2,
    sp_cost: [5],
    damage_kind: :misc

  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Traps
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec validate(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(_caster, :self, _level, _definition), do: :ok
  def validate(_caster, {:unit, _unit}, _level, _definition), do: :ok
  def validate(_caster, {:ground, _x, _y}, _level, _definition), do: :ok

  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @doc """
  It removes the aimed trap. Its caster, like any other unit that is no trap,
  fails the cast with no effect.
  """
  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, :self, _level, _definition), do: {:failed, caster, :not_found}

  def cast(caster, {:unit, unit}, level, definition) do
    owner = {:player, caster.character_id}
    remove(caster, owner, Traps.aim_unit(unit, {:reclaim, owner}), level, definition)
  end

  def cast(caster, {:ground, x, y}, level, definition) do
    owner = {:player, caster.character_id}
    remove(caster, owner, Traps.aim(caster.map_name, x, y, {:reclaim, owner}), level, definition)
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  defp remove(caster, owner, {:ok, trap}, level, definition) do
    show(caster, trap, level, definition)
    reclaim(caster, owner, trap)
  end

  defp remove(caster, _owner, {:error, reason, _unit}, _level, _definition),
    do: {:failed, caster, reason}

  defp remove(caster, _owner, {:error, reason}, _level, _definition),
    do: {:failed, caster, reason}

  defp show(_caster, %{cell_id: nil}, _level, _definition), do: :ok

  defp show(caster, %{cell_id: cell_id}, level, definition),
    do: Effect.show(caster, {:unit, {:skill_unit, cell_id}}, level, definition)

  defp reclaim(caster, owner, %{group_id: group_id}) do
    case Manager.reclaim_trap_group(owner, group_id) do
      {:ok, %{item_id: nil}} ->
        {:ok, caster}

      {:ok, %{item_id: item_id}} ->
        return_item(caster, item_id)

      {:error, reason} ->
        {:failed, caster, reason}
    end
  end

  # The reference removes the trap before adding the item and reports a failed
  # add without undoing the removal, so an item that does not fit is still a
  # completed cast.
  defp return_item(caster, item_id) do
    with {:ok, item_def} <- ItemManagement.get_item_by_id(item_id),
         {:ok, persisted, change} <-
           InventoryOps.add(caster.character_id, caster.inventory, caster.stats, item_def, 1) do
      {:ok,
       caster
       |> Map.put(:inventory, persisted)
       |> Map.update!(:pending_inventory_notify, &(&1 ++ [change]))}
    else
      {:error, reason} ->
        {:ok, InventoryManager.stage_add_failure(caster, reason)}
    end
  end
end
