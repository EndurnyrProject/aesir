defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcPetrifyattack do
  @moduledoc """
  Petrify Attack strikes once for 100% weapon damage in the weapon's element
  with a 20% hit-rate bonus. A surviving target risks petrification at a base
  chance of 20% per level. The 100 ms wait is part of the total duration:
  17 seconds in renewal, 20 seconds in pre-renewal, before resistance.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 180,
    name: :npc_petrifyattack,
    display_name: "Petrify Attack",
    max_level: 5,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :weapon,
    range: -7,
    is_npc: true,
    status: :sc_stonewait,
    duration: [100],
    duration2: [renewal: [17_000], pre_renewal: [20_000]]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target} = unit, level, definition) do
    ref = Active.target_unit_ref(caster, unit)

    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100,
      skip_crit: true,
      skip_range: true,
      hit_rate_bonus_pct: 20,
      notify_on_survive: {self(), __MODULE__, {ref, level}}
    ]

    with :ok <- Combat.execute_skill_attack(caster, target, opts), do: {:ok, caster}
  end

  @impl Active
  def deferred({{type, id}, level}, caster) do
    {source_type, caster_id} = Active.target_unit_ref(caster, :self)
    definition = definition()

    StatusInterpreter.apply_status(type, id, definition.status,
      val1: level,
      val2: caster_id,
      caster_id: caster_id,
      source_type: source_type,
      success_rate: 20 * level,
      duration: Definition.duration2_at_level(definition, level),
      state: %{delay: Definition.table_at_level(definition.duration, level)}
    )

    :ok
  end
end
