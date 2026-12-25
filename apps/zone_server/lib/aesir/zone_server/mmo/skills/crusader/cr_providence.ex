defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrProvidence do
  @moduledoc """
  Resistant Souls (CR_PROVIDENCE). Grants an ally 5% per level resistance to holy
  damage and to demon-race attackers for 3 minutes and 30 SP at 9 cells. It cannot
  target the Crusader job tree (Crusader, Paladin, their transcendent and baby
  forms), the caster included.

  Renewal casts in 1.5 s plus 1.5 s fixed; pre-renewal in 3 s.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 256,
    no_target_self: true,
    name: :cr_providence,
    status: :sc_providence,
    display_name: "Resistant Souls",
    max_level: 5,
    target_type: :target_ally,
    range: 9,
    cast_time: [renewal: List.duplicate(1_500, 5), pre_renewal: List.duplicate(3_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(1_500, 5), pre_renewal: []],
    sp_cost: List.duplicate(30, 5),
    duration: List.duplicate(180_000, 5),
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition),
    to: Effect,
    as: :show_refusal_on_cell

  @crusader_jobs [:crusader, :crusader2, :paladin, :paladin2, :baby_crusader, :baby_crusader2]

  @doc """
  A player's use on a Homunculus other than their own is refused silently
  before anything else is checked; the cast end checks it again.
  """
  @impl Active
  @spec skilluse_check(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def skilluse_check(caster, target, level, definition),
    do: validate(caster, target, level, definition)

  @impl Active
  @spec validate(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def validate(%{character_id: caster_id}, {:unit, {:homunculus, gid}}, _level, _definition) do
    with {:ok, caster_combatant} <- TargetResolver.resolve_combatant(:player, caster_id),
         {:ok, target_combatant} <- TargetResolver.resolve_combatant(:homunculus, gid),
         true <- Targeting.direct_support?(caster_combatant, target_combatant) do
      :ok
    else
      _ -> {:error, :target_restricted}
    end
  end

  def validate(_caster, {:unit, {:homunculus, _gid}}, _level, _definition),
    do: {:error, :target_restricted}

  def validate(_caster, _target, _level, _definition), do: :ok

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, target, level, definition) do
    target_id = Active.resolve_target_id(caster, target)
    duration = Definition.table_at_level(definition.duration, level)
    {unit_type, target_id} = target_ref(target_id)
    params = [val1: level, caster_id: caster_id, duration: duration]

    # The reference refuses another Crusader from inside the implementation, so
    # the requirement is already paid when it fails.
    if unit_type == :player and crusader_class?(target_id) do
      {:failed, caster, :invalid_target}
    else
      outcome = StatusInterpreter.apply_status(unit_type, target_id, :sc_providence, params)
      Effect.show(caster, {:unit, {unit_type, target_id}}, level, definition, outcome)
      {:ok, caster}
    end
  end

  defp target_ref({unit_type, unit_id}), do: {unit_type, unit_id}

  defp target_ref(target_id) do
    if UnitRegistry.unit_exists?(:mob, target_id),
      do: {:mob, target_id},
      else: {:player, target_id}
  end

  defp crusader_class?(target_id) do
    case UnitRegistry.get_unit(:player, target_id) do
      {:ok, {_module, state, _pid}} -> job_name(state) in @crusader_jobs
      {:error, :not_found} -> false
    end
  end

  defp job_name(state) do
    case AvailableJobs.job_id_to_name(state.stats.progression.job_id) do
      {:ok, name} -> name
      {:error, _reason} -> nil
    end
  end
end
