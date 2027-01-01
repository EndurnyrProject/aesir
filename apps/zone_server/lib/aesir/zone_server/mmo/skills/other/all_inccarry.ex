defmodule Aesir.ZoneServer.Mmo.Skills.Other.AllInccarry do
  @moduledoc """
  Gym Pass training permanently increases carrying capacity for any job.

  In both modes `Weight.max_weight/1` adds 2,000 weight units per level after
  Knowledge, separately from the Merchant's Enlarge Weight Limit.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 681,
    name: :all_inccarry,
    display_name: "Increase Weight Limit R",
    max_level: 10,
    hit: :normal,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage,
    quest_skill: true,
    quest_owner_job: :all
end
