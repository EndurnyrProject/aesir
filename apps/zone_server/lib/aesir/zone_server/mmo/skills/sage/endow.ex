defmodule Aesir.ZoneServer.Mmo.Skills.Sage.Endow do
  @moduledoc """
  Shared cast and success roll for the four Sage weapon endows.

  Renewal endows have no failure roll. Pre-renewal endows succeed 60% plus 10%
  per level; a failed roll or refused status unequips a player's weapon. A
  bare-handed player target refuses the endow in either mode without an unequip.
  The effect shows whether the endow started; only player casters receive a
  separate failure message.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  A player may endow only their own Homunculus; any other is refused silently
  before the cast begins.
  """
  @spec homunculus_support(Active.caster(), Active.target()) :: :ok | {:error, :target_restricted}
  def homunculus_support(%{character_id: caster_id}, {:unit, {:homunculus, gid}}) do
    with {:ok, caster_combatant} <- TargetResolver.resolve_combatant(:player, caster_id),
         {:ok, target_combatant} <- TargetResolver.resolve_combatant(:homunculus, gid),
         true <- Targeting.direct_support?(caster_combatant, target_combatant) do
      :ok
    else
      _ -> {:error, :target_restricted}
    end
  end

  def homunculus_support(_caster, _target), do: :ok

  @doc """
  Applies `status` to the resolved target for the level's duration unless the classic roll fails.

  The effect shows whether the status started, and fails on a bare-handed target
  or a failed roll. `opts` accepts `:rng`, the classic roll's percentile draw.
  """
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t(), atom(), keyword()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), atom()}
  def cast(caster, target, level, definition, status, opts \\ []) do
    source_ref = CastConditions.caster_ref(caster)
    target_ref = target_ref(caster, target)

    cond do
      bare_handed?(caster, target_ref) ->
        Effect.show(caster, {:unit, target_ref}, level, definition, {:error, :bare_handed})
        failed(caster, :bare_handed)

      classic_failure?(level, Keyword.get(opts, :rng, &:rand.uniform/1)) ->
        Effect.show(caster, {:unit, target_ref}, level, definition, {:error, :endow_failed})
        endow_failure(caster, target_ref, :endow_failed)

      true ->
        apply_endow(caster, source_ref, target_ref, level, definition, status)
    end
  end

  defp target_ref(%PlayerState{}, {:unit, id}) when is_integer(id), do: {:player, id}
  defp target_ref(caster, target), do: Active.target_unit_ref(caster, target)

  defp apply_endow(
         caster,
         {source_type, caster_id},
         {unit_type, unit_id} = target_ref,
         level,
         definition,
         status
       ) do
    outcome =
      StatusInterpreter.apply_status(unit_type, unit_id, status,
        val1: level,
        caster_id: caster_id,
        source_type: source_type,
        duration: Definition.table_at_level(definition.duration, level)
      )

    Effect.show(caster, {:unit, target_ref}, level, definition, outcome)

    case outcome do
      :ok -> {:ok, caster}
      {:error, reason} -> refused(caster, target_ref, reason)
    end
  end

  # Renewal only reports the animation; pre-renewal folds a refused status into
  # the same failure path as a failed roll.
  defp refused(caster, target_ref, reason) do
    if GameMode.mode() == :renewal,
      do: {:ok, caster},
      else: endow_failure(caster, target_ref, reason)
  end

  @doc """
  An endow aimed at a skill unit, whose status never starts: renewal only shows
  the animation, while pre-renewal reports the failed endow.
  """
  @spec cast_at_skill_unit(Active.caster(), {:unit, integer()}, pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), :endow_failed}
  def cast_at_skill_unit(caster, {:unit, id} = target, level, definition) do
    Effect.show(caster, target, level, definition, {:error, :endow_failed})
    refused(caster, {:skill_unit, id}, :endow_failed)
  end

  defp endow_failure(caster, target_ref, reason) do
    unequip_target_weapon(target_ref)
    failed(caster, reason)
  end

  defp failed(%PlayerState{} = caster, reason), do: {:failed, caster, reason}
  defp failed(caster, _reason), do: {:ok, caster}

  defp unequip_target_weapon({:player, target_id}) do
    case UnitRegistry.get_unit(:player, target_id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        PlayerSession.unequip_slot(pid, :right_hand)

      _not_online ->
        :ok
    end
  end

  defp unequip_target_weapon(_not_a_player), do: :ok

  defp bare_handed?(%{character_id: caster_id} = caster, {:player, caster_id}),
    do: PlayerStats.weapon_type(caster.stats.equipment) == :fist

  defp bare_handed?(_caster, {:player, target_id}) do
    case UnitRegistry.get_unit(:player, target_id) do
      {:ok, {_module, target, _pid}} -> PlayerStats.weapon_type(target.stats.equipment) == :fist
      {:error, :not_found} -> false
    end
  end

  defp bare_handed?(_caster, _not_a_player), do: false

  @doc """
  Whether this classic endow cast fails its success roll; never in renewal.
  `roll` draws the percentile (1..100) and defaults to the random generator.
  """
  @spec classic_failure?(pos_integer(), (pos_integer() -> pos_integer())) :: boolean()
  def classic_failure?(level, roll \\ &:rand.uniform/1) do
    GameMode.mode() == :pre_renewal and roll.(100) > 60 + 10 * level
  end
end
