defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlBlacksmith do
  @moduledoc "Links a Blacksmith."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:blacksmith),
    name: :sl_blacksmith,
    display_name: "Spirit of the Blacksmith"
end
