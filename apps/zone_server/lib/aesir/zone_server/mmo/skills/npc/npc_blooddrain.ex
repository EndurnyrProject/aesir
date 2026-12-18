defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcBlooddrain do
  @moduledoc """
  Sucking Blood strikes once for 100% weapon damage per level in the Shadow
  element, ignoring flee. In both modes the caster shows and recovers the
  positive damage reported at cast end, even on a killing blow. The number
  shown is independent of the HP actually recovered.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 199,
    name: :npc_blooddrain,
    display_name: "Sucking Blood",
    max_level: 1,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :shadow,
    ignore_flee: true,
    range: -7,
    is_npc: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Effect

  @behaviour Active

  @heal_skill_id 28

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 * level,
      element: definition.element,
      ignore_flee: definition.ignore_flee,
      skip_crit: true,
      skip_range: true,
      report_hit: true
    ]

    with {:ok, %{damage: damage}} <- Combat.execute_skill_attack(caster, target, opts) do
      {:ok, drain(caster, damage)}
    end
  end

  defp drain(caster, damage) when damage > 0 do
    {type, id} = ref = Active.target_unit_ref(caster, :self)
    Effect.show_as(0, ref, @heal_skill_id, damage)

    if DamageApplication.heal_refused?(type, id),
      do: caster,
      else: Caster.set_hp(caster, DelayedHit.hp(caster) + damage)
  end

  defp drain(caster, _damage), do: caster
end
