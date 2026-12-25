defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicaccel do
  @moduledoc """
  Sonic Acceleration (AS_SONICACCEL). The Assassin quest passive that sharpens Sonic
  Blow.

  Renewal: Sonic Blow's hit rate grows by 90% of itself and its damage after
  defense by 90%. Pre-renewal: its hit rate grows by half and its damage ratio by
  a tenth.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 1003,
    name: :as_sonicaccel,
    hit: :normal,
    display_name: "Sonic Acceleration",
    max_level: 1,
    target_type: :passive,
    quest_skill: true,
    quest_owner_job: :assassin,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
