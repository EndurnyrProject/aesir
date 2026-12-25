defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlRogue do
  @moduledoc "Links a Rogue."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:rogue),
    name: :sl_rogue,
    display_name: "Spirit of the Rogue"
end
