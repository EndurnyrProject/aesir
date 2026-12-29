defmodule Aesir.ZoneServer.Unit.Player.Handlers.ExperienceHandler do
  @moduledoc """
  Awards combat experience and resolves the resulting level-ups for a player
  session.

  Experience is applied through the pure `Leveling` module. When base levels are
  gained the character is healed to full, a Super Novice's spent guardian
  angel is armed again and an angel blesses the Super Novice and TaeKwon
  classes: level 1 Impositio Manus, Suffragium, Kyrie Eleison, Magnificat and
  Gloria for 2 minutes, or level 10 Blessing and Increase AGI for 10 minutes.
  Job levels grant skill points.
  Recalculated stats, experience bars and skill points are pushed to the client
  and persisted.

  Percent EXP sources — the `:exp_rate`/`:job_exp_rate` status modifiers and
  the per-race/per-class equipment bonuses of a mob kill — stack **additively** into a single
  percentage applied once to the incoming amount, rather than as successive
  multiplications. Two 10% sources therefore grant 20%, not 21%, and the amount
  is truncated exactly once instead of once per source.
  """

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.StatusParams
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Guild.Tax
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrKyrie
  alias Aesir.ZoneServer.Mmo.StatPoint
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync

  @first_job_mask 0xFF
  @super_novice_angel_ms 120_000
  @taekwon_angel_ms 600_000

  @doc """
  Applies gained base/job experience to the session, leveling up as needed.

  Equivalent to `handle_gain_exp/5` with no source race or class: used by
  experience that did not come from a kill (script rewards), which no equipment
  kill bonus applies to.
  """
  @spec handle_gain_exp(non_neg_integer(), non_neg_integer(), map()) :: {:noreply, map()}
  def handle_gain_exp(base_amount, job_amount, state) do
    handle_gain_exp(base_amount, job_amount, nil, nil, state)
  end

  @doc """
  Applies gained base/job experience from killing a mob of race `mob_race` and
  class `mob_class`, leveling up as needed.

  The matching and wildcard race/class equipment bonuses are added to the flat
  `:exp_rate` / `:job_exp_rate` status percentages before the single rate
  application. They boost base and job experience alike. A `nil` source axis
  grants no equipment bonus.
  """
  @spec handle_gain_exp(
          non_neg_integer(),
          non_neg_integer(),
          atom() | nil,
          atom() | nil,
          map()
        ) :: {:noreply, map()}
  def handle_gain_exp(
        base_amount,
        job_amount,
        mob_race,
        mob_class,
        %{game_state: game_state} = state
      ) do
    char_id = game_state.character_id
    old_base_level = game_state.stats.progression.base_level
    old_job_level = game_state.stats.progression.job_level

    modifiers = ModifierCalculator.get_all_modifiers(:player, char_id)

    exp_rate =
      Map.get(modifiers, :exp_rate, 0) +
        exp_add_race(game_state.stats, mob_race) +
        exp_add_class(game_state.stats, mob_class)

    job_exp_rate = Map.get(modifiers, :job_exp_rate, 0)

    # Guild tax is deducted from the rate-scaled reward BEFORE personal
    # status/equipment EXP bonuses; the boosts then apply to the remainder.
    {base_amount, guild_taxed} = Tax.apply(game_state, base_amount)
    Tax.contribute_async(game_state.guild_id, char_id, guild_taxed)

    base_amount = boost_exp(base_amount, 100 + exp_rate)
    job_amount = boost_exp(job_amount, 100 + exp_rate + job_exp_rate)

    {progression, base_gained, job_gained} =
      Leveling.apply_exp(game_state.stats.progression, base_amount, job_amount)

    status_gained = StatPoint.gain(old_base_level, progression.base_level)
    trait_gained = StatPoint.trait_gain(old_base_level, progression.base_level)

    progression = %{
      progression
      | skill_point: progression.skill_point + job_gained,
        status_point: progression.status_point + status_gained,
        trait_point: progression.trait_point + trait_gained
    }

    stats =
      %{game_state.stats | progression: progression}
      |> Calculator.calculate_stats(char_id)
      |> maybe_full_heal(base_gained)

    game_state = rearm_guardian_angel(%{game_state | stats: stats}, base_gained)
    new_state = %{state | game_state: game_state}

    sync_client(new_state, progression)
    persist(char_id, stats)
    new_state = state |> StateCommit.commit(game_state) |> angel_blessing(base_gained)

    if Metrics.enabled?() do
      before = state.game_state.stats.progression

      record_gain("base", before.base_exp, progression.base_exp, base_gained, fn offset ->
        Leveling.next_base_exp(%{before | base_level: before.base_level + offset})
      end)

      record_gain("job", before.job_exp, progression.job_exp, job_gained, fn offset ->
        Leveling.next_job_exp(%{before | job_level: before.job_level + offset})
      end)
    end

    # Announce a base/job level-up (skip the far more frequent no-level-change
    # EXP ticks) so reactors like quest-icon bubbles can respond.
    if progression.base_level != old_base_level or progression.job_level != old_job_level do
      PlayerEvents.progression_changed(char_id)
    end

    {:noreply, new_state}
  end

  # The bar wraps at each level and stops growing at the EXP cap.
  defp record_gain(track, previous, current, levels, threshold) do
    amount =
      Enum.reduce(0..(levels - 1)//1, current - previous, fn offset, sum ->
        sum + threshold.(offset)
      end)

    if amount > 0,
      do: Metrics.record(:"aesir.player.experience", amount, %{track: track, direction: "gain"})

    if levels > 0, do: Metrics.record(:"aesir.player.levels", levels, %{track: track})
  end

  defp boost_exp(amount, _pct) when amount <= 0, do: amount
  defp boost_exp(amount, pct), do: max(1, div(amount * pct, 100))

  # Percent EXP the worn equipment grants against `mob_race`, summing the
  # race-specific entry with the wildcard one the way every other equipment
  # family reads.
  defp exp_add_race(_stats, nil), do: 0

  defp exp_add_race(stats, mob_race) do
    equipment = stats.modifiers.equipment
    race = bonus_race(mob_race)

    Map.get(equipment, {:exp_add_race, race}, 0) +
      Map.get(equipment, {:exp_add_race, :all}, 0)
  end

  # The mob data spells the player race `:player`, while the item-script race
  # vocabulary (and every other combat race read) spells it `:player_human`.
  defp bonus_race(:player), do: RaceModifiers.player_race()
  defp bonus_race(race) when is_atom(race), do: race

  defp exp_add_class(_stats, nil), do: 0

  defp exp_add_class(stats, mob_class) do
    equipment = stats.modifiers.equipment

    Map.get(equipment, {:exp_add_class, mob_class}, 0) +
      Map.get(equipment, {:exp_add_class, :all}, 0)
  end

  defp rearm_guardian_angel(game_state, 0), do: game_state

  defp rearm_guardian_angel(game_state, _base_gained),
    do: RevivalHandler.rearm_guardian_angel(game_state)

  defp angel_blessing(state, 0), do: state

  defp angel_blessing(%{game_state: %{character_id: id, stats: stats}} = state, _base_gained) do
    stats
    |> angel_statuses()
    |> Enum.reduce(state, fn {status_id, params}, state ->
      {:reply, _outcome, state} =
        StatusManager.handle_apply_status(status_id, [caster_id: id] ++ params, state)

      state
    end)
  end

  defp angel_statuses(%{progression: %{job_id: job_id}, derived_stats: %{max_hp: max_hp}}) do
    cond do
      JobLineage.super_novice_classed?(job_id) ->
        duration = [duration: @super_novice_angel_ms]

        [
          sc_impositio: [val1: 1, val2: 5] ++ duration,
          sc_suffragium: [val1: 1] ++ duration,
          sc_kyrie: PrKyrie.barrier(max_hp, 1) ++ duration,
          sc_magnificat: [val1: 1] ++ duration,
          sc_gloria: [val1: 1] ++ duration
        ]

      Bitwise.band(JobMapid.from_job(job_id), @first_job_mask) == JobMapid.from_job(:taekwon) ->
        duration = [duration: @taekwon_angel_ms]

        [
          sc_blessing: [val1: 10, val2: 10] ++ duration,
          sc_increaseagi: [val1: 10, val2: 12] ++ duration
        ]

      true ->
        []
    end
  end

  defp maybe_full_heal(stats, 0), do: stats

  defp maybe_full_heal(stats, _base_gained) do
    current = %{
      stats.current_state
      | hp: stats.derived_stats.max_hp,
        sp: stats.derived_stats.max_sp
    }

    %{stats | current_state: current}
  end

  defp sync_client(state, progression) do
    StatusSync.send_stat_updates(state.connection_pid, state.game_state.stats)

    StatusSync.send_params(state.connection_pid, %{
      StatusParams.next_base_exp() => Leveling.next_base_exp(progression),
      StatusParams.next_job_exp() => Leveling.next_job_exp(progression),
      StatusParams.skill_point() => progression.skill_point,
      StatusParams.status_point() => progression.status_point,
      StatusParams.trait_point() => progression.trait_point
    })
  end

  defp persist(char_id, stats) do
    CharacterPersistence.update_character(
      char_id,
      %{
        base_level: stats.progression.base_level,
        job_level: stats.progression.job_level,
        base_exp: stats.progression.base_exp,
        job_exp: stats.progression.job_exp,
        hp: stats.current_state.hp,
        sp: stats.current_state.sp,
        ap: stats.current_state.ap,
        max_hp: stats.derived_stats.max_hp,
        max_sp: stats.derived_stats.max_sp,
        max_ap: stats.derived_stats.max_ap,
        skill_point: stats.progression.skill_point,
        status_point: stats.progression.status_point,
        trait_point: stats.progression.trait_point
      },
      async: true
    )
  end
end
