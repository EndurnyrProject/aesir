defmodule Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler do
  @moduledoc """
  Handles LearnSkill: spends one skill point to learn or raise a skill.

  Modeled on `StatAllocationHandler`: validates the request against the
  server-authoritative `SkillTree`, recalculates stats for a passive skill (one
  such as `SM_SWORD` changes derived ATK; an active skill only settles the skill
  tree, `Calculator.settle_skill_tree/2`), persists, and syncs the client (the updated
  enriched `SkillList` plus the new skill-point balance). The refreshed list +
  skill-point `ParamChange` are the success ack, so no `LearnSkillResult` is sent
  on success. Failures send a `LearnSkillResult{ok: false}` carrying a stable
  reject code and leave state unchanged (no point spent). Learning or raising
  `KN_CAVALIERMASTERY` while mounted re-applies `SC_RIDING`
  (`MountHandler.recompute/1`) so the ASPD buyback updates immediately instead
  of waiting for a dismount/remount.

  `grant_skill/3` is the separate NPC-script permanent-grant path (rAthena's
  "platinum skill" style `skill <id>,<level>,SKILL_PERM`): it persists
  `learned_skills` and refreshes the `SkillList` the same way, but never
  spends or refunds a skill point and never recomputes derived stats.
  """

  alias Aesir.Commons.StatusParams
  alias Aesir.Net.LearnSkillResult
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Grant
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnCavaliermastery
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync

  @doc """
  Processes a learn-skill request for the player session.
  """
  @spec handle_learn_skill(non_neg_integer(), map()) :: {:noreply, map()}
  def handle_learn_skill(skill_id, %{game_state: game_state} = state) do
    with false <- granted?(game_state.stats, skill_id),
         {:ok, progression} <- SkillTree.learn(game_state.stats.progression, skill_id) do
      commit(skill_id, progression, state, game_state)
    else
      true -> {:noreply, state}
      {:error, reason} -> reject(skill_id, reason, state)
    end
  end

  # A skill held for now at any level (worn equipment granting it, the TaeKwon
  # ranker's level or a soul link's skill) holds its learned level: the request
  # is dropped without a reply until it is no longer held.
  defp granted?(stats, skill_id), do: Map.get(Stats.temporary_skills(stats), skill_id, 0) > 0

  @doc """
  Maxes the current job's inherited skills and lineage quest skills without
  spending points, as a full recalculation. Spirit skills are left as they are:
  only a soul link lends them.
  """
  @spec give_all_skills(map()) :: {:noreply, map()}
  def give_all_skills(%{game_state: game_state} = state) do
    progression = game_state.stats.progression
    job_id = progression.job_id

    tree_skills =
      for {skill_id, entry} <- SkillTree.tree_for(job_id),
          not SkillTree.spirit_skill?(skill_id),
          into: %{},
          do: {skill_id, entry.max_level}

    quest_skills =
      Catalog.all()
      |> Enum.filter(fn
        %Definition{quest_skill: true, spirit_skill: false} = definition ->
          SkillTree.quest_skill_available?(job_id, definition)

        _ ->
          false
      end)
      |> Map.new(&{&1.id, &1.max_level})

    learned_skills =
      progression.learned_skills
      |> Map.merge(tree_skills, fn _id, old, cap -> max(old, cap) end)
      |> Map.merge(quest_skills, fn _id, old, cap -> max(old, cap) end)

    progression = %{progression | learned_skills: learned_skills}

    learned =
      StatusManager.recalculate_stats(%{
        game_state
        | stats: Stats.force_full_recalculation(%{game_state.stats | progression: progression})
      })

    new_state =
      state
      |> StateCommit.commit(learned)
      |> maybe_recompute_riding(KnCavaliermastery.definition().id)

    persist(game_state.character_id, new_state.game_state.stats)
    sync(state.connection_pid, new_state.game_state)

    {:noreply, new_state}
  end

  @doc "Refreshes skill eligibility after progression changes, preserving granted and copied skills."
  @spec refresh_skill_list(map()) :: :ok
  def refresh_skill_list(%{connection_pid: connection_pid, game_state: game_state}) do
    MessageRouter.send_to(connection_pid, SkillListView.build(game_state))
  end

  defp commit(skill_id, progression, state, game_state) do
    char_id = game_state.character_id
    learned = %{game_state | stats: %{game_state.stats | progression: progression}}

    new_game_state =
      if active?(skill_id),
        do: %{learned | stats: Calculator.settle_skill_tree(learned.stats, char_id)},
        else: StatusManager.recalculate_stats(learned)

    stats = new_game_state.stats

    new_state =
      state
      |> StateCommit.commit(new_game_state)
      |> maybe_recompute_riding(skill_id)

    persist(char_id, stats)
    sync(state.connection_pid, new_state.game_state)

    {:noreply, new_state}
  end

  defp active?(skill_id),
    do:
      match?({:ok, %Definition{target_type: type}} when type != :passive, Catalog.by_id(skill_id))

  @spec maybe_recompute_riding(map(), non_neg_integer()) :: map()
  defp maybe_recompute_riding(state, skill_id) do
    if skill_id == KnCavaliermastery.definition().id,
      do: MountHandler.recompute(state),
      else: state
  end

  @doc """
  Grants `skill_id_or_name` permanently at `level` through the session
  (rAthena's platinum-skill style `skill <id>,<level>,SKILL_PERM`).

  Keeps the greater level unless `:permanent_grant` requests the exact level.
  Zero removes the skill. Persists learned skills and refreshes the skill list
  and any changed carrying limit without spending or refunding skill points.

  Returns `{:error, reason}` without mutating `state` when the skill is
  unknown, `level` is out of range, or the definition lacks quest-grant
  metadata (see `Mmo.Skill.Grant.reason/0`).
  """
  @spec grant_skill(integer() | atom(), integer(), map()) ::
          {:ok, map()} | {:error, Grant.reason()}
  @spec grant_skill(integer() | atom(), integer(), :permanent | :permanent_grant, map()) ::
          {:ok, map()} | {:error, Grant.reason()}
  def grant_skill(skill_id_or_name, level, mode \\ :permanent, %{game_state: game_state} = state) do
    progression = game_state.stats.progression

    case Grant.grant(progression.learned_skills, skill_id_or_name, level, mode) do
      {:ok, learned_skills} ->
        {:ok, commit_grant(learned_skills, state, game_state)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp commit_grant(learned_skills, state, game_state) do
    progression = %{game_state.stats.progression | learned_skills: learned_skills}
    new_game_state = %{game_state | stats: %{game_state.stats | progression: progression}}

    CharacterPersistence.update_character(
      game_state.character_id,
      %{learned_skills: Learned.dump(learned_skills)},
      async: true
    )

    MessageRouter.send_to(state.connection_pid, SkillListView.build(new_game_state))

    limit = Weight.max_weight(new_game_state.stats)

    if limit != Weight.max_weight(game_state.stats) do
      StatusSync.send_param(state.connection_pid, StatusParams.max_weight(), limit)
    end

    %{state | game_state: new_game_state}
  end

  defp reject(skill_id, reason, %{connection_pid: connection_pid} = state) do
    MessageRouter.send_to(connection_pid, %LearnSkillResult{
      skill_id: skill_id,
      ok: false,
      reason: code(reason)
    })

    {:noreply, state}
  end

  defp persist(char_id, stats) do
    CharacterPersistence.update_character(
      char_id,
      %{
        learned_skills: Learned.dump(stats.progression.learned_skills),
        skill_point: stats.progression.skill_point,
        hp: stats.current_state.hp,
        max_hp: stats.derived_stats.max_hp,
        sp: stats.current_state.sp,
        max_sp: stats.derived_stats.max_sp,
        ap: stats.current_state.ap,
        max_ap: stats.derived_stats.max_ap
      },
      async: true
    )
  end

  defp sync(connection_pid, game_state) do
    MessageRouter.send_to(connection_pid, SkillListView.build(game_state))

    StatusSync.send_params(connection_pid, %{
      StatusParams.skill_point() => game_state.stats.progression.skill_point
    })
  end

  # Stable uint32 reject codes mirrored by the Lifthrasir client (0 reserved for
  # ok / success, which the success path acks with the SkillList instead).
  @spec code(SkillTree.reason()) :: pos_integer()
  defp code(:not_in_tree), do: 1
  defp code(:no_skill_points), do: 2
  defp code(:max_level), do: 3
  defp code(:missing_prerequisite), do: 4
  defp code(:level_too_low), do: 5
end
