defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoDodge do
  @moduledoc """
  Dodge (MO_DODGE). Grants FLEE while learned.

  Both modes grant floor(1.5 times level) FLEE.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 265,
    name: :mo_dodge,
    hit: :normal,
    display_name: "Dodge",
    max_level: 10,
    target_type: :passive,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas

  @behaviour Passive

  @impl Passive
  def flee_bonus(level, _ctx), do: Formulas.dodge_flee_bonus(level)
end
