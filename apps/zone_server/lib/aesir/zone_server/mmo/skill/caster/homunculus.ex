defmodule Aesir.ZoneServer.Mmo.Skill.Caster.Homunculus do
  @moduledoc false

  @behaviour Aesir.ZoneServer.Mmo.Skill.Caster
  @behaviour Aesir.ZoneServer.Mmo.Skill.Caster.Lifecycle

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Homunculus.Catalog, as: HomunculusCatalog
  alias Aesir.ZoneServer.Mmo.Homunculus.SkillTree, as: HomunculusSkillTree
  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.Skill.Cooldown
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState

  @impl true
  def kind, do: :homunculus

  @impl true
  def provides, do: [:homunculus_state]

  @impl true
  def id(%HomunculusState{world_gid: world_gid}), do: world_gid

  @impl true
  def unit_type(%HomunculusState{}), do: :homunculus

  @impl true
  def position(%HomunculusState{map_name: map_name, x: x, y: y}), do: {map_name, x, y}

  @impl true
  def attack_range(%HomunculusState{attack_range: attack_range}), do: attack_range

  @impl true
  def broadcast_source(%HomunculusState{world_gid: world_gid}), do: {:homunculus, world_gid}

  @impl true
  def sp(%HomunculusState{sp: sp}), do: sp

  @impl true
  def deduct_sp(%HomunculusState{} = caster, amount), do: %{caster | sp: caster.sp - amount}

  @impl true
  def knows?(caster, definition, level, _phase) do
    with {:ok, entry} <- homunculus_tree_entry(caster.class_id, definition.id),
         {:ok, species} <- homunculus_species(caster.class_id),
         true <- entry.form == :any or species.form == :evolved,
         true <- Map.get(caster.learned_skills, definition.id, 0) >= level,
         true <- level <= entry.max_level do
      :ok
    else
      false -> {:error, :skill_not_learned}
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def castable_state(%HomunculusState{} = caster, _skill_id, phase) do
    cond do
      not Unit.living?(caster) ->
        {:error, :dead}

      phase != :begin and caster.movement_state != :standing ->
        {:error, :moving}

      caster.action_state not in castable_actions(phase) ->
        {:error, :busy}

      true ->
        :ok
    end
  end

  # A walking Homunculus may start a cast: the walk stops as it starts
  # (`on_cast_start/2`).
  defp castable_actions(:begin), do: [:idle, :moving]
  defp castable_actions(_phase), do: [:casting]

  @doc """
  A cast that passed its begin checks drops the attack target and stops a walk
  on the cell the Homunculus stands on, before the cast ends, even when it then
  fails. The session halts the walk itself (`CastingHandler`).
  """
  @impl true
  def on_cast_start(%HomunculusState{} = caster, _skill_id),
    do: %{caster | action_state: :idle, movement_state: :standing, target: nil}

  @impl true
  def castable_status(%HomunculusState{} = caster, skill_id) do
    if StatusInterpreter.can_use_skill?(:homunculus, caster.world_gid, skill_id),
      do: :ok,
      else: {:error, :status_blocked}
  end

  @impl true
  def completion_revalidates_definition?, do: true

  @impl true
  def valid_caster_result?(%HomunculusState{}), do: true
  def valid_caster_result?(_caster), do: false

  @impl true
  def cast_origin(%HomunculusState{}), do: :homunculus

  @impl true
  def validate_target(caster, :self, %{target_type: target_type})
      when target_type in [:self, :target_ally, :target_any],
      do: if(Unit.living?(caster), do: :ok, else: {:error, :dead})

  def validate_target(caster, {:unit, {:homunculus, gid}}, definition)
      when gid == caster.world_gid,
      do: validate_target(caster, :self, definition)

  def validate_target(caster, {:unit, target_ref}, definition) when is_tuple(target_ref) do
    with {:ok, _pid, target, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target, target_type) do
      validate_relationship(caster, target, definition.target_type)
    else
      {:error, :not_found} -> {:error, :target_not_found}
      {:error, _reason} = error -> error
    end
  end

  # Any skill unit lets an attack skill start; whether it can be struck is a
  # cast-end check (`CastConditions.check_castend_target/3`).
  def validate_target(_caster, {:unit, target_id}, %{target_type: :target_enemy})
      when is_integer(target_id) do
    if CombatTarget.target?(target_id), do: :ok, else: {:error, :invalid_target}
  end

  def validate_target(_caster, {:ground, _x, _y}, %{target_type: :ground}), do: :ok
  def validate_target(_caster, _target, _definition), do: {:error, :invalid_target}

  @impl true
  def cost_before_validation?, do: true

  @impl true
  def cost(caster, module, _target, definition, level) do
    with {:ok, sp_cost} <- homunculus_sp_cost(caster, definition, level) do
      {:ok,
       %{
         definition: definition,
         module: module,
         sp_cost: sp_cost,
         deferred_error: :unsupported_homunculus_deferred,
         instant_effects: []
       }}
    end
  end

  @doc "A positive SP cost must leave at least one SP when the cast ends."
  @impl true
  def castend_cost(caster, module, target, definition, level) do
    case cost(caster, module, target, definition, level) do
      {:ok, %{sp_cost: sp}} when sp > 0 and caster.sp <= sp -> {:error, :insufficient_sp}
      result -> result
    end
  end

  @doc "A homunculus pays its SP before the effect; nothing is left to settle after it."
  @impl true
  def commit_primary(%HomunculusState{} = caster, %{sp_cost: sp_cost} = prepared),
    do: {%{caster | sp: caster.sp - sp_cost}, %{prepared | sp_cost: 0}}

  @impl true
  def commit(%HomunculusState{} = caster, %{sp_cost: sp_cost}) do
    %{caster | sp: caster.sp - sp_cost}
  end

  @impl true
  def cooldown_ready?(%HomunculusState{cooldowns: cooldowns}, skill_id, now, _phase) do
    Cooldown.ready?(cooldowns, skill_id, now)
  end

  @impl true
  def put_cooldown(caster, _skill_id, 0), do: caster

  def put_cooldown(%HomunculusState{cooldowns: cooldowns} = caster, skill_id, expires_at) do
    %{caster | cooldowns: Cooldown.put(cooldowns, skill_id, expires_at)}
  end

  @impl true
  def act_ready?(%HomunculusState{action_state: action} = caster, now)
      when action in [:idle, :moving],
      do: HomunculusState.act_ready?(caster, now)

  def act_ready?(%HomunculusState{}, _now), do: false

  @impl true
  def cast_stats(caster, _skill_id) do
    %{
      caster_kind: :homunculus,
      dex: max(caster.dex, 0),
      int: max(caster.int, 0),
      base_level: caster.level,
      effective_skill?: true,
      statuses:
        :homunculus
        |> StatusStorage.get_unit_statuses(caster.world_gid)
        |> CastTime.held_statuses()
    }
  end

  defp validate_relationship(caster, target, :target_enemy),
    do: Targeting.validate_enemy(caster, target)

  defp validate_relationship(caster, target, :target_ally) do
    if Targeting.exact_ally?(caster, target), do: :ok, else: {:error, :invalid_target}
  end

  defp validate_relationship(_caster, _target, :target_any), do: :ok
  defp validate_relationship(_caster, _target, _target_type), do: {:error, :invalid_target}

  defp homunculus_tree_entry(class_id, skill_id) do
    case HomunculusSkillTree.entry(class_id, skill_id) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, :wrong_species}
    end
  end

  defp homunculus_species(class_id) do
    case HomunculusCatalog.by_id(class_id) do
      {:ok, species} -> {:ok, species}
      :error -> {:error, :wrong_species}
    end
  end

  defp homunculus_sp_cost(caster, definition, level) do
    case Definition.requirement_at_level(definition.sp_cost, level) do
      :all -> {:ok, caster.sp}
      cost when is_integer(cost) and cost >= 0 -> {:ok, cost}
      _invalid -> {:error, :invalid_cost}
    end
  end
end
