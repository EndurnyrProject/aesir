defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgSunBless do
  @moduledoc "Blessing of the Sun increases shared experience on eligible kills."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 438,
    name: :sg_sun_bless,
    hit: :normal,
    display_name: "Blessing of the Sun",
    max_level: 5,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
