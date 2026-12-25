defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlAlchemist do
  @moduledoc "Links an Alchemist."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:alchemist),
    name: :sl_alchemist,
    display_name: "Spirit of the Alchemist"
end
