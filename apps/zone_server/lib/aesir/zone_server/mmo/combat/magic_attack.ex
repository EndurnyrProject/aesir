defmodule Aesir.ZoneServer.Mmo.Combat.MagicAttack do
  @moduledoc """
  The magic damage paths: direct nukes, magic splashes, fixed-amount magic hits,
  ground skill-unit ticks, and the raw `deal_damage` entry used by status DoTs.

  Every path resolves its target through `TargetResolver`, broadcasts a
  `ZC_NOTIFY_SKILL` splash packet, and delivers the damage through
  `DamageApplication`.
  """

  require Logger

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageDisplay
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.LineTargets
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Combat.SkillHitDisplay
  alias Aesir.ZoneServer.Mmo.Combat.SkillLanding
  alias Aesir.ZoneServer.Mmo.Combat.SkillRange
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.Survival
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Devotion
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # The reference's spell attack returns 0 for a miss or reflection.
  @no_hit %{hit?: false, damage: 0}

  @bolts %{
    14 => {:water, 100},
    19 => {:fire, 100},
    20 => {:wind, 100},
    90 => {:earth, 200}
  }

  @doc """
  Deals damage to a target entity (used by status effects).

  This is a simplified version of the attack paths that bypasses validation and
  is used by status effects and other systems. The hit carries
  `status_tick?: true`, so status absorb hooks that only shield against attacks
  (Basilica, pre-renewal Assumptio) let poison ticks and HP costs through.
  """
  @spec deal_damage(integer() | Ref.t(), integer(), atom(), atom()) :: :ok | {:error, atom()}
  def deal_damage(target, damage, element \\ :neutral, source_type \\ :status_effect) do
    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target),
         :ok <- ensure_living_target(target_state, target_type),
         target_combatant <- target_state.__struct__.to_combatant(target_state),
         target_id <- target_combatant.unit_id do
      Logger.debug(
        "Combat: Dealing #{damage} #{element} damage to #{target_type} #{target_id} from #{source_type}"
      )

      apply_magic_damage(
        target_type,
        target_pid,
        target_id,
        damage,
        Map.put(magic_hit_info(element, []), :status_tick?, true),
        nil
      )
    end
  end

  @doc """
  Applies an explicit damage amount as a single magic hit of the given element,
  bypassing MATK, cardfix and MDEF. The amount is raised to
  the magic minimum of 1 and then takes one attribute step, so an immune target
  takes 0. An infinite-defense target (`Combatant.infinite_defense?/2`) takes exactly 1. Resolves and range-checks the target
  identically to `execute_magic_attack/3`, broadcasts a `SkillDamage` packet, and
  applies the final damage.

  ## Options

    - `:skill_id` / `:skill_level` — identify the skill for the damage packet (required).
    - `:element` — attack element applied against the target's element resistance
      (default `:neutral`).
    - `:ignore_element` — deliver `amount` without the element table
      (default `false`).
    - `:skip_range` — skip only the distance check (which gates on the caster's
      *weapon* attack range) for a cast whose skill range the interpreter already
      validated; map, life, and enemy-relation checks still run (default `false`).

  ## Returns

    - `{:ok, hit_ref}` on success.
    - `{:ok, :suppressed}` when the caster's own Gravitation Field suppresses
      the hit (`StatusInterpreter.can_deal_skill_damage?/4`): nothing is
      calculated, sent or applied, and no rider should follow.
    - `{:error, reason}` when the target is invalid, friendly, dead, or out of range.
  """
  @spec execute_magic_damage(struct(), integer() | Ref.t(), non_neg_integer(), keyword()) ::
          {:ok, Ref.t() | :suppressed} | {:error, atom()}
  def execute_magic_damage(caster_state, target_ref, amount, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    element = Keyword.get(opts, :element, :neutral)

    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         target_id <- target.unit_id,
         :ok <- AttackValidator.validate(attacker, target, opts),
         :ok <- Targeting.validate_enemy(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id) do
      damage =
        cond do
          Combatant.infinite_defense?(target, BattleFlags.type_bit(:magic)) -> 1
          Keyword.get(opts, :ignore_element, false) -> max(amount, 1)
          true -> DamageShared.apply_element_step(max(amount, 1), element, attacker, target)
        end

      hit_info =
        magic_hit_info(element,
          skill_id: skill_id,
          skill_level: skill_level,
          from_caster?: true,
          range: SkillRange.classify(attacker, target, skill_id, skill_level)
        )

      struck = {target_type, target_pid, target_id, target_state, target}

      case settle_on_target(attacker, struck, damage, hit_info, opts, &run_reflected_stages/2) do
        {:miss, _coma?} ->
          {:ok, {target_type, target_id}}

        {:reflect, _reflected_hits} ->
          {:ok, unit_ref(attacker)}

        {:deliver, damage, hit_info} ->
          struck
          |> deliver_magic_hit(damage, hit_info, attacker, opts)
          |> elem(0)
          |> magic_delivery_result({target_type, target_id})
      end
    else
      :suppressed -> {:ok, :suppressed}
      error -> error
    end
  end

  @doc """
  Computes and applies a single magic skill-unit hit, broadcasting its visual.

  Used by magic ground skill-units (e.g. Storm Gust). Resolves the target
  combatant, runs the hit through `MagicDamageCalculator` (real MATK/MDEF/element)
  with the given `skill_ratio` and `element`, broadcasts a `ZC_NOTIFY_SKILL` from
  the target's cell so nearby players see the hit number, then applies the damage.

  ## Parameters
    - `caster` - the casting unit's combatant (`src_id`/MATK source)
    - `unit_type` / `target_id` - the target being hit
    - `skill_id` / `skill_level` - identify the skill for the damage packet
    - `element` - the skill's magic element (element resistance + damage context)
    - `skill_ratio` - percent of base MATK the skill deals this hit
    - `hit_divisions` - number of equal client-visible divisions for the one resolved hit.
      A negative value mirrors rAthena's negative `HitCount`: the total is
      floored to equal divisions before it is applied and sent as a positive
      client division count.
  """
  @spec apply_skill_unit_damage(
          struct(),
          atom(),
          integer(),
          integer(),
          integer(),
          atom(),
          non_neg_integer()
        ) :: :ok | {:error, atom()}
  @spec apply_skill_unit_damage(
          struct(),
          atom(),
          integer(),
          integer(),
          integer(),
          atom(),
          non_neg_integer(),
          pos_integer() | neg_integer()
        ) :: :ok | {:error, atom()}
  def apply_skill_unit_damage(
        caster,
        unit_type,
        target_id,
        skill_id,
        skill_level,
        element,
        skill_ratio
      ) do
    apply_skill_unit_damage(
      caster,
      unit_type,
      target_id,
      skill_id,
      skill_level,
      element,
      skill_ratio,
      []
    )
  end

  def apply_skill_unit_damage(
        caster,
        unit_type,
        target_id,
        skill_id,
        skill_level,
        element,
        skill_ratio,
        hit_divisions
      )
      when is_integer(hit_divisions) do
    apply_skill_unit_damage(
      caster,
      unit_type,
      target_id,
      skill_id,
      skill_level,
      element,
      skill_ratio,
      hit_divisions: hit_divisions
    )
  end

  @doc """
  Applies a magic ground-unit hit with optional multi-hit, flat-MATK, fixed
  damage, and target walk-delay traits.

  `:divide_hits_for_player?` mirrors Fire Pillar's caster rule in both modes: a
  player caster turns the positive division count negative, so the one computed
  total is quantized to whole divisions while the client receives the multi-hit
  animation. Non-player casters keep the positive count.

  `:damage_scale` (default `1`) multiplies the computed damage before delivery
  and re-clamps to a floor of 1.

  `:base_damage` is a skill's own base replacing the MATK roll, S.MAtk, the
  skill ratio and the flat MATK; cardfix, skill rates, defense and element still
  run. `:ignore_mdef` skips both MDEF components (IgnoreDefense).

  The canonical skill knockback options are `:base_distance`, `:origin`,
  `:native_enabled`, `:native_target_types`, and `:native_requires_survival`.
  Player-owned damaging ground hits also consume exact-skill equipment blow.

  `:delivery` (default `:unit`, see `t:Targeting.delivery/0`) says how the hit
  reached the target: a placed unit is the hit's actual source, so the target
  is re-checked with `Targeting.validate_delivery/4` before any calculation.
  A caster-timed hit that only reuses this path (Water Ball, Ruwach) passes
  `:direct`, so it can be reflected or caught by Magic Rod.
  Every hit is a fresh calculation, so the caster's own Gravitation
  Field suppresses it (`{:error, :damage_suppressed}`, nothing sent or applied)
  even when the field was placed before the status started.

  `:display_type`, `:level_display`, `:splash_recipient` and
  `:display_skill_id` override how the hit shows (see `SkillHitDisplay`).

  `:additional_effect` (see `t:additional_effect/0`) runs the skill's on-hit
  effect, after the damage and before any knockback, only for a hit whose
  additional effects apply (`DamageShared.hit_class/3` is `:hit`: a settled
  total of at least 1 before Devotion forwarding, not blocked, not cancelled by
  Magic Rod, not a delayed Devotion-forwarded hit) on a target that survives it.

  `:report_hit` (default `false`) returns `{:ok, report}` instead of `:ok`:
  `hit?` is that same `:hit` class, `damage` the HP the hit takes (the settled
  damage; a Coma hit takes all but 1), `survives?` whether the target lives
  through it and `moved?` whether its knockback moved the target, and
  `hp_before` the target's HP its gates started from. A reflected spell did not
  hit its target; `reflected` is the damage its caster takes instead, 0 for any
  other hit. `:prior_damage` (default
  `0`) is damage this target already took earlier in the same synchronous
  sequence, and `:hp_before` (default its HP now) the HP it had when that
  sequence began (the first strike's `hp_before`): every gate (Plagiarism,
  equipment stages, the additional effect, `survives?`, the knockback's
  survival rule) reads the lower of its HP now and `hp_before - prior_damage`,
  since its own session may or may not have applied the earlier strikes yet.
  """
  @spec apply_skill_unit_damage(
          struct(),
          atom(),
          integer(),
          integer(),
          integer(),
          atom(),
          non_neg_integer(),
          keyword()
        ) :: :ok | {:ok, hit_report()} | {:error, atom()}
  def apply_skill_unit_damage(
        caster,
        unit_type,
        target_id,
        skill_id,
        skill_level,
        element,
        skill_ratio,
        opts
      )
      when is_list(opts) do
    hit_divisions = Keyword.get(opts, :hit_divisions, 1)
    bonus_matk = Keyword.get(opts, :bonus_matk, 0)
    fixed_damage = Keyword.get(opts, :fixed_damage)

    hit_divisions =
      if caster.unit_type == :player and Keyword.get(opts, :divide_hits_for_player?, false),
        do: -abs(hit_divisions),
        else: hit_divisions

    with {:ok, prepared} <-
           prepare_skill_unit_hit(
             caster,
             {unit_type, target_id},
             skill_id,
             Keyword.get(opts, :delivery, :unit)
           ) do
      damage =
        skill_unit_damage(
          caster,
          prepared.target,
          element,
          skill_ratio,
          bonus_matk,
          {skill_id, skill_level},
          fixed_damage,
          Keyword.take(opts, [:base_damage, :ignore_mdef])
        )

      damage = scale_damage(damage, Keyword.get(opts, :damage_scale, 1))

      {damage, packet_divisions} =
        DamageShared.normalize_damage_divisions(damage, hit_divisions)

      deliver_skill_unit_hit(
        prepared,
        damage,
        Keyword.merge(opts,
          skill_level: skill_level,
          element: element,
          packet_divisions: packet_divisions
        )
      )
    end
  end

  @typedoc "What a ground hit did, when asked with `:report_hit`."
  @type hit_report :: %{
          hit?: boolean(),
          damage: non_neg_integer(),
          survives?: boolean(),
          moved?: boolean(),
          hp_before: integer() | nil,
          reflected: non_neg_integer()
        }

  @typedoc """
  A skill's on-hit effect: called with the hit's effective source (the reflector
  when the spell was reflected) and the ref of the unit it hit.
  """
  @type additional_effect :: (struct(), Ref.t() -> term())

  @typedoc "A resolved ground target consumed synchronously by its preparing callback."
  @type prepared_ground_hit :: %{
          caster: struct(),
          target: struct(),
          target_state: struct(),
          target_pid: pid(),
          target_type: atom(),
          target_id: integer(),
          position: {integer(), integer(), String.t()},
          skill_id: integer()
        }

  @doc """
  Resolves and validates a ground target without rolling damage or delivering effects.

  `delivery` (default `:unit`) re-checks the target as `apply_skill_unit_damage/8`
  documents. A hit the caster's own Gravitation Field suppresses is refused with
  `{:error, :damage_suppressed}` like a delivery refusal, so nothing is prepared.
  """
  @spec prepare_skill_unit_hit(struct(), Ref.t(), integer(), Targeting.delivery()) ::
          {:ok, prepared_ground_hit()} | {:error, atom()}
  def prepare_skill_unit_hit(caster, {unit_type, target_id}, skill_id, delivery \\ :unit) do
    with {:ok, target_pid, target_state, target_type} <-
           resolve_skill_unit_target(unit_type, target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- ensure_living_target(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- Rules.validate_target(caster, target, %{skill_id: skill_id}),
         :ok <- Targeting.validate_delivery(caster, target, skill_id, delivery),
         :ok <- StatusInterpreter.authorize_skill_damage(caster, target, skill_id),
         {:ok, position} <- SpatialIndex.get_unit_position(unit_type, target_id) do
      {:ok,
       %{
         caster: caster,
         target: target,
         target_state: target_state,
         target_pid: target_pid,
         target_type: target_type,
         target_id: target_id,
         position: position,
         skill_id: skill_id
       }}
    else
      :suppressed -> {:error, :damage_suppressed}
      error -> error
    end
  end

  @doc """
  Delivers a calculated ground hit through recipient hooks, packets and owner mutation.

  Consume the prepared target immediately in the same callback. The nonnegative
  amount is already formula-complete: element, defense, scaling and hit division
  are not recalculated. Element and level options describe the hit to its recipients.
  `:additional_effect` and `:report_hit` behave as `apply_skill_unit_damage/8`
  documents. `:earthquake_flag` (default `false`) marks the first strike of an
  Earthquake field, the only one Tumbling or Kaupe may block, and `:reflectable`
  (default `true`) is `false` for a hit no status may reflect.
  """
  @spec deliver_skill_unit_hit(prepared_ground_hit(), non_neg_integer(), keyword()) ::
          :ok | {:ok, hit_report()}
  def deliver_skill_unit_hit(
        %{caster: caster, target: target, skill_id: skill_id} = prepared,
        damage,
        opts
      )
      when is_integer(damage) and damage >= 0 do
    skill_level = Keyword.fetch!(opts, :skill_level)
    element = Keyword.fetch!(opts, :element)
    hp_before = Keyword.get_lazy(opts, :hp_before, fn -> target_hp(prepared.target_state) end)

    hit_info =
      magic_hit_info(element,
        skill_id: skill_id,
        skill_level: skill_level,
        from_caster?: Keyword.get(opts, :delivery, :unit) == :direct,
        range: SkillRange.classify(caster, target, skill_id, skill_level)
      )

    opts = Keyword.put_new(opts, :delivery, :unit)

    target_state =
      after_prior_strikes(
        prepared.target_state,
        hp_before,
        Keyword.get(opts, :prior_damage, 0)
      )

    prepared = %{prepared | target_state: target_state}

    struck =
      {prepared.target_type, prepared.target_pid, prepared.target_id, target_state, target}

    hit_info =
      hit_info
      |> mark_earthquake_flag(Keyword.get(opts, :earthquake_flag, false))
      |> Map.put(:reflectable?, Keyword.get(opts, :reflectable, true))

    effect = &run_reflected_bolt_effect(&1, &2, opts, target)

    case settle_on_target(caster, struck, damage, hit_info, opts, effect) do
      {:deliver, damage, hit_info} ->
        deliver_field_hit(prepared, damage, hit_info, hp_before, opts)

      {:miss, _coma?} ->
        unhurt_report(hp_before, 0, opts)

      {:reflect, reflected_hits} ->
        unhurt_report(hp_before, reflected_total(reflected_hits), opts)
    end
  end

  defp unhurt_report(hp_before, reflected, opts) do
    if Keyword.get(opts, :report_hit, false) do
      {:ok,
       %{
         hit?: false,
         damage: 0,
         survives?: true,
         moved?: false,
         hp_before: hp_before,
         reflected: reflected
       }}
    else
      :ok
    end
  end

  defp reflected_total(reflected_hits),
    do: reflected_hits |> Enum.map(&elem(&1, 0)) |> Enum.sum()

  defp deliver_field_hit(
         %{
           caster: caster,
           target: target,
           target_state: target_state,
           target_pid: target_pid,
           target_type: target_type,
           target_id: target_id,
           position: {tx, ty, map_name},
           skill_id: skill_id
         },
         damage,
         hit_info,
         hp_before,
         opts
       ) do
    skill_level = hit_info.skill_level
    packet_divisions = Keyword.get(opts, :packet_divisions, 1)
    delivery = Keyword.fetch!(opts, :delivery)
    immediate? = hit_info.proc.immediate?
    shown_divisions = DamageShared.display_divisions(caster, hit_info, damage, packet_divisions)

    packet =
      PacketFactory.build_splash_damage_packet(
        caster.unit_id,
        target_id,
        skill_id,
        skill_level,
        damage,
        [div: shown_divisions, missed: hit_info[:magic_rod_miss?] == true] ++
          hit_display(skill_id, target, shown_divisions, opts)
      )

    packet = DamageDisplay.finalize(packet, target_type)
    Broadcast.to_in_range(map_name, tx, ty, Config.view_range(), packet)

    hit_info =
      DamageApplication.record_skill_copy(target_type, target_pid, hit_info, damage, target_state)

    land =
      &deliver_unit_strike(
        &4,
        {target_type, target_pid, target_id},
        {Keyword.get(opts, :additional_effect), immediate?},
        {&1, &2, &3}
      )

    hit =
      damage
      |> SkillLanding.connected_hit(hit_info, packet_divisions, immediate?)
      |> SkillLanding.pending(%{
        target_type: target_type,
        target_pid: target_pid,
        target: target,
        target_state: target_state,
        damage: damage,
        hit_info: hit_info,
        source: damage_source(caster, target_type),
        skill_id: skill_id,
        delivery: delivery,
        immediate?: immediate?,
        land: land,
        attacker: caster
      })

    result = push_result(target_state, damage, hit)

    knockback =
      maybe_apply_magic_knockback(
        Map.get(hit, :delivery, :ok),
        caster,
        target,
        target_type,
        skill_id,
        result,
        opts
      )

    hit = SkillLanding.settle(caster, hit, knockback)

    if Keyword.get(opts, :report_hit, false),
      do:
        {:ok,
         %{
           hit?: hit.class == :hit,
           damage: hp_taken(Map.get(hit, :coma?, false), target_state, hit.taken),
           survives?: Map.get(hit, :survives?, result.target_survives?),
           moved?: moved?(knockback, {tx, ty}),
           hp_before: hp_before,
           reflected: 0
         }},
      else: :ok
  end

  # A field's strike on its target, against both sides as they are when it
  # lands: the coma roll, the HP loss, the equipment stages and the skill's
  # additional effect. Its number was already shown.
  defp deliver_unit_strike(
         attacker,
         {target_type, target_pid, target_id},
         {additional_effect, immediate?},
         {damage, hit_info, target_state}
       ) do
    target = target_state.__struct__.to_combatant(target_state)
    coma? = landing_coma?(hit_info, attacker, target, immediate?)

    hit_info =
      hit_info
      |> SkillLanding.refresh_proc(attacker, target, target_state)
      |> Map.put(:coma?, coma?)

    delivery = apply_magic_damage(target_type, target_pid, target_id, damage, hit_info, attacker)

    if delivery == :ok do
      SkillLanding.note_remaining({target_type, target_id}, target_state, damage, coma?)
      OnHitEffects.attack_stage(hit_info, damage)

      run_additional_effect(
        additional_effect,
        attacker,
        {target_type, target_id},
        target_state,
        damage,
        hit_info,
        coma?
      )

      OnHitEffects.counter_stage(hit_info, damage)
    end

    EquipProcDispatch.dispatch_delivered(delivery, hit_info, damage)
    {delivery, coma?}
  end

  # A target struck earlier in the same synchronous sequence (a Fire Wall
  # pass) may not have applied those strikes yet: every gate reads the lower
  # of its HP now and the HP they left.
  defp after_prior_strikes(target_state, hp_before, prior) do
    case target_hp(target_state) do
      hp when is_integer(hp) and is_integer(hp_before) ->
        put_target_hp(target_state, min(hp, hp_before - prior))

      _unknown ->
        target_state
    end
  end

  defp put_target_hp(%{stats: %{current_state: %{hp: _}}} = state, hp),
    do: put_in(state.stats.current_state.hp, hp)

  defp put_target_hp(state, hp), do: %{state | hp: hp}

  # A Coma hit leaves the target at 1 HP whatever its damage.
  defp hp_taken(true, target_state, _damage) do
    case target_hp(target_state) do
      hp when is_integer(hp) -> max(hp - 1, 0)
      nil -> 0
    end
  end

  defp hp_taken(false, _target_state, damage), do: damage

  defp moved?({:ok, {x, y}}, position), do: {x, y} != position
  defp moved?(_knockback, _position), do: false

  @doc """
  Executes one of the four canonical bolt skills without entering a player cast path.

  The selected bolt id is the damage and packet skill id. Canonical element and
  divisions cannot be overridden; callers may override the default per-hit ratio
  for effects attached to the selected bolt. Returns the ref of the unit hit, or
  `:suppressed` as `execute_magic_attack/3` documents.
  """
  @spec execute_bolt(struct(), integer() | Ref.t(), integer(), pos_integer(), keyword()) ::
          {:ok, Ref.t() | :suppressed} | {:error, atom()}
  def execute_bolt(caster, target_ref, bolt_id, level, opts \\ [])

  def execute_bolt(caster, target_ref, bolt_id, level, opts)
      when is_integer(level) and level > 0 and is_list(opts) do
    case Map.fetch(@bolts, bolt_id) do
      {:ok, {element, default_ratio}} ->
        bolt_opts =
          Keyword.merge(opts,
            skill_id: bolt_id,
            skill_level: level,
            skill_ratio: Keyword.get(opts, :skill_ratio, default_ratio),
            hit_divisions: level,
            element: element,
            skip_range: true
          )

        Combat.execute_magic_attack(caster, target_ref, bolt_opts)

      :error ->
        {:error, :invalid_bolt}
    end
  end

  def execute_bolt(_caster, _target_ref, _bolt_id, _level, _opts), do: {:error, :invalid_level}

  @doc """
  Executes a direct single-target magic skill from a caster against a target.

  Mirrors `execute_skill_attack/3` but runs the magic pipeline: it resolves and
  range-checks the target, runs `MagicDamageCalculator.calculate_magic_damage/3`
  once, normalizes the signed hit divisions, broadcasts one `ZC_NOTIFY_SKILL`
  packet and applies the logical total through the shared unit-damage
  path. Used by direct nukes (bolts, Soul Strike, Frost Diver).

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:skill_ratio` - percent of base MATK each hit deals (default `100`)
    - `:bonus_matk` - flat MATK added after the skill-ratio step (default `0`)
    - `:base_damage` - a skill's own base replacing the MATK roll, S.MAtk, the
      skill ratio and `:bonus_matk` (the heal skills' strike); later stages run
    - `:ignore_mdef` - skip both MDEF components (IgnoreDefense) (default `false`)
    - `:element` - the skill's magic element (default `:neutral`)
    - `:reflected_element` - the element of the spell once reflected, from the
      reflector's ref, for a spell whose element is its dealer's (default: the
      element it was cast with)
    - `:immune_miss_ends` - the skill's own status, which a target immune to
      magic loses as the spell misses it
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:hit_divisions` - signed divisions of one calculated attack (default `1`);
      the packet shows the normalized count
    - `:skip_range` - skip only the distance check, which gates on the caster's
      *weapon* attack range. Direct nukes must pass it: their skill range is
      validated by the interpreter at cast start and castend, and the weapon-range
      gate would fizzle any cast beyond melee reach. Map, life, and enemy-relation
      checks still run (default `false`)
    - `:additional_effect` - the skill's on-hit effect (`t:additional_effect/0`),
      run as `apply_skill_unit_damage/8` documents; a reflected hit runs it on
      the caster, sourced from the reflector
    - `:report_hit` - return `{:ok, %{hit?: boolean(), damage: integer()}}` in
      place of the hit ref: `damage` is the settled total before Devotion
      forwarding (0 for a miss or a reflected spell) and `hit?` whether the
      hit's additional effects apply (default `false`)

  ## Returns
    - `{:ok, hit_ref}` if the skill connected
    - `{:ok, :suppressed}` if the caster's own Gravitation Field suppressed the
      hit before calculation (`StatusInterpreter.can_deal_skill_damage?/4`):
      no packet, damage, rider or proc, and the cast's costs stay spent
    - `{:error, reason}` if the target was invalid, friendly, dead, or out of range
  """
  @spec execute_magic_attack(struct(), integer() | Ref.t(), keyword()) ::
          {:ok, Ref.t() | :suppressed | %{hit?: boolean(), damage: integer()}}
          | {:error, atom()}
  def execute_magic_attack(caster_state, target_ref, opts),
    do: magic_attack(caster_state, target_ref, opts, :relation)

  @doc """
  Executes a magic skill whose target is the caster itself (Soul Siphon's
  backfire).

  Runs `execute_magic_attack/3` against the caster's own unit, skipping only the
  relation checks a unit cannot pass against itself: the enemy relation and the
  siege friendliness rule. Everything else runs as for any target, the caster's
  own MDEF, cards and element included, as do magic immunity and reflection.
  Takes the same options; `:skip_range` is implied.
  """
  @spec execute_self_magic_attack(struct(), keyword()) ::
          {:ok, Ref.t() | :suppressed | %{hit?: boolean(), damage: integer()}}
          | {:error, atom()}
  def execute_self_magic_attack(caster_state, opts) do
    module = caster_state.__struct__
    self_ref = {module.get_unit_type(caster_state), module.get_unit_id(caster_state)}
    magic_attack(caster_state, self_ref, Keyword.put(opts, :skip_range, true), :self)
  end

  defp magic_element(:weapon, attacker) do
    modifiers = ModifierCalculator.get_battle_modifiers(attacker.unit_type, attacker.unit_id)
    DamageCalculator.attack_element(attacker, modifiers)
  end

  defp magic_element(element, _attacker), do: element

  defp magic_attack(caster_state, target_ref, opts, relation) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    skill_ratio = Keyword.get(opts, :skill_ratio, 100)
    bonus_matk = Keyword.get(opts, :bonus_matk, 0)
    element = magic_element(Keyword.get(opts, :element, :neutral), attacker)
    hit_divisions = Keyword.get(opts, :hit_divisions, 1)

    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         target_id <- target.unit_id,
         :ok <- AttackValidator.validate(attacker, target, opts),
         :ok <- validate_relation(relation, attacker, target, skill_id),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id) do
      range = SkillRange.classify(attacker, target, skill_id, skill_level)

      {:ok, %{damage: damage}} =
        MagicDamageCalculator.calculate_magic_damage(attacker, target,
          element: element,
          skill_ratio: skill_ratio,
          bonus_matk: bonus_matk,
          skill_id: skill_id,
          base_matk: Keyword.get(opts, :base_damage),
          ignore_mdef: Keyword.get(opts, :ignore_mdef, false),
          attack_flag: BattleFlags.build(:magic, range, true)
        )

      {damage, packet_divisions} =
        DamageShared.normalize_damage_divisions(damage, hit_divisions)

      opts = Keyword.put(opts, :packet_divisions, packet_divisions)

      hit_info =
        magic_hit_info(element,
          skill_id: skill_id,
          skill_level: skill_level,
          from_caster?: true,
          range: range
        )

      struck = {target_type, target_pid, target_id, target_state, target}
      effect = &run_reflected_bolt_effect(&1, &2, opts, target)

      case settle_on_target(attacker, struck, damage, hit_info, opts, effect) do
        {:miss, _coma?} ->
          magic_attack_result({target_type, target_id}, @no_hit, opts)

        {:reflect, _reflected_hits} ->
          magic_attack_result(unit_ref(attacker), @no_hit, opts)

        {:deliver, damage, hit_info} ->
          {delivery, report} = deliver_magic_hit(struck, damage, hit_info, attacker, opts)

          delivery
          |> magic_delivery_result({target_type, target_id})
          |> delivered_attack_result(report, opts)
      end
    else
      :suppressed -> {:ok, :suppressed}
      error -> error
    end
  end

  # Settles one calculated spell on the target it was aimed at. A spell its
  # target is immune to shows a miss and may still land the caster's coma. A
  # reflected one is dealt back to the caster, `effect` being its on-hit stage.
  # Any other is returned prepared, for its path to show and deliver.
  defp settle_on_target(attacker, struck, damage, hit_info, opts, effect) do
    {target_type, target_pid, target_id, target_state, target} = struck
    %{skill_id: skill_id, skill_level: skill_level} = hit_info
    delivery = Keyword.get(opts, :delivery, :direct)
    divisions = Keyword.get(opts, :packet_divisions, 1)

    proc =
      EquipProcDispatch.spec(attacker, target, target_state, magic_attack_flag(hit_info),
        divisions: divisions,
        skill_id: skill_id,
        immediate?: EquipProcDispatch.immediate?(skill_id, delivery)
      )

    hit_info = Map.merge(hit_info, %{div: divisions, defer_devotion?: true, proc: proc})

    # The caster's HP and SP vanish rolls on what the target's defenses left of
    # the spell, before the target can reflect it or its Magic Rod restores SP.
    vanish = DamageApplication.roll_vanish(attacker, target, target_pid, proc.attack_flag)

    caster = unit_ref(attacker)

    case prepare_magic_hit(target_type, target_id, damage, hit_info, caster, vanish) do
      {:deliver, _nothing, %{immune?: true}} ->
        mark_skill_attack(delivery)
        end_status_on_miss(target_type, target_id, opts[:immune_miss_ends])
        broadcast_magic_miss(attacker, target, skill_id, skill_level)

        {:miss,
         missed_coma(attacker, target, target_pid, target_type,
           skill_id: skill_id,
           delivery: delivery
         )}

      {:reflect, kind, damage, hit_info} ->
        display = hit_display(skill_id, target, divisions, opts)
        hit_info = reflected_element(hit_info, target, opts[:reflected_element])

        {:reflect,
         Origin.report_skill_attack(unit_ref(target), fn ->
           Origin.mark_skill_attack()

           deliver_reflected_hits(
             attacker,
             target,
             [damage],
             hit_info,
             {kind, delivery, display},
             effect
           )
         end)}

      {:deliver, _damage, _hit_info} = delivered ->
        mark_skill_attack(delivery)
        delivered
    end
  end

  defp end_status_on_miss(_type, _id, nil), do: :ok
  defp end_status_on_miss(type, id, status), do: StatusInterpreter.remove_status(type, id, status)

  defp reflected_element(hit_info, _reflector, nil), do: hit_info

  defp reflected_element(hit_info, reflector, element_of),
    do: %{hit_info | element: element_of.(unit_ref(reflector))}

  # The display of `skill_id`'s hit on `target` (see `SkillHitDisplay`), from
  # the `:delivery` and the fixed display in `opts`.
  defp hit_display(skill_id, target, divisions, opts) do
    SkillHitDisplay.resolve(
      skill_id,
      target,
      Keyword.get(opts, :delivery, :direct),
      divisions,
      display_overrides(opts)
    )
  end

  defp display_overrides(opts), do: SkillHitDisplay.overrides(opts)

  # In the reference, combo handling runs only when the caster is the source
  # of the damage, so a field unit's hits never end the caster's combo window. A
  # reflected spell, a field's included, is the reflector's own attack instead.
  defp mark_skill_attack(:unit), do: :ok
  defp mark_skill_attack(_delivery), do: Origin.mark_skill_attack()

  defp validate_relation(:self, _attacker, _target, _skill_id), do: :ok

  defp validate_relation(:relation, attacker, target, skill_id) do
    with :ok <- Targeting.validate_enemy(attacker, target),
         do: Rules.validate_target(attacker, target, %{skill_id: skill_id})
  end

  @doc """
  Executes a center+radius magic splash against every offensive target in range.

  Selects the hit set once per event and runs each target through
  `MagicDamageCalculator` once before normalizing divisions. Broadcasts one
  `ZC_NOTIFY_SKILL` packet per target and applies the logical damage.
  With `:split` the total damage is divided evenly across the number of targets
  hit (Napalm Beat); without it each target takes the full per-target damage.
  Returns one typed `{unit_type, unit_id}` reference per affected target.

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:skill_ratio` - percent of base MATK each target takes (default `100`), or a
      one-arity function of the target's Chebyshev distance from `center`
      returning that percent, for a blast whose ratio falls off with distance
      (Fire Ball's outer ring)
    - `:element` - the skill's magic element (default `:neutral`)
    - `:split` - divide total damage by the number of targets hit (default `false`)
    - `:line_of_sight` - require an unobstructed projectile path (default `false`)
    - `:hit_divisions` - signed divisions of each target's one attack (default `1`)
    - `:delivery` - how the splash reached each target (`t:Targeting.delivery/0`,
      default `:direct`); a target refused by `Targeting.validate_delivery/4`, or
      suppressed by the caster's own Gravitation Field, is neither calculated
      nor struck, but still counts toward `:split`
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:immune_miss_ends` - as `execute_magic_attack/3`
    - `:target_filter` - a one-arity predicate on each selected `{unit_type,
      unit_id}`; a rejected unit is not struck and does not count toward `:split`
    - `:additional_effect` - the skill's on-hit effect (`t:additional_effect/0`),
      run per connected hit as `apply_skill_unit_damage/8` documents; a
      reflected hit runs it on the caster with the reflector as its source
  """
  @spec execute_magic_splash(struct(), {integer(), integer()}, non_neg_integer(), keyword()) ::
          [{atom(), integer()}]
  def execute_magic_splash(%Combatant{} = attacker, center, radius, opts) do
    split = Keyword.get(opts, :split, false)
    line_of_sight = Keyword.get(opts, :line_of_sight, false)

    targets =
      attacker.map_name
      |> SplashTargets.select(center, radius, attacker)
      |> filter_splash_line_of_sight(attacker.map_name, center, line_of_sight)
      |> Enum.filter(Keyword.get(opts, :target_filter, fn _ref -> true end))

    divisor = if split, do: max(length(targets), 1), else: 1

    {hits, _results} =
      strike_magic_targets(
        targets,
        attacker,
        magic_splash(center, divisor, opts),
        opts
      )

    hits
  end

  def execute_magic_splash(caster_state, center, radius, opts) do
    caster_state.__struct__.to_combatant(caster_state)
    |> execute_magic_splash(center, radius, opts)
  end

  @doc """
  Strikes every living enemy in an eight-direction lane from the caster toward
  `target`, starting at the caster's own cell, each target needing a wall-free
  line from the caster. Each strike is an area hit whose primary is `target`.

  Returns the refs whose settled damage from this lane summed above 0, in
  strike order: a reflected hit counts what the caster took under the caster's
  ref, and a strike its target no longer accepted counts 0. A target that
  cannot be resolved strikes nothing and returns `{:error, :target_not_found}`;
  one no longer on the caster's map returns `{:error, :different_map}`, so a
  caller can tell an aim that failed from a lane that dealt nothing.

  ## Options
    - `:length`, `:width` (half-width) and `:offset` (default `0`) - the lane,
      as `LineTargets.select/5` documents (required: `:length`, `:width`)
    - `:target_skill_units` - a monster caster's lane also strikes enemy traps
      (default `false`)
    - `:hits_ice_wall` - a monster caster's lane also strikes Ice Wall cells
      (default `false`)
    - `:skill_id`, `:skill_level`, `:skill_ratio`, `:element`,
      `:hit_divisions` and `:additional_effect` - as `execute_magic_splash/4`
  """
  @spec execute_magic_line_attack(struct(), integer() | Ref.t(), keyword()) ::
          [Ref.t()] | {:error, :target_not_found | :different_map}
  def execute_magic_line_attack(caster_state, target, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)

    map_name = attacker.map_name

    lane =
      [length: Keyword.fetch!(opts, :length), width: Keyword.fetch!(opts, :width)] ++
        Keyword.take(opts, [:offset, :target_skill_units, :hits_ice_wall])

    case TargetResolver.resolve_target_position(target) do
      {:ok, target_type, {tx, ty, ^map_name}} ->
        opts = Keyword.put(opts, :delivery, {:area, lane_primary(target_type, target)})

        {hits, results} =
          attacker.map_name
          |> LineTargets.select(attacker.position, {tx, ty}, attacker, lane)
          |> strike_magic_targets(
            attacker,
            magic_splash(attacker.position, 1, opts),
            opts
          )

        hits
        |> Enum.uniq()
        |> Enum.filter(&(Map.fetch!(results, &1).settled > 0))

      {:ok, _target_type, _elsewhere} ->
        {:error, :different_map}

      {:error, _reason} = error ->
        error
    end
  end

  defp lane_primary(_target_type, {_unit_type, _unit_id} = ref), do: ref
  defp lane_primary(target_type, target_id), do: {target_type, target_id}

  defp magic_splash(center, divisor, opts) do
    %{
      element: Keyword.get(opts, :element, :neutral),
      skill_ratio: Keyword.get(opts, :skill_ratio, 100),
      divisor: divisor,
      center: center,
      hit_divisions: Keyword.get(opts, :hit_divisions, 1),
      delivery: Keyword.get(opts, :delivery, :direct),
      display: display_overrides(opts),
      immune_miss_ends: Keyword.get(opts, :immune_miss_ends),
      additional_effect: Keyword.get(opts, :additional_effect)
    }
  end

  defp strike_magic_targets(targets, attacker, splash, opts) do
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)

    {hits, results} =
      Enum.flat_map_reduce(targets, %{}, fn target_ref, results ->
        {hits, result} =
          apply_magic_splash_hit(attacker, target_ref, skill_id, skill_level, splash)

        {hits, merge_magic_splash_result(results, result)}
      end)

    results =
      hits
      |> Enum.uniq()
      |> Enum.reduce(results, fn target_ref, results ->
        Map.update!(results, target_ref, &push_and_settle(&1, attacker, skill_id, opts))
      end)

    {hits, results}
  end

  # Pushes a target once for this strike, then settles its hits from where it
  # was pushed to. A hit that landed counts what it settled; one that will land
  # later counts what it was prepared to deal.
  defp push_and_settle(result, attacker, skill_id, opts) do
    push =
      maybe_apply_magic_knockback(
        result.delivery,
        attacker,
        result.target,
        result.target_type,
        skill_id,
        splash_push_result(result),
        opts
      )

    case Map.get(result, :hits, []) do
      [] ->
        result

      hits ->
        settled = Enum.map(hits, &SkillLanding.settle(attacker, &1, push))
        %{result | settled: settled |> Enum.map(&settled_damage/1) |> Enum.sum()}
    end
  end

  defp settled_damage(%{delivery: delivery}) when delivery != :ok, do: 0
  defp settled_damage(hit), do: hit.damage

  # The push's view of a target's hits: a target Devotion already took a whole
  # immediate hit from survives it.
  defp splash_push_result(%{coma_decision: coma} = result) do
    push = magic_result(result.target_state, result.damages, coma == true)
    forwarded? = Enum.any?(Map.get(result, :hits, []), &(Map.get(&1, :taken) == 0))
    %{push | target_survives?: push.target_survives? or forwarded?}
  end

  # A blast whose per-level ratio depends on how far the victim stands from the
  # centre (Fire Ball's outer ring) passes `:skill_ratio` as a one-arity function
  # of that Chebyshev distance, the same shape the physical splash path takes.
  # Every other caller passes a plain percent, which falls through untouched.
  @spec distance_ratio(
          number() | (non_neg_integer() -> number()),
          {integer(), integer()},
          struct()
        ) ::
          number()
  defp distance_ratio(ratio_fun, {cx, cy}, target_state) when is_function(ratio_fun, 1),
    do: ratio_fun.(Geometry.chebyshev_distance(cx, cy, target_state.x, target_state.y))

  defp distance_ratio(skill_ratio, _center, _target_state), do: skill_ratio

  # A scale of 1 preserves the computed amount; other factors retain the hit floor.
  defp scale_damage(damage, 1), do: damage
  defp scale_damage(damage, scale), do: max(1, trunc(damage * scale))

  defp skill_unit_damage(
         attacker,
         target,
         element,
         skill_ratio,
         bonus_matk,
         {skill_id, skill_level},
         nil,
         formula
       ) do
    {:ok, %{damage: damage}} =
      MagicDamageCalculator.calculate_magic_damage(attacker, target,
        element: element,
        skill_ratio: skill_ratio,
        bonus_matk: bonus_matk,
        skill_id: skill_id,
        attack_flag: attack_flag(attacker, target, skill_id, skill_level),
        base_matk: Keyword.get(formula, :base_damage),
        ignore_mdef: Keyword.get(formula, :ignore_mdef, false)
      )

    damage
  end

  defp skill_unit_damage(
         attacker,
         target,
         element,
         _skill_ratio,
         _bonus_matk,
         _skill,
         fixed_damage,
         _formula
       )
       when is_integer(fixed_damage) and fixed_damage >= 0 do
    if Combatant.infinite_defense?(target, BattleFlags.type_bit(:magic)),
      do: 1,
      else: DamageShared.apply_element_step(max(fixed_damage, 1), element, attacker, target)
  end

  defp apply_magic_damage(:skill_unit, manager_pid, target_id, damage, _hit_info, attacker) do
    source = if attacker, do: {attacker.unit_type, attacker.unit_id}
    DamageApplication.damage_skill_unit(manager_pid, target_id, damage, source)
  end

  defp apply_magic_damage(target_type, target_pid, target_id, damage, hit_info, attacker) do
    attacker_ref = if attacker, do: damage_source(attacker, target_type)

    DamageApplication.apply_unit_damage(
      target_type,
      target_pid,
      target_id,
      damage,
      hit_info,
      attacker_ref
    )
  end

  defp magic_result(target_state, damages, coma_decision) do
    final_damage = damages |> Enum.filter(&(&1 > 0)) |> Enum.sum()
    hit? = final_damage > 0
    coma? = hit? and coma_decision == true

    %{
      hit?: hit?,
      target_survives?: coma? or not hit? or Survival.outlives?(target_state, final_damage),
      coma?: coma?
    }
  end

  defp maybe_apply_magic_knockback(
         :ok,
         attacker,
         target,
         target_type,
         skill_id,
         %{hit?: true} = result,
         opts
       )
       when target_type != :skill_unit do
    Knockback.skill(attacker, target, skill_id, result, knockback_options(opts))
  end

  defp maybe_apply_magic_knockback(
         _delivery,
         _attacker,
         _target,
         _target_type,
         _skill_id,
         _result,
         _opts
       ),
       do: :ok

  defp knockback_options(opts) do
    Keyword.take(opts, [
      :base_distance,
      :origin,
      :native_enabled,
      :native_target_types,
      :native_requires_survival
    ])
  end

  # A skill's additional effect runs only for a hit that connected (its settled
  # total is at least 1; a Devotion-forwarded hit still connected) on a
  # recipient alive after the damage. A skill-unit cell has no status data, so
  # nothing applies to it.
  defp run_additional_effect(nil, _source, _ref, _state, _damage, _hit_info, _coma?), do: :ok

  defp run_additional_effect(_fun, _source, {:skill_unit, _id}, _state, _dmg, _info, _coma?),
    do: :ok

  defp run_additional_effect(fun, source, ref, target_state, damage, hit_info, coma?) do
    if additional_effect?(target_state, damage, hit_info, coma?), do: fun.(source, ref)
    :ok
  end

  # A reflected spell's on-hit effect lands on the caster, sourced from the reflector.
  defp run_reflected_effect({settled, settled_info} = reflected_hit, caster, splash, reflector) do
    OnHitEffects.attack_stage(settled_info, settled)

    run_additional_effect(
      splash.additional_effect,
      reflector,
      unit_ref(caster),
      caster,
      settled,
      settled_info,
      settled_info.coma?
    )

    OnHitEffects.counter_stage(settled_info, settled)
    reflected_hit
  end

  # A reflected hit that carries no on-hit effect still runs its equipment stages.
  defp run_reflected_stages({settled, settled_info} = reflected_hit, _caster) do
    OnHitEffects.after_hit(settled_info, settled)
    reflected_hit
  end

  defp additional_effect?(target_state, damage, hit_info, coma?) do
    connected_hit?(hit_info, damage) and
      (coma? or Survival.outlives?(target_state, damage))
  end

  # A connected hit: `DamageShared.hit_class/3` of the prepared hit.
  defp connected_hit?(hit_info, damage) do
    immediate? = get_in(hit_info, [:proc, :immediate?]) || false
    DamageShared.hit_class(hit_info, damage, immediate?) == :hit
  end

  defp target_hp(%{stats: %{current_state: %{hp: hp}}}) when is_integer(hp), do: hp
  defp target_hp(%{hp: hp}) when is_integer(hp), do: hp
  defp target_hp(_target_state), do: nil

  defp ensure_living_target(_target_state, :skill_unit), do: :ok

  defp ensure_living_target(target_state, _target_type) do
    if Survival.reachable?(target_state), do: :ok, else: {:error, :target_dead}
  end

  defp resolve_skill_unit_target(unit_type, target_id) do
    case TargetResolver.resolve(unit_type, target_id) do
      {:error, :not_found} -> {:error, :target_not_found}
      result -> result
    end
  end

  defp mark_earthquake_flag(hit_info, true), do: Map.put(hit_info, :earthquake_flag?, true)
  defp mark_earthquake_flag(hit_info, false), do: hit_info

  # Direct casts, their splash and caster-timed shots originate at the caster.
  # Placed units, damage over time and unknown origins do not.
  defp magic_hit_info(element, opts) do
    %{
      dmg_type: :magic,
      is_short: Keyword.get(opts, :range, :long) == :short,
      element: element,
      skill_id: Keyword.get(opts, :skill_id),
      skill_level: Keyword.get(opts, :skill_level),
      from_caster?: Keyword.get(opts, :from_caster?, false),
      reflected: Keyword.get(opts, :reflected, false),
      coma?: Keyword.get(opts, :coma?, false)
    }
  end

  @doc """
  Shows a skill's magic missing `target`: a zero-damage, single-division skill
  hit sent to the players around the target.
  """
  @spec broadcast_magic_miss(Combatant.t(), Combatant.t(), integer(), pos_integer()) :: :ok
  def broadcast_magic_miss(attacker, target, skill_id, skill_level) do
    packet =
      PacketFactory.build_splash_damage_packet(
        attacker.unit_id,
        target.unit_id,
        skill_id,
        skill_level,
        0,
        [div: 1, missed: true] ++ SkillHitDisplay.direct(skill_id)
      )

    DamageApplication.broadcast_nearby(target, packet)
  end

  defp filter_splash_line_of_sight(targets, _map_name, _center, false), do: targets

  defp filter_splash_line_of_sight(targets, map_name, center, true) do
    Enum.filter(targets, &splash_target_visible?(map_name, center, &1))
  end

  defp splash_target_visible?(map_name, center, {unit_type, target_id}) do
    case TargetResolver.resolve(unit_type, target_id) do
      {:ok, _pid, target_state, _target_type} ->
        target = target_state.__struct__.to_combatant(target_state)
        LineOfSight.clear?(map_name, center, target.position)

      _ ->
        false
    end
  end

  defp apply_magic_splash_hit(
         attacker,
         {unit_type, target_id} = target_ref,
         skill_id,
         skill_level,
         %{
           element: element,
           skill_ratio: skill_ratio,
           divisor: divisor,
           center: center,
           hit_divisions: hit_divisions
         } = splash
       ) do
    with {:ok, target_pid, target_state, target_type} <-
           TargetResolver.resolve(unit_type, target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- validate_magic_splash_enemy(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <-
           Targeting.validate_delivery(
             attacker,
             target,
             skill_id,
             Map.get(splash, :delivery, :direct)
           ),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id),
         range = SkillRange.classify(attacker, target, skill_id, skill_level),
         {:ok, %{damage: damage}} <-
           MagicDamageCalculator.calculate_magic_damage(attacker, target,
             element: element,
             skill_ratio: distance_ratio(skill_ratio, center, target_state),
             skill_id: skill_id,
             matk_divisor: divisor,
             attack_flag: BattleFlags.build(:magic, range, true)
           ) do
      {damage, packet_divisions} =
        DamageShared.normalize_damage_divisions(damage, hit_divisions)

      hit_info =
        magic_hit_info(element,
          skill_id: skill_id,
          skill_level: skill_level,
          from_caster?: splash.delivery != :unit,
          range: range
        )

      struck = {target_type, target_pid, target_id, target_state, target}

      opts =
        Keyword.merge(splash.display,
          delivery: splash.delivery,
          packet_divisions: packet_divisions,
          immune_miss_ends: splash.immune_miss_ends
        )

      effect = &run_reflected_effect(&1, &2, splash, target)

      case settle_on_target(attacker, struck, damage, hit_info, opts, effect) do
        {:miss, coma?} ->
          result = %{
            target_ref: target_ref,
            target_state: target_state,
            target: target,
            target_type: target_type,
            damage: 0,
            settled: 0,
            coma_decision: coma?,
            delivery: :miss
          }

          {[target_ref], result}

        {:reflect, reflected_hits} ->
          caster_ref = unit_ref(attacker)
          settled = reflected_total(reflected_hits)

          result = %{
            target_ref: caster_ref,
            target_state: nil,
            target: attacker,
            target_type: attacker.unit_type,
            damage: settled,
            settled: settled,
            coma_decision: false,
            delivery: :reflect
          }

          {[caster_ref], result}

        {:deliver, damage, hit_info} ->
          deliver_magic_splash_hit(
            struck,
            attacker,
            damage,
            hit_info,
            splash.additional_effect,
            opts
          )
      end
    else
      _ -> {[], nil}
    end
  end

  defp deliver_magic_splash_hit(
         {target_type, target_pid, target_id, target_state, target},
         attacker,
         damage,
         hit_info,
         additional_effect,
         opts
       ) do
    %{skill_id: skill_id, skill_level: skill_level, proc: %{immediate?: immediate?}} = hit_info
    packet_divisions = hit_info.div
    source = damage_source(attacker, target_type)

    shown_divisions = DamageShared.display_divisions(attacker, hit_info, damage, packet_divisions)

    packet =
      PacketFactory.build_splash_damage_packet(
        attacker.unit_id,
        target_id,
        skill_id,
        skill_level,
        damage,
        [div: shown_divisions, missed: hit_info[:magic_rod_miss?] == true] ++
          hit_display(skill_id, target, shown_divisions, opts)
      )

    broadcast_cast_packet(target_type, target, packet)

    hit_info =
      DamageApplication.record_skill_copy(target_type, target_pid, hit_info, damage, target_state)

    land =
      &land_magic_hit(
        &4,
        {target_type, target_pid, target_id},
        {packet, additional_effect, immediate?},
        {&1, &2, &3}
      )

    hit =
      damage
      |> SkillLanding.connected_hit(hit_info, packet_divisions, immediate?)
      |> SkillLanding.pending(%{
        target_type: target_type,
        target_pid: target_pid,
        target: target,
        target_state: target_state,
        damage: damage,
        hit_info: hit_info,
        source: source,
        skill_id: skill_id,
        delivery: Keyword.fetch!(opts, :delivery),
        immediate?: immediate?,
        land: land,
        attacker: attacker
      })

    landed = Map.get(hit, :delivery, :ok)

    target_ref = {target_type, target_id}

    result = %{
      target_ref: target_ref,
      target_state: target_state,
      target: target,
      target_type: target_type,
      damage: damage,
      settled: if(landed == :ok, do: DamageShared.settled_total(hit_info, damage), else: 0),
      coma_decision: Map.get(hit, :coma?, false),
      delivery: landed,
      hits: [hit]
    }

    {[target_ref], result}
  end

  # A skill unit reaches a strike only when its selection admitted it as an enemy.
  defp validate_magic_splash_enemy(attacker, %{unit_type: :skill_unit} = target),
    do: skill_unit_target(attacker, target)

  defp validate_magic_splash_enemy(attacker, target),
    do: Targeting.validate_enemy(attacker, target)

  defp skill_unit_target(attacker, target) do
    if SplashTargets.skill_unit_permitted?(attacker, target),
      do: :ok,
      else: {:error, :invalid_target}
  end

  defp merge_magic_splash_result(results, nil), do: results

  defp merge_magic_splash_result(results, result) do
    initial = result |> Map.put(:damages, [result.damage]) |> Map.delete(:damage)

    Map.update(results, result.target_ref, initial, fn existing ->
      Map.merge(existing, %{
        target: result.target,
        damages: [result.damage | existing.damages],
        settled: existing.settled + result.settled,
        coma_decision: result.coma_decision,
        delivery: successful_delivery(existing.delivery, result.delivery),
        hits: Map.get(existing, :hits, []) ++ Map.get(result, :hits, [])
      })
    end)
  end

  defp magic_delivery_result(:ok, target_ref), do: {:ok, target_ref}
  defp magic_delivery_result(delivery, _target_ref), do: delivery

  defp delivered_attack_result({:ok, ref}, report, opts),
    do: magic_attack_result(ref, report, opts)

  defp delivered_attack_result(delivery, _report, _opts), do: delivery

  defp magic_attack_result(ref, report, opts),
    do: if(Keyword.get(opts, :report_hit, false), do: {:ok, report}, else: {:ok, ref})

  defp successful_delivery(:ok, _delivery), do: :ok
  defp successful_delivery(_delivery, :ok), do: :ok
  defp successful_delivery(_previous, delivery), do: delivery

  # A reflected spell: the caster takes what the reflector's defenses left
  # (`reflected_amount/5`), unless it cancels the hit (`reflected_hit/4`) or its
  # Magic Rod catches it. That is prepared and shown at cast, and lands after
  # the caster's attack motion from the reflector's session
  # (`DelayedHit.return_delay/3`), at once for a placed field's hit, against the
  # caster as it is then: the HP loss, the reflector's coma roll,
  # `effect.(reflected_hit, caster_state)` and the reflector's equipment procs. A
  # reflector gone by then drops it. The caster is never assumed to be this
  # process: a Sight Blaster tick runs in the status tick manager and a Homunculus
  # bolt in its owner's session. Returns each reflected hit's settled amount and
  # prepared hit information.
  defp deliver_reflected_hits(
         attacker,
         reflector,
         damages,
         hit_info,
         {kind, delivery, display},
         effect
       ) do
    %{skill_id: skill_id, skill_level: skill_level, div: divisions} = hit_info
    {caster_type, caster_id} = unit_ref(attacker)
    source = damage_source(reflector, caster_type)

    prepared_hits =
      Enum.map(damages, fn damage ->
        {amount, hit_info} = reflected_hit(kind, damage, attacker, hit_info)

        {damage, hit} =
          DamageApplication.prepare_reflected(caster_type, caster_id, amount, hit_info)

        {damage, return_hit_info(kind, GameMode.mode(), hit)}
      end)

    Enum.each(prepared_hits, fn {damage, prepared_hit_info} ->
      packet =
        PacketFactory.build_splash_damage_packet(
          reflector.unit_id,
          attacker.unit_id,
          skill_id,
          skill_level,
          damage,
          [
            div: divisions,
            missed: DamageShared.hit_class(prepared_hit_info, damage, false) == :miss
          ] ++ display
        )

      DamageApplication.broadcast_nearby(attacker, packet)
    end)

    proc_opts = [
      divisions: divisions,
      skill_id: skill_id,
      immediate?: EquipProcDispatch.immediate?(skill_id, delivery)
    ]

    landing_hits = devote_reflected(attacker, prepared_hits)

    land = fn caster_state, reflector_now ->
      land_reflected_hits(landing_hits, caster_state, reflector_now, {source, proc_opts}, effect)
    end

    delay =
      if delivery == :unit,
        do: 0,
        else: DelayedHit.return_delay(attacker, reflector.unit_type, skill_id)

    schedule_reflected_landing(attacker, reflector, delay, land)
    prepared_hits
  end

  # Magic Rod still sees the spell before the return counts as a normal weapon hit.
  defp return_hit_info(:magic_mirror, :renewal, hit),
    do: %{hit | dmg_type: :physical, is_short: true}

  defp return_hit_info(_kind, _mode, hit), do: hit

  # A Wizard-linked caster cancels each hit a Kaite sends back with a Crystal
  # Fragment: a miss for nothing, before any of the caster's own defenses.
  defp reflected_hit(kind, damage, caster, hit_info) do
    if kind == :kaite and SoulLink.claim_fragment(unit_ref(caster)) == :cancelled,
      do: {0, Map.put(hit_info, :cancelled?, true)},
      else: {reflected_amount(kind, GameMode.mode(), damage, caster, hit_info), hit_info}
  end

  # Classic status reflections return the whole amount, unlike equipment.
  defp reflected_amount(kind, :pre_renewal, damage, _caster, _hit_info)
       when kind in [:kaite, :magic_mirror], do: damage

  defp reflected_amount(_kind, _mode, damage, caster, hit_info) do
    {caster_type, caster_id} = unit_ref(caster)

    damage
    |> DamageShared.apply_element_step(hit_info.element, caster, caster,
      attacker_modifiers: DamageShared.attacker_modifiers(caster)
    )
    |> then(&StatusInterpreter.absorb_reflected(caster_type, caster_id, &1))
    |> reduce_reflected_magic(reflected_magic_reduction(caster), hit_info.div)
  end

  # A caster holding a Devotion link its Crusader still covers deals the
  # reflected damage, even none, to itself at once, as fixed damage without
  # effects; the landing then deals nothing but still runs its effects. A link
  # that no longer holds ends, and the landing deals the damage.
  defp devote_reflected(%Combatant{unit_type: :player, unit_id: id} = caster, prepared_hits) do
    total = prepared_hits |> Enum.map(&elem(&1, 0)) |> Enum.sum()

    case Devotion.redirect_target(id) do
      {:ok, _crusader_id} ->
        deal_self_damage(caster, total)
        Enum.map(prepared_hits, &devoted_hit/1)

      :stale ->
        Devotion.teardown(id)
        prepared_hits

      :none ->
        prepared_hits
    end
  end

  defp devote_reflected(_caster, prepared_hits), do: prepared_hits

  defp devoted_hit({damage, hit_info}) when damage > 0,
    do: {0, Map.put(hit_info, :devotion_damage, damage)}

  defp devoted_hit(nothing_dealt), do: nothing_dealt

  defp deal_self_damage(caster, damage) do
    with {:ok, pid, _state, :player} <- TargetResolver.resolve(:player, caster.unit_id) do
      DamageApplication.broadcast_nearby(
        caster,
        PacketFactory.build_counter_damage_packet(caster.unit_id, caster.unit_id, damage)
      )

      self_hit = %{
        dmg_type: :misc,
        div: 0,
        walk_delay?: false,
        pre_delivery_prepared?: true,
        coma?: EquipComa.trigger?(caster, caster)
      }

      DamageApplication.apply_unit_damage(
        :player,
        pid,
        caster.unit_id,
        damage,
        self_hit,
        {:player, caster.unit_id}
      )
    end
  end

  defp schedule_reflected_landing(attacker, reflector, delay, land) do
    with {:ok, pid, caster_state, _type} <- TargetResolver.resolve(unit_ref(attacker)) do
      case delay do
        0 ->
          land.(caster_state, reflector)

        delay ->
          impact = DelayedHit.capture(reflector, attacker.position, attacker, pid)

          DelayedHit.schedule(%DelayedHit.Landing{
            at: impact.started_at + delay,
            caster: unit_ref(reflector),
            impact: impact,
            land: fn reflector_state, live_caster ->
              land.(live_caster, reflector_state.__struct__.to_combatant(reflector_state))
              reflector_state
            end
          })
      end
    end

    :ok
  end

  defp land_reflected_hits(prepared_hits, caster_state, reflector, {source, proc_opts}, effect) do
    caster = caster_state.__struct__.to_combatant(caster_state)

    prepared_hits
    |> Enum.map(fn {damage, hit_info} ->
      coma? = EquipComa.trigger?(reflector, caster)
      hit_info = Map.put(hit_info, :coma?, coma?)
      SkillLanding.note_remaining(unit_ref(caster), caster_state, damage, coma?)

      reflected_hit =
        {damage, queue_reflected_damage(caster, damage, hit_info, source, {reflector, proc_opts})}

      effect.(reflected_hit, caster_state)
    end)
    |> dispatch_reflected_procs()
  end

  defp unit_ref(%Combatant{unit_type: type, unit_id: id}), do: {type, id}

  defp unit_ref(state),
    do: {state.__struct__.get_unit_type(state), state.__struct__.get_unit_id(state)}

  # The caster's own bReduceDamageReturn cuts the reflected spell after its
  # Energy Coat; a positive amount is at least one per division, even
  # without a reduction.
  defp reflected_magic_reduction(%{unit_type: :player} = caster),
    do: Map.get(caster.equip_modifiers, :reduce_damage_return, 0)

  defp reflected_magic_reduction(_caster), do: 0

  defp reduce_reflected_magic(damage, _rate, _divisions) when damage <= 0, do: damage

  defp reduce_reflected_magic(damage, rate, divisions),
    do: max(damage - div(damage * min(100, rate), 100), divisions)

  # A reflected bolt's on-hit effect lands on the caster, sourced from the reflector.
  defp run_reflected_bolt_effect({settled, settled_info} = reflected_hit, caster, opts, reflector) do
    OnHitEffects.attack_stage(settled_info, settled)

    run_additional_effect(
      Keyword.get(opts, :additional_effect),
      reflector,
      unit_ref(caster),
      caster,
      settled,
      settled_info,
      settled_info.coma?
    )

    OnHitEffects.counter_stage(settled_info, settled)
    reflected_hit
  end

  # The reflector's side of each reflected hit, after the hit's effects.
  defp dispatch_reflected_procs(reflected_hits) do
    Enum.each(reflected_hits, fn {damage, hit_info} ->
      EquipProcDispatch.dispatch_hit(hit_info, damage)
    end)
  end

  # The reflector is the hit's attacker for equipment procs and the caster its
  # target. Returns the hit information carrying that `:proc` spec, so the
  # reflector's side is dispatched after the hit's effects; a caster that is
  # gone returns it without one.
  defp queue_reflected_damage(
         %{unit_type: :homunculus, unit_id: unit_id} = caster,
         damage,
         hit_info,
         source,
         {reflector, proc_opts}
       ) do
    case UnitRegistry.get_unit(:homunculus, unit_id) do
      {:ok, {_module, state, owner_pid}} ->
        effect =
          DamageApplication.local_damage_effect({:homunculus, unit_id}, damage, hit_info, source)

        GenServer.cast(owner_pid, effect)

        proc =
          EquipProcDispatch.spec(reflector, caster, state, magic_attack_flag(hit_info), proc_opts)

        Map.put(hit_info, :proc, proc)

      {:error, _reason} ->
        hit_info
    end
  end

  defp queue_reflected_damage(
         %{unit_type: unit_type, unit_id: unit_id} = caster,
         damage,
         hit_info,
         source,
         {reflector, proc_opts}
       ) do
    case TargetResolver.resolve(unit_type, unit_id) do
      {:ok, owner_pid, state, ^unit_type} ->
        proc =
          EquipProcDispatch.spec(reflector, caster, state, magic_attack_flag(hit_info), proc_opts)

        hit_info = Map.put(hit_info, :proc, proc)

        DamageApplication.apply_unit_damage(
          unit_type,
          owner_pid,
          unit_id,
          damage,
          hit_info,
          source
        )

        hit_info

      _gone ->
        hit_info
    end
  end

  defp deliver_magic_hit(
         {target_type, target_pid, target_id, target_state, target},
         damage,
         hit_info,
         attacker,
         opts
       ) do
    %{skill_id: skill_id, skill_level: skill_level, proc: %{immediate?: immediate?}} = hit_info
    packet_divisions = hit_info.div
    source = damage_source(attacker, target_type)
    delivery_kind = Keyword.get(opts, :delivery, :direct)

    shown_divisions =
      DamageShared.display_divisions(attacker, hit_info, damage, packet_divisions)

    packet =
      PacketFactory.build_splash_damage_packet(
        attacker.unit_id,
        target_id,
        skill_id,
        skill_level,
        damage,
        [div: shown_divisions, missed: hit_info[:magic_rod_miss?] == true] ++
          hit_display(skill_id, target, shown_divisions, opts)
      )

    broadcast_cast_packet(target_type, target, packet)

    hit_info =
      DamageApplication.record_skill_copy(
        target_type,
        target_pid,
        hit_info,
        damage,
        target_state
      )

    land =
      &land_magic_hit(
        &4,
        {target_type, target_pid, target_id},
        {packet, Keyword.get(opts, :additional_effect), immediate?},
        {&1, &2, &3}
      )

    hit =
      damage
      |> SkillLanding.connected_hit(hit_info, packet_divisions, immediate?)
      |> SkillLanding.pending(%{
        target_type: target_type,
        target_pid: target_pid,
        target: target,
        target_state: target_state,
        damage: damage,
        hit_info: hit_info,
        source: source,
        skill_id: skill_id,
        delivery: delivery_kind,
        immediate?: immediate?,
        land: land,
        attacker: attacker
      })

    push =
      maybe_apply_magic_knockback(
        Map.get(hit, :delivery, :ok),
        attacker,
        target,
        target_type,
        skill_id,
        push_result(target_state, damage, hit),
        opts
      )

    hit = SkillLanding.settle(attacker, hit, push)

    {Map.get(hit, :delivery, :ok),
     %{hit?: hit.class == :hit, damage: DamageShared.settled_total(hit_info, damage)}}
  end

  # The push's view of a hit at cast: its coma is not rolled yet, and a target
  # Devotion already took a whole immediate hit from survives it.
  defp push_result(target_state, damage, hit) do
    result = magic_result(target_state, [damage], Map.get(hit, :coma?, false))
    %{result | target_survives?: result.target_survives? or Map.get(hit, :taken) == 0}
  end

  # A unit's hit shows its number at cast; a skill unit's cell, only once the
  # hit reaches it (`land_magic_damage/8`).
  defp broadcast_cast_packet(:skill_unit, _target, _packet), do: :ok

  defp broadcast_cast_packet(target_type, target, packet) do
    {tx, ty} = target.position
    packet = DamageDisplay.finalize(packet, target_type)
    Broadcast.to_in_range(target.map_name, tx, ty, Config.view_range(), packet)
  end

  # A magic hit's landing, against both sides as they are when it lands: the
  # coma roll, the HP loss, the equipment stages and the skill's additional
  # effect.
  defp land_magic_hit(
         attacker,
         {target_type, target_pid, target_id},
         {packet, additional_effect, immediate?},
         {damage, hit_info, target_state}
       ) do
    target = target_state.__struct__.to_combatant(target_state)
    coma? = landing_coma?(hit_info, attacker, target, immediate?)

    hit_info =
      hit_info
      |> SkillLanding.refresh_proc(attacker, target, target_state)
      |> Map.put(:coma?, coma?)

    delivery =
      case land_magic_damage(
             target_type,
             target_pid,
             target_id,
             damage,
             hit_info,
             attacker,
             target,
             packet
           ) do
        # The reference's siege refusal zeroes this hit inside its damage
        # calculation: the packet already shows no damage and the cast still
        # succeeds, so the delivery is not a cast failure.
        {:error, _reason} when is_map_key(hit_info, :settlement_error) -> :ok
        other -> other
      end

    if delivery == :ok do
      SkillLanding.note_remaining({target_type, target_id}, target_state, damage, coma?)
      OnHitEffects.attack_stage(hit_info, damage)

      run_additional_effect(
        additional_effect,
        attacker,
        {target_type, target_id},
        target_state,
        damage,
        hit_info,
        coma?
      )

      OnHitEffects.counter_stage(hit_info, damage)
    end

    EquipProcDispatch.dispatch_delivered(delivery, hit_info, damage)
    {delivery, coma?}
  end

  # A skill unit's cell shows the number only once the hit reached it.
  defp land_magic_damage(:skill_unit, pid, id, damage, hit_info, attacker, target, packet) do
    with :ok <- apply_magic_damage(:skill_unit, pid, id, damage, hit_info, attacker) do
      {tx, ty} = target.position
      packet = DamageDisplay.finalize(packet, :skill_unit)
      Broadcast.to_in_range(target.map_name, tx, ty, Config.view_range(), packet)
    end
  end

  defp land_magic_damage(target_type, pid, id, damage, hit_info, attacker, _target, _packet),
    do: apply_magic_damage(target_type, pid, id, damage, hit_info, attacker)

  # An immediate hit Devotion forwarded never strikes the devotee, so only the
  # Crusader rolls coma.
  defp landing_coma?(%{devotion_rerouted?: true}, _attacker, _target, true), do: false

  defp landing_coma?(_hit_info, attacker, target, _immediate?),
    do: decide_coma(attacker, target, nil)

  # A magic hit's battle flag carries the range class its hit information took.
  defp magic_attack_flag(%{dmg_type: :physical}), do: BattleFlags.build(:weapon, :short, false)
  defp magic_attack_flag(%{is_short: true}), do: BattleFlags.build(:magic, :short, true)
  defp magic_attack_flag(_hit_info), do: BattleFlags.build(:magic, :long, true)

  defp attack_flag(attacker, target, skill_id, skill_level),
    do:
      BattleFlags.build(
        :magic,
        SkillRange.classify(attacker, target, skill_id, skill_level),
        true
      )

  defp decide_coma(attacker, target, _damages), do: EquipComa.trigger?(attacker, target)

  # A spell the target's defense turned into a miss still rolls the caster's
  # coma, when it would have landed.
  defp missed_coma(attacker, target, target_pid, target_type, opts),
    do:
      SkillLanding.land_miss(
        attacker,
        target,
        target_pid,
        opts,
        &DamageApplication.apply_missed_coma(&1, &2, target_pid, damage_source(&1, target_type))
      )

  defp damage_source(%{unit_type: unit_type, unit_id: unit_id}, :player),
    do: {unit_type, unit_id}

  defp damage_source(%{unit_type: unit_type, unit_id: unit_id}, target_type)
       when unit_type == :homunculus or target_type in [:homunculus, :skill_unit],
       do: {unit_type, unit_id}

  defp damage_source(%{unit_id: unit_id}, _target_type), do: unit_id

  defp prepare_magic_hit(:skill_unit, _target_id, damage, hit_info, _attacker, _on_settled),
    do: {:deliver, damage, hit_info}

  defp prepare_magic_hit(target_type, target_id, damage, hit_info, attacker, on_settled),
    do:
      DamageApplication.prepare_reflectable(
        target_type,
        target_id,
        damage,
        hit_info,
        attacker,
        on_settled
      )
end
