defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkTurnkick do
  @moduledoc """
  Roundhouse Kick strikes one enemy in three equal divisions without pushing it.

  When that hit deals damage, every other enemy monster within one cell of the
  target takes no damage: it is pushed two cells away from the caster, rolls a
  200% stun (4.5 s in renewal, 5 s in pre-renewal, before resistance) and is
  held by No Action for 2 s. A push refused on siege ground keeps the riders.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 417,
    name: :tk_turnkick,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Roundhouse Kick",
    requires: [],
    max_level: 7,
    target_type: :target_enemy,
    no_target_self: true,
    damage_type: :damage,
    damage_splash: true,
    range: -2,
    element: :weapon,
    hit_count: -3,
    splash_radius: 1,
    knockback: 2,
    duration: [renewal: [4_500], pre_renewal: [5_000]],
    duration2: [2_000],
    sp_cost: [14, 12, 10, 8, 6, 4, 2]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastEnd
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @stun_rate 200

  @impl Active
  def begin_attempt(caster, _target, _level, definition),
    do: TaekwonCombo.kick_attempt(caster, definition.id)

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with {:ok, primary} <- Combat.resolve_combatant(target),
         {:ok, %{damage: damage}} <-
           Combat.execute_skill_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 190 + 30 * level,
             hit_divisions: Definition.hit_count_at_level(definition, level),
             skip_range: true,
             late_atk_bonus: Running.kick_atk(caster),
             skip_crit: true,
             equipment_blow: false,
             report_hit: true
           ) do
      if damage > 0, do: splash(caster, primary, level, definition)
      {:ok, caster}
    end
  end

  # Only monsters are reached. Every one gets the splash's cast-end tail, the
  # struck target included; only the others are pushed and held.
  defp splash(caster, primary, level, definition) do
    attacker = caster.__struct__.to_combatant(caster)
    radius = Definition.splash_radius_at_level(definition, level)

    attacker.map_name
    |> Combat.splash_targets(primary.position, radius, attacker)
    |> Enum.each(&reach(&1, caster, attacker, primary, radius, level, definition))
  end

  # A monster is reached from one registry snapshot, alive and still inside the
  # square it was selected from, and its push is stamped with that snapshot.
  defp reach({:mob, id} = target_ref, caster, attacker, primary, radius, level, definition) do
    with {:ok, {_module, %MobState{} = mob, _pid}} <- UnitRegistry.get_unit(:mob, id),
         true <- Unit.living?(mob) and in_square?(mob, primary, radius) do
      if target_ref != {primary.unit_type, primary.unit_id},
        do: push(attacker, mob, level, definition)

      notify_skill_used(caster, definition, target_ref)
    end
  end

  defp reach(_target_ref, _caster, _attacker, _primary, _radius, _level, _definition), do: :ok

  defp in_square?(%MobState{map_name: map, x: x, y: y}, %{map_name: map, position: {cx, cy}}, r),
    do: max(abs(x - cx), abs(y - cy)) <= r

  defp in_square?(_mob, _primary, _radius), do: false

  # The monster's own session lands the push from the cell it stands on and
  # takes the riders in the same step. The request carries the snapshot's
  # stamp, so a monster that teleported since drops both.
  defp push(attacker, %MobState{instance_id: id} = mob, level, definition) do
    Knockback.request_blow(:mob, id, attacker.position, definition.knockback,
      source_boss?: attacker.class == :boss,
      stamp: {mob.map_name, mob.deferred_epoch},
      then: {__MODULE__, {attacker, level}}
    )
  end

  @doc """
  The riders of a pushed monster, run by its own session right after it
  settled the push, whether it moved or not: the attacker's misc-flagged
  additional effects, the stun roll, Spined Body and No Action.
  """
  @impl Active
  def deferred({attacker, level}, %MobState{} = mob) do
    if Unit.living?(mob), do: hold(attacker, mob.instance_id, level, definition())
    :ok
  end

  def deferred(_payload, _unit), do: :ok

  defp hold(attacker, id, level, definition) do
    source = [caster_id: attacker.unit_id, source_type: attacker.unit_type]

    OnHitEffects.direct(attacker, {:mob, id}, BattleFlags.type_bit(:misc), definition.id)

    Interpreter.apply_status(
      :mob,
      id,
      :sc_stun,
      [
        val1: level,
        duration: Definition.level_value(definition.duration, level),
        success_rate: @stun_rate
      ] ++ source
    )

    SpecialEffect.play({:mob, id}, :spinedbody)

    Interpreter.apply_status(
      :mob,
      id,
      :sc_noaction,
      [val1: 1, duration: Definition.duration2_at_level(definition, level)] ++ source
    )
  end

  # No caster other than a player has a monster enemy to reach here.
  defp notify_skill_used(%PlayerState{} = caster, definition, target_ref),
    do: CastEnd.complete_target(caster, definition.id, {:unit, target_ref})

  defp notify_skill_used(_caster, _definition, _target_ref), do: :ok
end
