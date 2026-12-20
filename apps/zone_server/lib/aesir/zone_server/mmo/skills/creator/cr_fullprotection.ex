defmodule Aesir.ZoneServer.Mmo.Skills.Creator.CrFullprotection do
  @moduledoc """
  Full Protection (CR_FULLPROTECTION).

  Coats every piece a player target wears (weapon, shield, armor, head top, with
  the Chemical Protection hand rules) for 2 minutes per level, starting each
  piece's Chemical Protection status. A target wearing none of them, or a target
  that is not a player, makes a player's cast fail with the Coating Bottle
  spared and the SP spent. Other casters show success even if nothing is coated.

  Renewal: a 1 s fixed cast and a 0.5 s delay. Pre-renewal: a 2 s cast. Players
  pay 40 SP and one Coating Bottle in both modes.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 479,
    name: :cr_fullprotection,
    requires: [],
    display_name: "Full Protection",
    max_level: 5,
    target_type: :target_ally,
    range: 1,
    sp_cost: List.duplicate(40, 5),
    item_cost: [%{id: 7139, amount: 1}],
    duration: [120_000, 240_000, 360_000, 480_000, 600_000],
    cast_time: [renewal: [], pre_renewal: List.duplicate(2_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(500, 5), pre_renewal: []]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.ChemicalProtection
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @statuses %{
    weapon: :sc_cp_weapon,
    shield: :sc_cp_shield,
    armor: :sc_cp_armor,
    head_top: :sc_cp_helm
  }

  @impl Active
  def cast(caster, target, level, definition) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    slots = if target_type == :player, do: ChemicalProtection.worn_slots(target_id), else: []

    if source_type == :player and slots == [] do
      {:failed, caster, :invalid_target, :spare_items}
    else
      duration = Definition.table_at_level(definition.duration, level)

      Enum.each(slots, fn slot ->
        StatusInterpreter.apply_status(target_type, target_id, Map.fetch!(@statuses, slot),
          val1: level,
          caster_id: caster_id,
          source_type: source_type,
          duration: duration
        )
      end)

      Effect.show(caster, {:unit, {target_type, target_id}}, level, definition)
      {:ok, caster}
    end
  end

  @impl Active
  def cast_at_skill_unit(caster, {:unit, id}, level, definition),
    do: cast(caster, {:unit, {:skill_unit, id}}, level, definition)
end
