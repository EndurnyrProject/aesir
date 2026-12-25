defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlBarddancer do
  @moduledoc "Links a Bard or Dancer."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:bard_dancer),
    name: :sl_barddancer,
    display_name: "Spirit of the Artist"
end
