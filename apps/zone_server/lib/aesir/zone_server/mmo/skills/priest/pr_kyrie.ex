defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrKyrie do
  @moduledoc """
  Kyrie Eleison (PR_KYRIE). Shields a player or homunculus with a barrier absorbing 10
  plus 2 per level percent of its max HP over level/2 plus 5 hits for 2 minutes. A
  monster target cannot carry the barrier: the cast completes, starts nothing and
  shows result 0 from the monster.

  Renewal casts in 1.6 s plus 0.4 s fixed; pre-renewal in 2 s. Both modes cost 20 to
  35 SP with a 2 s delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    effect_source: :target,
    id: 73,
    name: :pr_kyrie,
    requires: [],
    status: :sc_kyrie,
    display_name: "Kyrie Eleison",
    max_level: 10,
    target_type: :target_ally,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    cast_time: [renewal: List.duplicate(1_600, 10), pre_renewal: List.duplicate(2_000, 10)],
    fixed_cast_time: [renewal: List.duplicate(400, 10), pre_renewal: []],
    after_cast_delay: List.duplicate(2_000, 10),
    sp_cost: [20, 20, 20, 25, 25, 25, 30, 30, 30, 35],
    duration: List.duplicate(120_000, 10)

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition),
    to: Effect,
    as: :show_refusal_on_cell

  @doc "The status values of a level `level` barrier on a holder with `max_hp`."
  @spec barrier(non_neg_integer(), pos_integer()) :: keyword(integer())
  def barrier(max_hp, level),
    do: [val1: level, val2: div(max_hp * (2 * level + 10), 100), val3: div(level, 2) + 5]

  # A missing or unreachable target is refused before the cost by the
  # interpreter's own target checks; the shield's own target resolution is the
  # implementation's business, so this module declares no cast-begin gate.
  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :invalid_target}
  def cast(caster, target, level, definition) do
    caster_id = Active.caster_unit_id(caster)

    with {:ok, holder_ref, holder} <- resolve_target(caster, target) do
      outcome = start(holder, holder_ref, caster_id, level, definition)
      Effect.show(caster, target, level, definition, outcome)
      {:ok, caster}
    end
  end

  defp resolve_target(%MobState{instance_id: id} = caster, :self), do: {:ok, {:mob, id}, caster}
  defp resolve_target(%{character_id: id} = caster, :self), do: {:ok, {:player, id}, caster}
  defp resolve_target(_caster, {:unit, {:player, id}}), do: resolve_player(id)

  defp resolve_target(_caster, {:unit, id}) when is_integer(id) do
    with {:error, :invalid_target} <- resolve_player(id), do: resolve_unit(id)
  end

  defp resolve_target(_caster, {:unit, ref}), do: resolve_unit(ref)

  defp resolve_player(id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, holder, _pid}} -> {:ok, {:player, id}, holder}
      {:error, :not_found} -> {:error, :invalid_target}
    end
  end

  defp resolve_unit(target) do
    case TargetResolver.resolve(target) do
      {:ok, _pid, %MobState{instance_id: id} = holder, :mob} ->
        {:ok, {:mob, id}, holder}

      {:ok, _pid, %HomunculusState{} = holder, :homunculus} ->
        {:ok, target, holder}

      _other ->
        {:error, :invalid_target}
    end
  end

  defp start(%MobState{}, _holder_ref, _caster_id, _level, _definition),
    do: {:error, :monster_target}

  defp start(holder, {unit_type, unit_id}, caster_id, level, definition) do
    params = [
      caster_id: caster_id,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    StatusInterpreter.apply_status(
      unit_type,
      unit_id,
      :sc_kyrie,
      barrier(max_hp(holder), level) ++ params
    )
  end

  defp max_hp(%HomunculusState{max_hp: max_hp}), do: max_hp
  defp max_hp(%{stats: %{derived_stats: %{max_hp: max_hp}}}), do: max_hp
end
