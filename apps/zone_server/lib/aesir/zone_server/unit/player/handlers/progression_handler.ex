defmodule Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler do
  @moduledoc """
  Applies GM-driven progression changes to a player session: adding base levels,
  adding job levels, and changing the character's job.

  These mirror rAthena's `@baselvlup`/`@joblvlup`/`@job` commands. Level gains
  clamp to the job's caps, grant the matching status/skill points, and (for base
  levels) full-heal the character, matching `pc_baselevelup`. A job change follows
  the reference's cleanup (drop out-of-tree skills without refunding,
  reset job level, close vending, unequip what the new job cannot wear, end
  statuses tied to dropped skills) and updates the class sprite for the player and
  nearby observers. Its points settle in the reference's order: a base level
  above the new job's cap drops to it through a stat reset; entering or leaving
  a transcendent class adds or takes back 52 status points, and entering or
  leaving a trait job adds 7 trait points or empties them; when too few points
  are left to take back, the stats are reset instead (which also ends a held
  TaeKwon Mission). A change (or `reset_skills/1` refund) that would drop
  `MC_PUSHCART` while a cart is mounted is rejected with `{:error, :cart_active}`
  before any mutation, so the player unloads and removes the cart first. A job
  change into one half of a sex-paired job (Bard/Dancer, Clown/Gypsy, and so on)
  resolves to the half matching the character's sex (`sex_adjusted_job/2`), so a
  female character sent to Bard becomes a Dancer. Unlike the cart, a mounted Peco-Peco never blocks a
  change or reset that drops
  `KN_RIDING`: `MountHandler.force_dismount/1` runs up front instead, before the
  stats recompute, so the new job's derived stats never carry the riding ASPD
  buyback. Dropping `HT_FALCON` is treated the same way: `FalconHandler.force_dismiss/1`
  clears the durable option bit and its display mirror before the recompute.
  `reset_skills/1` implements the separate `resetskill` refund and `reset_stats/1`
  the separate `resetstate` stat reset.
  """

  require Logger

  alias Aesir.Commons.StatusParams
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.JobManagement.TraitJobs
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRanker
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtFalcon
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnRiding
  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McPushcart
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.SkillTree.LearningJob
  alias Aesir.ZoneServer.Mmo.StatPoint
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync

  # Extra status points every transcendent character holds on top of the
  # level table (100 at level 1 is the table's 48 plus this bonus).
  @transcendent_status_points 52

  @doc """
  Adds `amount` base levels, clamped to the job's `max_base_level`. Grants the
  status points earned across the gained levels and full-heals the character.
  """
  @spec handle_add_base_level(pos_integer(), map()) :: {:noreply, map()}
  def handle_add_base_level(amount, %{game_state: game_state} = state) do
    progression = game_state.stats.progression
    {:ok, job} = job_for(progression)
    old_level = progression.base_level
    new_level = min(old_level + amount, job.max_base_level)
    status_gained = StatPoint.gain(old_level, new_level)
    trait_gained = StatPoint.trait_gain(old_level, new_level)

    progression = %{
      progression
      | base_level: new_level,
        base_exp: 0,
        status_point: progression.status_point + status_gained,
        trait_point: progression.trait_point + trait_gained
    }

    stats =
      %{game_state.stats | progression: progression}
      |> Calculator.calculate_stats(game_state.character_id)
      |> full_heal()

    commit(state, %{game_state | stats: stats}, progression)
  end

  @doc """
  Adds `amount` job levels, clamped to the job's `max_job_level`. Grants one skill
  point per gained level.
  """
  @spec handle_add_job_level(pos_integer(), map()) :: {:noreply, map()}
  def handle_add_job_level(amount, %{game_state: game_state} = state) do
    progression = game_state.stats.progression
    {:ok, job} = job_for(progression)
    old_level = progression.job_level
    new_level = min(old_level + amount, job.max_job_level)

    progression = %{
      progression
      | job_level: new_level,
        job_exp: 0,
        skill_point: progression.skill_point + (new_level - old_level)
    }

    stats =
      Calculator.calculate_stats(
        %{game_state.stats | progression: progression},
        game_state.character_id
      )

    commit(state, %{game_state | stats: stats}, progression)
  end

  @doc """
  Routes a `:progression`-enveloped session message to its handler.
  `PlayerSession`'s `handle_info({:progression, msg}, state)` clause delegates
  here for job changes and stat/skill resets; each head returns the
  GenServer-native `{:noreply, state}` tuple, unwrapping the `{:ok, _}` /
  `{:error, _}` cores of `reset_skills/1` and `reset_stats/1`.
  """
  @spec info(term(), map()) :: {:noreply, map()}
  def info({:change_job, job_id}, state), do: handle_change_job(job_id, state)
  def info({:give_all_skills}, state), do: SkillLearningHandler.give_all_skills(state)

  def info({:reset_skills}, state) do
    case reset_skills(state) do
      {:ok, new_state} -> {:noreply, new_state}
      {:error, _reason} -> {:noreply, state}
    end
  end

  def info({:reset_stats}, state) do
    {:ok, new_state} = reset_stats(state)
    {:noreply, new_state}
  end

  @doc """
  Changes the character's job to `job_id`, recomputes job-dependent stats,
  full-heals, and broadcasts the new class sprite to the player and nearby
  observers.

  Thin wrapper over `apply_job_change/2` kept as the `{:noreply, _}` entry
  point for `PlayerSession`'s `{:change_job, _}` info handler (driven by
  `JobChange.request/2`); an unknown `job_id` leaves `state` untouched.
  """
  @spec handle_change_job(non_neg_integer(), map()) :: {:noreply, map()}
  def handle_change_job(job_id, state) do
    case apply_job_change(job_id, state) do
      {:ok, new_state} -> {:noreply, new_state}
      {:error, _reason} -> {:noreply, state}
    end
  end

  @doc """
  Authoritative core for a job change: validates
  `job_id`, persists required equipment cleanup against the proposed job,
  force-closes vending, drops learned skills outside the new job's tree
  (no skill-point refund, unspent points kept), resets job level/exp to `1`/`0`,
  recomputes job-dependent stats, full-heals, ends statuses granted by dropped
  skills, notifies the client (class
  sprite, refreshed skill list, stat/param sync), persists
  `class`/`learned_skills`/job level, and updates the `UnitRegistry`.

  A change to the current job is a no-op returning `{:ok, state}` unchanged
  (rAthena rejects an unchanged job). Returns `{:error, :unknown_job}` without
  mutating `state` when `job_id` does not resolve to a known job. Returns
  `{:error, :cart_active}` without mutating `state` when the change would drop
  `MC_PUSHCART` (the new job's tree lacks it) while a cart is mounted — the
  player must unload and remove the cart first. A sex-paired `job_id` is first
  resolved to the half matching the character's sex (`sex_adjusted_job/2`).
  """
  @spec apply_job_change(non_neg_integer(), map()) :: {:ok, map()} | {:error, term()}
  def apply_job_change(job_id, %{game_state: game_state} = state) do
    case AvailableJobs.job_id_to_name(job_id) do
      {:ok, _job_name} ->
        job_id |> sex_adjusted_job(game_state.sex) |> do_apply_job_change(state, game_state)

      {:error, :unknown_job_id} ->
        {:error, :unknown_job}
    end
  end

  @doc """
  Whether a change to `job_id` is blocked by a mounted cart: the player has an
  active cart (`cart_type > 0`) and the new job's tree does not include
  `MC_PUSHCART`, so the change would drop the cart-gating skill. Used by the core
  and by `@job` to reject before any mutation.
  """
  @spec cart_blocks_job_change?(map(), non_neg_integer()) :: boolean()
  def cart_blocks_job_change?(%{cart_type: cart_type}, job_id) do
    cart_type > 0 and McPushcart.definition().id not in Map.keys(SkillTree.tree_for(job_id))
  end

  @doc """
  Whether a skill reset is blocked by a mounted cart: a reset refunds
  `MC_PUSHCART`, so any active cart (`cart_type > 0`) blocks it.
  """
  @spec cart_blocks_reset?(map()) :: boolean()
  def cart_blocks_reset?(%{cart_type: cart_type}), do: cart_type > 0

  @doc """
  The job a character of `sex` (`"M"` or `"F"`) actually gets when changing to
  `job_id`. Sex-paired jobs (Bard/Dancer, Clown/Gypsy, Kagerou/Oboro,
  Minstrel/Wanderer, and their baby, transcendent, and later forms) resolve to
  the half matching `sex`; every other job is returned unchanged. Used by the
  core and by `@job`.
  """
  @spec sex_adjusted_job(non_neg_integer(), String.t()) :: non_neg_integer()
  def sex_adjusted_job(job_id, sex) do
    mapid = JobMapid.from_job(job_id)

    case {JobMapid.to_job(mapid, 1), JobMapid.to_job(mapid, 0)} do
      {male, female} when male != female and male > 0 and female > 0 ->
        if sex == "M", do: male, else: female

      _not_paired ->
        job_id
    end
  end

  @doc """
  Refunds the player's learned skills into `skill_point` (rAthena `resetskill` /
  `@resetskill`).

  Reduces `learned_skills` to the exempt set (`SkillTree.reset_skills/1`),
  force-dismounts a mounted Peco-Peco (`KN_RIDING` is never exempt), ends
  statuses granted by the refunded skills, recomputes stats so passive bonuses
  from refunded skills drop (a final recompute after all cleanup, since status
  removals bypass `game_state.stats`), refreshes the client's skill window and
  full stat/param set, persists `learned_skills`/`skill_point`/vitals, and updates
  the `UnitRegistry`.

  Returns `{:error, :cart_active}` without mutating `state` when a cart is mounted
  (a reset refunds `MC_PUSHCART`) — the player must remove the cart first.
  A TaeKwon ranker (`TaekwonRanker.eligible?/3`) is not reset at all: `state`
  is returned as it is, before anything else is checked.
  """
  @spec reset_skills(map()) :: {:ok, map()} | {:error, :cart_active}
  def reset_skills(%{game_state: game_state} = state) do
    cond do
      taekwon_ranker?(game_state) -> {:ok, state}
      cart_blocks_reset?(game_state) -> {:error, :cart_active}
      true -> do_reset_skills(state, game_state)
    end
  end

  @doc """
  Resets the player's stat allocation (rAthena `resetstate` / `@resetstat`):
  classic stats (STR..LUK) drop to `1` and `status_point` is restored to
  `StatPoint.points_at(base_level)` plus the flat `+52` transcendent bonus when
  the character holds a transcendent job; trait stats (POW..CRT) drop to `0` and
  `trait_point` is restored to `StatPoint.trait_points_at(base_level)` plus the
  flat `+7` trait-job grant when the character currently holds a trait job.
  A base level above the job's cap drops to it first. A held TaeKwon Mission
  ends, and its stored target is cleared (`TaekwonMission.clear/1`).
  Recomputes stats, clamps vitals (a lower VIT/INT can drop max HP/SP below the
  current value), then syncs and persists all twelve stat columns and both pools
  through the shared `commit/4` path.
  """
  @spec reset_stats(map()) :: {:ok, map()}
  def reset_stats(%{game_state: game_state} = state) do
    progression = game_state.stats.progression
    {:ok, job} = job_for(progression)

    {new_progression, base_stats} =
      reset_state(progression, game_state.stats.base_stats, job.max_base_level)

    {mission, mission_persist} = TaekwonMission.clear(game_state.taekwon_mission)

    reset =
      StatusManager.recalculate_stats(%{
        game_state
        | stats: %{game_state.stats | progression: new_progression, base_stats: base_stats}
      })

    {:noreply, new_state} =
      commit(
        state,
        %{reset | stats: clamp_vitals(reset.stats), taekwon_mission: mission},
        new_progression,
        mission_persist
      )

    {:ok, new_state}
  end

  @doc """
  Applies the four `resetlvl` action types through the player-session writer.

  Types `1`, `2`, and `4` reset learned skills and therefore reject an active
  cart rather than discard its contents; a TaeKwon ranker keeps its skills.
  Type `3` changes only base level and base experience. Invalid types return
  `{:error, :invalid_reset_type}`.
  """
  @spec reset_level(integer(), map()) ::
          {:ok, map()} | {:error, term()}
  def reset_level(type, %{game_state: game_state} = state) when type in 1..4 do
    if type != 3 and cart_blocks_reset?(game_state) do
      {:error, :cart_active}
    else
      target = reset_level_progression(game_state.stats.progression, type)

      context = %{
        job_id: target.job_id,
        base_level: target.base_level,
        sex: game_state.sex
      }

      with {:ok, preflight_state} <- EquipmentHandler.recheck_requirements(context, state) do
        do_reset_level(type, preflight_state, preflight_state.game_state)
      end
    end
  end

  def reset_level(_type, _state), do: {:error, :invalid_reset_type}

  defp trait_reset_bonus(job_id) do
    if TraitJobs.trait_job?(job_id), do: 7, else: 0
  end

  defp transcendent_reset_bonus(job_id) do
    if JobLineage.transcendent?(job_id), do: @transcendent_status_points, else: 0
  end

  defp do_reset_level(type, state, game_state) do
    previous_game_state = game_state
    progression = game_state.stats.progression
    {progression, dropped_ids} = reset_level_skills(progression, type, game_state)

    state =
      state
      |> dismount_if_losing_riding(dropped_ids)
      |> dismiss_falcon_if_losing_mastery(dropped_ids)
      |> clear_reset_options(type)

    progression = progression |> reset_level_progression(type) |> grant_rebirth_skills(type)
    game_state = state.game_state
    base_stats = reset_level_base_stats(game_state.stats.base_stats, type)
    stats = %{game_state.stats | progression: progression, base_stats: base_stats}

    %{state | game_state: %{game_state | stats: stats}}
    |> cleanup_dropped_skills(dropped_ids)
    |> enforce_weapon_requirements()
    |> finish_reset_level(previous_game_state, type)
  end

  defp reset_level_skills(progression, 3, _game_state), do: {progression, []}

  defp reset_level_skills(progression, _type, game_state) do
    if taekwon_ranker?(game_state) do
      {progression, []}
    else
      reset = SkillTree.reset_skills(progression)
      dropped_ids = Map.keys(progression.learned_skills) -- Map.keys(reset.learned_skills)
      {reset, dropped_ids}
    end
  end

  # A TaeKwon ranker's skills are never reset.
  defp taekwon_ranker?(%{character_id: id, stats: %{progression: progression}}),
    do: TaekwonRanker.eligible?(id, progression.job_id, progression.base_level)

  defp reset_level_progression(progression, 1) do
    %{
      progression
      | base_level: 1,
        job_level: 1,
        base_exp: 0,
        job_exp: 0,
        skill_point: 0,
        trait_point: 0
    }
  end

  defp reset_level_progression(progression, 2) do
    %{
      progression
      | base_level: 1,
        job_level: 1,
        base_exp: 0,
        job_exp: 0,
        skill_point: 0
    }
  end

  defp reset_level_progression(progression, 3),
    do: %{progression | base_level: 1, base_exp: 0}

  defp reset_level_progression(progression, 4),
    do: %{progression | job_level: 1, job_exp: 0}

  defp grant_rebirth_skills(progression, 1) do
    case AvailableJobs.job_id_to_name(progression.job_id) do
      {:ok, :novice_high} ->
        learned_skills =
          Enum.reduce(
            [:nv_firstaid, :nv_trickdead],
            progression.learned_skills,
            &grant_rebirth_skill/2
          )

        %{progression | learned_skills: learned_skills, status_point: 100}

      _other ->
        progression
    end
  end

  defp grant_rebirth_skills(progression, _type), do: progression

  defp grant_rebirth_skill(name, skills) do
    case Catalog.by_name(name) do
      {:ok, definition} -> Map.put(skills, definition.id, 1)
      :error -> skills
    end
  end

  defp reset_level_base_stats(base_stats, 1) do
    %{
      base_stats
      | str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        pow: 0,
        sta: 0,
        wis: 0,
        spl: 0,
        con: 0,
        crt: 0
    }
  end

  defp reset_level_base_stats(base_stats, _type), do: base_stats

  defp clear_reset_options(state, 1) do
    state = if MountHandler.riding?(state), do: MountHandler.force_dismount(state), else: state
    state = if FalconHandler.falcon?(state), do: FalconHandler.force_dismiss(state), else: state
    %{state | game_state: %{state.game_state | option: 0}}
  end

  defp clear_reset_options(state, _type), do: state

  defp finish_reset_level(%{game_state: game_state} = state, previous_game_state, type) do
    stats =
      game_state.stats
      |> Calculator.calculate_stats(game_state.character_id)
      |> clamp_vitals()

    game_state = %{game_state | stats: stats}
    progression = stats.progression

    if type != 3,
      do: MessageRouter.send_to(state.connection_pid, SkillListView.build(progression))

    {:noreply, new_state} =
      commit_from(previous_game_state, state, game_state, progression,
        learned_skills: Learned.dump(progression.learned_skills),
        option: game_state.option
      )

    {:ok, new_state}
  end

  defp do_reset_skills(state, game_state) do
    previous_game_state = game_state
    progression = game_state.stats.progression
    new_progression = SkillTree.reset_skills(progression)
    dropped_ids = Map.keys(progression.learned_skills) -- Map.keys(new_progression.learned_skills)

    dismounted_state = dismount_if_losing_riding(state, dropped_ids)
    dismissed_state = dismiss_falcon_if_losing_mastery(dismounted_state, dropped_ids)
    game_state = dismissed_state.game_state

    stats =
      %{game_state.stats | progression: new_progression}
      |> force_on_refund(new_progression.skill_point > progression.skill_point)
      |> Calculator.calculate_stats(game_state.character_id)

    %{dismissed_state | game_state: %{game_state | stats: stats}}
    |> cleanup_dropped_skills(dropped_ids)
    |> finish_reset_skills(previous_game_state)
  end

  # A reset that refunds points is a full recalculation, even when only active
  # skills were learned.
  defp force_on_refund(stats, true), do: Stats.force_full_recalculation(stats)
  defp force_on_refund(stats, false), do: stats

  defp do_apply_job_change(job_id, state, game_state) do
    progression = game_state.stats.progression

    cond do
      job_id == progression.job_id ->
        {:ok, state}

      TraitJobs.change_allowed?(progression, job_id) != :ok ->
        {:error, :requirements_not_met}

      cart_blocks_job_change?(game_state, job_id) ->
        {:error, :cart_active}

      true ->
        context = %{
          job_id: job_id,
          base_level: progression.base_level,
          sex: game_state.sex
        }

        with {:ok, preflight_state} <- EquipmentHandler.recheck_requirements(context, state) do
          change_to_job(job_id, preflight_state)
        end
    end
  end

  # After equipment preflight, preserve the established job-change order:
  # force-close vending, drop skills outside the new tree, dismount or dismiss
  # companions tied to dropped skills, reset job progression, clean statuses,
  # then notify and persist.
  defp change_to_job(job_id, state) do
    previous_game_state = state.game_state
    {:ok, closed_state} = VendingHandler.close_shop(state, :job_change)
    game_state = closed_state.game_state
    progression = game_state.stats.progression

    {kept_skills, dropped_ids} = prune_skills(progression.learned_skills, job_id)
    old_job_id = progression.job_id

    dismounted_state = dismount_if_losing_riding(closed_state, dropped_ids)
    dismissed_state = dismiss_falcon_if_losing_mastery(dismounted_state, dropped_ids)
    game_state = dismissed_state.game_state

    new_progression = %{
      progression
      | job_id: job_id,
        job_change_levels: LearningJob.on_change(progression, job_id),
        learned_skills: kept_skills,
        job_level: 1,
        job_exp: 0
    }

    {:ok, job} = job_for(new_progression)

    {new_progression, base_stats, reset?} =
      settle_job_change_points(
        new_progression,
        game_state.stats.base_stats,
        old_job_id,
        job.max_base_level
      )

    {mission, mission_persist} =
      if reset?,
        do: TaekwonMission.clear(game_state.taekwon_mission),
        else: {game_state.taekwon_mission, []}

    stats =
      Calculator.calculate_stats(
        %{game_state.stats | progression: new_progression, base_stats: base_stats},
        game_state.character_id
      )

    game_state = %{game_state | stats: stats, taekwon_mission: mission}

    %{dismissed_state | game_state: game_state}
    |> cleanup_dropped_skills(dropped_ids)
    |> enforce_weapon_requirements()
    |> finish_job_change(job_id, previous_game_state, mission_persist)
  end

  # The job change's point settlement, in the reference's order: a base level
  # above the new job's cap drops to it, with no base experience, through a
  # stat reset; then the transcendent and trait pools settle. Returns whether
  # a stat reset ran.
  defp settle_job_change_points(progression, base_stats, old_job_id, max_level) do
    new_job_id = progression.job_id

    settled =
      if progression.base_level > max_level do
        capped = %{progression | base_level: max_level, base_exp: 0}
        {progression, base_stats} = reset_state(capped, base_stats, max_level)
        {progression, base_stats, true}
      else
        {progression, base_stats, false}
      end

    settled
    |> settle_transcendent(old_job_id, new_job_id, max_level)
    |> settle_trait(old_job_id, new_job_id, max_level)
  end

  # The stat reset (`resetstate`) of the job in `progression`: a base level
  # above the job's cap drops to it, the status and trait pools refill from the
  # level tables (plus 52 for a transcendent job and 7 for a trait job), the six
  # classic stats go to 1 and the six trait stats to 0.
  defp reset_state(progression, base_stats, max_level) do
    base_level = min(progression.base_level, max_level)
    job_id = progression.job_id

    progression = %{
      progression
      | base_level: base_level,
        status_point: StatPoint.points_at(base_level) + transcendent_reset_bonus(job_id),
        trait_point: StatPoint.trait_points_at(base_level) + trait_reset_bonus(job_id)
    }

    base_stats = %{
      base_stats
      | str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        pow: 0,
        sta: 0,
        wis: 0,
        spl: 0,
        con: 0,
        crt: 0
    }

    {progression, base_stats}
  end

  @spec prune_skills(Learned.t(), non_neg_integer()) :: {Learned.t(), [non_neg_integer()]}
  defp prune_skills(learned_skills, job_id) do
    kept_ids =
      (job_id |> SkillTree.tree_for() |> Map.keys()) ++
        SkillTree.permanent_skill_ids(learned_skills)

    {kept, dropped} = Map.split(learned_skills, kept_ids)
    {kept, Map.keys(dropped)}
  end

  # Grant +52 on entering a transcendent class from a normal one, and take the
  # 52 back when leaving one; with fewer than 52 left the stats are reset instead.
  defp settle_transcendent({progression, base_stats, reset?}, old_job_id, new_job_id, max_level) do
    cond do
      JobLineage.transcendent?(new_job_id) and not JobLineage.transcendent?(old_job_id) ->
        status_point = progression.status_point + @transcendent_status_points
        {%{progression | status_point: status_point}, base_stats, reset?}

      JobLineage.transcendent?(old_job_id) and not JobLineage.transcendent?(new_job_id) and
          progression.status_point < @transcendent_status_points ->
        {progression, base_stats} = reset_state(progression, base_stats, max_level)
        {progression, base_stats, true}

      JobLineage.transcendent?(old_job_id) and not JobLineage.transcendent?(new_job_id) ->
        status_point = progression.status_point - @transcendent_status_points
        {%{progression | status_point: status_point}, base_stats, reset?}

      true ->
        {progression, base_stats, reset?}
    end
  end

  # Grant +7 on entering a trait job from a non-trait job, and empty the pool
  # when leaving one (the trait stats stay); with fewer than 7 left the stats
  # are reset instead. Trait->trait and non-trait->non-trait keep the pool.
  defp settle_trait({progression, base_stats, reset?}, old_job_id, new_job_id, max_level) do
    cond do
      TraitJobs.trait_job?(new_job_id) and not TraitJobs.trait_job?(old_job_id) ->
        {%{progression | trait_point: progression.trait_point + 7}, base_stats, reset?}

      TraitJobs.trait_job?(old_job_id) and not TraitJobs.trait_job?(new_job_id) and
          progression.trait_point < 7 ->
        {progression, base_stats} = reset_state(progression, base_stats, max_level)
        {progression, base_stats, true}

      TraitJobs.trait_job?(old_job_id) and not TraitJobs.trait_job?(new_job_id) ->
        {%{progression | trait_point: 0}, base_stats, reset?}

      true ->
        {progression, base_stats, reset?}
    end
  end

  # Force-dismounts a mounted Peco-Peco when KN_RIDING is among the dropped
  # skills, shared by job change (dropped via prune_skills/2 against the new
  # job's tree) and skill reset (dropped via SkillTree.reset_skills/1's
  # refund). Unlike the cart gate this never blocks the change/reset - it only
  # runs the dismount side effect before the caller's stats recompute.
  @spec dismount_if_losing_riding(map(), [non_neg_integer()]) :: map()
  defp dismount_if_losing_riding(state, dropped_ids) do
    if KnRiding.definition().id in dropped_ids and MountHandler.riding?(state) do
      MountHandler.force_dismount(state)
    else
      state
    end
  end

  # Falconry Mastery lost to a refund/job change force-dismisses the Falcon
  # the same way; SC_FALCON grants no stats, so only the option bit and the
  # display mirror move.
  @spec dismiss_falcon_if_losing_mastery(map(), [non_neg_integer()]) :: map()
  defp dismiss_falcon_if_losing_mastery(state, dropped_ids) do
    if HtFalcon.definition().id in dropped_ids and FalconHandler.falcon?(state) do
      FalconHandler.force_dismiss(state)
    else
      state
    end
  end

  # Ends the statuses granted by the dropped/refunded skills, on the player only,
  # shared by job change and skill reset. Cart handling is not needed here: a
  # change/reset that would drop MC_PUSHCART while a cart is mounted is rejected
  # up front (see `cart_blocks_job_change?/2` / `cart_blocks_reset?/1`).
  defp cleanup_dropped_skills(%{game_state: gs} = state, dropped_ids) do
    end_dropped_statuses(gs.character_id, dropped_ids)
    DyeHandler.reconcile(state)
  end

  # A skill's granted SC is a field on its `skill_db` record. For each dropped skill,
  # look up its `Definition.status` in the catalog and end that status on the player
  # if the skill grants one.
  defp end_dropped_statuses(char_id, dropped_ids) do
    for skill_id <- dropped_ids,
        {:ok, %{status: status}} when not is_nil(status) <- [Catalog.by_id(skill_id)] do
      StatusInterpreter.remove_status(:player, char_id, status)
    end
  end

  # Ends any active status whose `require_weapon` list no longer includes the
  # currently wielded weapon type, derived the same way `Stats` derives it.
  defp enforce_weapon_requirements(%{game_state: game_state} = state) do
    weapon_type = Stats.weapon_type(game_state.stats.equipment)
    StatusInterpreter.enforce_weapon_requirements(:player, game_state.character_id, weapon_type)
    state
  end

  # Unconditionally recomputes stats against the final state (after cart,
  # equipment and status cleanup) before healing/persisting: status removals go
  # straight to StatusStorage without touching `game_state.stats`, so the modifier
  # snapshot is only correct after this recompute. Then full-heals so the
  # deliberate job-change heal reflects the new max HP/SP. The whole look is
  # redrawn on the new body: base, hair, palette and body (the body style
  # resets to the job), then, after the stat sync, every equipment slot.
  defp finish_job_change(state, job_id, previous_game_state, mission_persist) do
    %{game_state: game_state} = state = DyeHandler.reconcile(state)

    stats =
      game_state.stats
      |> Calculator.calculate_stats(game_state.character_id)
      |> full_heal()
      |> fill_ap()

    view_clothes_color = LookType.cap_clothes_color(game_state.clothes_color)
    game_state = %{game_state | stats: stats, view_clothes_color: view_clothes_color}
    progression = stats.progression

    StatusSync.send_param(state.connection_pid, StatusParams.job_level(), progression.job_level)
    push_ap_params(state.connection_pid, stats)
    send_look(state, game_state, LookType.base(), job_id)
    send_look(state, game_state, LookType.hair(), game_state.hair)
    send_look(state, game_state, LookType.clothes_color(), game_state.view_clothes_color)
    send_look(state, game_state, LookType.body2(), job_id)
    MessageRouter.send_to(state.connection_pid, SkillListView.build(progression))

    {:noreply, new_state} =
      commit_from(
        previous_game_state,
        state,
        game_state,
        progression,
        [
          class: job_id,
          job_change_levels: progression.job_change_levels,
          learned_skills: Learned.dump(progression.learned_skills)
        ] ++
          mission_persist
      )

    game_state.character_id
    |> Appearance.equipment_looks(stats.equipment, StatusDisplay.player_option(game_state))
    |> Enum.each(&send_sprite(state, game_state, &1))

    {:ok, new_state}
  end

  # Same unconditional final recompute as the job-change path (dropped-skill
  # status removals bypass `game_state.stats`). No full heal on a reset, but the
  # vitals are clamped in case a removed buff (e.g. Angelus) lowered max HP/SP
  # below the current values, then the recomputed stats are synced to the client
  # and persisted through the shared `commit/4` path.
  defp finish_reset_skills(%{game_state: game_state} = state, previous_game_state) do
    stats =
      game_state.stats
      |> Calculator.calculate_stats(game_state.character_id)
      |> clamp_vitals()

    game_state = %{game_state | stats: stats}
    progression = stats.progression

    MessageRouter.send_to(state.connection_pid, SkillListView.build(progression))

    {:noreply, new_state} =
      commit_from(previous_game_state, state, game_state, progression,
        learned_skills: Learned.dump(progression.learned_skills)
      )

    {:ok, new_state}
  end

  # The owner's look goes straight to its connection, in this turn, so a later
  # palette write the owner makes cannot be overtaken by it.
  defp send_look(state, game_state, type, val) do
    send_sprite(state, game_state, %SpriteChange{
      gid: game_state.character_id,
      type: type,
      val: val,
      val2: 0
    })
  end

  defp send_sprite(state, game_state, sprite) do
    MessageRouter.send_to(state.connection_pid, sprite)
    Broadcast.to_visible_players(game_state, sprite, exclude_id: game_state.character_id)
  end

  defp commit(state, game_state, progression, extra_persist \\ []) do
    commit_from(state.game_state, state, game_state, progression, extra_persist)
  end

  defp commit_from(previous_game_state, state, game_state, progression, extra_persist) do
    new_state = %{state | game_state: game_state}

    sync_client(new_state, progression)
    persisted = persist(game_state, extra_persist)
    new_state = StateCommit.commit(%{state | game_state: previous_game_state}, game_state)

    PlayerEvents.progression_changed(game_state.character_id)

    # A class change refreshes the TaeKwon board only once its row is written.
    if Keyword.has_key?(extra_persist, :class) and match?({:ok, _}, persisted) do
      TaekwonBoard.job_changed(
        game_state.character_id,
        previous_game_state.stats.progression.job_id,
        progression.job_id,
        game_state.fame
      )
    end

    {:noreply, new_state}
  end

  defp full_heal(stats) do
    current = %{
      stats.current_state
      | hp: stats.derived_stats.max_hp,
        sp: stats.derived_stats.max_sp
    }

    %{stats | current_state: current}
  end

  # A job change starts AP full at the recomputed max (spec: AP starts full).
  # Non-trait jobs have max_ap 0, so this clears any stale AP on leaving.
  defp fill_ap(stats) do
    %{stats | current_state: %{stats.current_state | ap: stats.derived_stats.max_ap}}
  end

  # Pushes the AP pool and the flat trait-stat raise-cost indicators (upow..ucrt = 1)
  # after a job change; trait_point itself already flows through sync_client.
  defp push_ap_params(connection_pid, stats) do
    StatusSync.send_params(connection_pid, %{
      StatusParams.ap() => stats.current_state.ap,
      StatusParams.max_ap() => stats.derived_stats.max_ap,
      StatusParams.upow() => 1,
      StatusParams.usta() => 1,
      StatusParams.uwis() => 1,
      StatusParams.uspl() => 1,
      StatusParams.ucon() => 1,
      StatusParams.ucrt() => 1
    })
  end

  # Caps current HP/SP at the (possibly reduced) maxima without healing, for the
  # skill-reset path where a removed buff can lower max HP/SP below the current
  # value.
  defp clamp_vitals(stats) do
    current = %{
      stats.current_state
      | hp: min(stats.current_state.hp, stats.derived_stats.max_hp),
        sp: min(stats.current_state.sp, stats.derived_stats.max_sp)
    }

    %{stats | current_state: current}
  end

  defp sync_client(state, progression) do
    game_state = state.game_state
    StatusSync.send_stat_updates(state.connection_pid, game_state.stats)

    StatusSync.send_params(state.connection_pid, %{
      StatusParams.next_base_exp() => Leveling.next_base_exp(progression),
      StatusParams.next_job_exp() => Leveling.next_job_exp(progression),
      StatusParams.skill_point() => progression.skill_point,
      StatusParams.status_point() => progression.status_point,
      StatusParams.trait_point() => progression.trait_point,
      StatusParams.weight() => Weight.current_weight(game_state.inventory),
      StatusParams.max_weight() => Weight.max_weight(game_state.stats)
    })
  end

  defp persist(game_state, extra) do
    stats = game_state.stats

    fields =
      %{
        base_level: stats.progression.base_level,
        job_level: stats.progression.job_level,
        base_exp: stats.progression.base_exp,
        job_exp: stats.progression.job_exp,
        hp: stats.current_state.hp,
        sp: stats.current_state.sp,
        max_hp: stats.derived_stats.max_hp,
        max_sp: stats.derived_stats.max_sp,
        skill_point: stats.progression.skill_point,
        status_point: stats.progression.status_point,
        trait_point: stats.progression.trait_point,
        str: stats.base_stats.str,
        agi: stats.base_stats.agi,
        vit: stats.base_stats.vit,
        int: stats.base_stats.int,
        dex: stats.base_stats.dex,
        luk: stats.base_stats.luk,
        ap: stats.current_state.ap,
        max_ap: stats.derived_stats.max_ap,
        pow: stats.base_stats.pow,
        sta: stats.base_stats.sta,
        wis: stats.base_stats.wis,
        spl: stats.base_stats.spl,
        con: stats.base_stats.con,
        crt: stats.base_stats.crt
      }
      |> Map.merge(Map.new(extra))

    case CharacterPersistence.update_character(game_state.character_id, fields,
           async: not Map.has_key?(fields, :class)
         ) do
      {:error, reason} ->
        Logger.error(
          "Failed to update character #{game_state.character_id}: #{inspect(reason)}, fields: #{inspect(fields)}"
        )

      result ->
        result
    end
  end

  defp job_for(progression) do
    with {:ok, name} <- AvailableJobs.job_id_to_name(progression.job_id) do
      JobManagement.get_job_by_name(name)
    end
  end
end
