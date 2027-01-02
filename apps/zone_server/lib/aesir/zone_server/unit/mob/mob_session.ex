defmodule Aesir.ZoneServer.Unit.Mob.MobSession do
  @moduledoc """
  GenServer managing a single mob's session and state.

  Similar to PlayerSession but for mobs with AI behavior, movement, and combat.
  Each mob instance runs as its own process with independent AI logic.
  """

  use GenServer

  require Logger

  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector, as: MobSkillSelector
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.SpawnView
  alias Aesir.ZoneServer.Unit.Mob.StateCommit
  alias Aesir.ZoneServer.Unit.Mob.StealOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarmthHandler
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Public API

  @doc """
  Starts a mob session.
  """
  @spec start_link(map()) :: GenServer.on_start()
  def start_link(%{state: _mob_state} = args) do
    GenServer.start_link(__MODULE__, args)
  end

  @doc """
  Applies damage to the mob.
  """
  @spec apply_damage(pid(), integer(), tuple() | integer() | nil) :: :ok
  def apply_damage(pid, damage, attacker_id \\ nil) do
    apply_damage(pid, damage, attacker_id, %{})
  end

  @doc "Applies damage with prepared hit metadata in the mob's owning handler."
  @spec apply_damage(pid(), integer(), tuple() | integer() | nil, map()) :: :ok
  def apply_damage(pid, damage, attacker_id, metadata) do
    GenServer.cast(pid, {:combat, {:apply_damage, damage, attacker_id, metadata}})
  end

  @doc """
  Applies equipment vanish as nonlethal max-HP percentage loss. A monster's SP
  is never drained, so the SP part of a vanish does not reach it.
  """
  @spec apply_vanish(pid(), non_neg_integer(), tuple()) :: :ok
  def apply_vanish(pid, hp_percent, source) do
    GenServer.cast(pid, {:combat, {:apply_vanish, hp_percent, source}})
  end

  @doc """
  Changes the monster's form to `replacement_id`'s, inside its own session.

  The form change keeps the monster's held statuses, runtime level, looted
  items, AI skill state and fired deferred work, resets its calculated stats to
  the replacement form's base and applies the configured HP recovery rule. An
  excluded target (guardian, emperium, treasure box, player summon) or an
  unknown/unchanged replacement changes nothing.
  """
  @spec polymorph(pid(), integer()) :: :ok
  def polymorph(pid, replacement_id) do
    GenServer.cast(pid, {:combat, {:polymorph, replacement_id}})
  end

  @doc """
  Applies passive, nonlethal HP loss: at most down to 1 HP, without the aggro,
  AI reaction or death an attack's damage triggers.
  """
  @spec apply_passive_hp_loss(pid(), pos_integer()) :: :ok
  def apply_passive_hp_loss(pid, amount) do
    GenServer.cast(pid, {:combat, {:apply_passive_hp_loss, amount}})
  end

  @doc "Applies coma through this mob's owning session, with the hit's prepared metadata."
  @spec apply_coma(pid(), tuple() | integer() | nil, map()) :: :ok
  def apply_coma(pid, source, metadata \\ %{}) do
    GenServer.cast(pid, {:combat, {:apply_coma, source, metadata}})
  end

  @doc "Arms a Flying Kick counter from the time of a Tumbling block."
  @spec tumble_block(pid(), Ref.t() | nil, integer()) :: :ok
  def tumble_block(pid, attacker, at),
    do: GenServer.cast(pid, {:combat, {:tumble_block, attacker, at}})

  @doc """
  Records the attack-type classification (`:melee | :ranged | :magic`) and the
  skill id (`nil` for a basic attack) of the hit `attacker` is about to land, so
  a lethal hit can grant the killer the matching on-kill HP/SP gains. Sent just
  before the paired `apply_damage/3`; per-sender message ordering guarantees it
  is stored first.
  """
  @spec note_hit_type(pid(), tuple() | integer(), :melee | :ranged | :magic, integer() | nil) ::
          :ok
  def note_hit_type(pid, attacker, bf, skill_id) do
    GenServer.cast(pid, {:combat, {:note_hit_type, attacker, bf, skill_id}})
  end

  @doc """
  Records the hit accepted by `tank` for its reward owner.
  """
  @spec record_tanked(pid(), Ref.t(), integer(), non_neg_integer()) :: :ok
  def record_tanked(pid, tank, owner_id, damage) do
    GenServer.cast(pid, {:combat, {:damage_tanked, tank, owner_id, damage}})
  end

  @doc """
  Heals the mob.
  """
  @spec heal(pid(), integer()) :: :ok
  def heal(pid, amount) do
    GenServer.cast(pid, {:unit, {:heal, amount}})
  end

  @doc """
  Heals the mob, then shows `skill_id`'s effect on it from `source_id` (0 for
  none) with the HP it accepted.
  """
  @spec heal(pid(), integer(), {non_neg_integer(), integer()}) :: :ok
  def heal(pid, amount, {_source_id, _skill_id} = shown_as) do
    GenServer.cast(pid, {:unit, {:heal, amount, shown_as}})
  end

  @doc """
  Takes `amount` HP from the mob without any source, aggro, damage log or kill.
  Does nothing unless `amount` is below current HP.
  """
  @spec zap_hp(pid(), pos_integer()) :: :ok
  def zap_hp(pid, amount), do: GenServer.cast(pid, {:unit, {:zap_hp, amount}})

  @doc """
  Removes the mob for a script kill (`killmonster`, `killmonsterall`): its
  death ends the statuses death ends, then the session stops and its removal
  ends the rest. Exits when the session is already gone.
  """
  @spec script_kill(pid()) :: :ok
  def script_kill(pid) do
    GenServer.call(pid, {:combat, :script_kill})
  end

  @doc """
  Captures the mob for a successful pet catch: it leaves sight and dies with no
  EXP or drops, keeping its death event, slave removal and respawn. Returns
  `{:error, :dead}` for a mob that is already dead or whose session is gone.
  """
  @spec capture(pid()) :: :ok | {:error, :dead}
  def capture(pid) do
    GenServer.call(pid, {:combat, :capture})
  catch
    :exit, _gone -> {:error, :dead}
  end

  @doc "Settles a map clear once. A missing reply does not authorize another attempt."
  @spec clear_on_map(pid(), String.t(), CombatHandler.reward_policy()) ::
          :killed | :reborn | :skipped | :protected | :unconfirmed
  def clear_on_map(pid, map, policy) when policy in [:normal_rewards, :suppress_rewards] do
    GenServer.call(pid, {:combat, {:clear_on_map, map, policy}}, 2000)
  catch
    :exit, _ -> :unconfirmed
  end

  @doc """
  Gets the current mob state.
  """
  @spec get_state(pid()) :: MobState.t()
  def get_state(pid) do
    GenServer.call(pid, :get_state)
  end

  @doc """
  Forces the mob to move to a target position.
  """
  @spec move_to(pid(), integer(), integer()) :: :ok
  def move_to(pid, x, y) do
    GenServer.cast(pid, {:movement, {:move_to, x, y}})
  end

  @doc "Gives this mob a skill's walk delay of `duration` ms (Guard's block)."
  @spec walk_delay(pid(), pos_integer()) :: :ok
  def walk_delay(pid, duration), do: GenServer.cast(pid, {:movement, {:walk_delay, duration}})

  @doc "Halts this mob where it stands, walking or not (a status's forced stop)."
  @spec force_stop_movement(pid()) :: :ok
  def force_stop_movement(pid), do: GenServer.cast(pid, {:movement, :force_stop})

  @doc """
  Locks the mob's AI target onto `target_ref` (a taunt; the lock follows the
  mob's target-change rules), or drops it when `nil`.
  """
  @spec set_target(pid(), tuple() | integer() | nil) :: :ok
  def set_target(pid, target_ref) do
    GenServer.cast(pid, {:ai, {:set_target, target_ref}})
  end

  @doc "Passes a monster's call for help to a nearby ally."
  @spec assist(pid(), integer(), Ref.t(), integer()) :: :ok
  def assist(pid, mob_id, target_ref, tick) do
    GenServer.cast(pid, {:ai, {:assist, mob_id, target_ref, tick}})
  end

  @doc """
  Runs one hard AI think for `player_id`, who has the mob within the active
  range (the map's per-player pass).
  """
  @spec hard_think(pid(), integer()) :: :ok
  def hard_think(pid, player_id) do
    GenServer.cast(pid, {:ai, {:hard, player_id}})
  end

  @doc """
  Delivers a skill event to the mob: `{:skillused, skill_id}` when
  `source_ref` used that skill on it at `tick` (milliseconds), an
  `{:attacked, kind, damage}` event when a hit landed on it. The mob reacts
  in its own session; the caller never waits.
  """
  @spec skill_event(pid(), Ref.t(), MobSkillSelector.event(), integer()) :: :ok
  def skill_event(pid, source_ref, event, tick) do
    GenServer.cast(pid, {:ai, {:skill_event, source_ref, event, tick}})
  end

  @doc """
  Cuts short the mob's cancelable cast, then locks its AI target onto its
  provoker. Fire-and-forget.
  """
  @spec provoke(pid(), tuple()) :: :ok
  def provoke(pid, target_ref) do
    GenServer.cast(pid, {:ai, {:provoke, target_ref}})
  end

  @doc "Redirects a current live target atomically inside the mob session."
  @spec redirect_target(pid(), tuple(), tuple()) :: :ok | {:error, atom()}
  def redirect_target(pid, expected_ref, new_ref) do
    GenServer.call(pid, {:ai, {:redirect_target, expected_ref, new_ref}}, 25)
  catch
    :exit, {:timeout, _call} -> {:error, :outcome_unknown}
    :exit, _reason -> {:error, :unavailable}
  end

  @doc """
  Marks the mob as having been stolen from.
  """
  @spec mark_stolen(pid()) :: :ok
  def mark_stolen(pid) do
    GenServer.cast(pid, {:steal, :mark})
  end

  @doc """
  Attempts to steal one item from this mob (TF_STEAL).

  Serializes the rate/drop rolls and terminal lock inside this owner. Numeric
  caster DEX remains supported; a caster map also carries its additive bonus.
  Immune and protected monsters become terminally locked even on refusal;
  body-state and rate/drop failures remain retryable. No refusal consumes a
  roll before the source's eligibility gates have passed.
  """
  @spec attempt_steal(pid(), non_neg_integer() | StealOps.item_caster(), non_neg_integer()) ::
          {:ok, non_neg_integer()} | {:error, StealOps.reason()}
  def attempt_steal(pid, caster, skill_level) do
    GenServer.call(pid, {:steal, {:attempt, caster, skill_level}})
  end

  @doc """
  Attempts to steal zeny from this mob (RG_STEALCOIN).

  Runs the rate roll, zeny roll, and `coin_stolen` flip inside the mob's own
  process so concurrent attempts cannot both succeed. Bosses and status-immune
  mobs return `{:error, :immune}`, an already mugged mob
  `{:error, :already_mugged}` and a failed roll `{:error, :no_coin}`, without
  changing the state. A successful mug publishes the flip to the registry, so
  a later cast's target check sees the mob as already mugged before it pays.
  """
  @spec attempt_mug(pid(), StealOps.mug_caster(), pos_integer()) ::
          {:ok, pos_integer()} | {:error, StealOps.mug_reason()}
  def attempt_mug(pid, caster_stats, skill_level) do
    GenServer.call(pid, {:steal, {:mug, caster_stats, skill_level}})
  end

  @doc """
  Force-cancels this mob's in-flight cast and reports what was cancelled.

  Forced cancellation ignores the row's `cancelable` flag, so no interruptibility
  model is needed. Returns the interrupted skill's identity so
  the caller can bill the cast synchronously (SA_SPELLBREAKER's SP math).

  Running in the mob's own process serializes it against that mob's pending
  `{:casting, :complete}`: a cast that completed first has already cleared
  `casting`, so this reports `{:error, :not_casting}` rather than billing a
  cast that already fired. A dead mob is likewise never casting as far as
  callers are concerned (its process outlives death briefly, and
  `handle_death/2` leaves the descriptor intact).
  """
  @spec interrupt_cast(pid()) ::
          {:ok, %{skill: String.t(), skill_id: integer(), level: pos_integer()}}
          | {:error, :not_casting}
  def interrupt_cast(pid) do
    GenServer.call(pid, {:casting, :interrupt})
  end

  @doc """
  Suspends the mob's AI loop while its map has no players.

  The mob keeps its full state (HP, aggro history, position) but stops ticking,
  so dormant maps cost no CPU. `wake/1` resumes the loop.
  """
  @spec sleep(pid()) :: :ok
  def sleep(pid) do
    GenServer.cast(pid, {:ai, :sleep})
  end

  @doc """
  Resumes the AI loop of a mob previously put to sleep with `sleep/1`.
  """
  @spec wake(pid()) :: :ok
  def wake(pid) do
    GenServer.cast(pid, {:ai, :wake})
  end

  @doc """
  Instantly relocates the mob to a random walkable cell on its map and drops
  its current target (`AL_TELEPORT` flee), as a warp; a no-op if no walkable
  cell is found.
  """
  @spec teleport(pid()) :: :ok
  def teleport(pid) do
    GenServer.cast(pid, {:movement, :teleport})
  end

  @doc "Warps the mob to a specific walkable cell on its current map."
  @spec warp(pid(), String.t(), integer(), integer()) :: :ok
  def warp(pid, map_name, x, y) do
    GenServer.cast(pid, {:movement, {:warp, map_name, x, y}})
  end

  @doc """
  Warps the mob like `warp/4`, vanishing for nearby players with the
  `DespawnReason` `reason` instead of the teleport one (rAthena's `clr_type`,
  `CLR_OUTSIGHT` for `unitwarp`).
  """
  @spec warp(pid(), String.t(), integer(), integer(), non_neg_integer()) :: :ok
  def warp(pid, map_name, x, y, reason) do
    GenServer.cast(pid, {:movement, {:warp, map_name, x, y, reason}})
  end

  @doc """
  Stops the mob session.
  """
  @spec stop(pid()) :: :ok
  def stop(pid) do
    GenServer.stop(pid, :normal)
  end

  # GenServer Callbacks

  @impl GenServer
  def init(%{state: mob_state} = args) do
    awake = Map.get(args, :awake, true)
    schedule_despawn(Map.get(args, :lifetime_ms))

    # Set this process as the mob's process
    now = System.system_time(:millisecond)

    updated_state =
      mob_state
      |> MobState.set_process_pid(self())
      |> Map.merge(%{
        ai_awake: awake,
        next_walktime: AIStateMachine.next_walktime(now),
        last_canmove: now,
        last_skillcheck: now
      })

    # Register in spatial index
    :ok =
      SpatialIndex.add_unit(
        :mob,
        updated_state.instance_id,
        updated_state.x,
        updated_state.y,
        updated_state.map_name
      )

    # Notify nearby players of mob spawn
    SpawnView.notify_spawn(updated_state)

    # Schedule the first AI tick, or start dormant (and heap-compacted) when the
    # map has no players.
    if awake do
      {:ok, AiHandler.schedule_jittered_ai_tick(updated_state)}
    else
      {:ok, updated_state, :hibernate}
    end
  end

  # get_state stays bare: a ubiquitous utility call, not a domain message.
  @impl GenServer
  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  # Casting: the forced-interrupt call (SA_SPELLBREAKER).
  @impl GenServer
  def handle_call({:combat, :script_kill}, _from, state) do
    CombatHandler.handle_script_kill(state)
  end

  def handle_call({:combat, {:clear_on_map, map, policy}}, _from, state),
    do: CombatHandler.clear_on_map(state, map, policy)

  def handle_call({:combat, :capture}, _from, state) do
    CombatHandler.handle_capture(state)
  end

  def handle_call({:casting, :interrupt}, _from, state) do
    CastingHandler.handle_interrupt_cast(state)
  end

  # Steal: the TF_STEAL roll, serialized inside this mob's own process.
  @impl GenServer
  def handle_call({:steal, {:attempt, caster, skill_level}}, _from, state) do
    case StealOps.attempt_steal(state, caster, skill_level) do
      {:ok, item_id, new_state} -> {:reply, {:ok, item_id}, new_state}
      {:error, reason, new_state} -> {:reply, {:error, reason}, new_state}
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  @impl GenServer
  def handle_call({:steal, {:mug, caster_stats, skill_level}}, _from, state) do
    case StealOps.attempt_mug(state, caster_stats, skill_level) do
      {:ok, zeny, new_state} -> {:reply, {:ok, zeny}, StateCommit.commit(new_state)}
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  # AI: sleep/wake suspension of the AI loop and target (re)assignment.
  @impl GenServer
  def handle_call({:ai, {:redirect_target, expected_ref, new_ref}}, _from, state) do
    AiHandler.handle_redirect_target(state, expected_ref, new_ref)
  end

  @impl GenServer
  def handle_cast({:ai, :sleep}, state) do
    AiHandler.handle_sleep(state)
  end

  def handle_cast({:ai, :wake}, state) do
    AiHandler.handle_wake(state)
  end

  def handle_cast({:ai, {:set_target, target_ref}}, state) do
    AiHandler.handle_set_target(state, target_ref)
  end

  def handle_cast({:ai, {:assist, mob_id, target_ref, tick}}, state) do
    AiHandler.handle_assist(state, mob_id, target_ref, tick)
  end

  def handle_cast({:ai, {:provoke, target_ref}}, state) do
    AiHandler.handle_provoke(state, target_ref)
  end

  def handle_cast({:ai, {:skill_event, source_ref, event, tick}}, state) do
    AiHandler.handle_skill_event(state, source_ref, event, tick)
  end

  def handle_cast({:ai, {:hard, player_id}}, state) do
    AiHandler.handle_hard_think(state, player_id)
  end

  # Casting: a committed status apply/removal/armed transition, reconciled by
  # the owner's stats handler under one commit.
  @impl GenServer
  def handle_cast({:casting, {:status_changed, status_id, event}}, state) do
    StatsHandler.handle_status_changed(status_id, event, state)
  end

  # Movement: pathing kickoff, teleport, knockback/displacement landings and
  # the walk-delay slow all delegate to MovementHandler.
  @impl GenServer
  def handle_cast({:movement, {:move_to, x, y}}, state) do
    MovementHandler.handle_move_to(state, x, y)
  end

  def handle_cast({:movement, :teleport}, state) do
    MovementHandler.handle_teleport(state)
  end

  def handle_cast({:movement, {:walk_delay, duration}}, state) do
    MovementHandler.handle_walk_delay(state, duration)
  end

  def handle_cast({:movement, :force_stop}, state) do
    MovementHandler.handle_force_stop(state)
  end

  def handle_cast({:movement, {:warp, map_name, x, y}}, state) do
    MovementHandler.handle_warp(state, map_name, x, y)
  end

  def handle_cast({:movement, {:warp, map_name, x, y, reason}}, state) do
    MovementHandler.handle_warp(state, map_name, x, y, reason)
  end

  def handle_cast({:movement, {:knockback, expected_x, expected_y, map_name, x, y}}, state) do
    MovementHandler.handle_knockback(expected_x, expected_y, map_name, x, y, state)
  end

  def handle_cast({:movement, {:blow, stamp, from, distance, opts}}, state) do
    MovementHandler.handle_blow(stamp, from, distance, opts, state)
  end

  def handle_cast({:movement, {:turn, stamp, dir}}, state) do
    MovementHandler.handle_turn(stamp, dir, state)
  end

  def handle_cast({:movement, {:displace, expected_x, expected_y, map_name, x, y}}, state) do
    MovementHandler.handle_displacement(state, expected_x, expected_y, map_name, x, y)
  end

  def handle_cast({:movement, {:knocked_back, x, y}}, state) do
    MovementHandler.handle_displacement(state, state.x, state.y, state.map_name, x, y)
  end

  # Combat: damage application (death handling lives in CombatHandler).
  @impl GenServer
  def handle_cast({:combat, {:master_dead, master_id}}, state) do
    CombatHandler.handle_master_death(master_id, state)
  end

  def handle_cast({:combat, {:tumble_block, attacker, at}}, state) do
    CombatHandler.handle_tumble_block(attacker, at, state)
  end

  def handle_cast({:combat, {:apply_damage, damage, attacker_id, metadata}}, state) do
    CombatHandler.handle_apply_damage(damage, attacker_id, metadata, state)
  end

  def handle_cast({:combat, {:apply_damage, damage, attacker_id}}, state) do
    CombatHandler.handle_apply_damage(damage, attacker_id, state)
  end

  def handle_cast({:combat, {:apply_coma, source, metadata}}, state) do
    CombatHandler.handle_coma(source, metadata, state)
  end

  def handle_cast({:combat, {:apply_passive_hp_loss, amount}}, state) do
    CombatHandler.handle_passive_hp_loss(amount, state)
  end

  def handle_cast({:combat, {:apply_vanish, hp_percent, source}}, state) do
    CombatHandler.handle_vanish(hp_percent, source, state)
  end

  def handle_cast({:combat, {:cicada_block, block}}, state) do
    CombatHandler.handle_cicada_block(block, state)
  end

  def handle_cast({:combat, {:polymorph, replacement_id}}, state) do
    CombatHandler.handle_polymorph(replacement_id, state)
  end

  def handle_cast({:combat, {:note_hit_type, attacker, bf, skill_id}}, state) do
    {:noreply, MobState.note_hit_type(state, attacker, bf, skill_id)}
  end

  def handle_cast({:combat, {:damage_tanked, tank, owner_id, damage}}, state) do
    CombatHandler.handle_damage_tanked(tank, owner_id, damage, state)
  end

  # Unit: heal (vitals handled in CombatHandler).
  @impl GenServer
  def handle_cast({:unit, {:heal, amount}}, state) do
    CombatHandler.handle_heal(amount, state)
  end

  @impl GenServer
  def handle_cast({:unit, {:heal, amount, shown_as}}, state) do
    CombatHandler.handle_heal(amount, state, shown_as)
  end

  @impl GenServer
  def handle_cast({:unit, {:zap_hp, amount}}, state) do
    CombatHandler.handle_zap_hp(amount, state)
  end

  # Steal: mark this mob as already stolen from (TF_STEAL success path).
  @impl GenServer
  def handle_cast({:steal, :mark}, state) do
    updated_state = MobState.mark_stolen(state)
    {:noreply, updated_state}
  end

  # Unknown casts must not crash a live mob session.
  def handle_cast(message, state) do
    Logger.error("MobSession #{state.instance_id} received unknown cast: #{inspect(message)}")
    {:noreply, state}
  end

  # AI: the self-armed periodic tick.
  @impl GenServer
  def handle_info({:ai, {:tick, due}}, state) when is_integer(due) do
    AiHandler.handle_ai_tick(state, due)
  end

  def handle_info({:ai, :tick}, state) do
    AiHandler.handle_ai_tick(state)
  end

  # AI: the attack timer's end (its next swing or skill check).
  def handle_info({:ai, {:attack_timer, at}}, state) do
    AiHandler.handle_attack_timer(state, at)
  end

  def handle_info({:ai, {:chase_resume, at}}, state) do
    AiHandler.handle_chase_resume(state, at)
  end

  def handle_info({:ai, {:attacked, attacker_ref, norm?}}, state) do
    AiHandler.handle_attacked(state, attacker_ref, norm?)
  end

  def handle_info({:attack_intent, target_ref}, state) do
    AiHandler.handle_attack_intent(state, target_ref)
  end

  def handle_info({:taekwon_combo_timeout, token}, state) do
    CombatHandler.handle_combo_timeout(token, state)
  end

  # Casting: the self-armed cast-timer resolution.
  @impl GenServer
  def handle_info({:casting, :complete}, state) do
    CastingHandler.handle_cast_complete(state)
  end

  # Movement: the self-armed per-step walk tick.
  @impl GenServer
  def handle_info({:timeout, timer, {:movement, :tick}}, state) do
    MovementHandler.handle_step(timer, state)
  end

  def handle_info({:warmth_pass, id, time, targets}, state),
    do: {:noreply, WarmthHandler.pass(state, id, time, targets)}

  def handle_info({:warmth_settled, token, outcome}, state),
    do: {:noreply, WarmthHandler.settled(state, token, outcome)}

  def handle_info({:DOWN, ref, :process, _, _}, %{warmth: %{monitor: ref, token: token}} = state),
    do: {:noreply, WarmthHandler.settled(state, token, :gone)}

  # Skill: the generic deferred-effect seam (`Skill.defer/3`) that runs
  # `module.deferred/2` on the mob's own state.
  @impl GenServer
  def handle_info({:skill, {:deferred, module, payload}}, state) do
    if function_exported?(module, :deferred, 2) do
      CombatHandler.handle_deferred(module, payload, state)
    else
      Logger.error(
        "MobSession dropped deferred skill effect: #{inspect(module)} does not implement deferred/2"
      )

      {:noreply, state}
    end
  end

  # A skill attack made for this monster from another process
  # (`Origin.report_skill_attack/2`).
  @impl GenServer
  def handle_info({:skill, {:attacked, generations}}, state) do
    CombatHandler.handle_attacked(state, generations)
  end

  @impl GenServer
  def handle_info(:despawn, state) do
    UnitRegistry.unregister_unit(:mob, state.instance_id)
    {:stop, :normal, state}
  end

  # Combat: this monster's delayed hits.
  @impl GenServer
  def handle_info({:combat, {:schedule_hit, landing}}, state) do
    CombatHandler.handle_schedule_hit(landing, state)
  end

  def handle_info({:combat, {:land_hits, at}}, state) do
    CombatHandler.handle_land_hits(at, state)
  end

  # :terminate stays bare: a singleton lifecycle atom (post-death cleanup timer).
  def handle_info(:terminate, state) do
    CombatHandler.handle_terminate(state)
  end

  # Unknown messages must not crash a live mob session.
  def handle_info(message, state) do
    Logger.error("MobSession #{state.instance_id} received unknown info: #{inspect(message)}")
    {:noreply, state}
  end

  defp schedule_despawn(lifetime_ms) when is_integer(lifetime_ms) and lifetime_ms >= 0 do
    Process.send_after(self(), :despawn, lifetime_ms)
  end

  defp schedule_despawn(nil), do: nil

  @impl GenServer
  def terminate(_reason, state) do
    unless state.is_dead do
      Lifecycle.publish_departure(:mob, state.instance_id, state.map_name, :termination)
    end

    :ok = DelayedHit.drop_all()
    Trigger.on_removed({:mob, state.instance_id})
    SpatialIndex.remove_unit(:mob, state.instance_id)
    Broadcast.publish_mob_despawn(state.map_name, state.instance_id)
    StatusInterpreter.end_removed_unit_statuses(:mob, state.instance_id)
    :ok
  end
end
