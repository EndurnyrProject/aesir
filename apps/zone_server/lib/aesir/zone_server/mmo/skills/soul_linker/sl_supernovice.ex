defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSupernovice do
  @moduledoc "Links a Super Novice."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:super_novice),
    name: :sl_supernovice,
    display_name: "Spirit of the Supernovice"
end
