defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkHptime do
  @moduledoc """
  Peaceful Break (TK_HPTIME) recovers `30 * level + level * max_hp / 500` HP
  every 10 seconds of sitting, in both game modes, while the player holds the
  TaeKwon rest: it sat down beside another seated player who knows Peaceful or
  Happy Break (`SitHandler`).
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 422,
    name: :tk_hptime,
    hit: :normal,
    display_name: "Peaceful Break",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage,
    splash_radius: 1

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @impl Passive
  def regen_contribution(level, %{taekwon_rest?: true, max_hp: max_hp}),
    do: %{sitting_hp_regen: 30 * level + div(level * max_hp, 500)}

  def regen_contribution(_level, _ctx), do: %{}
end
