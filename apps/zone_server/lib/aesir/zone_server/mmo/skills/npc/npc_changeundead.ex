defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcChangeundead do
  @moduledoc """
  Undead Attribute Change makes an undead weapon strike with 20% extra accuracy.
  Surviving targets have a 10% chance per level to become undead for a minute.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 348,
    name: :npc_changeundead,
    display_name: "Undead Attribute Change",
    max_level: 5,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: -2,
    element: :undead,
    duration2: [60_000],
    status: :sc_changeundead

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, _} = target, level, definition) do
    ref = Active.target_unit_ref(caster, target)
    payload = {:ailment, ref, definition, level, 10 * level}

    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100,
      element: definition.element,
      skip_crit: true,
      skip_range: true,
      hit_rate_bonus_pct: 20,
      notify_on_survive: {self(), StatusStrike, payload}
    ]

    with :ok <- Combat.execute_skill_attack(caster, ref, opts), do: {:ok, caster}
  end
end
