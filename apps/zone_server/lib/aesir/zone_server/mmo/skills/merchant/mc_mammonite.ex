defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McMammonite do
  @moduledoc """
  Mammonite (MC_MAMMONITE). A single-target physical strike paid for in zeny
  and SP. It deals 100% base weapon damage plus 50% per skill level and cannot
  critically hit.

  Renewal and pre-renewal agree: 100% plus 50% per level weapon damage with the weapon's element, no critical, one cell of reach, 5 SP, and 100 zeny per level; Unfair Trick cuts the zeny by 20% in renewal and 10% in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 42,
    name: :mc_mammonite,
    requires: [],
    display_name: "Mammonite",
    max_level: 10,
    target_type: :target_enemy,
    shows_own_effect: true,
    damage_type: :damage,
    range: 1,
    sp_cost: [5, 5, 5, 5, 5, 5, 5, 5, 5, 5],
    zeny_cost: [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition) do
    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 + 50 * level,
      skip_crit: true,
      skip_range: true
    ]

    case Combat.execute_skill_attack(caster, target_id, opts) do
      :ok ->
        {:ok, caster}

      {:error, _reason} = error ->
        error
    end
  end
end
