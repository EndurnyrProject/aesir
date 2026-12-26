defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgKnowledge do
  @moduledoc "Logging in on a designated map increases carrying capacity."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 443,
    name: :sg_knowledge,
    hit: :normal,
    display_name: "Knowledge of the Sun Moon and Stars",
    max_level: 10,
    target_type: :passive,
    damage_type: :damage

  @behaviour Aesir.ZoneServer.Mmo.Skill.Passive
end
