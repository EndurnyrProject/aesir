defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjTobidougu do
  @moduledoc """
  Shuriken Training adds three ATK per level to a player's Throw Shuriken in
  both modes: renewal as mastery ATK before the skill ratio, pre-renewal in the
  flat ATK the throw adds after the attribute step. It has no other effect.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 522,
    name: :nj_tobidougu,
    hit: :normal,
    display_name: "Shuriken Training",
    max_level: 10,
    target_type: :passive,
    damage_kind: :weapon,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
