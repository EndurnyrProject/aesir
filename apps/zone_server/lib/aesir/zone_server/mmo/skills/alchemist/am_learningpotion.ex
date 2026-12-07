defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmLearningpotion do
  @moduledoc """
  Learning Potion (AM_LEARNINGPOTION). Increases potion effectiveness and
  pharmacy success rates through consumers that read its learned level.

  Both modes raise potion recovery 5 percent per level and brewing success by
  0.5 percent per level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 227,
    name: :am_learningpotion,
    hit: :normal,
    display_name: "Learning Potion",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage
end
