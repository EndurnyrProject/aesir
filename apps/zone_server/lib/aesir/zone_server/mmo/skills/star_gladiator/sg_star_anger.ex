defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarAnger do
  @moduledoc "Anger of the Stars increases weapon damage against designated classes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 437,
    name: :sg_star_anger,
    hit: :normal,
    display_name: "Anger of the Stars",
    max_level: 3,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
