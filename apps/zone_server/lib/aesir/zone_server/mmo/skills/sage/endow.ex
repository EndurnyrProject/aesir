defmodule Aesir.ZoneServer.Mmo.Skills.Sage.Endow do
  @moduledoc """
  Shared cast and success roll for the four Sage weapon endows.

  Renewal endows always succeed. Pre-renewal endows succeed 60% plus 10% per level
  of the time; a failure unequips the target's weapon and reports the failure, as
  does a bare-handed target in either mode. A refused status is reported the same
  way in pre-renewal (the roll and the status start are one call there) and is
  silent in renewal.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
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
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t(), atom(), keyword()) ::
          {:ok, PlayerState.t()}
          | {:failed, PlayerState.t(), atom()}
          | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, target, level, definition, status, opts \\ []) do
    target_ref = target_ref(caster, target)

    cond do
      bare_handed?(caster, target_ref) ->
        Effect.show(caster, {:unit, target_ref}, level, definition, {:error, :bare_handed})
        {:failed, caster, :bare_handed}

      classic_failure?(level, Keyword.get(opts, :rng, &:rand.uniform/1)) ->
        Effect.show(caster, {:unit, target_ref}, level, definition, {:error, :endow_failed})
        endow_failure(caster, target_ref, :endow_failed)

      true ->
        apply_endow(caster, caster_id, target_ref, level, definition, status)
    end
  end

  # A typed target keeps its type; a bare id is a player.
  defp target_ref(caster, target) do
    case Active.resolve_target_id(caster, target) do
      {unit_type, unit_id} -> {unit_type, unit_id}
      target_id -> {:player, target_id}
    end
  end

  defp apply_endow(
         caster,
         caster_id,
         {unit_type, unit_id} = target_ref,
         level,
         definition,
         status
       ) do
    outcome =
      StatusInterpreter.apply_status(unit_type, unit_id, status,
        val1: level,
        caster_id: caster_id,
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
  @spec cast_at_skill_unit(PlayerState.t()) ::
          {:ok, PlayerState.t()} | {:failed, PlayerState.t(), :endow_failed}
  def cast_at_skill_unit(caster) do
    if GameMode.mode() == :renewal,
      do: {:ok, caster},
      else: {:failed, caster, :endow_failed}
  end

  defp endow_failure(caster, target_ref, reason) do
    unequip_target_weapon(target_ref)
    {:failed, caster, reason}
  end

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
