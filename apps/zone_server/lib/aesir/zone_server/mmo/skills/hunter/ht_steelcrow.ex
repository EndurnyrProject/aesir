defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtSteelcrow do
  @moduledoc """
  Steel Crow (HT_STEELCROW).

  Passive damage input for Falcon attacks. Learning it does not grant direct
  stat bonuses.

  Renewal: +6 Blitz Beat damage per level. Pre-renewal: +3 per level (doubled inside the classic formula).
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 128,
    name: :ht_steelcrow,
    hit: :normal,
    display_name: "Steel Crow",
    max_level: 10,
    target_type: :passive,
    damage_kind: :misc,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
