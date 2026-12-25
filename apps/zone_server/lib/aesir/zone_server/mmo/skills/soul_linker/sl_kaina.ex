defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaina do
  @moduledoc """
  Kaina adds 30 max SP per level before equipment and status percentages.
  It also improves Happy Break recovery while resting, and from base level 70
  cuts the SP of Estin, Estun and Esma (`Skill.EsSpell.cost/3`), in both game
  modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 466,
    name: :sl_kaina,
    hit: :normal,
    display_name: "Kaina",
    max_level: 7,
    target_type: :passive,
    damage_kind: :magic,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive

  @impl Passive
  def max_sp_bonus(level, _ctx), do: 30 * level
end
