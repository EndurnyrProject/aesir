defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarBless do
  @moduledoc "Blessing of the Stars increases shared experience on eligible kills."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 440,
    name: :sg_star_bless,
    hit: :normal,
    display_name: "Blessing of the Stars",
    max_level: 5,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
