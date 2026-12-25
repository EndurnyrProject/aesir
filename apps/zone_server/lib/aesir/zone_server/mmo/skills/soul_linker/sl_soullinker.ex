defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSoullinker do
  @moduledoc "Links a Soul Linker."

  alias Aesir.ZoneServer.Mmo.SoulLink

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:soul_linker),
    name: :sl_soullinker,
    display_name: "Spirit of the Soul Linker"
end
