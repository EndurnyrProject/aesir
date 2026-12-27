defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrStrecovery do
  @moduledoc """
  Status Recovery (PR_STRECOVERY). Cures Stone, Freeze, Stun, and Sleep on an ally,
  or blinds an undead target, the caster included, one second after the cast. On
  any target, undead or not, it also ends No Recovery.

  Renewal blinds for 18 s; pre-renewal for 30 s. Both modes reach 9 cells for 5 SP
  with a 2 s delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 72,
    name: :pr_strecovery,
    requires: [],
    status: :sc_blind,
    display_name: "Status Recovery",
    max_level: 1,
    duration2: [renewal: [18_000], pre_renewal: [30_000]],
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: [5],
    after_cast_delay: [2_000],
    duration: [renewal: [18_000], pre_renewal: [30_000]]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.TimedStatus
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.SkillCaster
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: Effect, as: :show_on_cell

  @undead_delay_ms 1_000
  @supported_body_statuses [:sc_stone, :sc_freeze, :sc_stun, :sc_sleep, :sc_stonewait]

  # NOTE: Burning, White Imprison and Netherworld have no status modules. Add
  # each when its module exists (Netherworld ends on undead targets too).

  @doc "A player may support only their own Homunculus; any other is refused silently."
  @impl Active
  @spec skilluse_check(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def skilluse_check(caster, target, _level, _definition), do: homunculus_support(caster, target)

  @doc """
  Checks the Homunculus ownership again when the cast ends; a caster that is
  not a player may not support a Homunculus at all.
  """
  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted | :missing_caster_facilities}
  def validate(%SkillCaster{}, _target, _level, _definition),
    do: {:error, :missing_caster_facilities}

  def validate(caster, target, _level, _definition), do: homunculus_support(caster, target)

  defp homunculus_support(%{character_id: caster_id}, {:unit, {:homunculus, gid}}) do
    with {:ok, caster_combatant} <- TargetResolver.resolve_combatant(:player, caster_id),
         {:ok, target_combatant} <- TargetResolver.resolve_combatant(:homunculus, gid),
         true <- Targeting.direct_support?(caster_combatant, target_combatant) do
      :ok
    else
      _ -> {:error, :target_restricted}
    end
  end

  defp homunculus_support(_caster, {:unit, {:homunculus, _gid}}), do: {:error, :target_restricted}
  defp homunculus_support(_caster, _target), do: :ok

  @impl Active
  def cast(caster, target, level, definition) do
    if immune?(Active.target_unit_ref(caster, target)) do
      Effect.show(caster, target, level, definition, {:error, :immune})
      {:ok, caster}
    else
      with {:ok, _caster} = recovered <- recover(caster, target, level, definition) do
        Effect.show(caster, target, level, definition)
        recovered
      end
    end
  end

  defp immune?({unit_type, unit_id} = ref) do
    StatusStorage.has_status?(unit_type, unit_id, :sc_hermode) or
      (not StatusStorage.has_status?(unit_type, unit_id, :sc_deadly_defeasance) and
         MagicDefense.immune?(ref))
  end

  defp recover(caster, :self, level, definition) do
    target = %{element: caster.__struct__.get_element(caster)}
    cure_or_defer(caster, Active.target_unit_ref(caster, :self), target, level, definition)
  end

  defp recover(caster, {:unit, ref}, level, definition) do
    with {:ok, %{unit_type: type} = target} <- Combat.resolve_combatant(ref) do
      id =
        case ref do
          {^type, id} -> id
          id when is_integer(id) -> id
        end

      cure_or_defer(caster, {type, id}, target, level, definition)
    end
  end

  @doc "Applies Blind only if the caster and the original undead target are still present."
  @impl Active
  def deferred(%{unit_type: type, target_id: id} = impact, caster) do
    if TimedStatus.current?(caster, impact) and TimedStatus.present?({type, id}, impact) do
      apply_undead_effect(
        type,
        id,
        impact.caster_id,
        impact.duration,
        impact.source_type,
        impact.level
      )
    else
      :ok
    end
  end

  defp cure_or_defer(caster, {unit_type, target_id}, target, level, definition) do
    if undead?(target) do
      {source_type, caster_id} = Active.target_unit_ref(caster, :self)

      payload = %{
        unit_type: unit_type,
        target_id: target_id,
        caster_id: caster_id,
        source_type: source_type,
        level: level,
        map_name: caster.map_name,
        deferred_epoch: caster.deferred_epoch,
        duration: Definition.duration2_at_level(definition, level)
      }

      Skill.defer(__MODULE__, payload, @undead_delay_ms)
    else
      cure_body_statuses(unit_type, target_id)
    end

    StatusInterpreter.remove_status(unit_type, target_id, :sc_norecover_state)
    {:ok, caster}
  end

  @doc false
  @spec apply_undead_effect(
          :player | :mob | :homunculus,
          integer(),
          integer(),
          pos_integer(),
          atom(),
          pos_integer()
        ) ::
          :ok | {:error, atom()}
  def apply_undead_effect(
        unit_type,
        target_id,
        caster_id,
        duration,
        source_type \\ :player,
        level \\ 1
      ) do
    StatusInterpreter.apply_status(unit_type, target_id, :sc_blind,
      caster_id: caster_id,
      source_type: source_type,
      val1: level,
      duration: duration
    )
  end

  defp cure_body_statuses(unit_type, target_id) do
    Enum.each(@supported_body_statuses, fn status_id ->
      StatusInterpreter.remove_status(unit_type, target_id, status_id)
    end)

    if unit_type == :mob do
      case UnitRegistry.get_unit(:mob, target_id) do
        {:ok, {_, _, pid}} when is_pid(pid) -> MobSession.set_target(pid, nil)
        _ -> :ok
      end
    end
  end

  defp undead?(target), do: RaceModifiers.undead_target?(target)
end
