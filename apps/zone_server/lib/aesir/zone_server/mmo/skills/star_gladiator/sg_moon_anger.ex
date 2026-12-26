defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgMoonAnger do
  @moduledoc "Anger of the Moon increases weapon damage against designated classes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 436,
    name: :sg_moon_anger,
    hit: :normal,
    display_name: "Anger of the Moon",
    max_level: 3,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
