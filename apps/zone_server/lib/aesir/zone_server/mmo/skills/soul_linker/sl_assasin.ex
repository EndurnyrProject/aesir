defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlAssasin do
  @moduledoc "Links an Assassin."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:assassin),
    name: :sl_assasin,
    display_name: "Spirit of the Assasin"
end
