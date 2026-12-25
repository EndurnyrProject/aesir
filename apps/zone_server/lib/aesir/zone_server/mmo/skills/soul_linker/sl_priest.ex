defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlPriest do
  @moduledoc "Links a Priest."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:priest),
    name: :sl_priest,
    display_name: "Spirit of the Priest"
end
