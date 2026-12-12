defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHyousyouraku do
  @moduledoc """
  Ice Meteor (NJ_HYOUSYOURAKU) places a short-lived 7×7 water field around the
  caster. It hits each enemy on its cells once for `100 + 50 * level` percent
  magic damage. Already-frozen enemies are skipped; a damaging hit on a
  survivor tries to freeze it at `10 + 10 * level` percent for five seconds
  per level, subject to ordinary Freeze resistance.

  The field lasts 100 ms, and a pass at or after its expiry does not strike.
  Completing the cast spends one Ice Stone even if no cell can be placed.
  Renewal casts in 1.7 to 2.5 seconds plus 0.8 fixed, with a 0.5 second delay
  and 0.3 second cooldown. Pre-renewal casts in 2 to 4 seconds with a 2 second
  delay and no cooldown.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 539,
    name: :nj_hyousyouraku,
    shows_own_effect: true,
    effect_source: :none,
    display_name: "Ice Meteor",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :damage,
    damage_kind: :magic,
    element: :water,
    dummy_unit: true,
    hit_interval: 1_000,
    unit_duration: List.duplicate(100, 5),
    duration2: [5_000, 10_000, 15_000, 20_000, 25_000],
    sp_cost: [40, 45, 50, 55, 60],
    item_cost: [%{id: 7522, amount: 1}],
    cast_time: [
      renewal: [1700, 1900, 2100, 2300, 2500],
      pre_renewal: [2000, 2500, 3000, 3500, 4000]
    ],
    fixed_cast_time: [renewal: List.duplicate(800, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(500, 5), pre_renewal: List.duplicate(2_000, 5)],
    cooldown: [renewal: List.duplicate(300, 5), pre_renewal: []],
    status: :sc_freeze

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active
  @behaviour Ground

  @impl Active
  def cast(caster, _target, level, definition) do
    case Unit.place(caster, definition.name, level, {caster.x, caster.y}) do
      {:ok, _group} -> {:ok, caster}
      {:error, reason} -> if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @impl Ground
  def on_place(%Group{center: {x, y}, level: level}) do
    definition = definition()
    cells = for dy <- -3..3, dx <- -3..3, do: {x + dx, y + dy}

    {:ok,
     %{
       cells: cells,
       state: %{},
       interval: definition.hit_interval,
       duration: Definition.level_value(definition.unit_duration, level),
       unit_range: 0,
       path_check: true,
       lifecycle_policy: %LifecyclePolicy{on_caster_death: :skip_action}
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case Combat.resolve_combatant(group.caster_type, group.caster_id) do
      {:ok, caster} -> SplashTargets.eligible(refs, caster)
      {:error, _reason} -> []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{level: level} = group, _cell, {unit_type, unit_id}, _now) do
    with {:ok, caster} <- Combat.resolve_combatant(group.caster_type, group.caster_id) do
      Combat.apply_skill_unit_damage(
        caster,
        unit_type,
        unit_id,
        group.skill_id,
        level,
        :water,
        100 + 50 * level,
        additional_effect: freeze(level)
      )
    end

    {:ok, group}
  end

  defp freeze(level) do
    duration = Definition.duration2_at_level(definition(), level)

    fn source, {unit_type, unit_id} ->
      StatusInterpreter.apply_status(unit_type, unit_id, :sc_freeze,
        val1: level,
        duration: duration,
        success_rate: 10 + 10 * level,
        caster_id: source.unit_id,
        source_type: source.unit_type
      )
    end
  end
end
