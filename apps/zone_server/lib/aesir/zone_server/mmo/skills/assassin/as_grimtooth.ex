defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsGrimtooth do
  @moduledoc """
  Grimtooth (AS_GRIMTOOTH). From Hiding, a katar sweep centred on the target at 3
  to 7 cells for 3 SP: 100% plus 20% per level weapon damage over a 3x3 area,
  riding a one-second Quagmire on non-immune mobs.

  Renewal and pre-renewal agree.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 137,
    name: :as_grimtooth,
    requires: [],
    display_name: "Grimtooth",
    max_level: 5,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: [3, 4, 5, 6, 7],
    splash_radius: 1,
    sp_cost: List.duplicate(3, 5),
    require_weapon: [:katar],
    damage_splash: true,
    allow_when_hidden: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombatTarget
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @doc """
  A player's cast starts only from Hiding (the generic failure otherwise); the
  katar is the engine's weapon requirement, checked after it.
  """
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :hiding_required}
  def begin_attempt(%PlayerState{character_id: id} = caster, _target, _level, _definition) do
    if StatusStorage.has_status?(:player, id, :sc_hiding),
      do: {:ok, caster},
      else: {:error, :hiding_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @doc "A trap cannot be the target; the cast end refuses it silently."
  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def validate(_caster, {:unit, target_id}, _level, _definition) do
    if TrapCombatTarget.targetable?({:skill_unit, target_id}),
      do: {:error, :target_restricted},
      else: :ok
  end

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition) do
    with {:ok, target_type, {x, y, _map_name}} <- Combat.resolve_target_position(target_id) do
      connected_targets =
        Combat.execute_splash_attack(caster, {x, y}, definition.splash_radius,
          skill_id: definition.id,
          skill_level: level,
          skill_ratio: skill_ratio(level),
          skip_crit: true,
          typed_results: true,
          target_skill_units: true,
          shoot_range_los: true,
          hits_ice_wall: true,
          delivery: {:splash, primary_ref(target_type, target_id)}
        )

      apply_quagmire(connected_targets, caster, level)
      {:ok, caster}
    end
  end

  defp primary_ref(_target_type, {_unit_type, _unit_id} = ref), do: ref
  defp primary_ref(target_type, target_id), do: {target_type, target_id}

  defp apply_quagmire(targets, caster, level) do
    source = caster.__struct__.to_combatant(caster)

    targets
    |> Enum.filter(fn
      {:mob, target_id} -> not status_immune?(target_id)
      _other -> false
    end)
    |> Enum.each(fn {:mob, target_id} ->
      StatusInterpreter.apply_status(:mob, target_id, :sc_quagmire,
        duration: 1_000,
        level: level,
        val1: level,
        val2: 10 * level,
        caster_id: source.unit_id,
        source_type: source.unit_type
      )
    end)
  end

  defp status_immune?(target_id) do
    case UnitRegistry.get_unit(:mob, target_id) do
      {:ok, {_module, %MobState{mob_data: mob_data}, _pid}} ->
        :status_immune in List.wrap(Map.get(mob_data, :modes))

      _unavailable ->
        false
    end
  end

  @doc "The weapon-damage ratio at `level`."
  @spec skill_ratio(pos_integer()) :: pos_integer()
  def skill_ratio(level), do: 100 + 20 * level
end
