defmodule Aesir.ZoneServer.Unit.Homunculus.Handlers.CombatHandler do
  @moduledoc """
  Applies combat and resource effects to the Homunculus nested in its owner session.

  This module never contacts the owner process. External delivery reaches it
  through `CommandHandler`; aggregate-local callers invoke it directly with the
  current `SessionState`.
  """

  alias Aesir.Commons.Models.Homunculus
  alias Aesir.Net.UnitHp
  alias Aesir.ZoneServer.CombatMetrics
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Homunculus.Catalog
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats
  alias Aesir.ZoneServer.Mmo.StatusEffect.CalcFlags
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaahi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Homunculus.Clock
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.HungerHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.LifecycleHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Persistence
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @type event ::
          {:apply_damage, pos_integer(), non_neg_integer(), map(), tuple() | nil}
          | {:apply_coma, pos_integer(), tuple() | nil, map()}
          | {:apply_passive_hp_loss, pos_integer(), pos_integer()}
          | {:apply_heal, pos_integer(), DamageApplication.heal_amount(), tuple() | nil}
          | {:drain_sp, pos_integer(), non_neg_integer()}
          | {:apply_vanish, pos_integer(), non_neg_integer(), non_neg_integer(), tuple()}
          | {:kaahi, pos_integer(), pos_integer()}
          | {:basic_attack, pos_integer(), tuple()}
          | {:status_changed, pos_integer(), atom(), :applied | :tick | :expired | :removed}

  @doc """
  Applies one typed combat event through the owning aggregate.

  Damage and coma notify the Homunculus's statuses as any unit's damage does
  (`StatusInterpreter.on_damage/3`), a zero-damage notification and a coma on a
  Homunculus already at 1 HP included. Passive HP loss stops at 1 HP and
  notifies nothing.
  """
  @spec handle(event(), SessionState.t()) ::
          {:noreply, SessionState.t()} | {:stop, term(), SessionState.t()}
  def handle(
        {:apply_damage, _gid, damage, %{tick_homunculus_id: id} = hit_info, attacker},
        session
      )
      when is_integer(damage) and damage >= 0 do
    case session.homunculus do
      %HomunculusState{id: ^id, lifecycle: :active} = homunculus ->
        take_damage(session, homunculus, damage, hit_info, attacker)

      _other ->
        {:noreply, session}
    end
  end

  def handle({:apply_damage, gid, damage, hit_info, attacker}, session)
      when is_integer(damage) and damage >= 0 do
    case active_homunculus(session, gid) do
      {:ok, homunculus} -> take_damage(session, homunculus, damage, hit_info, attacker)
      {:error, :stale_target} -> {:noreply, session}
    end
  end

  def handle({:apply_damage, _gid, _damage, _hit_info, _attacker}, session),
    do: {:noreply, session}

  def handle({:apply_coma, gid, source, metadata}, session) do
    case active_homunculus(session, gid) do
      {:ok, %{hp: hp}} when hp <= 0 ->
        {:noreply, session}

      {:ok, homunculus} ->
        coma = Map.put(metadata, :coma?, true)
        notify_statuses(homunculus, homunculus.hp - 1, 1, coma, source)

        updated = %{
          homunculus
          | hp: 1,
            sp: if(metadata[:preserve_sp], do: homunculus.sp, else: 1)
        }

        {:noreply, session} =
          if updated == homunculus,
            do: {:noreply, session},
            else: commit_damage(session, homunculus, updated)

        DamageApplication.notify_survival(metadata)
        {:noreply, maybe_hit_stop(session, metadata)}

      {:error, :stale_target} ->
        {:noreply, session}
    end
  end

  def handle({:apply_passive_hp_loss, gid, amount}, session)
      when is_integer(amount) and amount > 0 do
    with {:ok, homunculus} <- active_homunculus(session, gid),
         loss when loss > 0 <- min(amount, homunculus.hp - 1) do
      commit_damage(session, homunculus, %{homunculus | hp: homunculus.hp - loss})
    else
      _none -> {:noreply, session}
    end
  end

  def handle({:apply_passive_hp_loss, _gid, _amount}, session), do: {:noreply, session}

  # A thrown potion's HP and SP are final: Frenzy refuses a positive HP, and a
  # negative amount is passive damage that can kill (or drains SP).
  def handle({:apply_heal, gid, {:potion, hp, sp}, _source}, session) do
    case active_homunculus(session, gid) do
      {:ok, %HomunculusState{hp: current} = homunculus} when current > 0 ->
        hp = if hp > 0 and DamageApplication.heal_refused?(:homunculus, gid), do: 0, else: hp

        updated = %{
          homunculus
          | hp: min(homunculus.hp + max(hp, 0), homunculus.max_hp),
            sp: sp |> Kernel.+(homunculus.sp) |> min(homunculus.max_sp) |> max(0)
        }

        if hp < 0,
          do: take_damage(session, updated, -hp, %{passive?: true}, nil),
          else: commit_damage(session, homunculus, updated)

      _stale_or_dead ->
        {:noreply, session}
    end
  end

  def handle({:apply_heal, gid, {:passive, amount}, _source}, session),
    do: restore_hp(gid, amount, session)

  def handle({:apply_heal, gid, amount, _source}, session)
      when is_integer(amount) and amount > 0 do
    if DamageApplication.heal_refused?(:homunculus, gid),
      do: {:noreply, session},
      else: restore_hp(gid, amount, session)
  end

  def handle({:apply_heal, _gid, _amount, _source}, session), do: {:noreply, session}

  def handle({:apply_vanish, gid, hp_percent, sp_percent, source}, session) do
    with {:ok, homunculus} <- active_homunculus(session, gid),
         amount = EquipVanish.amount(homunculus.max_hp, hp_percent),
         damage when damage > 0 <- min(amount, homunculus.hp - 1),
         {:noreply, session} <-
           handle({:apply_damage, gid, damage, %{passive?: true}, source}, session) do
      drain_vanished_sp(session, gid, sp_percent)
    else
      {:stop, _reason, _session} = stop -> stop
      _nothing_to_lose -> drain_vanished_sp(session, gid, sp_percent)
    end
  end

  def handle({:drain_sp, gid, amount}, session) when is_integer(amount) and amount > 0 do
    case active_homunculus(session, gid) do
      {:ok, homunculus} ->
        updated = %{homunculus | sp: max(homunculus.sp - amount, 0)}
        {:noreply, StateCommit.commit(session, updated)}

      {:error, :stale_target} ->
        {:noreply, session}
    end
  end

  def handle({:drain_sp, _gid, _amount}, session), do: {:noreply, session}

  def handle({:kaahi, gid, generation}, session) do
    with {:ok, homunculus} <- active_homunculus(session, gid),
         vitals = %{hp: homunculus.hp, max_hp: homunculus.max_hp, sp: homunculus.sp},
         {:paid, sp_left, heal} <- Kaahi.settle({:homunculus, gid}, generation, vitals) do
      updated = %{homunculus | hp: homunculus.hp + heal, sp: sp_left}
      commit_damage(session, homunculus, updated)
    else
      _stale_or_unpaid -> {:noreply, session}
    end
  end

  def handle({:status_changed, gid, status_id, event}, session) do
    case active_homunculus(session, gid) do
      {:ok, homunculus} ->
        homunculus = stop_attacking(homunculus, status_id, event)
        refresh_status(session, homunculus, status_id, event)

      {:error, :stale_target} ->
        {:noreply, session}
    end
  end

  def handle({:basic_attack, gid, target_ref}, session) do
    case basic_attack(session, gid, target_ref) do
      {:ok, updated} -> {:noreply, updated}
      {:error, _reason, unchanged} -> {:noreply, unchanged}
    end
  end

  @doc "Executes one validated basic attack and exposes its production failure reason."
  @spec basic_attack(SessionState.t(), pos_integer(), tuple()) ::
          {:ok, SessionState.t()} | {:error, atom(), SessionState.t()}
  def basic_attack(%SessionState{} = session, gid, target_ref) do
    now_ms = System.monotonic_time(:millisecond)

    with {:ok, homunculus} <- active_homunculus(session, gid),
         true <- basic_attack_ready?(session.homunculus_runtime, homunculus, now_ms),
         true <- StatusInterpreter.can_attack?(:homunculus, gid),
         result <- AutoAttack.execute_homunculus_attack(homunculus, target_ref),
         :ok <- attack_result(result) do
      runtime = %{session.homunculus_runtime | last_basic_attack_at_ms: now_ms}
      session = %{session | homunculus_runtime: runtime}
      attacking = %{homunculus | action_state: :attacking, target: target_ref}
      session = StateCommit.commit(session, attacking)

      {:ok, finish_attack(session, gid)}
    else
      false ->
        reason =
          if basic_attack_ready?(session.homunculus_runtime, session.homunculus, now_ms),
            do: :status_blocked,
            else: :attack_rate_limited

        {:error, reason, session}

      {:error, reason} ->
        {:error, normalize_attack_error(reason, target_ref), session}
    end
  end

  defp drain_vanished_sp(session, gid, percent) do
    case active_homunculus(session, gid) do
      {:ok, %{max_sp: max_sp}} ->
        handle({:drain_sp, gid, EquipVanish.amount(max_sp, percent)}, session)

      {:error, :stale_target} ->
        {:noreply, session}
    end
  end

  defp normalize_attack_error(:not_found, {:mob, _id}), do: :mob_unavailable
  defp normalize_attack_error(:target_no_pid, {:mob, _id}), do: :mob_unavailable
  defp normalize_attack_error(reason, _target_ref), do: reason

  defp attack_result({:error, reason}), do: {:error, reason}
  defp attack_result(_result), do: :ok

  @doc false
  @spec basic_attack_ready?(map(), HomunculusState.t(), integer()) :: boolean()
  def basic_attack_ready?(runtime, %HomunculusState{} = homunculus, now_ms) do
    case runtime.last_basic_attack_at_ms do
      nil -> true
      last_at -> now_ms - last_at >= homunculus.attack_delay_ms
    end
  end

  defp finish_attack(session, gid) do
    case active_homunculus(session, gid) do
      {:ok, homunculus} ->
        idle = %{homunculus | action_state: :idle, target: nil}
        StateCommit.commit(session, idle)

      {:error, :stale_target} ->
        session
    end
  end

  # A stop-attacking status drops the attack target when it starts.
  defp stop_attacking(homunculus, status_id, :applied) do
    if StatusInterpreter.stops_attacking?(status_id),
      do: %{homunculus | target: nil},
      else: homunculus
  end

  defp stop_attacking(homunculus, _status_id, _event), do: homunculus

  defp refresh_status(session, homunculus, :sc_change, :expired) do
    if lif?(homunculus) do
      recomputed = recompute_statuses(session, homunculus, :sc_change)
      changed = %{recomputed | hp: 10, sp: 10}

      case persist_resources(changed) do
        :ok ->
          notify_hp(session, changed)
          {:noreply, StateCommit.commit(session, changed)}

        {:error, reason} ->
          {:stop, {:homunculus_change_expiry_persistence_failed, reason}, session}
      end
    else
      commit_recomputed(session, homunculus, :sc_change)
    end
  end

  defp refresh_status(session, homunculus, status_id, _event),
    do: commit_recomputed(session, homunculus, status_id)

  defp commit_recomputed(session, homunculus, status_id) do
    recomputed = recompute_statuses(session, homunculus, status_id)
    notify_hp(session, recomputed)
    {:noreply, StateCommit.commit(session, recomputed)}
  end

  # A status with a speed recalculation flag recalculates the Homunculus's
  # speed, copying its owner's speed again.
  defp recompute_statuses(session, %HomunculusState{} = homunculus, status_id) do
    modifiers =
      UnitRegistry.with_status_target(:homunculus, homunculus.world_gid, fn ->
        ModifierCalculator.get_all_modifiers(:homunculus, homunculus.world_gid)
      end)

    recomputed =
      Stats.recompute(
        homunculus,
        modifiers,
        StatusStorage.get_unit_statuses(:homunculus, homunculus.world_gid)
      )

    if speed_status?(status_id),
      do: StateCommit.copy_owner_walk_speed(recomputed, session),
      else: recomputed
  end

  defp speed_status?(status_id) do
    flags = CalcFlags.for_event(status_id, :apply)
    "Speed" in flags or "All" in flags
  end

  defp lif?(%HomunculusState{} = homunculus) do
    case Catalog.by_id(homunculus.class_id) do
      {:ok, %{base_class_id: base_class_id}} -> base_class_id in [6001, 6005]
      :error -> false
    end
  end

  defp persist_resources(%HomunculusState{} = homunculus) do
    case Persistence.load_for_character(homunculus.owner_character_id) do
      %Homunculus{id: id} = row when id == homunculus.id ->
        case Persistence.checkpoint(row, %{hp: homunculus.hp, sp: homunculus.sp}) do
          {:ok, _row} -> :ok
          {:error, reason} -> {:error, reason}
        end

      _missing ->
        {:error, :not_persisted}
    end
  end

  defp die(%SessionState{} = session) do
    session =
      session
      |> CastingHandler.cancel()
      |> CastingHandler.cancel_bio_explosion()
      |> AiHandler.cancel()
      |> MovementHandler.cancel()

    old_runtime = session.homunculus_runtime

    case LifecycleHandler.die(session.homunculus, old_runtime, timer_cancel: fn _ -> :ok end) do
      {:ok, dead, runtime} -> persist_death(session, dead, runtime, old_runtime)
      {:error, reason} -> {:stop, {:homunculus_death_failed, reason}, session}
    end
  end

  defp persist_death(session, dead, runtime, old_runtime) do
    now_ms = Clock.now_ms()

    with %Homunculus{id: id} = row <-
           Persistence.load_for_character(session.game_state.character_id),
         true <- id == dead.id,
         {:ok, clocks} <- Clock.durable_snapshot(:dead, nil, dead.cooldowns, now_ms),
         attrs <-
           dead
           |> ProgressionHandler.persistence_attrs()
           |> Map.put(:active_remaining_ms, 0)
           |> Map.put(:cooldowns, clocks.cooldowns),
         {:ok, _row} <- Persistence.save_semantic(row, attrs) do
      Clock.cancel(old_runtime.active_expiry_timer_ref)
      {:noop, _dead, runtime} = HungerHandler.arm(dead, runtime)
      notify_hp(session, dead)

      session = %{session | homunculus_runtime: runtime}
      {:noreply, StateCommit.commit(session, dead)}
    else
      reason -> {:stop, {:homunculus_death_persistence_failed, reason}, session}
    end
  end

  defp take_damage(session, homunculus, 0, hit_info, attacker) do
    notify_statuses(homunculus, 0, homunculus.hp, hit_info, attacker)
    DamageApplication.notify_survival(hit_info)
    {:noreply, maybe_hit_stop(session, hit_info)}
  end

  defp take_damage(session, homunculus, damage, hit_info, attacker) do
    new_hp = max(homunculus.hp - damage, 0)
    tank = {{:homunculus, homunculus.world_gid}, homunculus.owner_character_id}
    DamageApplication.notify_tanked(hit_info, attacker, tank, damage)
    notify_statuses(homunculus, min(damage, homunculus.hp), new_hp, hit_info, attacker)

    if new_hp == 0 do
      die(session)
    else
      {:noreply, session} = commit_damage(session, homunculus, %{homunculus | hp: new_hp})
      DamageApplication.notify_survival(hit_info)
      {:noreply, maybe_hit_stop(session, hit_info)}
    end
  end

  # A damaging battle hit stops the Homunculus walking unless it endures the hit.
  defp maybe_hit_stop(%SessionState{} = session, metadata) do
    homunculus = session.homunculus

    if HitStop.stops_walk?(metadata) and
         not Endure.holds?(:homunculus, homunculus.world_gid, homunculus, false),
       do: MovementHandler.hit_stop(session),
       else: session
  end

  defp notify_statuses(homunculus, damage, hp_after, hit_info, attacker) do
    CombatMetrics.damage(
      homunculus.map_name,
      :homunculus,
      homunculus.owner_character_id,
      attacker,
      damage
    )

    StatusInterpreter.on_damage(
      :homunculus,
      homunculus.world_gid,
      hit_info
      |> Map.put_new(:element, :neutral)
      |> Map.merge(%{
        damage: damage,
        hp_after: hp_after,
        max_hp: homunculus.max_hp,
        attacker: attacker
      })
    )
  end

  defp commit_damage(session, previous, updated) do
    unless previous.hp == updated.hp, do: notify_hp(session, updated)
    {:noreply, StateCommit.commit(session, updated)}
  end

  defp active_homunculus(%SessionState{} = session, gid) do
    case session.homunculus do
      %HomunculusState{world_gid: ^gid, lifecycle: :active} = state -> {:ok, state}
      _other -> {:error, :stale_target}
    end
  end

  defp notify_hp(%{game_state: %{pending_map_load: :warp}}, _state), do: :ok

  defp notify_hp(_session, %HomunculusState{} = state) do
    Broadcast.to_in_range(
      state.map_name,
      state.x,
      state.y,
      Config.view_range(),
      %UnitHp{id: state.world_gid, hp: state.hp, max_hp: max(state.max_hp, 1)}
    )
  end

  defp restore_hp(gid, amount, session) when is_integer(amount) and amount > 0 do
    case active_homunculus(session, gid) do
      {:ok, homunculus} ->
        updated = %{homunculus | hp: min(homunculus.hp + amount, homunculus.max_hp)}
        notify_hp(session, updated)
        {:noreply, StateCommit.commit(session, updated)}

      {:error, :stale_target} ->
        {:noreply, session}
    end
  end

  defp restore_hp(_gid, _amount, session), do: {:noreply, session}
end
