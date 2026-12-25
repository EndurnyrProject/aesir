defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKnight do
  @moduledoc "Links a Knight."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:knight),
    name: :sl_knight,
    display_name: "Spirit of the Knight"
end
