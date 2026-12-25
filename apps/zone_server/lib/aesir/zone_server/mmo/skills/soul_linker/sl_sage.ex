defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSage do
  @moduledoc "Links a Sage."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:sage),
    name: :sl_sage,
    display_name: "Spirit of the Sage"
end
