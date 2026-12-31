defmodule Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler do
  @moduledoc """
  Handles player HP changes from combat: damage application, death, and respawn.

  When a player takes damage their own HP bar is updated via a `ParamChange`
  (SP_HP). `UnitHp` is reserved for monster HP bars and is not used here.

  A player's death is first paid for (experience, PvP points, spheres,
  companions, the open NPC dialog, the natural regeneration timing). Under
  Kaizel the player then stands back up (`RevivalHandler.kaizel/3`). Otherwise
  it is marked `:dead` and nearby players receive a `UnitDespawn` with the died
  reason, while the corpse remains spatially present for observer delivery and
  corpse-targeted skills.
  Respawn stands the player up with little HP (`saved_vitals/1`) and warps them
  to their save point; if that warp fails (e.g. the save map is unknown) it
  falls back to resurrecting in place and standing the sprite back up via a
  `Resurrect`. One second after a death on a GvG map or castle, or one that
  took the PvP points below 0, the server respawns the player itself.
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.RespawnResult
  alias Aesir.Net.Resurrect
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.PlagiarismCopyable
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaahi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Upkeep
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Pet.Handlers.HungerHandler, as: PetHungerHandler
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillTextInputHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritSphereHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.TradeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.Logout
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PvpScore
  alias Aesir.ZoneServer.Unit.Player.ScriptVitals
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Zeny

  @plagiarism_skill_id 225
  @mapid_second_mask 0xFFF
  @new_insurance_id 6413
  @heal_skill_id 28
  @forced_respawn_ms 1_000

  @doc """
  Computes the HP after taking `damage`, clamped at 0.
  """
  @spec damaged_hp(non_neg_integer(), integer()) :: non_neg_integer()
  def damaged_hp(current_hp, damage), do: max(0, current_hp - damage)

  @doc """
  Applies combat damage to the player session state.

  Updates current HP, pushes an SP_HP update to the client, persists the new
  HP and triggers death handling when HP reaches 0. Dead players ignore damage.
  HP damage from a source stands a seated player and opens the logout window;
  death moves the window into the past.
  A delayed hit (`:landing?`) is dropped while the player is invincible.
  Active zero-damage notifications reach statuses without changing HP. A hit
  carrying a `:proc_event` runs this player's when-hit equipment procs once its
  HP changed, unless the hit killed them: a player saved from the death
  (`RevivalHandler`) lived through the hit.
  """
  @spec apply_damage(integer(), Ref.t() | integer() | nil, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_damage(damage, attacker_id, state),
    do: apply_damage(damage, attacker_id, %{}, state)

  @doc "Applies HP damage and active/passive notification semantics with prepared metadata."
  @spec apply_damage(integer(), Ref.t() | integer() | nil, map(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_damage(
        _damage,
        _attacker_id,
        _metadata,
        %{game_state: %{action_state: :dead}} = state
      ) do
    {:noreply, state}
  end

  # A delayed hit that found the player vulnerable, before another one killed
  # it and it came back.
  def apply_damage(
        _damage,
        _attacker_id,
        %{landing?: true},
        %{game_state: %{invincible_timer: timer}} = state
      )
      when timer != nil,
      do: {:noreply, state}

  def apply_damage(damage, attacker_id, metadata, state)
      when is_integer(damage) and damage > 0 do
    stats = state.game_state.stats
    new_hp = damaged_hp(stats.current_state.hp, damage)
    max_hp = stats.derived_stats.max_hp
    char_id = state.game_state.character_id

    updated_stats = %{stats | current_state: %{stats.current_state | hp: new_hp}}
    game_state = %{state.game_state | stats: updated_stats}
    state = StateCommit.commit(state, game_state)

    StatusSync.send_param(state.connection_pid, StatusParams.hp(), new_hp)
    CharacterPersistence.update_stats(char_id, %{hp: new_hp}, async: true)
    state = settle_sourced_damage(state, attacker_id, metadata)
    DamageApplication.notify_tanked(metadata, attacker_id, {{:player, char_id}, char_id}, damage)

    damage_info =
      metadata
      |> Map.put_new(:element, :neutral)
      |> Map.merge(%{
        damage: min(damage, stats.current_state.hp),
        hp_after: new_hp,
        max_hp: max_hp,
        attacker: normalize_attacker(attacker_id)
      })

    StatusInterpreter.on_damage(:player, char_id, damage_info)

    if new_hp == 0 do
      state = maybe_interrupt_cast(state, metadata, damage)

      {:noreply, state} =
        handle_death(normalize_attacker(attacker_id), state, Map.get(metadata, :dealt_at))

      if PlayerState.living?(state.game_state), do: settle_survival(state, attacker_id, metadata)
      {:noreply, state}
    else
      settle_survival(state, attacker_id, metadata)
      {:noreply, state |> maybe_interrupt_cast(metadata, damage) |> maybe_hit_stop(metadata)}
    end
  end

  def apply_damage(0, attacker_id, metadata, state) do
    stats = state.game_state.stats
    char_id = state.game_state.character_id
    DamageApplication.notify_tanked(metadata, attacker_id, {{:player, char_id}, char_id}, 0)

    StatusInterpreter.on_damage(
      :player,
      char_id,
      metadata
      |> Map.put_new(:element, :neutral)
      |> Map.merge(%{
        damage: 0,
        hp_after: stats.current_state.hp,
        max_hp: stats.derived_stats.max_hp,
        attacker: normalize_attacker(attacker_id)
      })
    )

    DamageApplication.notify_survival(metadata)
    dispatch_when_hit(state, attacker_id, metadata)
    {:noreply, state |> maybe_interrupt_cast(metadata, 0) |> maybe_hit_stop(metadata)}
  end

  def apply_damage(_damage, _attacker_id, _metadata, state), do: {:noreply, state}

  defp settle_survival(state, attacker_id, metadata) do
    DamageApplication.notify_survival(metadata)
    dispatch_when_hit(state, attacker_id, metadata)
  end

  # Coma settles the triggering hit in apply_coma/3, not the HP it takes.
  defp settle_sourced_damage(state, nil, _metadata), do: state
  defp settle_sourced_damage(state, _source, %{coma?: true}), do: state
  defp settle_sourced_damage(state, _source, _metadata), do: stand_and_stamp(state)

  defp stand_and_stamp(state), do: state |> SitHandler.stand_and_settle() |> Logout.stamp()

  defp dispatch_when_hit(%{game_state: game_state}, attacker, %{proc_event: event}),
    do:
      EquipProcDispatch.when_hit(when_hit_wearer(game_state), normalize_attacker(attacker), event)

  defp dispatch_when_hit(_state, _attacker, _metadata), do: :ok

  defp when_hit_wearer(game_state) do
    %{
      unit_id: game_state.character_id,
      equip_modifiers: game_state.stats.modifiers.equipment,
      equip_autobonuses: game_state.stats.equip_autobonuses
    }
  end

  @doc """
  Settles a Tumbling block in the holder's own session: a seated holder stands
  up through its sit owner first, then Flying Kick is armed against `attacker`
  for 2000 ms from `at`, the block's time (`TaekwonCombo.open_from_tumble/3`).

  A block passed on from the node the holder left names that node with its time.
  When its clock cannot be read the window may be over already, so none opens.
  """
  @spec handle_tumble_block(
          Ref.t() | nil,
          integer() | Handoff.Time.foreign(),
          SessionState.t()
        ) :: {:noreply, SessionState.t()}
  def handle_tumble_block(attacker, {_at, _node} = passed_on, state) do
    case Handoff.Time.local(passed_on) do
      {:ok, at} -> handle_tumble_block(attacker, at, state)
      {:error, :handoff_failed} -> SitHandler.handle_force_stand(state)
    end
  end

  def handle_tumble_block(attacker, at, state) do
    {:noreply, %SessionState{game_state: game_state} = state} =
      SitHandler.handle_force_stand(state)

    {:noreply, StateCommit.commit(state, TaekwonCombo.open_from_tumble(game_state, attacker, at))}
  end

  @doc """
  Settles a Cicada block an attacker handed over (`Cicada.block/5`) in the
  holder's own session. A current block (same map and epoch, and while loading,
  the same swing that caused the warp) first
  runs its counter stage inline: the holder's when-hit
  autocasts, then the attacker's attack autobonuses, then the holder's
  when-hit autobonuses. Then comes the push a reserved Cicada Skin Sheeding
  charge owes, from the cell the holder stands on after that stage, so a
  counter Teleport moves the push with it; the warp's `MapMove` is held until
  the push, so it tells the client the pushed cell. A stale block activates
  only the attacker's autobonuses. Every block then spends its charges on the
  entries as the stage left them.
  """
  @spec handle_cicada_block(Cicada.block(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_cicada_block(block, %SessionState{game_state: game_state} = state) do
    id = game_state.character_id

    state =
      if current_block?(block, state) do
        :ok = Cicada.open_stage(:player, id, block.reservation)

        WarpHandler.holding_map_move(
          state,
          block[:swing],
          &(&1 |> run_block_counter(block) |> push_block(block))
        )
      else
        :ok = Cicada.activate_attack_bonuses(block)
        state
      end

    :ok = Cicada.spend(:player, id, block.reservation)
    state = DyeHandler.reconcile(state)

    if resume = block[:resume] do
      {attacker, token} = resume
      send(attacker, {:combat, {:swing_resume, token}})
    end

    {:noreply, state}
  end

  defp current_block?(
         %{reservation: %{stamp: {map, epoch}}},
         %{game_state: %{map_name: map, deferred_epoch: epoch, pending_map_load: nil}}
       ),
       do: true

  defp current_block?(
         %{reservation: %{stamp: stamp}, swing: swing},
         %{
           game_state: %{map_name: map, deferred_epoch: epoch},
           swing_landing: %{swing: swing, epoch: epoch}
         }
       ),
       do: stamp in [{map, epoch}, {map, epoch, :detached_only}]

  defp current_block?(_block, _state), do: false

  defp run_block_counter(state, %{event: nil}), do: state

  defp run_block_counter(state, %{attacker: attacker, event: event} = block) do
    {autocasts, autobonuses} =
      state.game_state
      |> when_hit_wearer()
      |> EquipProcDispatch.when_hit_procs(attacker, event)
      |> Enum.split_with(&match?({:skill, _autocast}, &1))

    state = Enum.reduce(autocasts, state, &run_when_hit_proc/2)
    :ok = Cicada.activate_attack_bonuses(block)
    Enum.reduce(autobonuses, state, &run_when_hit_proc/2)
  end

  defp run_when_hit_proc({:skill, {:equip_proc, candidate}}, state) do
    {:noreply, state} = SkillHandler.handle_equip_proc(state, candidate)
    state
  end

  defp run_when_hit_proc({:equipment, {:autobonus_activate, key, source_identity}}, state) do
    {:noreply, state} = EquipProcHandler.activate(state, key, source_identity)
    state
  end

  defp push_block(%{game_state: game_state} = state, %{reservation: reservation} = block) do
    with distance when is_integer(distance) <-
           Cicada.push_distance({:player, game_state.character_id}, reservation),
         {_x, _y} = from <- block.from do
      {:noreply, state} = MovementHandler.handle_own_blow(from, distance, block.opts, state)
      state
    else
      _no_push -> state
    end
  end

  # A damaging battle hit stops the player walking unless it endures the hit.
  defp maybe_hit_stop(%{game_state: game_state} = state, metadata) do
    if HitStop.stops_walk?(metadata) and
         not Endure.holds?(:player, game_state.character_id, game_state, false) do
      {:noreply, state} = MovementHandler.handle_hit_stop(state)
      state
    else
      state
    end
  end

  defp maybe_interrupt_cast(state, metadata, damage) do
    if DamageShared.active_damage?(Map.put(metadata, :damage, damage)),
      do: SkillHandler.interrupt_cast_on_damage(state),
      else: state
  end

  @doc """
  Applies passive HP loss that never kills: the loss stops at 1 HP. Unlike
  `apply_damage/3` it notifies no status, interrupts no cast and cannot kill.
  """
  @spec apply_passive_hp_loss(pos_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def apply_passive_hp_loss(_amount, %{game_state: %{action_state: :dead}} = state),
    do: {:noreply, state}

  def apply_passive_hp_loss(amount, state) do
    stats = state.game_state.stats

    case min(amount, stats.current_state.hp - 1) do
      loss when loss > 0 ->
        new_hp = stats.current_state.hp - loss
        updated_stats = %{stats | current_state: %{stats.current_state | hp: new_hp}}
        state = StateCommit.commit(state, %{state.game_state | stats: updated_stats})

        StatusSync.send_param(state.connection_pid, StatusParams.hp(), new_hp)

        CharacterPersistence.update_stats(state.game_state.character_id, %{hp: new_hp},
          async: true
        )

        {:noreply, state}

      _none ->
        {:noreply, state}
    end
  end

  @doc "Leaves a living player at exactly 1 HP and 1 SP."
  @spec apply_coma(Ref.t() | integer() | nil, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_coma(source, state), do: apply_coma(source, %{}, state)

  @doc """
  Applies a coma hit with its prepared metadata: 1 HP and 1 SP, then the hit's
  when-hit equipment procs, which a coma never prevents. The hit is active
  damage for the player's statuses even when the player is already at 1 HP.
  A coma from a source opens the logout window when the hit itself dealt
  damage (`:hit_damage`), even at 1 HP; a coma on a miss does not.
  """
  @spec apply_coma(Ref.t() | integer() | nil, map(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_coma(_source, %{landing?: true}, %{game_state: %{invincible_timer: timer}} = state)
      when timer != nil,
      do: {:noreply, state}

  def apply_coma(_source, _metadata, %{game_state: %{action_state: :dead}} = state),
    do: {:noreply, state}

  def apply_coma(_source, _metadata, %{game_state: %{stats: %{current_state: %{hp: hp}}}} = state)
      when hp <= 0,
      do: {:noreply, state}

  def apply_coma(source, metadata, state) do
    hp_damage = max(current_hp(state) - 1, 0)

    coma =
      metadata |> Map.take([:damage_broken, :walk_delay?, :passive?]) |> Map.put(:coma?, true)

    {:noreply, state} = apply_damage(hp_damage, source, coma, state)

    state =
      if source != nil and Map.get(metadata, :hit_damage, 0) > 0,
        do: stand_and_stamp(state),
        else: state

    state = if current_sp(state) == 1 or metadata[:preserve_sp], do: state, else: put_sp(state, 1)
    DamageApplication.notify_survival(metadata)
    dispatch_when_hit(state, source, metadata)
    {:noreply, state}
  end

  @doc "Applies nonlethal equipment vanish from max-HP/SP percentages, each at least 1."
  @spec apply_vanish(
          non_neg_integer(),
          non_neg_integer(),
          Ref.t(),
          SessionState.t()
        ) :: {:noreply, SessionState.t()}
  def apply_vanish(hp_percent, sp_percent, source, state) do
    stats = state.game_state.stats
    hp_amount = EquipVanish.amount(stats.derived_stats.max_hp, hp_percent)
    sp_amount = EquipVanish.amount(stats.derived_stats.max_sp, sp_percent)
    hp_damage = min(hp_amount, max(stats.current_state.hp - 1, 0))

    {:noreply, state} =
      if hp_damage > 0,
        do: apply_damage(hp_damage, source, %{passive?: true}, state),
        else: {:noreply, state}

    if sp_amount > 0, do: consume_sp(sp_amount, state), else: {:noreply, state}
  end

  @doc "Settles a committed Union charge as unsourced damage, including lethal loss."
  @spec fusion_loss(atom(), SessionState.t()) :: {:noreply, SessionState.t()}
  def fusion_loss(target_type, %{game_state: %{stats: stats}} = state) do
    amount = Fusion.loss(target_type, stats.current_state.hp, stats.derived_stats.max_hp)

    if amount > 0,
      do: apply_damage(amount, nil, %{passive?: true}, state),
      else: {:noreply, state}
  end

  # Legacy callers (mostly tests) hand death attribution a bare character id;
  # production paths send typed refs or nil. Normalize at this boundary so
  # handle_death/2 always sees a typed ref or nil.
  defp normalize_attacker({_unit_type, _unit_id} = ref), do: ref
  defp normalize_attacker(nil), do: nil
  defp normalize_attacker(attacker_id) when is_integer(attacker_id), do: {:player, attacker_id}

  @doc """
  Records a plagiarism copy when a copyable skill hits this player, pushing a
  refreshed skill list to the client. Decoupled from `apply_damage/3` so the
  damage path keeps its original contract.
  """
  @spec record_skill_hit(integer() | nil, integer() | nil, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def record_skill_hit(skill_id, skill_level, state) do
    {game_state, copied?} = maybe_record_plagiarism(state.game_state, skill_id, skill_level)
    state = StateCommit.commit(state, game_state)

    if copied? do
      MessageRouter.send_to(state.connection_pid, SkillListView.build(game_state))
    end

    {:noreply, state}
  end

  defp maybe_record_plagiarism(
         %PlayerState{character_id: character_id, stats: stats} = game_state,
         skill_id,
         skill_level
       )
       when is_map(stats) and is_integer(skill_id) and is_integer(skill_level) and
              skill_level > 0 do
    plagiarism_level = PlayerStats.skill_level(stats, @plagiarism_skill_id)

    if plagiarism_level > 0 and PlagiarismCopyable.copyable?(skill_id) and
         not StatusStorage.has_status?(:player, character_id, :sc_preserve) do
      {%{
         game_state
         | plagiarized: %{skill_id: skill_id, level: min(skill_level, plagiarism_level)}
       }, true}
    else
      {game_state, false}
    end
  end

  defp maybe_record_plagiarism(game_state, _skill_id, _skill_level), do: {game_state, false}

  @doc """
  Sets living player's HP/SP to absolute values, bypassing recovery blockers.

  `:max` fills the resource; omitted values remain unchanged. HP `{:at_most, hp}`
  only lowers the live HP to `hp`, for a change decided outside this session.
  HP is floored at one and SP at zero, with both capped by their current maxima. The vitals are
  persisted with `persistence` (`CharacterPersistence.update_stats/3` options;
  asynchronous by default, `[]` writes before returning), or not at all with
  `:unsaved`.
  """
  @spec set_vitals(keyword(), SessionState.t(), keyword() | :unsaved) ::
          {:noreply, SessionState.t()}
  def set_vitals(opts, state, persistence \\ [async: true])

  def set_vitals(_opts, %{game_state: %{action_state: :dead}} = state, _persistence),
    do: {:noreply, state}

  def set_vitals(opts, state, persistence) do
    stats = state.game_state.stats
    max_hp = stats.derived_stats.max_hp
    max_sp = stats.derived_stats.max_sp

    hp =
      case Keyword.get(opts, :hp, stats.current_state.hp) do
        :max -> max_hp
        {:at_most, cap} -> min(stats.current_state.hp, cap)
        value -> min(max(value, 1), max_hp)
      end

    sp =
      case Keyword.get(opts, :sp, stats.current_state.sp) do
        :max -> max_sp
        value -> min(max(value, 0), max_sp)
      end

    current_state = %{stats.current_state | hp: hp, sp: sp}
    game_state = %{state.game_state | stats: %{stats | current_state: current_state}}
    state = StateCommit.commit(state, game_state)

    StatusSync.send_param(state.connection_pid, StatusParams.hp(), hp)
    StatusSync.send_param(state.connection_pid, StatusParams.sp(), sp)

    unless persistence == :unsaved,
      do:
        CharacterPersistence.update_stats(game_state.character_id, %{hp: hp, sp: sp}, persistence)

    {:noreply, state}
  end

  @doc """
  Applies the forced `heal` command to signed HP and SP amounts (see
  `ScriptVitals`): no rates, Frenzy does not stop it, negative HP is passive
  damage that can kill and negative SP drains to zero.
  """
  @spec apply_forced_heal(integer(), integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_forced_heal(hp, sp, state) when is_integer(hp) and is_integer(sp),
    do: apply_script_vitals({:heal, hp, sp}, state)

  @doc """
  Applies a script heal command (`ScriptVitals.op/0`) to the session: commits,
  syncs and persists the HP/SP change, then settles any HP damage it dealt.
  """
  @spec apply_script_vitals(ScriptVitals.op(), SessionState.t()) :: {:noreply, SessionState.t()}
  def apply_script_vitals(op, state) do
    {game_state, damage} = ScriptVitals.apply(op, state.game_state)
    ScriptVitals.sync(state.connection_pid, state.game_state, game_state)
    settle_script_damage(damage, StateCommit.commit(state, game_state))
  end

  @doc """
  Settles HP damage a script heal already applied to the state: the player's
  statuses see it as passive damage, and it kills when it left no HP.
  """
  @spec settle_script_damage(ScriptVitals.damage(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def settle_script_damage(nil, state), do: {:noreply, state}

  def settle_script_damage({damage, hp_after}, state) do
    StatusInterpreter.on_damage(:player, state.game_state.character_id, %{
      passive?: true,
      element: :neutral,
      damage: damage,
      hp_after: hp_after,
      max_hp: state.game_state.stats.derived_stats.max_hp,
      attacker: nil
    })

    if hp_after == 0 and state.game_state.action_state != :dead,
      do: handle_death(nil, state),
      else: {:noreply, state}
  end

  @doc """
  Applies a heal to the player, clamped at `max_hp`.

  An integer is a heal whose amount is already final (a skill's recipe, a
  drain, a percentage restore): it takes no rate here, and a player in Frenzy
  takes none of it. `{:passive, amount}` is a heal Frenzy does not stop (an HP
  drain), or passive damage if negative. `{:potion, hp, sp}` is a thrown
  potion's final HP and SP: Frenzy refuses positive HP. Negative amounts
  cause passive damage that can kill or drain SP. A dead player is untouched.
  """
  @spec apply_heal(DamageApplication.heal_amount(), integer() | nil, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def apply_heal(_amount, _source_id, %{game_state: %{action_state: :dead}} = state) do
    {:noreply, state}
  end

  def apply_heal({:potion, hp, sp}, _source_id, state) do
    refused? = hp > 0 and DamageApplication.heal_refused?(:player, state.game_state.character_id)
    apply_script_vitals({:heal, if(refused?, do: 0, else: hp), sp}, state)
  end

  def apply_heal({:passive, amount}, _source_id, state),
    do: apply_script_vitals({:heal, amount, 0}, state)

  def apply_heal(amount, _source_id, state) when is_integer(amount) do
    if DamageApplication.heal_refused?(:player, state.game_state.character_id),
      do: {:noreply, state},
      else: restore_hp(amount, state)
  end

  defp restore_hp(amount, state) when is_integer(amount) and amount > 0 do
    stats = state.game_state.stats
    max_hp = stats.derived_stats.max_hp
    char_id = state.game_state.character_id
    new_hp = min(stats.current_state.hp + amount, max_hp)

    updated_stats = %{stats | current_state: %{stats.current_state | hp: new_hp}}
    game_state = %{state.game_state | stats: updated_stats}
    state = StateCommit.commit(state, game_state)

    StatusSync.send_param(state.connection_pid, StatusParams.hp(), new_hp)
    CharacterPersistence.update_stats(char_id, %{hp: new_hp}, async: true)

    {:noreply, state}
  end

  defp restore_hp(_amount, state), do: {:noreply, state}

  @doc """
  Drains SP from the player, clamping at zero, then syncs and persists it.

  Pushes only the SP `ParamChange` and persists only `sp`. Used by SP-costing
  statuses; a non-positive amount is a no-op.
  """
  @spec consume_sp(non_neg_integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def consume_sp(amount, state) when is_integer(amount) and amount > 0 do
    {:noreply, put_sp(state, max(0, current_sp(state) - amount))}
  end

  def consume_sp(_amount, state), do: {:noreply, state}

  @doc """
  Debits an Energy Coat charge, clamping SP at zero, and records it with the
  SP in one commit (`coat_debits`): the running total of the coat
  `generation`'s debits. A debit from an older generation than the one
  recorded leaves the record alone.
  """
  @spec debit_energy_coat(pos_integer(), pos_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def debit_energy_coat(generation, amount, state) do
    state = record_coat_debit(state, generation, amount)
    {:noreply, put_sp(state, max(0, current_sp(state) - amount))}
  end

  defp record_coat_debit(state, generation, amount) do
    update_in(
      state.game_state.stats.current_state.coat_debits,
      &PlayerStats.record_debit(&1, generation, amount)
    )
  end

  @doc """
  Attempts to deduct SP without allowing the value to underflow.

  Unlike `consume_sp/2`, this synchronous operation leaves state unchanged when
  the player cannot pay the entire amount.
  """
  @spec try_consume_sp(non_neg_integer(), SessionState.t()) ::
          {:reply, :ok | {:error, :insufficient_sp}, SessionState.t()}
  def try_consume_sp(amount, state) when is_integer(amount) and amount > 0 do
    sp = current_sp(state)

    if sp >= amount do
      {:reply, :ok, put_sp(state, sp - amount)}
    else
      {:reply, {:error, :insufficient_sp}, state}
    end
  end

  def try_consume_sp(_amount, state), do: {:reply, {:error, :insufficient_sp}, state}

  @doc """
  Settles a ticking status's SP upkeep (`StatusEffect.Upkeep.settle/5`) and
  commits the SP a paid charge leaves.
  """
  @spec pay_status_upkeep(atom(), pos_integer(), pos_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def pay_status_upkeep(status_id, generation, cost, state) do
    player_id = state.game_state.character_id

    case Upkeep.settle(player_id, status_id, generation, cost, current_sp(state)) do
      {:paid, sp_left} -> {:noreply, put_sp(state, sp_left)}
      _unpaid_or_stale -> {:noreply, state}
    end
  end

  @doc """
  Pays and heals what a normal attack aimed at a Kaahi holder costs and gives
  (`Effects.Kaahi.settle/3`), before the damage of that attack arrives. A payment
  counted under an Energy Coat (`reserved`) is recorded in `coat_debits`, made or
  not, so the coat stops counting it.
  """
  @spec settle_kaahi(pos_integer(), PlayerStats.debits(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def settle_kaahi(generation, {coat_generation, amount}, state) do
    state = record_coat_debit(state, coat_generation, amount)
    settle_kaahi(generation, nil, StateCommit.commit(state, state.game_state))
  end

  def settle_kaahi(generation, nil, %{game_state: %{stats: stats} = game_state} = state) do
    vitals = %{
      hp: stats.current_state.hp,
      max_hp: stats.derived_stats.max_hp,
      sp: stats.current_state.sp
    }

    case Kaahi.settle({:player, game_state.character_id}, generation, vitals) do
      {:paid, sp_left, heal} -> restore_hp(heal, put_sp(state, sp_left))
      :unpaid -> {:noreply, state}
    end
  end

  @doc """
  Attempts to deduct an HP and SP upkeep together, all or nothing.

  Succeeds only when HP stays above the HP cost (the charge never kills) and SP
  covers the SP cost; otherwise the state is left untouched. Gospel's chant
  upkeep is the first consumer.
  """
  @spec try_consume_vitals(keyword(), SessionState.t()) ::
          {:reply, :ok | {:error, :insufficient}, SessionState.t()}
  def try_consume_vitals(opts, state) do
    hp_cost = Keyword.get(opts, :hp, 0)
    sp_cost = Keyword.get(opts, :sp, 0)
    hp = current_hp(state)
    sp = current_sp(state)

    if valid_cost?(hp_cost) and valid_cost?(sp_cost) and hp > hp_cost and sp >= sp_cost do
      {:reply, :ok, state |> deduct_hp(hp, hp_cost) |> deduct_sp(sp, sp_cost)}
    else
      {:reply, {:error, :insufficient}, state}
    end
  end

  defp valid_cost?(cost), do: is_integer(cost) and cost >= 0

  defp deduct_hp(state, _hp, 0), do: state
  defp deduct_hp(state, hp, cost), do: put_hp(state, hp - cost)

  defp deduct_sp(state, _sp, 0), do: state
  defp deduct_sp(state, sp, cost), do: put_sp(state, sp - cost)

  @doc """
  Validates the resurrection source, then revives the corpse on success.

  The single entry point for a `{:unit, {:resurrect, source_id, hp_percent}}` call:
  confirms the source is still alive and co-located with the target before
  delegating to `resurrect/3`, replying with the validation error and leaving
  `state` untouched when the source has moved on or gone away.
  """
  @spec handle_resurrect(integer(), pos_integer(), SessionState.t()) ::
          {:reply, :ok | {:error, :stale_target | :invalid_hp_percent | :source_unavailable},
           SessionState.t()}
  def handle_resurrect(source_id, hp_percent, state) do
    case validate_resurrection_source(source_id, state) do
      :ok -> resurrect(source_id, hp_percent, state)
      {:error, _reason} = error -> {:reply, error, state}
    end
  end

  @doc """
  Revives a corpse in place at `hp_percent` of maximum HP without changing SP,
  or at full HP and SP if the recipient wears full recovery equipment. Starts
  the revived player's invincibility.

  The session revalidates the corpse immediately before committing the state
  transition so a cast that completed after another resurrection cannot mutate
  a living target.
  """
  @spec resurrect(integer(), pos_integer(), SessionState.t()) ::
          {:reply, :ok | {:error, :stale_target | :invalid_hp_percent}, SessionState.t()}
  def resurrect(_source_id, hp_percent, state)
      when is_integer(hp_percent) and hp_percent > 0 and hp_percent <= 100 do
    if Unit.corpse?(state.game_state) do
      {:ok, standing} = PlayerState.transition_to(state.game_state, :idle)
      {:reply, :ok, revive(%{state | game_state: standing}, hp_percent)}
    else
      {:reply, {:error, :stale_target}, state}
    end
  end

  def resurrect(_source_id, _hp_percent, state),
    do: {:reply, {:error, :invalid_hp_percent}, state}

  @doc """
  Shows a player at 0 HP as resurrected and gives it the vitals of a revival
  (`resurrect/3`) together with its invincibility.
  """
  @spec revive(SessionState.t(), pos_integer()) :: SessionState.t()
  def revive(%{game_state: %{stats: stats}} = state, hp_percent) do
    restore(state, revival_vitals(stats, hp_percent))
  end

  @doc "Raises only the selected death of a player still present on the map."
  @spec raise_on_map(String.t(), term(), SessionState.t()) ::
          {:reply, :raised | :skipped, SessionState.t()}
  def raise_on_map(map, token, %{game_state: player} = state) do
    id = player.character_id

    with true <- token == {self(), player.last_death_epoch} and player.map_name == map,
         true <- PlayerState.corpse?(player),
         {:ok, {_, _, ^map}} <- SpatialIndex.get_position(id),
         {:ok, standing} <- PlayerState.transition_to(player, :idle) do
      stats = player.stats.derived_stats
      raised = restore(%{state | game_state: standing}, %{hp: stats.max_hp, sp: stats.max_sp})
      SocialHandler.restore_aura(raised)
      Effect.show_as(id, {:player, id}, 54, 4)

      MessageRouter.send_to(state.connection_pid, %ChatNotice{
        kind: :INFO,
        text: "Mercy has been shown."
      })

      {:reply, :raised, raised}
    else
      _ -> {:reply, :skipped, state}
    end
  end

  defp restore(%{game_state: %{stats: stats} = game_state} = state, vitals) do
    current_state = struct!(stats.current_state, vitals)
    game_state = %{game_state | stats: %{stats | current_state: current_state}}
    state = Invincibility.start(%{state | game_state: game_state})
    state = StateCommit.commit(state, state.game_state)

    Metrics.record(:"aesir.player.revivals", 1, %{kind: "resurrection"})
    resurrection = %Resurrect{gid: game_state.character_id, type: 0}
    MessageRouter.send_to(state.connection_pid, resurrection)
    Broadcast.to_visible_players(game_state, resurrection)
    StatusSync.send_param(state.connection_pid, StatusParams.hp(), current_state.hp)

    if current_state.sp != stats.current_state.sp do
      StatusSync.send_param(state.connection_pid, StatusParams.sp(), current_state.sp)
    end

    CharacterPersistence.update_stats(game_state.character_id, vitals, async: true)
    state
  end

  defp revival_vitals(stats, hp_percent) do
    %{max_hp: max_hp, max_sp: max_sp} = stats.derived_stats

    if PlayerStats.get_equipment_modifier(stats, :restart_full_recover) > 0 do
      %{hp: max_hp, sp: max_sp}
    else
      %{hp: max(1, div(max_hp * hp_percent, 100))}
    end
  end

  defp validate_resurrection_source(source_id, %{game_state: target_state}) do
    with {:ok, source_map} <- source_map(source_id, target_state.character_id),
         {:ok, target_map} <- target_map(target_state) do
      if source_map == target_map, do: :ok, else: {:error, :stale_target}
    end
  end

  defp source_map(source_id, target_id) when source_id == target_id,
    do: {:error, :source_unavailable}

  defp source_map(source_id, _target_id) do
    with {:ok, {_module, source_state, source_pid}} <- UnitRegistry.get_unit(:player, source_id),
         true <- is_pid(source_pid) and Process.alive?(source_pid),
         {:ok, {_x, _y, source_map}} <- SpatialIndex.get_unit_position(:player, source_id),
         true <- source_state.map_name == source_map do
      {:ok, source_map}
    else
      _ -> {:error, :source_unavailable}
    end
  end

  defp target_map(target_state) do
    case SpatialIndex.get_unit_position(:player, target_state.character_id) do
      {:ok, {_x, _y, map_name}} when map_name == target_state.map_name -> {:ok, map_name}
      _ -> {:error, :stale_target}
    end
  end

  @doc """
  Restores SP to the player, clamped at `max_sp`.

  The mirror of `consume_sp/2`; no-op for a non-positive amount.
  """
  @spec restore_sp(integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def restore_sp(amount, state) when is_integer(amount) and amount > 0 do
    if recovery_blocked?(state), do: {:noreply, state}, else: do_restore_sp(amount, state)
  end

  def restore_sp(_amount, state), do: {:noreply, state}

  defp do_restore_sp(amount, state) do
    max_sp = state.game_state.stats.derived_stats.max_sp
    {:noreply, put_sp(state, min(current_sp(state) + amount, max_sp))}
  end

  @doc """
  Restores `hp_rate` percent of max HP and `sp_rate` percent of max SP in one
  commit, then shows Heal's number around the player from `source_id`: the HP
  and SP actually regained, so a player already full shows 0.

  Frenzy stops the HP part only; No Recovery stops neither. A player who is
  dead or at zero HP gets nothing and shows no effect.
  """
  @spec percent_restore(pos_integer(), pos_integer(), non_neg_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def percent_restore(hp_rate, sp_rate, source_id, state) do
    if PlayerState.living?(state.game_state),
      do: restore_percent(hp_rate, sp_rate, source_id, state),
      else: {:noreply, state}
  end

  defp restore_percent(hp_rate, sp_rate, source_id, state) do
    %{character_id: char_id, stats: %{current_state: current, derived_stats: derived}} =
      state.game_state

    hp =
      if DamageApplication.heal_refused?(:player, char_id),
        do: 0,
        else: regained(derived.max_hp, current.hp, hp_rate)

    sp = regained(derived.max_sp, current.sp, sp_rate)
    {:noreply, state} = apply_script_vitals({:heal, hp, sp}, state)
    Effect.show_as(source_id, {:player, char_id}, @heal_skill_id, hp + sp)
    {:noreply, state}
  end

  defp regained(max, current, rate),
    do: min(ScriptVitals.percent_of(max, rate), max(max - current, 0))

  @doc """
  Restores HP to the player, clamped at `max_hp`, as a raw forced heal.

  Unlike `apply_heal/3` this bypasses the received-heal-rate scaling
  (SC_INCHEALRATE / `heal_power2`): on-kill HP gain is a fixed grant, not a
  heal received from a caster. No-op for a non-positive amount or a dead player.
  """
  @spec gain_hp(integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def gain_hp(_amount, %{game_state: %{action_state: :dead}} = state), do: {:noreply, state}

  def gain_hp(amount, state) when is_integer(amount) and amount > 0 do
    max_hp = state.game_state.stats.derived_stats.max_hp
    {:noreply, put_hp(state, min(current_hp(state) + amount, max_hp))}
  end

  def gain_hp(_amount, state), do: {:noreply, state}

  @doc """
  Kills a living player whose own skill requirement took their last HP (a
  committed state at 0 HP); any other state passes through unchanged. There is
  no attacker, so no kill credit and the map's ordinary death rules apply.
  """
  @spec settle_lethal_cost(SessionState.t()) :: {:noreply, SessionState.t()}
  def settle_lethal_cost(%{game_state: %{action_state: :dead}} = state), do: {:noreply, state}

  def settle_lethal_cost(%{game_state: %{stats: %{current_state: %{hp: 0}}}} = state),
    do: handle_death(nil, state)

  def settle_lethal_cost(state), do: {:noreply, state}

  @doc """
  Takes `amount` HP without source, reaction or kill: applied only while the
  player is alive and `amount` is below current HP. Leaving 100 HP or less
  ends Berserk.
  """
  @spec zap_hp(integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def zap_hp(_amount, %{game_state: %{action_state: :dead}} = state), do: {:noreply, state}

  def zap_hp(amount, state) when is_integer(amount) and amount > 0 do
    hp = current_hp(state)

    if amount < hp do
      state = put_hp(state, hp - amount)
      StatusInterpreter.on_hp_loss(:player, state.game_state.character_id, hp, hp - amount)
      {:noreply, state}
    else
      {:noreply, state}
    end
  end

  def zap_hp(_amount, state), do: {:noreply, state}

  defp recovery_blocked?(state) do
    StatusStorage.has_status?(
      :player,
      state.game_state.character_id,
      :sc_norecover_state
    )
  end

  defp current_hp(state), do: state.game_state.stats.current_state.hp

  defp put_hp(state, new_hp) do
    stats = state.game_state.stats
    updated_stats = %{stats | current_state: %{stats.current_state | hp: new_hp}}
    game_state = %{state.game_state | stats: updated_stats}
    state = StateCommit.commit(state, game_state)

    StatusSync.send_param(state.connection_pid, StatusParams.hp(), new_hp)
    CharacterPersistence.update_stats(game_state.character_id, %{hp: new_hp}, async: true)
    state
  end

  defp current_sp(state), do: state.game_state.stats.current_state.sp

  defp put_sp(state, new_sp) do
    stats = state.game_state.stats
    updated_stats = %{stats | current_state: %{stats.current_state | sp: new_sp}}
    game_state = %{state.game_state | stats: updated_stats}
    state = StateCommit.commit(state, game_state)

    StatusSync.send_param(state.connection_pid, StatusParams.sp(), new_sp)
    CharacterPersistence.update_stats(game_state.character_id, %{sp: new_sp}, async: true)
    state
  end

  @doc """
  Handles a CZ_RESTART request.

  Type 0 respawns a dead player; type 1 (return to character select) disconnects
  the session, unless the player is concealed or within 10 s of a combat action
  (`Logout.refuse_char_select?/1`), when it answers `RespawnResult{ok: false}`
  and keeps the session.
  """
  @spec handle_restart(non_neg_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()} | {:stop, :normal, SessionState.t()}
  def handle_restart(0, %{game_state: %{action_state: :dead}} = state), do: respawn(state)
  def handle_restart(0, state), do: {:noreply, state}

  # char-select returns to the char server; we have no such flow yet,
  # so just drop the session. Add the char-server handoff when it exists.
  def handle_restart(1, state) do
    if Logout.refuse_char_select?(state) do
      MessageRouter.send_to(state.connection_pid, %RespawnResult{type: 1, ok: false})
      {:noreply, state}
    else
      {:stop, :normal, state}
    end
  end

  def handle_restart(_type, state), do: {:noreply, state}

  defp handle_death(attacker_id, state, dealt_at \\ nil) do
    case RevivalHandler.guardian_angel(state) do
      {:saved, state} -> {:noreply, state}
      :none -> settle_death(attacker_id, state, dealt_at)
    end
  end

  defp settle_death(attacker_id, %{game_state: game_state} = state, dealt_at) do
    Logger.info("Player #{game_state.character_id} died (killed by #{inspect(attacker_id)})")
    state = pay_death(attacker_id, state)

    Metrics.record(:"aesir.player.deaths", 1, %{
      cause: death_cause(attacker_id, game_state.character_id)
    })

    case RevivalHandler.held_kaizel(state.game_state) do
      nil -> {:noreply, leave_corpse(state)}
      kaizel -> {:noreply, RevivalHandler.kaizel(state, kaizel, dealt_at)}
    end
  end

  defp death_cause({:player, id}, id), do: "self"
  defp death_cause({:player, _}, _), do: "player"
  defp death_cause({:mob, _}, _), do: "mob"
  defp death_cause({:homunculus, _}, _), do: "homunculus"
  defp death_cause(_, _), do: "other"

  # What a death costs, whether or not Kaizel answers it.
  defp pay_death(attacker_id, %{game_state: %{map_name: map_name}} = state) do
    state =
      state
      |> Logout.reset_on_death()
      |> SkillTextInputHandler.clear()
      |> SkillMenuHandler.clear()
      |> SpiritSphereHandler.clear()

    state =
      map_name
      |> death_context()
      |> apply_death_rules(attacker_id, state)
      |> DieCounter.increment()
      |> PetHungerHandler.owner_died()
      |> HomunculusCommandHandler.owner_died()
      |> NpcInteractionHandler.close_dialog()

    Map.put(state, :regen_timing, Timing.after_death(state.regen_timing))
  end

  defp leave_corpse(%{game_state: %{character_id: id, map_name: map_name}} = state) do
    state = state |> TradeHandler.cancel_if_trading(:dead) |> SkillHandler.cancel_deferred()
    had_statuses? = StatusStorage.get_unit_statuses(:player, id) != []

    inactive_state =
      state.game_state
      |> cancel_cast_timer()
      |> PlayerState.stop_walking()
      |> PlayerState.clear_combat_intent()
      |> PlayerState.clear_skill_intent()
      |> PlayerState.clear_pickup_intent()
      |> PlayerState.cancel_combo()

    {:ok, dead_state} = PlayerState.transition_to(inactive_state, :dead)
    state = StateCommit.commit(state, dead_state)

    :ok = StatusInterpreter.remove_on_death(:player, id, owner_refresh: :defer)

    state = DyeHandler.reconcile(state)
    Trigger.on_removed({:player, id})

    state =
      if had_statuses?, do: StatusManager.recalculate_after_status_change(state), else: state

    CharacterPersistence.update_stats(id, saved_vitals(state.game_state), async: true)
    Broadcast.to_visible_players(dead_state, %UnitDespawn{gid: id, reason: DespawnReason.died()})
    Lifecycle.publish_death(:player, id, map_name)
    state
  end

  defp death_context(map_name) do
    cond do
      MapFlags.gvg2?(map_name) -> :gvg
      PvpScore.scored?(map_name) -> :pvp
      true -> :normal
    end
  end

  defp apply_death_rules(:gvg, _attacker, state), do: schedule_respawn(state)

  defp apply_death_rules(:normal, _attacker, state), do: apply_death_penalty(state)

  defp apply_death_rules(:pvp, attacker, state) do
    state = apply_death_penalty(state)
    {state, loss_accepted?} = record_pvp_loss(state, attacker)

    if loss_accepted? do
      attacker |> player_behind() |> credit_player_killer()
    end

    if state.game_state.pvp_point < 0, do: schedule_respawn(state), else: state
  end

  # Nothing cancels it: a player who left the corpse before it runs only loses
  # the points, and one who died again meanwhile is respawned by it.
  defp schedule_respawn(state) do
    SessionTimers.send_after({:combat, :forced_respawn}, @forced_respawn_ms)
    state
  end

  @doc "Clears the player's PvP points and respawns them if they are still dead."
  @spec forced_respawn(SessionState.t()) :: {:noreply, SessionState.t()}
  def forced_respawn(state), do: handle_restart(0, PvpScore.clear_points(state))

  # A Homunculus or a player's monster kills for its owner.
  defp player_behind({type, _id} = attacker) when type in [:homunculus, :mob] do
    case TargetResolver.resolve_combatant(attacker) do
      {:ok, combatant} -> Relationship.social_root(combatant)
      {:error, _reason} -> attacker
    end
  end

  defp player_behind(attacker), do: attacker

  defp record_pvp_loss(%{game_state: game_state} = state, attacker) do
    pvp_point = game_state.pvp_point - 5
    pvp_lost = game_state.pvp_lost + 1

    # Self-credit is queued after this write. Complete the loss first so its
    # absolute -5 value cannot race and overwrite the later net -4 value.
    async? = attacker != {:player, game_state.character_id}

    game_state = %{game_state | pvp_point: pvp_point, pvp_lost: pvp_lost}
    state = StateCommit.commit(state, game_state)

    result =
      CharacterPersistence.update_character(
        game_state.character_id,
        %{pvp_point: pvp_point, pvp_lost: pvp_lost},
        async: async?
      )

    case result do
      {:error, reason} ->
        Logger.error(
          "Failed to persist PvP loss for character #{game_state.character_id}: #{inspect(reason)}"
        )

        {state, false}

      _accepted ->
        {state, true}
    end
  end

  defp credit_player_killer({:player, killer_id}) do
    PlayerEvents.notify(
      killer_id,
      {:combat, {:pvp_kill_credit, killer_id}}
    )
  end

  defp credit_player_killer(_attacker), do: :ok

  defp cancel_cast_timer(%PlayerState{casting: %{timer_ref: timer_ref}} = game_state)
       when is_reference(timer_ref) do
    SessionTimers.cancel(timer_ref)
    game_state
  end

  defp cancel_cast_timer(game_state), do: game_state

  # The death penalty. None when `death_penalty_type` is 0, for the Novice line
  # (Novice, High Novice, Baby; Super Novice is not part of it), under a
  # `no_death_penalty` status (SC_LIFEINSURANCE), and on `noexppenalty` and GvG
  # maps. A New Insurance in the inventory is consumed instead of the EXP; the
  # zeny penalty is applied either way, except on `nozenypenalty` maps.
  defp apply_death_penalty(%{game_state: game_state} = state) do
    type = Config.death_penalty_type()

    if type == 0 or death_penalty_exempt?(game_state) do
      state
    else
      state |> lose_death_exp(type) |> pay_death_zeny()
    end
  end

  defp death_penalty_exempt?(%PlayerState{} = game_state) do
    novice_line?(game_state.stats.progression.job_id) or
      no_death_penalty?(game_state.character_id) or
      MapFlags.get(game_state.map_name, :noexppenalty) or
      MapFlags.gvg2?(game_state.map_name)
  end

  defp novice_line?(job_id),
    do: Bitwise.band(JobMapid.from_job(job_id), @mapid_second_mask) == JobMapid.from_job(:novice)

  defp no_death_penalty?(character_id) do
    ModifierCalculator.get_all_modifiers(:player, character_id)
    |> Map.get(:no_death_penalty, 0)
    |> Kernel.>(0)
  end

  defp lose_death_exp(%{game_state: game_state} = state, type) do
    case death_exp_loss(type, game_state.stats.progression) do
      {0, 0} ->
        state

      {base_loss, job_loss} ->
        case consume_new_insurance(state) do
          {:ok, state} -> state
          :none -> subtract_death_exp(state, base_loss, job_loss)
        end
    end
  end

  defp death_exp_loss(type, progression) do
    base_rate = Config.death_penalty_base()
    job_rate = Config.death_penalty_job()

    cond do
      base_rate == 0 and job_rate == 0 ->
        {0, 0}

      type == 1 ->
        Leveling.death_penalty(progression, base_rate, job_rate)

      true ->
        Leveling.death_penalty(
          progression,
          type,
          base_rate,
          job_rate,
          Config.death_penalty_maxlv()
        )
    end
  end

  defp consume_new_insurance(%{game_state: game_state} = state) do
    with {index, _item} <- first_new_insurance(game_state.inventory),
         {:ok, inventory, _change} <-
           InventoryOps.remove(game_state.character_id, game_state.inventory, index, 1) do
      state = StateCommit.commit(state, %{game_state | inventory: inventory})
      MessageRouter.send_to(state.connection_pid, InventoryView.item_removed(index, 1, 1))
      PlayerEvents.inventory_changed(game_state.character_id)
      {:ok, state}
    else
      nil ->
        :none

      {:error, reason} ->
        Logger.error(
          "New Insurance removal failed for #{game_state.character_id}: #{inspect(reason)}"
        )

        :none
    end
  end

  defp first_new_insurance(inventory) do
    inventory
    |> Enum.filter(fn {_index, item} -> item.nameid == @new_insurance_id and item.amount > 0 end)
    |> Enum.min_by(fn {index, _item} -> index end, fn -> nil end)
  end

  defp pay_death_zeny(%{game_state: game_state} = state) do
    rate = Config.zeny_penalty()

    if rate > 0 and not MapFlags.get(game_state.map_name, :nozenypenalty) do
      pay_death_zeny(state, trunc(game_state.zeny * (rate / 10_000)))
    else
      state
    end
  end

  defp pay_death_zeny(%{game_state: game_state} = state, loss)
       when loss > 0 and loss <= game_state.zeny do
    zeny = game_state.zeny - loss
    StatusSync.send_param(state.connection_pid, StatusParams.zeny(), zeny)
    CharacterPersistence.update_character(game_state.character_id, %{zeny: zeny}, async: true)
    Zeny.record(:death, -loss)
    StateCommit.commit(state, %{game_state | zeny: zeny})
  end

  defp pay_death_zeny(state, _loss), do: state

  defp subtract_death_exp(%{game_state: game_state} = state, base_loss, job_loss) do
    progression = game_state.stats.progression

    if base_loss == 0 and job_loss == 0 do
      state
    else
      progression = %{
        progression
        | base_exp: progression.base_exp - base_loss,
          job_exp: progression.job_exp - job_loss
      }

      stats = %{game_state.stats | progression: progression}
      game_state = %{game_state | stats: stats}
      state = StateCommit.commit(state, game_state)

      for {track, loss} <- [{"base", base_loss}, {"job", job_loss}], loss > 0 do
        Metrics.record(:"aesir.player.experience", loss, %{track: track, direction: "loss"})
      end

      StatusSync.send_params(state.connection_pid, %{
        StatusParams.base_exp() => progression.base_exp,
        StatusParams.job_exp() => progression.job_exp
      })

      CharacterPersistence.update_character(
        game_state.character_id,
        %{base_exp: progression.base_exp, job_exp: progression.job_exp},
        async: true
      )

      state
    end
  end

  @doc """
  The HP and SP the character is saved with. A dead player's are the ones a
  respawn builds on: half the maximum HP for the Novice line, 1 HP for everyone
  else and the SP left at death, at least 1; or both maximums with full
  recovery equipment.
  """
  @spec saved_vitals(PlayerState.t()) :: %{hp: non_neg_integer(), sp: non_neg_integer()}
  def saved_vitals(%{action_state: :dead, stats: stats}) do
    %{max_hp: max_hp, max_sp: max_sp} = stats.derived_stats

    cond do
      PlayerStats.get_equipment_modifier(stats, :restart_full_recover) > 0 ->
        %{hp: max_hp, sp: max_sp}

      novice_line?(stats.progression.job_id) ->
        %{hp: max(div(max_hp, 2), 1), sp: max(stats.current_state.sp, 1)}

      true ->
        %{hp: 1, sp: max(stats.current_state.sp, 1)}
    end
  end

  def saved_vitals(%{stats: %{current_state: %{hp: hp, sp: sp}}}), do: %{hp: hp, sp: sp}

  defp respawn(state) do
    state = restart(state)
    warp_to_save_point(state, state.game_state)
  end

  @doc "Stands a corpse with restart vitals, without moving to the save point."
  @spec restart_for_warp(SessionState.t()) :: SessionState.t()
  def restart_for_warp(%{game_state: %{action_state: :dead}} = state) do
    if Config.revive_onwarp?(), do: restart(state), else: state
  end

  def restart_for_warp(state), do: state

  defp restart(%{game_state: %{stats: stats} = game_state} = state) do
    %{max_hp: max_hp, max_sp: max_sp} = stats.derived_stats
    %{hp: restart_hp, sp: sp} = saved_vitals(game_state)
    vitals = %{hp: min(1 + restart_hp, max_hp), sp: sp}
    revived_stats = %{stats | current_state: struct!(stats.current_state, vitals)}

    {:ok, idle_state} = PlayerState.transition_to(game_state, :idle)
    idle_state = %{idle_state | stats: revived_stats}
    state = StateCommit.commit(state, idle_state)

    StatusSync.send_params(state.connection_pid, [
      {StatusParams.max_hp(), max_hp},
      {StatusParams.hp(), vitals.hp},
      {StatusParams.max_sp(), max_sp},
      {StatusParams.sp(), vitals.sp}
    ])

    CharacterPersistence.update_stats(game_state.character_id, vitals, async: true)
    Metrics.record(:"aesir.player.revivals", 1, %{kind: "respawn"})
    state
  end

  # Warp the revived player to their save point. On failure (unknown save map)
  # fall back to resurrecting in place, as rAthena does when the save-point warp fails.
  defp warp_to_save_point(state, idle_state) do
    case WarpHandler.warp(state, idle_state.save_map, idle_state.save_x, idle_state.save_y) do
      {:ok, warped_state} ->
        {:noreply, warped_state}

      {:error, reason, state} ->
        Logger.warning(
          "Save-point warp failed for player #{idle_state.character_id} (#{inspect(reason)}); resurrecting in place"
        )

        resurrect_in_place(state, state.game_state)
    end
  end

  defp resurrect_in_place(state, idle_state) do
    SpatialIndex.add_player(
      idle_state.character_id,
      idle_state.x,
      idle_state.y,
      idle_state.map_name
    )

    visible_state = MovementHandler.handle_visibility_update(idle_state)
    state = StateCommit.commit(state, visible_state)

    resurrection = %Resurrect{gid: idle_state.character_id, type: 0}
    MessageRouter.send_to(state.connection_pid, resurrection)
    Broadcast.to_visible_players(visible_state, resurrection)

    {:noreply, state}
  end
end
