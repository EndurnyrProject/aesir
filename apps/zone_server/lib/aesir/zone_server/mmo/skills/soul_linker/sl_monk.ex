defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlMonk do
  @moduledoc "Links a Monk."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:monk),
    name: :sl_monk,
    display_name: "Spirit of the Monk"
end
