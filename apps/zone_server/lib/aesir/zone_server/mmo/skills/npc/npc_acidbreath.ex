defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcAcidbreath do
  @moduledoc """
  Acid Breath deals 100% weapon damage per level in a poison lane with double
  accuracy. If the lane deals no damage, the primary gets a direct attack.
  Surviving hits have a 70% chance to poison for 18 seconds in renewal or
  60 seconds in pre-renewal, before resistance.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 657,
    name: :npc_acidbreath,
    display_name: "Acid Breath",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :poison,
    range: 6,
    splash_radius: 3,
    active_instance: 14,
    duration2: [renewal: [18_000], pre_renewal: [60_000]],
    status: :sc_poison

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    ref = Active.target_unit_ref(caster, target)

    attack = [
      skill_id: definition.id,
      skill_level: level,
      element: definition.element,
      skill_ratio: 100 * level,
      hit_rate_bonus_pct: 100,
      skip_crit: true
    ]

    lane = [
      length: definition.active_instance,
      width: definition.splash_radius,
      target_skill_units: true,
      hits_ice_wall: true,
      delivery: :area,
      splash_recipient: false,
      notify_on_survive: {self(), __MODULE__, level}
    ]

    case Combat.execute_line_attack(caster, ref, attack ++ lane) do
      [] ->
        direct = [skip_range: true, notify_on_survive: {self(), __MODULE__, {level, ref}}]
        with :ok <- Combat.execute_skill_attack(caster, ref, attack ++ direct), do: {:ok, caster}

      _damaged ->
        {:ok, caster}
    end
  end

  @impl Active
  def deferred({level, {type, id}}, caster) do
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    definition = definition()

    Interpreter.apply_status(type, id, definition.status,
      val1: level,
      caster_id: source_id,
      source_type: source_type,
      success_rate: 70,
      duration: Definition.duration2_at_level(definition, level)
    )

    :ok
  end
end
