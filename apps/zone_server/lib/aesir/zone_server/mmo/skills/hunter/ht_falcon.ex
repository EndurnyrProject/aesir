defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtFalcon do
  @moduledoc """
  Falconry Mastery (HT_FALCON).

  Passive permission to equip a Falcon. Learning it does not equip a Falcon or
  grant stat bonuses.

  Renewal and pre-renewal agree: allows renting a falcon.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 127,
    name: :ht_falcon,
    hit: :normal,
    display_name: "Falconry Mastery",
    max_level: 1,
    target_type: :passive,
    damage_kind: :misc,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
