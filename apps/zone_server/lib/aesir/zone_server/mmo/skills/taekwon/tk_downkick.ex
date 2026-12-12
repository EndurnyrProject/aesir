defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkDownkick do
  @moduledoc "Heel Drop strikes one enemy and attempts to stun it if it survives the hit."

  use Aesir.ZoneServer.Mmo.Skill,
    id: 415,
    name: :tk_downkick,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Heel Drop",
    requires: [],
    max_level: 7,
    target_type: :target_enemy,
    no_target_self: true,
    damage_type: :damage,
    range: -2,
    element: :weapon,
    hit_count: -3,
    duration2: [3_000],
    sp_cost: [14, 12, 10, 8, 6, 4, 2]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit

  @behaviour Active

  @impl Active
  def begin_attempt(caster, _target, _level, definition),
    do: TaekwonCombo.kick_attempt(caster, definition.id)

  @impl Active
  def cast(caster, {:unit, target} = aimed, level, definition) do
    ref = Active.target_unit_ref(caster, aimed)

    with {:ok, pid, unit, _type} <- TargetResolver.resolve(ref),
         notice =
           {ref, pid, Map.get(unit, :deferred_epoch), Map.get(caster, :deferred_epoch), level,
            Definition.duration2_at_level(definition, level)},
         :ok <-
           Combat.execute_skill_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 160 + 20 * level,
             hit_divisions: Definition.hit_count_at_level(definition, level),
             late_atk_bonus: Running.kick_atk(caster),
             skip_range: true,
             skip_crit: true,
             notify_on_survive: {self(), __MODULE__, notice}
           ),
         do: {:ok, caster}
  end

  @impl Active
  def deferred(
        {{target_type, target_id} = target, pid, target_epoch, caster_epoch, level, duration},
        caster
      ) do
    source = Caster.for(caster)
    {map, _, _} = source.position(caster)

    with ^caster_epoch <- Map.get(caster, :deferred_epoch),
         {:ok, ^pid, unit, ^target_type} <- TargetResolver.resolve(target),
         ^target_epoch <- Map.get(unit, :deferred_epoch),
         {:ok, ^target_type, {_, _, ^map}} <- TargetResolver.resolve_target_position(target),
         true <- Unit.living?(unit) do
      Interpreter.apply_status(target_type, target_id, :sc_stun,
        val1: level,
        duration: duration,
        success_rate: 3333,
        caster_id: source.id(caster),
        source_type: source.unit_type(caster)
      )
    end

    :ok
  end
end
