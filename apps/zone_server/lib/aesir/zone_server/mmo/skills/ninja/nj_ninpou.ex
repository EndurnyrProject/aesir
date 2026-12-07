defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjNinpou do
  @moduledoc """
  Spirit of the Blade adds SP to each skill regeneration tick in both modes.
  It stacks with Increase SP Recovery but does not affect item healing.
  """
  alias Aesir.ZoneServer.Mmo.Skill.Passive

  use Aesir.ZoneServer.Mmo.Skill,
    id: 533,
    name: :nj_ninpou,
    hit: :normal,
    display_name: "Spirit of the Blade",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage,
    sp_cost: [renewal: [], pre_renewal: [10]]

  @behaviour Passive

  @impl Passive
  def regen_contribution(level, %{max_sp: max_sp}) do
    %{skill_sp_regen: 3 * level + div(level * max_sp, 500)}
  end
end
