defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlHunter do
  @moduledoc "Links a Hunter."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:hunter),
    name: :sl_hunter,
    display_name: "Spirit of the Hunter"
end
