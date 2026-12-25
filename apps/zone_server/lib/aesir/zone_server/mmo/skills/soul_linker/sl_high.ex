defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlHigh do
  @moduledoc "Links an eligible High first-job character below base level 70."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:rebirth),
    name: :sl_high,
    display_name: "Spirit of Rebirth",
    no_target_self: false
end
