defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlStar do
  @moduledoc "Links a Star Gladiator. Its renewal cast is 800 ms variable and 200 ms fixed."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:star_gladiator),
    name: :sl_star,
    display_name: "Spirit of the Star Gladiator",
    cast_time: [renewal: List.duplicate(800, 5), pre_renewal: List.duplicate(1_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(200, 5), pre_renewal: []]
end
