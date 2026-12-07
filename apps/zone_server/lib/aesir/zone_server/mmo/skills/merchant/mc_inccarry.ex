defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McInccarry do
  @moduledoc """
  Enlarge Weight Limit (MC_INCCARRY). Grants `+2000 * skill level` max weight.

  Renewal and pre-renewal agree: +2000 carry weight per level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 36,
    name: :mc_inccarry,
    hit: :normal,
    display_name: "Enlarge Weight Limit",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @impl Passive
  def max_weight_bonus(level, _ctx), do: 2000 * level
end
