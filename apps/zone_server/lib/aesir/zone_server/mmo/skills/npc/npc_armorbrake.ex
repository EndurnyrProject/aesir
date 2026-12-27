defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcArmorbrake do
  @moduledoc """
  Break Armor strikes once for 100% weapon damage. A surviving hit makes a
  separate armor break attempt at 1.5% per level before protection.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 344,
    name: :npc_armorbrake,
    display_name: "Break armor",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :weapon,
    range: -2,
    status: :sc_brokenarmor

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Skill.Active

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, _} = target, level, definition) do
    ref = Active.target_unit_ref(caster, target)

    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100,
      skip_crit: true,
      skip_range: true,
      notify_on_survive: {self(), __MODULE__, {ref, level}}
    ]

    with :ok <- Combat.execute_skill_attack(caster, ref, opts), do: {:ok, caster}
  end

  @impl Active
  def deferred({target, level}, caster) do
    EquipProcDispatch.break_armor(Active.target_unit_ref(caster, :self), target, 150 * level)
  end
end
