defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSke do
  @moduledoc "Raises a monster's attack and cuts its defenses for ten seconds per level. An accepted cast opens Esma Ready."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 471,
    name: :sl_ske,
    requires: [],
    status: :sc_ske,
    display_name: "Eske",
    max_level: 3,
    target_type: :target_enemy,
    damage_kind: :magic,
    range: 9,
    sp_cost: [renewal: [45, 30, 15], pre_renewal: [55, 35, 15]],
    duration: [10_000, 20_000, 30_000],
    cast_time: [renewal: [2_400, 1_600, 800], pre_renewal: [3_000, 2_000, 1_000]],
    fixed_cast_time: [renewal: [600, 400, 200], pre_renewal: []],
    after_cast_delay: List.duplicate(500, 3)

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell
  alias Aesir.ZoneServer.Mmo.Skill.SpiritLink

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    with {:ok, caster} <- EsSpell.cast_status(caster, target, level, definition) do
      SpiritLink.grant_esma_ready(caster, level)
      {:ok, caster}
    end
  end
end
