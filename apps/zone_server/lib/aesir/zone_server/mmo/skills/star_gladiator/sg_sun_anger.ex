defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgSunAnger do
  @moduledoc "Anger of the Sun increases weapon damage against designated classes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 435,
    name: :sg_sun_anger,
    hit: :normal,
    display_name: "Anger of the Sun",
    max_level: 3,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
