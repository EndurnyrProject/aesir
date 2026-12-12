defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfPickstone do
  @moduledoc """
  Find Stone (TF_PICKSTONE). Produces 1 Stone (item id 7049).

  self-targeted, no damage, SP 2, fixed cast 500ms.

  Renewal: 2 SP and a 0.5 s fixed cast. Pre-renewal: 3 SP and a 0.5 s variable cast. Both grant one Stone.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 151,
    name: :tf_pickstone,
    shows_own_effect: true,
    display_name: "Find Stone",
    max_level: 1,
    target_type: :self,
    sp_cost: [renewal: [2], pre_renewal: [3]],
    cast_time: [renewal: [], pre_renewal: [500]],
    fixed_cast_time: [renewal: [500], pre_renewal: []],
    require_recovered_weight: true,
    quest_skill: true,
    quest_owner_job: :thief,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @stone_id 7049

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, :self, level, definition) do
    Effect.show(caster, :self, level, definition)

    with {:ok, item_def} <- ItemManagement.get_item_by_id(@stone_id),
         {:ok, persisted, change} <-
           InventoryOps.add(caster.character_id, caster.inventory, caster.stats, item_def, 1) do
      updated =
        caster
        |> Map.put(:inventory, persisted)
        |> Map.update!(:pending_inventory_notify, &(&1 ++ [change]))

      {:ok, updated}
    else
      # The reference reports the failed add and still completes the cast.
      {:error, reason} ->
        {:ok, InventoryManager.stage_add_failure(caster, reason)}
    end
  end
end
