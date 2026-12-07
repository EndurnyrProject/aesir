defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsUnfairlytrick do
  @moduledoc """
  Unfair Trick (BS_UNFAIRLYTRICK). Reduces Mammonite's zeny cost in both modes
  and Cart Termination's in Renewal only. Other zeny costs are unaffected.

  Renewal: 20% off eligible costs. Pre-renewal: 10% off Mammonite only.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 1012,
    name: :bs_unfairlytrick,
    hit: :normal,
    display_name: "Unfair Trick",
    max_level: 1,
    target_type: :passive,
    quest_skill: true,
    quest_owner_job: :blacksmith,
    damage_type: :damage

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @impl Passive
  def zeny_cost_reduction(_level, _ctx) do
    case GameMode.mode() do
      :renewal -> 20
      :pre_renewal -> 10
    end
  end
end
