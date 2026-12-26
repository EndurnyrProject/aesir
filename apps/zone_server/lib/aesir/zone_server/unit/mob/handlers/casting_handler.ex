defmodule Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler do
  @moduledoc """
  Handles a mob's skill-cast lifecycle: starting a cast, resolving it on
  completion, and aborting it on a forced interrupt or on active damage when
  its row is cancelable. A status that lands mid-cast does not interrupt it;
  the cast is judged when it completes. A cast's end and its cancel both start
  the mob's attack delay; a cast's end also rests its AI for its attack motion.
  Extracted from MobSession to improve modularity and maintainability.

  Cross-references `Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler` to
  reschedule the AI tick after a cast resolves; `AiHandler` calls back into
  this module to start a cast and to gate/abort a locked AI tick.
  """

  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.MobSkill.Db, as: MobSkillDb
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor, as: MobSkillExecutor
  alias Aesir.ZoneServer.Mmo.Skill.Catalog, as: SkillCatalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.SpawnView
  alias Aesir.ZoneServer.Unit.Mob.StateCommit

  @doc """
  Starts a cast for `row`, either firing instantly (0 cast time) or locking
  the mob and scheduling `{:casting, :complete}`. A status that denies the
  skill, or a row whose target the cast start refuses
  (`MobSkillExecutor.cast_target/2`: missing, on another map or detached by a
  warp, out of range, behind a wall) rejects the cast before anything is
  shown or spent, as does a unit target concealed from the mob. The chosen
  unit target, or a ground skill's chosen cell, is pinned for the bar,
  completion and followers; changing the mob's AI intent never retargets a
  cast already begun.
  """
  @spec begin_cast(MobState.t(), MobSkillDb.row(), integer()) :: {:ok | :rejected, MobState.t()}
  def begin_cast(state, row, now) do
    with true <- can_use_skill?(state, row),
         {:ok, target} <- MobSkillExecutor.cast_target(state, row),
         preparing = %{state | casting: pinned_casting(row, target)},
         true <- target_reachable?(preparing, row) do
      start_cast(preparing, row, now)
    else
      _refused -> {:rejected, state}
    end
  end

  defp pinned_casting(row, {:ground, _x, _y, _area} = cell), do: %{row: row, ground_target: cell}
  defp pinned_casting(row, {:unit, _type, _id} = unit), do: %{row: row, unit_target: unit}

  defp start_cast(state, %{cast_time: 0} = row, now) do
    MobSkillExecutor.broadcast_casting(state, row)

    if can_use_skill?(state, row) do
      previous_hp = state.hp
      signal = MobSkillExecutor.run_cast(state, row, :cast_begin)

      state =
        signal
        |> executed_state(state)
        |> hold_walk(signal, row)
        |> finish_action_delay(signal, now)

      {:ok,
       %{state | last_skill_id: current_skill(signal, row)}
       |> MobState.put_skill_cooldown(row.skill_id, now + row.delay)
       |> MobState.clear_casting()
       |> start_attack_delay()
       |> MobState.rest(now)
       |> commit_with_hp_update(previous_hp)}
    else
      MobSkillExecutor.broadcast_cast_cancel(state)
      {:rejected, MobState.clear_casting(state)}
    end
  end

  defp start_cast(state, row, now) do
    MobSkillExecutor.broadcast_casting(state, row)

    if can_use_skill?(state, row) do
      timer_ref = Process.send_after(self(), {:casting, :complete}, row.cast_time)

      casting =
        Map.merge(state.casting, %{complete_at: now + row.cast_time, timer_ref: timer_ref})

      {:ok,
       state
       |> Map.put(:last_skill_id, row.skill_id)
       |> MobState.set_casting(casting)
       |> StateCommit.commit()}
    else
      MobSkillExecutor.broadcast_cast_cancel(state)
      {:rejected, MobState.clear_casting(state)}
    end
  end

  @doc """
  Resolves a `{:casting, :complete}` timer firing: dead and no-longer-casting
  mobs drop it, a live cast executes through the completion check and writes
  its cooldown, then the AI tick is rescheduled. A cast refused before its
  effect ran leaves the mob without a current skill.
  """
  @spec handle_cast_complete(MobState.t()) :: {:noreply, MobState.t()}
  def handle_cast_complete(%{is_dead: true} = state), do: {:noreply, state}

  def handle_cast_complete(%{casting: nil} = state), do: {:noreply, state}

  def handle_cast_complete(%{casting: %{row: row}} = state) do
    # A caster that can no longer complete the cast, or an invalidated target,
    # surfaces as {:error, _} from the Executor: a clean abort with no packet.
    # The cooldown is written in every case so a failed cast cannot be
    # instantly re-rolled every tick.
    previous_hp = state.hp
    signal = MobSkillExecutor.run_cast(state, row, :cast_end)
    now = System.system_time(:millisecond)

    state =
      signal
      |> executed_state(state)
      |> hold_walk(signal, row)
      |> finish_action_delay(signal, now)

    updated_state =
      %{state | last_skill_id: current_skill(signal, row)}
      |> MobState.put_skill_cooldown(row.skill_id, now + row.delay)
      |> MobState.clear_casting()
      |> start_attack_delay()
      |> MobState.rest(now)

    if updated_state.ai_timer_ref, do: Process.cancel_timer(updated_state.ai_timer_ref)

    {:noreply,
     updated_state |> AiHandler.schedule_ai_tick() |> commit_with_hp_update(previous_hp)}
  end

  @doc """
  Force-cancels the mob's in-flight cast for an `{:casting, :interrupt}` call
  and reports what was cancelled. See
  `Aesir.ZoneServer.Unit.Mob.MobSession.interrupt_cast/1` for the full
  contract.
  """
  @spec handle_interrupt_cast(MobState.t()) ::
          {:reply,
           {:ok, %{skill: String.t(), skill_id: integer(), level: pos_integer()}}
           | {:error, :not_casting}, MobState.t()}
  def handle_interrupt_cast(%{is_dead: true} = state) do
    # A dying mob keeps its cast descriptor (handle_death/2 does not clear it)
    # and its process lingers until :terminate, so guard the same way
    # {:casting, :complete} does rather than let a corpse report a live cast.
    {:reply, {:error, :not_casting}, state}
  end

  def handle_interrupt_cast(%{casting: nil} = state) do
    {:reply, {:error, :not_casting}, state}
  end

  def handle_interrupt_cast(%{casting: %{row: row}} = state) do
    identity = %{skill: row.skill, skill_id: row.skill_id, level: row.level}
    {:reply, {:ok, identity}, abort_cast(state)}
  end

  @doc """
  Cancels the in-flight cast on active damage (`DamageShared.active_damage?/1`
  over `damage_info`) when its row is cancelable (`interrupt_cancelable/1`).
  Anything else passes through unchanged.
  """
  @spec interrupt_on_damage(MobState.t(), map()) :: MobState.t()
  def interrupt_on_damage(state, damage_info) do
    if DamageShared.active_damage?(damage_info), do: interrupt_cancelable(state), else: state
  end

  @doc """
  Cancels a living mob's in-flight cast when its row is cancelable, as
  `abort_cast/1` does (active damage, a landed Provoke). A non-cancelable cast,
  a dead mob's lingering descriptor or no cast passes through unchanged.
  """
  @spec interrupt_cancelable(MobState.t()) :: MobState.t()
  def interrupt_cancelable(%{is_dead: false, casting: %{row: %{cancelable: true}}} = state),
    do: abort_cast(state)

  def interrupt_cancelable(state), do: state

  # A skill that changed its caster hands back the mob's new state.
  defp executed_state({:ran, {:ok, %MobState{} = executed}}, _state), do: executed
  defp executed_state(_signal, state), do: state

  # A cast refused before its effect ran leaves the mob without a current skill.
  defp current_skill({:refused, _reason}, _row), do: nil
  defp current_skill({:ran, _result}, row), do: row.skill_id

  defp commit_with_hp_update(state, previous_hp) do
    committed = StateCommit.commit(state)
    if committed.hp != previous_hp, do: SpawnView.notify_hp_update(committed)
    committed
  end

  # A monster's walk waits only for the skill's own walk delay, and a
  # status-immune one's never does.
  defp hold_walk(state, {:ran, _result}, row) do
    with {:ok, definition} <- SkillCatalog.by_id(row.skill_id),
         delay when delay > 0 <-
           Definition.table_at_level(definition.after_cast_walk_delay, row.level),
         false <- MobState.status_immune?(state) do
      MobState.apply_walk_delay(state, delay, HitStop.now())
    else
      _unheld -> state
    end
  end

  defp hold_walk(state, {:refused, _reason}, _row), do: state

  # Monsters bypass skill-specific action delays, retaining the 100 ms minimum
  # once the effect ran, whatever it returned.
  defp finish_action_delay(state, {:refused, _reason}, now),
    do: %{state | act_delay_until: now}

  defp finish_action_delay(state, {:ran, _result}, now),
    do: %{state | act_delay_until: max(state.act_delay_until || now, now + 100)}

  # The reference sets a monster's attack delay when a cast ends or is cancelled.
  defp start_attack_delay(state),
    do: MobState.start_attack_delay(state, System.system_time(:millisecond))

  defp can_use_skill?(state, row) do
    StatusInterpreter.can_use_skill?(:mob, state.instance_id, row.skill_id)
  end

  # A cast begins only against a unit target its caster can reach through the
  # target's concealment.
  defp target_reachable?(state, row),
    do: MobSkillExecutor.check_target(state, row, :cast_begin) == :ok

  @doc """
  Aborts an in-flight cast cleanly: cancels the pending `{:casting, :complete}`
  timer so a stale one cannot fire against a later cast, tears down the
  client's cast bar, writes the skill's delay cooldown (mirroring the
  completion path so there is no instant re-roll), and clears the cast
  descriptor and starts the attack delay. No damage or effect fires. Every
  forced interrupt funnels through here, so the CastCancel is unconditional.
  """
  @spec abort_cast(MobState.t()) :: MobState.t()
  def abort_cast(%{casting: %{row: row} = casting} = state) do
    case Map.get(casting, :timer_ref) do
      nil -> :ok
      ref -> Process.cancel_timer(ref)
    end

    MobSkillExecutor.broadcast_cast_cancel(state)

    now = System.system_time(:millisecond)

    %{state | act_delay_until: now}
    |> MobState.put_skill_cooldown(row.skill_id, now + row.delay)
    |> MobState.clear_casting()
    |> start_attack_delay()
    |> StateCommit.commit()
  end

  @doc """
  Cancels the monster's in-flight cast for a form change.

  The cast ends with its bar torn down and the attack delay restarted, but no
  skill delay is written: the form change drops every cooldown immediately
  afterwards, so none of them may be re-established here. A monster with no
  in-flight cast passes through unchanged.
  """
  @spec cancel_cast_for_form_change(MobState.t()) :: MobState.t()
  def cancel_cast_for_form_change(%{casting: %{row: _row} = casting} = state) do
    case Map.get(casting, :timer_ref) do
      nil -> :ok
      ref -> Process.cancel_timer(ref)
    end

    MobSkillExecutor.broadcast_cast_cancel(state)

    %{state | act_delay_until: System.system_time(:millisecond)}
    |> MobState.clear_casting()
    |> start_attack_delay()
  end

  def cancel_cast_for_form_change(%MobState{} = state), do: state
end
