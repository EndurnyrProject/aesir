defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlWizard do
  @moduledoc "Links a Wizard."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:wizard),
    name: :sl_wizard,
    display_name: "Spirit of the Wizard"
end
