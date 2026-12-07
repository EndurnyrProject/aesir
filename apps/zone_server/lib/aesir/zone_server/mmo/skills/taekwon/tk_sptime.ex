defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkSptime do
  @moduledoc """
  Happy Break (TK_SPTIME) recovers `3 * level + level * max_sp / 500` SP every
  10 seconds of sitting, in both game modes, while the player holds the
  TaeKwon rest: it sat down beside another seated player who knows Peaceful or
  Happy Break (`SitHandler`). Kaina (SL_KAINA) raises that amount by
  `30 + 10 * its level` percent.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 423,
    name: :tk_sptime,
    hit: :normal,
    display_name: "Happy Break",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage,
    splash_radius: 1,
    duration: List.duplicate(1_800_000, 10),
    status: :sc_earthscroll

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @kaina 466

  @impl Passive
  def regen_contribution(level, %{taekwon_rest?: true, max_sp: max_sp} = ctx) do
    amount = 3 * level + div(level * max_sp, 500)

    amount =
      case Map.get(ctx.learned_skills, @kaina, 0) do
        0 -> amount
        kaina -> amount + div((30 + 10 * kaina) * amount, 100)
      end

    %{sitting_sp_regen: amount}
  end

  def regen_contribution(_level, _ctx), do: %{}
end
