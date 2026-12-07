defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgCompulsion do
  @moduledoc """
  Both modes grant a 5 plus 4 per level percent shop discount.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 224,
    name: :rg_compulsion,
    hit: :normal,
    display_name: "Haggle",
    max_level: 5,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @impl Passive
  def shop_discount_pct(level, _ctx), do: 5 + 4 * level
end
