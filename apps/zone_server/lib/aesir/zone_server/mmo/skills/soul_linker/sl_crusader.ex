defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlCrusader do
  @moduledoc "Links a Crusader."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:crusader),
    name: :sl_crusader,
    display_name: "Spirit of the Crusader"
end
