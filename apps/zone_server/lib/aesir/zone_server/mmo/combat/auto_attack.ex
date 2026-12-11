defmodule Aesir.ZoneServer.Mmo.Combat.AutoAttack do
  @moduledoc """
  Basic (auto) attack execution for players and mobs.

  Runs the full swing: hit/miss/perfect-dodge roll, damage calculation,
  multi-hit passives, the wearer's equipment-break roll, attacker-side
  `on_dealt_damage` status procs, HP drain, and the equipment-granted splash
  around the target. `execute_attack/3` runs inside the attacker's
  `PlayerSession`, so self-directed effects (auto-casts, drain heals) are
  messages to `self()`; equipment breaks resolve the wearer's own session.
  """

  require Logger

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.Critical
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.HpDrain
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SkillHitDisplay
  alias Aesir.ZoneServer.Mmo.Combat.SkillLanding
  alias Aesir.ZoneServer.Mmo.Combat.SpDrain
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.TargetedPenalty
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoTripleattack
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfSteal
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnchantPoison
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WeaponTypes
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit.Mob.AttackedEvent
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Resource
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Blade Stop (MO_BLADESTOP) skill id, read from a caught player attacker's
  # learned skills so their own Root record carries their own level; a monster
  # attacker hardcodes 5, matching the Renewal source.
  @bladestop_skill_id 269
  @mob_root_level 5

  @doc """
  Executes an attack from player to target.

  Flow:
  1. Validate attack (range, target exists, cooldowns)
  2. Convert unit states to combatants
  3. Check hit/miss and calculate damage
  4. Apply damage to target
  5. Broadcast combat packets
  6. Handle death/rewards if applicable

  ## Parameters
    - player_state: Player state containing all required combat information
    - stats: Player stats from session
    - target_id: ID of the target entity

  ## Returns
    - :ok if attack was successful
    - {:error, reason} if attack failed
  """
  @typedoc """
  A Raging Trifecta Blow proc: the combo stage it opens and the skill delay it
  arms, or only the delay when its target refused the skill.
  """
  @type combo_result ::
          {:ok, {:combo, atom(), non_neg_integer()}} | {:ok, {:act_delay, non_neg_integer()}}

  @typedoc "A launched swing's hit: when it lands, its target and what landing does."
  @type landing :: DelayedHit.Landing.t()

  @type attack_result ::
          :ok
          | :intercepted
          | combo_result()
          | {:error, atom()}
          | landing()
          | {:suspended, pid(), reference(),
             (PlayerState.t() -> {attack_result(), PlayerState.t()})}

  @spec execute_attack(map(), map(), integer() | Ref.t()) :: attack_result()
  def execute_attack(stats, player_state, target_id) do
    {result, _player_state} =
      execute_attack(stats, player_state, target_id, &recalculate_player_state/1)

    result
  end

  @doc "Resolves an ordinary attack, or launches it for the player session to land."
  @spec execute_attack(
          map(),
          map(),
          integer() | Ref.t(),
          (map() -> map()) | {:launch, (map() -> map())}
        ) ::
          {attack_result(), map()}
  def execute_attack(stats, player_state, target_id, {:launch, recalculate}),
    do: attack(stats, player_state, target_id, recalculate, :launch)

  def execute_attack(stats, player_state, target_id, recalculate),
    do: attack(stats, player_state, target_id, recalculate, :resolve_now)

  defp attack(stats, player_state, target_id, recalculate, delivery) do
    player_state = %{player_state | stats: stats}
    validation_combatant = player_state.__struct__.to_combatant(player_state)

    case validate_player_attack(validation_combatant, target_id) do
      {:ok, target_pid, target_state, target_type, target_combatant} ->
        player_state =
          commit_normal_attack(player_state, validation_combatant.unit_id, recalculate)

        attacker = player_state.__struct__.to_combatant(player_state)
        delivery = swing_delivery(delivery, attacker)

        result =
          resolve_player_attack_or_intercept(
            player_state,
            target_state,
            attacker,
            target_combatant,
            target_pid,
            target_type,
            target_combatant.unit_id,
            delivery
          )

        player_result(result, player_state)

      error ->
        {error, player_state}
    end
  end

  defp swing_delivery(:launch, attacker) do
    if DelayedHit.delay(attacker, []) > 0, do: :launch, else: :resolve_now
  end

  defp swing_delivery(delivery, _attacker), do: delivery

  defp player_result({:snatcher, updated}, _previous), do: {:ok, updated}
  defp player_result({:launched, updated, impact}, _previous), do: {impact, updated}
  defp player_result(result, player_state), do: {result, player_state}

  defp validate_player_attack(attacker, target_id) do
    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- AttackValidator.validate(attacker, target, projectile?: true),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: nil}),
         :ok <- validate_player_target(attacker, target, target_type) do
      {:ok, target_pid, target_state, target_type, target}
    end
  end

  defp commit_normal_attack(player_state, player_id, recalculate) do
    case StatusInterpreter.on_committed_action(:player, player_id, :normal_attack) do
      :changed -> recalculate.(player_state)
      :unchanged -> player_state
    end
  end

  defp recalculate_player_state(%PlayerState{} = player_state),
    do: StatusManager.recalculate_stats(player_state)

  defp recalculate_player_state(player_state), do: player_state

  defp resolve_player_attack_or_intercept(
         player_state,
         target_state,
         attacker,
         target,
         target_pid,
         target_type,
         target_id,
         delivery
       ) do
    with :continue <- player_interception(player_state, attacker, target, target_type) do
      resolve_player_attack_or_replacement(
        player_state,
        target_state,
        attacker,
        target,
        target_pid,
        target_type,
        target_id,
        delivery
      )
    end
  end

  # The swing reactions (Auto Counter, Poison React, Blade Stop) answer the
  # swing itself, before a replacement is chosen or the hit is rolled; shield
  # blocks (Guard, Parrying) roll in the damage stage of the hit that connects.
  defp player_interception(player_state, attacker, target, target_type) do
    case before_weapon_hit(
           :player,
           attacker,
           target,
           target_type,
           target.unit_id,
           attacker_root_level(player_state)
         ) do
      :continue -> :continue
      {:intercept, _result} -> :intercepted
    end
  end

  defp missed_coma(attacker, target, target_pid, target_type) do
    DamageApplication.apply_missed_coma(
      attacker,
      target,
      target_pid,
      player_damage_source(target_type, attacker.unit_id)
    )

    :ok
  end

  defp resolve_player_attack_or_replacement(
         player_state,
         target_state,
         attacker,
         target,
         target_pid,
         target_type,
         target_id,
         delivery
       ) do
    case attack_replacement(player_state, attacker) do
      :normal ->
        modifier = normal_attack_modifier(:player, attacker, target_type, target_id)

        calculate_player_normal_attack(
          player_state,
          target_state,
          attacker,
          target,
          target_pid,
          target_type,
          target_id,
          {modifier, delivery}
        )

      {:skill_attack, opts} ->
        case resolve_attack_replacement(
               player_state,
               attacker,
               {target_state, target},
               target_id,
               opts
             ) do
          :refused -> :ok
          result -> result
        end

      {:skill_attack, opts, next_stage} ->
        delay = MoTripleattack.delay(player_state, Keyword.fetch!(opts, :skill_level))

        case resolve_attack_replacement(
               player_state,
               attacker,
               {target_state, target},
               target_id,
               opts
             ) do
          :ok -> {:ok, {:combo, next_stage, delay}}
          :refused -> {:ok, {:act_delay, delay}}
          error -> error
        end
    end
  end

  # A learned passive replacement (Triple Attack) is rolled before a status one
  # (Sacrifice); only the passive form carries a combo stage, the status one
  # settles as a plain swing.
  defp attack_replacement(player_state, attacker) do
    case Passives.attack_replacement(player_state) do
      :normal -> StatusInterpreter.attack_replacement(:player, attacker.unit_id)
      replacement -> replacement
    end
  end

  defp calculate_player_normal_attack(
         player_state,
         target_state,
         attacker,
         target,
         target_pid,
         target_type,
         target_id,
         {modifier, delivery}
       )
       when target_type in [:homunculus, :skill_unit] do
    with {:ok, combat_result} <- check_hit_and_calculate_damage(attacker, target) do
      combat_result =
        combat_result
        |> apply_poison_rider_on_hit(
          modifier,
          attacker,
          {target_type, target_id}
        )
        |> apply_damage_modifier(modifier)

      resolve_player_attack(
        combat_result,
        player_state,
        target_state,
        attacker,
        {target_type, target_id, target_pid, target},
        delivery
      )
    end
  end

  defp calculate_player_normal_attack(
         player_state,
         target_state,
         attacker,
         target,
         target_pid,
         target_type,
         target_id,
         {modifier, delivery}
       ) do
    with {:ok, swing} <- HandedAttack.calculate(player_state, attacker, target) do
      swing =
        swing
        |> apply_poison_rider_on_hit(
          modifier,
          attacker,
          {target_type, target_id}
        )
        |> apply_damage_modifier(modifier)

      resolve_player_weapon_swing(
        swing,
        player_state,
        target_state,
        attacker,
        {target_type, target_id, target_pid, target},
        delivery
      )
    end
  end

  # A replacement swing rolls its one hit/flee check here, so the skill attack
  # is delivered without rolling it again. A fled one still lands what a fled
  # attack deals; one that deals nothing shows the zero-damage swing. A target
  # the skill cannot hit (skill-immune, or the Emperium for a skill that cannot
  # target it) refuses it before any roll: the swing ends as a miss that shows
  # nothing and starts no combo, and auto attack goes on.
  defp resolve_attack_replacement(player_state, attacker, {target_state, target}, target_id, opts) do
    skill_id = Keyword.fetch!(opts, :skill_id)

    with :ok <- Targeting.ensure_skill_vulnerable(target_state),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}) do
      case replacement_hit_result(attacker, target, opts) do
        :hit ->
          SkillAttack.execute_skill_attack(
            player_state,
            target_id,
            Keyword.put(opts, :ignore_flee, true)
          )

        :miss ->
          resolve_fled_replacement(player_state, attacker, target, target_id, opts)
      end

      :ok
    else
      {:error, :skill_not_allowed} -> :refused
      error -> error
    end
  end

  defp resolve_fled_replacement(player_state, attacker, target, target_id, opts) do
    fled_opts = Keyword.merge(opts, fled: true, report_hit: true)

    case SkillAttack.execute_skill_attack(player_state, target_id, fled_opts) do
      {:ok, %{hit?: true}} ->
        :ok

      _missed ->
        damage_result = %{damage: 0, is_critical: false}

        {0, divisions} =
          DamageShared.normalize_damage_divisions(0, Keyword.get(opts, :hit_divisions, 1))

        skill_id = Keyword.fetch!(opts, :skill_id)
        shown_divisions = DamageShared.display_divisions(attacker, %{}, 0, divisions)

        packet =
          PacketFactory.build_skill_damage_packet(
            attacker,
            target,
            skill_id,
            Keyword.fetch!(opts, :skill_level),
            damage_result,
            [div: shown_divisions] ++ SkillHitDisplay.direct(skill_id)
          )

        DamageApplication.broadcast_nearby(target, packet)
    end
  end

  defp replacement_hit_result(attacker, target, opts) do
    if Keyword.get(opts, :ignore_flee, false),
      do: :hit,
      else: weapon_skill_hit_result(attacker, target)
  end

  defp weapon_skill_hit_result(attacker, target) do
    attacker_stats = %{
      hit: attacker.combat_stats.hit,
      char_id: attacker.unit_id,
      perfect_hit: EquipmentBonuses.perfect_hit_rate(attacker)
    }

    target_stats = %{
      flee: TargetedPenalty.flee(target),
      perfect_dodge: 0,
      unit_id: target.unit_id
    }

    case HitCalculations.calculate_hit_result(attacker_stats, target_stats) do
      :hit -> :hit
      _ -> :miss
    end
  end

  @doc """
  Executes an attack from mob to player.

  Flow:
  1. Validate attack (range, target exists, cooldowns)
  2. Convert unit states to combatants
  3. Check hit/miss and calculate damage
  4. Apply damage to player
  5. Broadcast combat packets

  ## Parameters
    - mob_state: Mob state containing all required combat information
    - target_id: ID of the target player

  ## Returns
    - :ok if attack was successful
    - {:error, reason} if attack failed
  """
  @spec execute_mob_attack(map(), integer() | Ref.t()) ::
          :ok | :intercepted | {:error, atom()}
  def execute_mob_attack(mob_state, target) do
    attacker_combatant = mob_state.__struct__.to_combatant(mob_state)
    target = typed_mob_target(target)

    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target),
         true <- target_type in [:player, :homunculus, :mob, :skill_unit],
         :ok <- ensure_mob_targetable(target_state, target_type),
         target_combatant <- target_state.__struct__.to_combatant(target_state),
         :ok <- validate_mob_target(mob_state, attacker_combatant, target_combatant, target),
         :ok <- AttackValidator.validate_mob_attack(attacker_combatant, target_combatant) do
      resolve_mob_attack_or_intercept(
        attacker_combatant,
        target_combatant,
        {target_type, target_combatant.unit_id, target_pid, target_state}
      )
    else
      false -> {:error, :invalid_target}
      error -> error
    end
  end

  @doc """
  Deals the player a weapon hit of no damage on the monster `target_id`
  without calculating it, classified as `attack_flag` (the hit Wink of Charm
  deals a monster it charms, and Mug a monster it robs).

  The hit connects (`connected?: true`): the monster logs the player as an
  attacker for 0, its damage-broken statuses and cast react to it as to any
  hit, and its attacked event fires at once, since a hit of no damage has no
  walk delay. No damage packet is sent. The player's additional-effect stage
  then runs as for a connected normal attack (bAddEff, Snatcher, normal-hit
  passives, equipment breaks, attack autospells, with the arrow-attack state
  off), followed by its counter stage (attack autobonuses).

  Returns the player state, holding any item Snatcher stole. A monster that is
  gone or dead takes nothing.
  """
  @spec execute_zero_damage_hit(PlayerState.t(), integer(), BattleFlags.flag()) ::
          PlayerState.t()
  def execute_zero_damage_hit(%PlayerState{} = player_state, target_id, attack_flag) do
    with {:ok, target_pid, target_state, :mob} <- TargetResolver.resolve(:mob, target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, :mob) do
      attacker = PlayerState.to_combatant(player_state)
      target = MobState.to_combatant(target_state)

      hit_info = %{
        skill_id: nil,
        skill_level: nil,
        div: 1,
        connected?: true,
        coma?: EquipComa.trigger?(attacker, target),
        pre_delivery_prepared?: true,
        proc: EquipProcDispatch.spec(attacker, target, target_state, attack_flag)
      }

      delivery =
        DamageApplication.apply_unit_damage(
          :mob,
          target_pid,
          target_id,
          0,
          hit_info,
          {:player, player_state.character_id}
        )

      zero_damage_hit_effects(delivery, player_state, hit_info, {target_state, target_pid})
    else
      _gone_or_dead -> player_state
    end
  end

  defp zero_damage_hit_effects({:error, _reason}, player_state, _hit_info, _target),
    do: player_state

  defp zero_damage_hit_effects(delivery, player_state, hit_info, {target_state, target_pid}) do
    %{attacker: attacker, target: target, attack_flag: attack_flag} = hit_info.proc
    stages = EquipProcDispatch.hit_event(hit_info, 0)

    OnHitEffects.after_hit(attacker, target, stages, attack_flag: attack_flag)

    updated_player_state =
      connected_swing_effects(
        attacker,
        stages,
        player_state,
        target_state,
        {:mob, target.unit_id, target_pid, target}
      )

    EquipProcDispatch.dispatch_delivered(delivery, hit_info, 0)
    updated_player_state
  end

  @doc "Executes one collision-safe Homunculus basic attack against a typed target."
  @spec execute_homunculus_attack(struct(), Ref.t()) :: DamageApplication.delivery_result()
  def execute_homunculus_attack(homunculus_state, target_ref) do
    attacker = homunculus_state.__struct__.to_combatant(homunculus_state)

    with true <- Ref.valid?(target_ref),
         {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- AttackValidator.validate(attacker, target, projectile?: true),
         :ok <- validate_homunculus_target(attacker, target, target_type),
         modifier <- normal_attack_modifier(:homunculus, attacker, target_type, target.unit_id),
         {:ok, combat_result} <- check_hit_and_calculate_damage(attacker, target) do
      combat_result =
        combat_result
        |> apply_poison_rider_on_hit(
          modifier,
          attacker,
          {target_type, target.unit_id}
        )
        |> apply_damage_modifier(modifier)

      resolve_homunculus_attack(
        combat_result,
        attacker,
        target,
        {target_type, target_pid, target_state}
      )
    else
      false -> {:error, :invalid_target}
      error -> error
    end
  end

  defp resolve_mob_attack_or_intercept(
         attacker,
         target,
         {target_type, target_id, _pid, _state} = destination
       ) do
    case before_weapon_hit(:mob, attacker, target, target_type, target_id, @mob_root_level) do
      {:intercept, _result} ->
        :intercepted

      :continue ->
        modifier = normal_attack_modifier(:mob, attacker, target_type, target_id)

        with {:ok, combat_result} <- check_hit_and_calculate_damage(attacker, target) do
          combat_result =
            combat_result
            |> apply_poison_rider_on_hit(
              modifier,
              attacker,
              {target_type, target_id}
            )
            |> apply_damage_modifier(modifier)

          resolve_mob_attack(combat_result, attacker, target, destination)
        end
    end
  end

  defp resolve_mob_attack(
         combat_result,
         attacker_combatant,
         target_combatant,
         {_type, target_id, _pid, _state} = destination
       ) do
    case combat_result do
      {:miss} ->
        Logger.debug(
          "Combat: Mob #{attacker_combatant.unit_id} attack missed player #{target_id}"
        )

        miss_packet = PacketFactory.build_miss_packet(attacker_combatant, target_combatant)
        DamageApplication.broadcast_nearby(target_combatant, miss_packet)

      {:perfect_dodge} ->
        Logger.debug(
          "Combat: Mob #{attacker_combatant.unit_id} attack perfect dodged by player #{target_id}"
        )

        dodge_packet =
          PacketFactory.build_perfect_dodge_packet(attacker_combatant, target_combatant)

        DamageApplication.broadcast_nearby(target_combatant, dodge_packet)

      {:hit, damage_result} ->
        handle_mob_attack_hit(damage_result, attacker_combatant, target_combatant, destination)
    end

    :ok
  end

  # The swing reactions own their own feedback (a counter strike, a caught
  # blade); an intercepted swing broadcasts nothing here.
  defp before_weapon_hit(
         _attacker_type,
         _attacker,
         _target,
         :skill_unit,
         _target_id,
         _root_level
       ),
       do: :continue

  defp before_weapon_hit(
         attacker_type,
         attacker,
         target,
         target_type,
         target_id,
         attacker_root_level
       ) do
    StatusInterpreter.before_weapon_hit(
      target_type,
      target_id,
      %{
        attacker: {attacker_type, attacker.unit_id},
        target: {target_type, target.unit_id},
        attacker_boss?: attacker.class == :boss,
        attacker_root_level: attacker_root_level,
        attacker_position: attacker.position,
        attacker_short?: not long_range_attack?(attacker),
        distance: cell_distance(attacker, target),
        basic_attack?: true,
        element: primary_attack_element(attacker_type, attacker)
      }
    )
  end

  # A caught player attacker's own Blade Stop level (learned or granted, 0 when it
  # has neither) drives their Root record's follow-up gate. The fallback fires
  # only when the caster state carries no stats map (a mob combatant reused as a
  # caster, or a bare test fixture), never crashing the swing.
  defp attacker_root_level(%{stats: stats}) when is_map(stats),
    do: PlayerStats.skill_level(stats, @bladestop_skill_id)

  defp attacker_root_level(_state), do: 0

  defp primary_attack_element(:mob, %{element: {element, _level}}), do: element
  defp primary_attack_element(_attacker_type, attacker), do: attacker.weapon.element

  defp normal_attack_modifier(attacker_type, attacker, target_type, target_id) do
    attack_info = %{
      target: {target_type, target_id},
      element: primary_attack_element(attacker_type, attacker)
    }

    StatusInterpreter.before_normal_attack(attacker_type, attacker.unit_id, attack_info)
  end

  defp apply_poison_rider_on_hit(
         {:hit, _damage_result} = result,
         modifier,
         attacker,
         target
       ) do
    apply_poison_rider(modifier, attacker, target)
    result
  end

  defp apply_poison_rider_on_hit(
         %HandedAttack{outcome: outcome} = result,
         modifier,
         attacker,
         target
       )
       when outcome in [:hit, :critical] do
    apply_poison_rider(modifier, attacker, target)
    result
  end

  defp apply_poison_rider_on_hit(result, _modifier, _attacker, _target), do: result

  # Poison React's poison starts after the attacker's attack motion.
  defp apply_poison_rider(%{poison: poison}, attacker, {target_type, target_id})
       when target_type != :skill_unit do
    case StatusInterpreter.apply_status(target_type, target_id, :sc_poison,
           caster_id: attacker.unit_id,
           source_type: attacker.unit_type,
           duration: poison.duration,
           val1: poison.level,
           success_rate: poison.chance,
           start_delay: attacker.amotion
         ) do
      :ok ->
        :ok

      {:error, reason}
      when reason in [:immune, :boss_immune, :prevented, :conflict, :resisted, :target_dead] ->
        :ok

      {:error, reason} ->
        raise "ordinary-swing Poison rider failed: #{inspect(reason)}"
    end
  end

  defp apply_poison_rider(_modifier, _source, _target), do: :ok

  defp apply_damage_modifier(%HandedAttack{} = swing, %{damage_rate: rate}) do
    primary = scale_damage_result(swing.primary, rate)
    secondary = if swing.secondary, do: scale_damage_result(swing.secondary, rate)

    %{
      swing
      | primary: primary,
        secondary: secondary,
        raw_total: primary.damage + if(secondary, do: secondary.damage, else: 0)
    }
  end

  defp apply_damage_modifier({:hit, result}, %{damage_rate: rate}),
    do: {:hit, scale_damage_result(result, rate)}

  defp apply_damage_modifier(result, _modifier), do: result

  defp scale_damage_result(result, rate),
    do: %{result | damage: div(result.damage * (100 + rate), 100)}

  # Chebyshev cell distance between the two combatants, the Renewal metric Root
  # uses to gate monster attackers. Positions ride both combatants on a real
  # swing; the weapon-range proxy is only a fallback for a combatant built
  # without a position.
  defp cell_distance(%{position: {ax, ay}}, %{position: {tx, ty}}),
    do: Geometry.chebyshev_distance(ax, ay, tx, ty)

  defp cell_distance(attacker, _target), do: attacker.attack_range

  defp resolve_player_attack(
         {:miss},
         _player_state,
         _target_state,
         attacker,
         {target_type, target_id, _target_pid, target} = destination,
         delivery
       ) do
    Logger.debug("Combat: Player #{attacker.unit_id} attack missed #{target_type} #{target_id}")

    DamageApplication.broadcast_nearby(target, PacketFactory.build_miss_packet(attacker, target))
    land_miss(delivery, attacker, destination)
  end

  defp resolve_player_attack(
         {:perfect_dodge},
         _player_state,
         _target_state,
         attacker,
         {target_type, target_id, _target_pid, target} = destination,
         delivery
       ) do
    Logger.debug(
      "Combat: Player #{attacker.unit_id} attack perfect dodged #{target_type} #{target_id}"
    )

    DamageApplication.broadcast_nearby(
      target,
      PacketFactory.build_perfect_dodge_packet(attacker, target)
    )

    land_miss(delivery, attacker, destination)
  end

  defp resolve_player_attack(
         {:hit, damage_result},
         _player_state,
         target_state,
         %{amotion: amotion} = attacker,
         {type, id, pid, target} = destination,
         :launch
       ) do
    flag = normal_attack_flag(attacker)
    proc = EquipProcDispatch.spec(attacker, target, target_state, flag)
    impact = DelayedHit.capture(attacker, target.position, target, pid)
    source = player_damage_source(type, attacker.unit_id)

    hit_info = %{
      dmg_type: :physical,
      is_short: not long_range_attack?(attacker),
      element: attacker.weapon.element,
      from_caster?: true,
      basic_attack?: true,
      proc: proc
    }

    {damage, info} = prepare_single_hit(type, id, damage_result.damage, hit_info, source)

    DamageApplication.broadcast_nearby(
      target,
      PacketFactory.build_attack_packet(attacker, target, %{damage_result | damage: damage})
    )

    impact = push_delayed_blast_mine(impact, attacker, target, damage)
    run_launch_effects(attacker, destination, damage, attacker.weapon.element)

    landing(impact, amotion, attacker, fn player, live_target ->
      target_at_impact = live_target.__struct__.to_combatant(live_target)
      coma? = equipment_coma?(PlayerState.to_combatant(player), target_at_impact, type, damage)

      info =
        info
        |> Map.put(:proc, EquipProcDispatch.spec(attacker, target, live_target, flag))
        |> Map.put(:coma?, coma?)

      delivery = DamageApplication.apply_unit_damage(type, pid, id, damage, info, source)

      with {:ok, stages} <- delivered_swing(delivery, [{damage, info}]),
           {:snatcher, updated} <-
             finish_single_hit(
               player,
               attacker,
               destination,
               live_target,
               {:impact, damage_result.damage},
               stages
             ) do
        updated
      else
        _undelivered -> player
      end
    end)
  end

  defp resolve_player_attack(
         {:hit, damage_result},
         player_state,
         target_state,
         attacker,
         {target_type, target_id, target_pid, target} = destination,
         _delivery
       ) do
    attack_flag = normal_attack_flag(attacker)

    if damage_result.damage > 1,
      do: EquipVanish.after_hit(attacker, target, target_pid, attack_flag)

    coma? = equipment_coma?(attacker, target, target_type, damage_result.damage)
    proc = EquipProcDispatch.spec(attacker, target, target_state, attack_flag)

    with {:ok, stages} <-
           handle_player_attack_hit(
             damage_result,
             attacker,
             target,
             target_pid,
             target_type,
             target_id,
             1,
             %{coma?: coma?, proc: proc}
           ) do
      finish_single_hit(
        player_state,
        attacker,
        destination,
        target_state,
        {:now, damage_result.damage},
        stages
      )
    end
  end

  defp land_miss(:launch, %{amotion: amotion} = attacker, {type, _id, pid, target}) do
    impact = DelayedHit.capture(attacker, target.position, target, pid)

    landing(impact, amotion, attacker, fn player, target_state ->
      source = PlayerState.to_combatant(player)
      target = target_state.__struct__.to_combatant(target_state)
      missed_coma(source, target, pid, type)
      player
    end)
  end

  defp land_miss(_delivery, attacker, {type, _id, pid, target}),
    do: missed_coma(attacker, target, pid, type)

  defp landing(%DelayedHit.Impact{} = impact, delay, attacker, land) do
    %DelayedHit.Landing{
      at: impact.started_at + delay,
      caster: {:player, attacker.unit_id},
      impact: impact,
      land: land
    }
  end

  defp prepare_single_hit(:skill_unit, _id, damage, info, _source),
    do: {damage, Map.put(info, :pre_delivery_prepared?, true)}

  defp prepare_single_hit(type, id, damage, info, source),
    do: DamageApplication.prepare_unit_damage(type, id, damage, info, source)

  defp finish_single_hit(
         player_state,
         attacker,
         {target_type, target_id, target_pid, target} = destination,
         target_state,
         delivery,
         stages
       ) do
    attack_flag = stages.attack_flag

    if connected?(stages) do
      dispatch_normal_hit_passives(player_state, target_type, target_id, target)
      roll_enchant_poison(attacker, target_type, target_id)

      EquipProcDispatch.dispatch_breaks(
        attacker,
        %{type: target_type, id: target_id, pid: target_pid, state: target_state},
        stages,
        attack_flag,
        nil
      )
    end

    OnHitEffects.after_hit(attacker, target, stages, attack_flag: attack_flag)
    resolve_inline_launch(delivery, attacker, destination, attacker.weapon.element)
    {:snatcher, open_stance_window(player_state, stages)}
  end

  defp resolve_player_weapon_swing(
         %HandedAttack{outcome: :miss},
         player_state,
         target_state,
         attacker,
         destination,
         delivery
       ) do
    resolve_player_attack({:miss}, player_state, target_state, attacker, destination, delivery)
  end

  defp resolve_player_weapon_swing(
         %HandedAttack{outcome: :perfect_dodge},
         player_state,
         target_state,
         attacker,
         destination,
         delivery
       ) do
    resolve_player_attack(
      {:perfect_dodge},
      player_state,
      target_state,
      attacker,
      destination,
      delivery
    )
  end

  defp resolve_player_weapon_swing(
         %HandedAttack{} = swing,
         player_state,
         target_state,
         attacker,
         {target_type, target_id, target_pid, target},
         delivery
       ) do
    attack_flag = normal_attack_flag(attacker)
    if swing.raw_total > 1, do: EquipVanish.after_hit(attacker, target, target_pid, attack_flag)
    override = EquipVanish.normal_attack_override(attacker, target)
    swing = apply_vanish_override(swing, override)

    coma? = swing_coma_at_launch(override, delivery, attacker, target, target_type)

    hit_info = %{
      dmg_type: :physical,
      is_short: not long_range_attack?(attacker),
      element: swing.primary_element,
      skill_id: nil,
      skill_level: nil,
      from_caster?: true,
      basic_attack?: true,
      norm_attacked?: delivery == :launch and swing_norm_attack?(target_state, attacker),
      div: swing.display_divisions,
      coma?: coma?,
      proc: EquipProcDispatch.spec(attacker, target, target_state, attack_flag),
      on_swing_evasion: fn -> choose_evasion_window(player_state) end
    }

    hit_info = DamageApplication.mark_infinite_defense(hit_info, swing.primary)
    hit_info = put_swing_impact(hit_info, delivery, attacker, target, target_pid)

    source = player_damage_source(target_type, attacker.unit_id)

    settlement =
      case {override, Map.get(hit_info, :swing_impact)} do
        {{:sp, amount}, %DelayedHit.Impact{} = impact} ->
          {swing, {:in_flight_sp, impact, amount}}

        {{:sp, _amount}, nil} ->
          {swing, :ok}

        {_health, _impact} ->
          DamageApplication.apply_weapon_swing(
            target_type,
            target_pid,
            target_id,
            swing,
            hit_info,
            source
          )
      end

    finish =
      &finish_player_swing(
        &1,
        apply_evasion_effects(&2, &1),
        attacker,
        {target_type, target_id, target_pid, &3},
        target_state,
        attack_flag,
        override
      )

    case settlement do
      {:suspended, _, _, _} = pending ->
        await_player_swing(pending, target_pid, target, finish)

      settled ->
        finish.(settled, player_state, target)
    end
  end

  defp swing_coma_at_launch({:sp, _}, _delivery, _attacker, _target, _type), do: false

  defp swing_coma_at_launch(_override, :launch, _attacker, _target, _type), do: false

  defp swing_coma_at_launch(_override, _delivery, attacker, target, type),
    do: equipment_coma?(attacker, target, type, 0)

  defp choose_evasion_window(%PlayerState{} = player) do
    case TaekwonCombo.open_from_swing(player, :block, AttackSpeed.current_timestamp()) do
      ^player ->
        nil

      %{taekwon_combo: window, attack_lock_until: deadline} ->
        fn current -> %{current | taekwon_combo: window, attack_lock_until: deadline} end
    end
  end

  defp apply_evasion_effects(player, {%HandedAttack{evasion_effects: effects}, _delivery}),
    do: Enum.reduce(effects, player, fn effect, current -> effect.(current) end)

  defp put_swing_impact(info, :launch, attacker, target, pid),
    do: Map.put(info, :swing_impact, DelayedHit.capture(attacker, target.position, target, pid))

  defp put_swing_impact(info, _delivery, _attacker, _target, _pid), do: info

  defp await_player_swing({:suspended, holder, token, _} = pending, target_pid, target, finish) do
    {:suspended, holder, token,
     fn player ->
       result =
         case DamageApplication.resume_swing(pending) do
           {:suspended, _, _, _} = second ->
             await_player_swing(second, target_pid, target, finish)

           :target_unavailable ->
             :ok

           settled ->
             finish_resumed_swing(settled, player, target_pid, target, finish)
         end

       player_result(result, player)
     end}
  end

  defp finish_resumed_swing(settled, player, target_pid, target, finish) do
    case UnitRegistry.get_unit(:player, target.unit_id) do
      {:ok, {_, state, ^target_pid}} ->
        finish.(settled, player, %{
          target
          | map_name: state.map_name,
            position: {state.x, state.y}
        })

      _unavailable ->
        :ok
    end
  end

  defp finish_player_swing(
         {settled, {:in_flight_sp, impact, amount}},
         _player_state,
         attacker,
         {type, id, _pid, target},
         _target_state,
         _attack_flag,
         override
       ) do
    broadcast_weapon_swing(attacker, target, settled, override)

    landing(impact, attacker.amotion, attacker, fn player, _target ->
      Resource.drain_sp({type, id}, amount)
      player
    end)
  end

  defp finish_player_swing(
         {settled, {:in_flight, impact, land}},
         player_state,
         attacker,
         {_type, _id, _pid, target} = target_context,
         _target_state,
         attack_flag,
         override
       ) do
    broadcast_weapon_swing(attacker, target, settled, override)
    launch_damage = if settled.stages, do: settled.stages.damage, else: settled_damage(settled)
    run_launch_effects(attacker, target_context, launch_damage, settled.primary_element)

    {:launched, player_state,
     landing(impact, attacker.amotion, attacker, fn player, target_state ->
       {resolved, delivery} = land.(target_state)

       case finish_landed_swing(
              {resolved, delivery},
              player,
              attacker,
              target_context,
              target_state,
              {attack_flag, :impact}
            ) do
         {:snatcher, updated} -> updated
         _error -> player
       end
     end)}
  end

  defp finish_player_swing(
         {settled, delivery},
         player_state,
         attacker,
         {target_type, target_id, _target_pid, target} = target_context,
         target_state,
         attack_flag,
         override
       ) do
    with :ok <- delivery do
      broadcast_weapon_swing(attacker, target, settled, override)

      case override do
        {:sp, amount} ->
          Resource.drain_sp({target_type, target_id}, amount)
          {:snatcher, player_state}

        _other ->
          finish_landed_swing(
            {settled, delivery},
            player_state,
            attacker,
            target_context,
            target_state,
            {attack_flag, :now}
          )
      end
    end
  end

  defp broadcast_weapon_swing(attacker, target, settled, override) do
    DamageApplication.broadcast_nearby(
      target,
      PacketFactory.build_weapon_swing_packet(attacker, target, settled,
        is_sp_damage: match?({:sp, _amount}, override),
        div: swing_divisions(attacker, settled, override)
      )
    )
  end

  defp finish_landed_swing(
         {settled, :ok},
         player_state,
         attacker,
         {_type, _id, _pid, target} = target_context,
         target_state,
         {attack_flag, delivery}
       ) do
    damage = settled_damage(settled)
    stages = settled.stages || EquipProcDispatch.event(attack_flag, 0, %{})

    updated_player_state =
      connected_swing_effects(
        attacker,
        stages,
        player_state,
        target_state,
        target_context
      )

    OnHitEffects.after_hit(attacker, target, stages, attack_flag: attack_flag)
    resolve_inline_launch({delivery, damage}, attacker, target_context, settled.primary_element)
    {:snatcher, open_stance_window(updated_player_state, stages)}
  end

  defp finish_landed_swing({_settled, error}, _player, _attacker, _target, _state, _flag),
    do: error

  defp resolve_inline_launch({:impact, _damage}, _attacker, _destination, _element), do: :ok

  defp resolve_inline_launch({:now, damage}, attacker, destination, element),
    do: run_launch_effects(attacker, destination, damage, element)

  defp run_launch_effects(attacker, {type, id, _pid, target}, damage, element) do
    splash_attack(attacker, target, damage)
    dispatch_dealt_damage(attacker, type, id, damage, element)
    drain_hp(attacker, damage)
    drain_sp(attacker, target, damage)
  end

  defp open_stance_window(%PlayerState{} = player, stages) do
    if stages.attack_effects?,
      do: TaekwonCombo.open_from_swing(player, stages.hit_class, AttackSpeed.current_timestamp()),
      else: player
  end

  defp open_stance_window(attacker, _stages), do: attacker

  defp swing_divisions(_attacker, settled, {:sp, _amount}), do: settled.display_divisions

  defp swing_divisions(attacker, %HandedAttack{stages: stages} = settled, _override) do
    total = if stages, do: stages.damage, else: 0
    DamageShared.display_divisions(attacker, %{}, total, settled.display_divisions)
  end

  # A normal attack's own additional effects (Snatcher, the automatic Blitz
  # Beat, equipment breaks) need a hit that connected for damage on a target
  # that survives it.
  defp connected?(stages), do: stages.attack_effects? and stages.hit_class == :hit

  defp connected_swing_effects(attacker, stages, player_state, target_state, target_context) do
    {target_type, target_id, target_pid, target} = target_context

    if connected?(stages) do
      snatched = maybe_snatch(player_state, target_type, target_id, target_pid, target)
      dispatch_normal_hit_passives(player_state, target_type, target_id, target)
      roll_enchant_poison(attacker, target_type, target_id)

      EquipProcDispatch.dispatch_breaks(
        attacker,
        %{type: target_type, id: target_id, pid: target_pid, state: target_state},
        stages,
        stages.attack_flag,
        nil
      )

      snatched
    else
      player_state
    end
  end

  # Enchant Poison rolls on every normal hit reaching the additional-effect
  # stage, whatever it dealt; a skill unit holds no statuses.
  defp roll_enchant_poison(_attacker, :skill_unit, _target_id), do: :ok

  defp roll_enchant_poison(%Combatant{unit_id: attacker_id}, target_type, target_id),
    do: EnchantPoison.roll_poison({:player, attacker_id}, {target_type, target_id})

  defp maybe_snatch(player_state, :mob, target_id, target_pid, %Combatant{position: position}),
    do: TfSteal.gank(player_state, target_id, target_pid, position)

  defp maybe_snatch(player_state, _target_type, _target_id, _target_pid, _target),
    do: player_state

  # The confirmed-ordinary-hit passive seam: fires exactly once per successful
  # primary swing, right after the hit has landed. Skill-unit targets are
  # excluded (not living targets a passive can act on); misses, perfect dodge,
  # attack replacements and splash secondaries never reach this point. The
  # target position is read from the pre-hit combatant snapshot, so a target
  # killed or despawned by the swing cannot erase it.
  defp dispatch_normal_hit_passives(_player_state, :skill_unit, _target_id, _target), do: :ok

  defp dispatch_normal_hit_passives(player_state, target_type, target_id, target) do
    Passives.after_normal_hit(player_state, %{
      target_type: target_type,
      target_id: target_id,
      position: target.position
    })
  end

  defp long_range_attack?(%{unit_type: :player, weapon: %{type: type}}) when is_atom(type),
    do: WeaponTypes.long_range_attack?(type)

  defp long_range_attack?(%{attack_range: range}), do: range > 3

  # Classifies trigger-flagged bonuses using the delivered hit's range class.
  @spec normal_attack_flag(Combatant.t()) :: BattleFlags.flag()
  defp normal_attack_flag(attacker) do
    range = if long_range_attack?(attacker), do: :long, else: :short
    BattleFlags.build(:weapon, range, false)
  end

  # Recovers HP from the damage a landed swing dealt, when the attacker's
  # equipment carries the drain bonus. Rolled once per swing over the swing's
  # total damage (multi-hit included), never per delivered hit, so a multi-hit
  # proc does not multiply the number of rolls.
  #
  # The heal is a broadcast to the attacker's own session rather than a direct
  # state write: `execute_attack/3` runs inside that session, so it lands as an
  # ordinary message the single writer applies after the current one.
  defp drain_hp(attacker, damage) do
    case HpDrain.roll(attacker, damage) do
      0 ->
        :ok

      heal ->
        DamageApplication.apply_heal(
          :player,
          attacker.unit_id,
          {:passive, heal},
          attacker.unit_id
        )
    end
  end

  defp drain_sp(attacker, target, damage) do
    sp = max(SpDrain.roll(attacker, damage) + SpDrain.race_value(attacker, target), 0)

    case sp do
      0 -> :ok
      sp -> DamageApplication.apply_sp_heal(:player, attacker.unit_id, sp)
    end
  end

  # Extends a landed normal attack to every other valid enemy within the
  # attacker's equipment-granted splash radius, centered on the primary target's
  # cell. Target selection is the same primitive the splash skills use, so the
  # hostility, targetability and dead-unit rules stay in one place.
  #
  # Each splashed target rolls its own hit/miss and damage — it is a separate
  # swing landing on a different defender — and receives exactly one hit: the
  # multi-hit proc, the break roll and the attacker's on-dealt-damage procs all
  # belong to the primary swing and are not repeated here. The primary target is
  # excluded, so it keeps taking exactly the hit already dealt above.
  defp splash_attack(_attacker, _target, damage) when damage <= 0, do: :ok

  defp splash_attack(attacker, target, _damage) do
    with radius when radius > 0 <- EquipmentBonuses.splash_range(attacker),
         {:ok, {x, y, map}} when map == attacker.map_name <- splash_center(target) do
      map
      |> SplashTargets.select({x, y}, radius, attacker)
      |> Enum.reject(&(&1 == {target.unit_type, target.unit_id}))
      |> Enum.each(&splash_hit(attacker, &1))
    end
  end

  # A warping player still has coordinates for the swing packet, but is off-map until load.
  defp splash_center(%{unit_type: :player, unit_id: id}),
    do: SpatialIndex.get_unit_position(:player, id)

  defp splash_center(%{position: {x, y}, map_name: map}), do: {:ok, {x, y, map}}

  defp splash_hit(attacker, {_unit_type, target_id} = target_ref) do
    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         splash_target <- target_state.__struct__.to_combatant(target_state),
         {:ok, {:hit, damage_result}} <-
           splash_swing(attacker, splash_target, target_pid, target_type),
         {:ok, stages} <-
           handle_player_attack_hit(
             damage_result,
             attacker,
             splash_target,
             target_pid,
             target_type,
             target_id,
             1,
             %{
               display: :splash,
               coma?: equipment_coma?(attacker, splash_target, target_type, damage_result.damage),
               proc:
                 EquipProcDispatch.spec(
                   attacker,
                   splash_target,
                   target_state,
                   normal_attack_flag(attacker)
                 )
             }
           ) do
      attack_flag = normal_attack_flag(attacker)

      OnHitEffects.after_hit(attacker, splash_target, stages, attack_flag: attack_flag)

      EquipProcDispatch.dispatch_breaks(
        attacker,
        %{type: target_type, id: target_id, pid: target_pid, state: target_state},
        stages,
        attack_flag,
        nil
      )
    end

    :ok
  end

  # A splashed target the swing misses shows a missed splash and still rolls
  # the attacker's coma.
  defp splash_swing(attacker, splash_target, target_pid, target_type) do
    case check_hit_and_calculate_damage(attacker, splash_target) do
      {:ok, {:hit, _damage_result}} = hit ->
        hit

      {:ok, _missed} = missed ->
        DamageApplication.broadcast_nearby(
          splash_target,
          PacketFactory.build_skill_damage_packet(
            attacker,
            splash_target,
            0,
            0,
            %{damage: 0, is_critical: false},
            type: :splash,
            level_display: :unleveled,
            missed: true
          )
        )

        missed_coma(attacker, splash_target, target_pid, target_type)
        missed

      error ->
        error
    end
  end

  # Fires the attacker's `on_dealt_damage` statuses once per confirmed weapon
  # swing (never per multi-hit), the attacker-side counterpart of the victim's
  # `on_damage`. Sited after the damage casts, the attack broadcast and the
  # break roll, so every effect of the triggering hit is already queued on the
  # victim's mailbox ahead of anything an auto-cast sends it.
  #
  # Skill units are excluded: they are not living targets and hold no state a
  # proc could act on (rAthena procs autospell against `bl` units only).
  defp dispatch_dealt_damage(_attacker, :skill_unit, _target_id, _damage, _element), do: :ok

  defp dispatch_dealt_damage(attacker, target_type, target_id, damage, element) do
    hit_info = %{
      target: {target_type, target_id},
      damage: damage,
      element: element
    }

    :player
    |> StatusInterpreter.on_dealt_damage(attacker.unit_id, hit_info)
    |> Enum.each(&drain_auto_cast/1)
  end

  # `execute_attack/3` runs inside the attacker's own `PlayerSession`, so the
  # auto-cast is a cast to `self()` (like a `:self` equipment break): it runs
  # after the current message finishes, on state the session has already
  # committed. `SC_AUTOSPELL` is the only producer today; the session's
  # `{:skill, {:auto_cast, ...}}` handler routes it to the interpreter's
  # restricted entry.
  #
  # This is also why the proc cannot recurse: the bolt it casts is magic, and
  # only the weapon-attack path above ever reaches `dispatch_dealt_damage/4`.
  defp drain_auto_cast({:auto_cast, skill_name, level, target}) do
    case Catalog.by_name(skill_name) do
      {:ok, definition} ->
        GenServer.cast(self(), {:skill, {:auto_cast, definition.id, level, target}})

      :error ->
        raise "auto-cast of unknown skill #{inspect(skill_name)} at level #{level}: " <>
                "a status named a skill absent from the catalog"
    end
  end

  defp handle_player_attack_hit(
         damage_result,
         attacker_combatant,
         target_combatant,
         target_pid,
         target_type,
         target_id,
         hits,
         %{coma?: coma?, proc: proc} = swing
       ) do
    display = Map.get(swing, :display, :swing)
    damage = damage_result.damage
    is_critical = damage_result.is_critical

    Logger.debug(
      "Combat: Player #{attacker_combatant.unit_id} attacking #{target_type} #{target_id} for #{damage} damage#{if hits > 1, do: " x#{hits}", else: ""}#{if is_critical, do: " (CRITICAL)", else: ""}"
    )

    case target_type do
      :mob ->
        hit_info = %{
          dmg_type: :physical,
          is_short: not long_range_attack?(attacker_combatant),
          element: attacker_combatant.weapon.element,
          skill_id: nil,
          skill_level: nil,
          from_caster?: true,
          basic_attack?: true,
          div: 1,
          coma?: coma?,
          proc: proc
        }

        hit_info = DamageApplication.mark_infinite_defense(hit_info, damage_result)

        prepared_hits =
          Enum.map(1..hits//1, fn _ ->
            DamageApplication.prepare_unit_damage(
              :mob,
              target_id,
              damage,
              hit_info,
              attacker_combatant.unit_id
            )
          end)

        Enum.each(prepared_hits, fn {final_damage, prepared_hit_info} ->
          DamageApplication.apply_unit_damage(
            :mob,
            target_pid,
            target_id,
            final_damage,
            prepared_hit_info,
            attacker_combatant.unit_id
          )
        end)

        broadcast_basic_attack(
          display,
          attacker_combatant,
          target_combatant,
          damage_result,
          prepared_hits
        )

        dispatch_swing_procs(prepared_hits)
        {:ok, swing_stages(prepared_hits)}

      :player ->
        hit_info = %{
          dmg_type: :physical,
          is_short: not long_range_attack?(attacker_combatant),
          element: attacker_combatant.weapon.element,
          skill_id: nil,
          skill_level: nil,
          from_caster?: true,
          basic_attack?: true,
          coma?: coma?,
          proc: proc
        }

        {final_damage, prepared_hit_info} =
          DamageApplication.prepare_unit_damage(
            :player,
            target_id,
            damage,
            hit_info,
            {:player, attacker_combatant.unit_id}
          )

        DamageApplication.broadcast_nearby(
          target_combatant,
          swing_packet(
            display,
            attacker_combatant,
            target_combatant,
            %{damage_result | damage: final_damage}
          )
        )

        :player
        |> DamageApplication.apply_unit_damage(
          target_pid,
          target_id,
          final_damage,
          prepared_hit_info,
          {:player, attacker_combatant.unit_id}
        )
        |> delivered_swing([{final_damage, prepared_hit_info}])

      :homunculus ->
        hit_info = %{
          dmg_type: :physical,
          is_short: not long_range_attack?(attacker_combatant),
          element: attacker_combatant.weapon.element,
          skill_id: nil,
          skill_level: nil,
          from_caster?: true,
          basic_attack?: true,
          coma?: coma?,
          proc: proc
        }

        {final_damage, prepared_hit_info} =
          DamageApplication.prepare_unit_damage(
            :homunculus,
            target_id,
            damage,
            hit_info,
            {:player, attacker_combatant.unit_id}
          )

        DamageApplication.broadcast_nearby(
          target_combatant,
          swing_packet(
            display,
            attacker_combatant,
            target_combatant,
            %{damage_result | damage: final_damage}
          )
        )

        :homunculus
        |> DamageApplication.apply_unit_damage(
          target_pid,
          target_id,
          final_damage,
          prepared_hit_info,
          {:player, attacker_combatant.unit_id}
        )
        |> delivered_swing([{final_damage, prepared_hit_info}])

      :skill_unit ->
        apply_skill_unit_target_damage(
          target_pid,
          target_id,
          damage,
          display,
          attacker_combatant,
          target_combatant,
          damage_result,
          proc
        )
    end
  end

  defp delivered_swing(delivery, prepared_hits) do
    dispatch_swing_procs(prepared_hits)
    with :ok <- delivery, do: {:ok, swing_stages(prepared_hits)}
  end

  # The stages of a swing's prepared hits: one logical attack over their total.
  defp swing_stages([{_damage, hit_info} | _rest] = prepared_hits),
    do:
      EquipProcDispatch.hit_event(hit_info, prepared_hits |> Enum.map(&elem(&1, 0)) |> Enum.sum())

  # A normal swing resolves in its attacker's own session, so the attacker's
  # procs sent here queue behind the rest of the swing's effects. A multi-hit
  # swing is one logical attack: it dispatches once over its total damage.
  defp dispatch_swing_procs([{_damage, hit_info} | _rest] = prepared_hits) do
    total = prepared_hits |> Enum.map(&elem(&1, 0)) |> Enum.sum()
    EquipProcDispatch.dispatch_hit(hit_info, total)
  end

  # A splash-range hit is always one division.
  defp broadcast_basic_attack(:splash, attacker, target, damage_result, [{damage, _info}]) do
    DamageApplication.broadcast_nearby(
      target,
      swing_packet(:splash, attacker, target, %{damage_result | damage: damage})
    )
  end

  defp broadcast_basic_attack(:swing, attacker, target, damage_result, prepared_hits) do
    damages = Enum.map(prepared_hits, &elem(&1, 0))

    if length(damages) > 1 and length(Enum.uniq(damages)) > 1 do
      Enum.each(damages, fn damage ->
        DamageApplication.broadcast_nearby(
          target,
          PacketFactory.build_attack_packet(attacker, target, %{damage_result | damage: damage})
        )
      end)
    else
      DamageApplication.broadcast_nearby(
        target,
        PacketFactory.build_attack_packet(
          attacker,
          target,
          %{damage_result | damage: hd(damages)},
          length(damages)
        )
      )
    end

    :ok
  end

  # A struck skill unit is never dead, so the swing keeps its additional-effect
  # stage; a unit wears nothing, so only the attacker's side dispatches.
  defp apply_skill_unit_target_damage(
         manager_pid,
         target_id,
         damage,
         display,
         attacker,
         target,
         damage_result,
         proc
       ) do
    DamageApplication.broadcast_nearby(
      target,
      swing_packet(display, attacker, target, damage_result)
    )

    push_blast_mine(attacker, target, damage)

    with :ok <-
           DamageApplication.damage_skill_unit(
             manager_pid,
             target_id,
             damage,
             {:player, attacker.unit_id}
           ) do
      event =
        EquipProcDispatch.event(proc.attack_flag, damage, %{}, target_survives?: true)

      EquipProcDispatch.dispatch(attacker, target, event)
      {:ok, event}
    end
  end

  # A swing shows as a normal attack; a hit of the equipment splash range as a
  # skill-less splash shown without a level.
  defp swing_packet(:swing, attacker, target, damage_result),
    do: PacketFactory.build_attack_packet(attacker, target, damage_result)

  defp swing_packet(:splash, attacker, target, damage_result) do
    PacketFactory.build_skill_damage_packet(attacker, target, 0, 0, damage_result,
      type: :splash,
      level_display: :unleveled
    )
  end

  # Summons inherit equipment rates; an ordinary monster holding Meltdown has
  # its own rates. Only these hits need the target's pre-delivery HP snapshot.
  # A summoned monster's (or a Meltdown holder's) equipment breaks, decided
  # on the target as the hit lands.
  defp summon_break_hit(
         %{unit_type: :mob, proc_owner_id: owner, unit_id: id} = attacker,
         target,
         damage,
         hit_info
       ) do
    if is_integer(owner) or StatusStorage.has_status?(:mob, id, :sc_meltdown) do
      attack_flag = normal_attack_flag(attacker)
      hp = target.state.__struct__.get_stats(target.state).hp

      event =
        EquipProcDispatch.event(attack_flag, damage, hit_info, target_survives?: hp > damage)

      {:ok, attacker, target, event, attack_flag}
    else
      :none
    end
  end

  defp summon_break_hit(_attacker, _target, _damage, _hit_info), do: :none

  defp dispatch_summon_breaks(:none, _delivery), do: :ok
  defp dispatch_summon_breaks(_hit, {:error, _reason}), do: :ok

  defp dispatch_summon_breaks({:ok, attacker, target, event, attack_flag}, _delivery) do
    EquipProcDispatch.dispatch_breaks(attacker, target, event, attack_flag, nil)
  end

  defp handle_mob_attack_hit(
         damage_result,
         attacker_combatant,
         target_combatant,
         {target_type, target_id, target_pid, target_state}
       ) do
    damage = damage_result.damage
    is_critical = damage_result.is_critical

    Logger.debug(
      "Combat: Mob #{attacker_combatant.unit_id} attacking #{target_type} #{target_id} for #{damage} damage#{if is_critical, do: " (CRITICAL)", else: ""}"
    )

    delay = DelayedHit.delay(attacker_combatant, [])

    hit_info = %{
      dmg_type: :physical,
      is_short: not long_range_attack?(attacker_combatant),
      element: attacker_combatant.weapon.element,
      skill_id: nil,
      skill_level: nil,
      from_caster?: true,
      basic_attack?: true,
      norm_attacked?: delay > 0 and swing_norm_attack?(target_state, attacker_combatant),
      div: 1,
      proc:
        EquipProcDispatch.spec(
          attacker_combatant,
          target_combatant,
          nil,
          normal_attack_flag(attacker_combatant)
        )
    }

    hit_info = DamageApplication.mark_infinite_defense(hit_info, damage_result)

    {damage, hit_info} =
      DamageApplication.prepare_unit_damage(
        target_type,
        target_id,
        damage,
        hit_info,
        mob_damage_source(target_type, attacker_combatant.unit_id)
      )

    attack_packet =
      PacketFactory.build_attack_packet(
        attacker_combatant,
        target_combatant,
        %{damage_result | damage: damage}
      )

    DamageApplication.broadcast_nearby(target_combatant, attack_packet)
    destination = {target_type, target_id, target_pid}

    case delay do
      0 ->
        push_blast_mine(attacker_combatant, target_combatant, damage)
        land_mob_attack(attacker_combatant, target_state, destination, damage, hit_info)

      delay ->
        impact =
          DelayedHit.capture(
            attacker_combatant,
            target_combatant.position,
            target_combatant,
            target_pid
          )

        impact = push_delayed_blast_mine(impact, attacker_combatant, target_combatant, damage)

        DelayedHit.schedule(%DelayedHit.Landing{
          at: impact.started_at + delay,
          caster: {:mob, attacker_combatant.unit_id},
          impact: impact,
          land: fn mob, live_target ->
            attacker = mob.__struct__.to_combatant(mob)
            land_mob_attack(attacker, live_target, destination, damage, hit_info)
            mob
          end
        })
    end
  end

  # A delayed swing decides as it starts whether the struck monster takes it as
  # a norm hit; a swing that lands at once never is one.
  defp swing_norm_attack?(%MobState{} = target, %Combatant{} = attacker),
    do:
      AttackedEvent.norm_attack?(
        target,
        {attacker.unit_type, attacker.unit_id},
        attacker.position
      )

  defp swing_norm_attack?(_target, _attacker), do: false

  # A skill-unit cell holds no statuses and no equipment: it only takes the
  # hit, which a monster's swing never lowers.
  defp land_mob_attack(attacker, _cell, {:skill_unit, cell_id, manager_pid}, damage, info) do
    DamageApplication.apply_unit_damage(
      :skill_unit,
      manager_pid,
      cell_id,
      damage,
      info,
      mob_damage_source(:skill_unit, attacker.unit_id)
    )
  end

  # A monster's normal attack lands: the HP loss, then its additional effects
  # (equipment breaks, the attack stage) and the target's counter stage, each
  # reading both sides as they are now.
  defp land_mob_attack(attacker, target_state, {target_type, target_id, target_pid}, damage, info) do
    target = target_state.__struct__.to_combatant(target_state)
    hit_info = SkillLanding.refresh_proc(info, attacker, target, target_state)
    live = %{type: target_type, id: target_id, pid: target_pid, state: target_state}
    break_hit = summon_break_hit(attacker, live, damage, hit_info)
    SkillLanding.note_remaining({target_type, target_id}, target_state, damage, false)

    delivery =
      DamageApplication.apply_unit_damage(
        target_type,
        target_pid,
        target_id,
        damage,
        hit_info,
        mob_damage_source(target_type, attacker.unit_id)
      )

    dispatch_summon_breaks(break_hit, delivery)

    OnHitEffects.after_hit(
      attacker,
      target,
      EquipProcDispatch.hit_event(hit_info, damage),
      attack_flag: normal_attack_flag(attacker)
    )
  end

  defp resolve_homunculus_attack({:miss}, attacker, target, _destination) do
    DamageApplication.broadcast_nearby(target, PacketFactory.build_miss_packet(attacker, target))
    :ok
  end

  defp resolve_homunculus_attack({:perfect_dodge}, attacker, target, _destination) do
    DamageApplication.broadcast_nearby(
      target,
      PacketFactory.build_perfect_dodge_packet(attacker, target)
    )

    :ok
  end

  defp resolve_homunculus_attack(
         {:hit, damage_result},
         attacker,
         target,
         {target_type, target_pid, target_state}
       ) do
    delay = DelayedHit.delay(attacker, [])

    hit_info = %{
      dmg_type: :physical,
      is_short: not long_range_attack?(attacker),
      element: attacker.weapon.element,
      skill_id: nil,
      skill_level: nil,
      from_caster?: true,
      basic_attack?: true,
      norm_attacked?: delay > 0 and swing_norm_attack?(target_state, attacker),
      div: 1,
      proc: EquipProcDispatch.spec(attacker, target, target_state, normal_attack_flag(attacker))
    }

    hit_info = DamageApplication.mark_infinite_defense(hit_info, damage_result)

    source = {:homunculus, attacker.unit_id}

    {damage, hit_info} =
      DamageApplication.prepare_unit_damage(
        target_type,
        target.unit_id,
        damage_result.damage,
        hit_info,
        source
      )

    packet =
      PacketFactory.build_attack_packet(attacker, target, %{damage_result | damage: damage})

    DamageApplication.broadcast_nearby(target, packet)
    destination = {target_type, target.unit_id, target_pid}

    delivery =
      case delay do
        0 ->
          push_blast_mine(attacker, target, damage)
          land_homunculus_attack(attacker, target_state, destination, damage, hit_info)

        delay ->
          impact = DelayedHit.capture(attacker, target.position, target, target_pid)
          impact = push_delayed_blast_mine(impact, attacker, target, damage)

          DelayedHit.schedule(%DelayedHit.Landing{
            at: impact.started_at + delay,
            caster: {:homunculus, attacker.unit_id},
            impact: impact,
            land: fn homunculus, live_target ->
              live_attacker = homunculus.__struct__.to_combatant(homunculus)
              land_homunculus_attack(live_attacker, live_target, destination, damage, hit_info)
              homunculus
            end
          })
      end

    :homunculus
    |> StatusInterpreter.on_dealt_damage(attacker.unit_id, %{
      target: {target_type, target.unit_id},
      damage: damage,
      element: attacker.weapon.element,
      primary_basic_weapon_hit?: true
    })
    |> Enum.each(&homunculus_proc_effect/1)

    delivery
  end

  # A Homunculus's normal attack lands: the HP loss, then both on-hit stages,
  # reading both sides as they are now.
  defp land_homunculus_attack(attacker, target_state, {type, id, pid}, damage, hit_info) do
    target = target_state.__struct__.to_combatant(target_state)
    hit_info = SkillLanding.refresh_proc(hit_info, attacker, target, target_state)
    SkillLanding.note_remaining({type, id}, target_state, damage, false)

    delivery =
      DamageApplication.apply_unit_damage(
        type,
        pid,
        id,
        damage,
        hit_info,
        {:homunculus, attacker.unit_id}
      )

    if delivery == :ok, do: OnHitEffects.after_hit(hit_info, damage)
    delivery
  end

  # A drain (Bloodlust) heal, which Frenzy does not stop, decided as the hit is
  # calculated.
  defp homunculus_proc_effect({:local_heal, {:homunculus, gid}, amount, source}) do
    DamageApplication.apply_heal(:homunculus, gid, {:passive, amount}, source)
  end

  defp homunculus_proc_effect(follow_up) do
    raise ArgumentError, "unsupported Homunculus dealt-damage follow-up: #{inspect(follow_up)}"
  end

  defp push_delayed_blast_mine(impact, attacker, %Combatant{position: position} = target, damage) do
    case push_blast_mine(attacker, target, damage) do
      ^position -> impact
      pushed -> DelayedHit.update_reach(impact, attacker, pushed)
    end
  end

  # A swing that deals damage to a Blast Mine slides it 3 cells away from the
  # attacker once the damage shows, before the hit lands; siege ground and
  # knockback-immune cells refuse the push. Returns the cell the target stands
  # on afterwards, which a delayed hit's reach is measured to.
  defp push_blast_mine(
         %Combatant{position: {ax, ay}},
         %Combatant{unit_type: :skill_unit, unit_id: id, position: position},
         damage
       )
       when damage > 0 do
    with {:ok, cell} <- CombatTarget.present(id),
         %Group{skill_name: :ht_blastmine} <- Storage.get(cell.group_id),
         {:ok, {_x, _y} = pushed} <- Knockback.knockback(:skill_unit, id, ax, ay, 3) do
      pushed
    else
      _not_pushed -> position
    end
  end

  defp push_blast_mine(_attacker, %Combatant{position: position}, _damage), do: position

  # A cell is an enemy by its kind and the monster's current skill.
  defp validate_mob_target(mob_state, attacker, _target, {:skill_unit, _id} = ref) do
    if Targeting.skill_unit_enemy?(attacker, ref, mob_state.last_skill_id),
      do: :ok,
      else: {:error, :invalid_target}
  end

  defp validate_mob_target(_mob_state, attacker, target, _ref) do
    if Targeting.enemy?(attacker, target),
      do: Rules.validate_target(attacker, target, %{skill_id: nil}),
      else: {:error, :invalid_target}
  end

  defp typed_mob_target(target_id) when is_integer(target_id), do: {:player, target_id}
  defp typed_mob_target(target_ref), do: target_ref

  defp ensure_mob_targetable(target_state, type) when type in [:homunculus, :mob, :skill_unit],
    do: TargetResolver.ensure_targetable(target_state, type)

  defp ensure_mob_targetable(_target_state, :player), do: :ok

  defp apply_vanish_override(swing, :none), do: swing

  defp apply_vanish_override(%HandedAttack{} = swing, {_resource, amount}) do
    %{
      swing
      | primary: %{swing.primary | damage: amount},
        secondary: nil,
        raw_total: amount
    }
  end

  defp settled_damage(%HandedAttack{primary: primary, secondary: nil}), do: primary.damage

  defp settled_damage(%HandedAttack{primary: primary, secondary: secondary}),
    do: primary.damage + secondary.damage

  defp equipment_coma?(_attacker, _target, :skill_unit, _damage), do: false

  defp equipment_coma?(attacker, target, _target_type, _damage),
    do: EquipComa.trigger?(attacker, target)

  defp player_damage_source(_target_type, attacker_id), do: {:player, attacker_id}

  defp mob_damage_source(_target_type, attacker_id), do: {:mob, attacker_id}

  defp validate_player_target(attacker, target, :homunculus),
    do: Targeting.validate_enemy(attacker, target)

  defp validate_player_target(attacker, target, :player),
    do: Targeting.validate_enemy(attacker, target)

  defp validate_player_target(attacker, target, :mob) do
    if Targeting.enemy?(attacker, target), do: :ok, else: {:error, :invalid_target}
  end

  defp validate_player_target(attacker, target, :skill_unit),
    do: validate_combat_permissions(attacker, target)

  defp validate_homunculus_target(attacker, target, :skill_unit),
    do: validate_combat_permissions(attacker, target)

  defp validate_homunculus_target(attacker, target, _type),
    do: Targeting.validate_enemy(attacker, target)

  defp validate_combat_permissions(attacker, target) do
    if CombatPermissions.blocked?(attacker, target) or CombatPermissions.immune?(attacker, target),
      do: {:error, :invalid_target},
      else: :ok
  end

  defp check_hit_and_calculate_damage(attacker_combatant, defender_combatant) do
    attacker_stats = %{
      hit: attacker_combatant.combat_stats.hit,
      char_id: attacker_combatant.unit_id,
      perfect_hit: EquipmentBonuses.perfect_hit_rate(attacker_combatant),
      hit_rate_bonus_pct: Map.get(attacker_combatant.combat_stats, :hit_rate_bonus_pct, 0)
    }

    defender_stats = %{
      flee: TargetedPenalty.flee(defender_combatant),
      perfect_dodge: defender_combatant.combat_stats.perfect_dodge,
      unit_id: defender_combatant.unit_id,
      hit_rate_taken_flat:
        HitCalculations.normal_attack_hit_taken_flat(attacker_combatant, defender_combatant)
    }

    attacker_stats =
      Map.put(attacker_stats, :critical, fn ->
        Critical.normal_attack?(attacker_combatant, defender_combatant, [])
      end)

    case HitCalculations.calculate_hit_result(attacker_stats, defender_stats) do
      :critical ->
        attacker_combatant
        |> DamageCalculator.calculate_damage(defender_combatant, force_crit: true)
        |> landed_swing()

      :hit ->
        attacker_combatant
        |> DamageCalculator.calculate_damage(defender_combatant)
        |> landed_swing()

      :miss ->
        fled_swing(attacker_combatant, defender_combatant)

      :perfect_dodge ->
        {:ok, {:perfect_dodge}}
    end
  end

  # A fled swing still deals what follows its hit block, and connects when that
  # is at least 1.
  defp fled_swing(attacker, defender) do
    case DamageCalculator.calculate_fled_damage(attacker, defender, []) do
      {:ok, %{damage: damage} = fled} when damage >= 1 -> {:ok, {:hit, fled}}
      {:ok, _nothing} -> {:ok, {:miss}}
    end
  end

  defp landed_swing({:ok, damage_result}), do: {:ok, {:hit, damage_result}}
  defp landed_swing({:error, reason}), do: {:error, reason}
end
