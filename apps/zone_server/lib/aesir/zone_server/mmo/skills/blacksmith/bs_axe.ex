defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAxe do
  @moduledoc """
  Smith Axe (BS_AXE). Forges axes from the production list the hammers and the Mini
  Furnace open, each level unlocking the next weapon tier.

  The skill is never cast (it declares no target type): its level gates the
  recipes and raises the success chance.

  Renewal and pre-renewal agree.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 101,
    name: :bs_axe,
    hit: :normal,
    display_name: "Smith Axe",
    max_level: 3,
    target_type: :passive,
    damage_type: :damage
end
