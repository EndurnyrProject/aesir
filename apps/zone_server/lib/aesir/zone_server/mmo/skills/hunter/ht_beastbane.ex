defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtBeastbane do
  @moduledoc """
  Beast Bane (HT_BEASTBANE).

  Passive that adds flat physical ATK against Brute, Insect and Doram targets. The
  combatant's learned level drives the physical weapon damage pipeline.

  Renewal and pre-renewal agree: +4 ATK per level against brute and insect targets (plus STR under the Hunter spirit).
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 126,
    name: :ht_beastbane,
    hit: :normal,
    display_name: "Beast Bane",
    max_level: 10,
    target_type: :passive,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
