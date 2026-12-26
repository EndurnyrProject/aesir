defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgMoonBless do
  @moduledoc "Blessing of the Moon increases shared experience on eligible kills."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 439,
    name: :sg_moon_bless,
    hit: :normal,
    display_name: "Blessing of the Moon",
    max_level: 5,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
