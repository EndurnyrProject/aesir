defmodule Aesir.ZoneServer.Mmo.Combat.SkillAttack do
  defmodule PreparedHit do
    @moduledoc """
    Opaque connected physical hit awaiting authoritative settlement.

    Constructed only by `SkillAttack.prepare_staged_skill_attack/3` and consumed
    only by `SkillAttack.deliver_prepared_skill_hit/1`.
    """

    use TypedStruct

    alias Aesir.ZoneServer.Mmo.Combat.Combatant
    alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
    alias Aesir.ZoneServer.Mmo.Combat.TargetResolver

    typedstruct visibility: :opaque, enforce: true do
      field :attacker, Combatant.t()
      field :target_type, TargetResolver.target_type()
      field :target, Combatant.t()
      field :skill_id, non_neg_integer()
      field :skill_level, pos_integer()
      field :damage_result, DamageCalculator.damage_result()
      field :divisions, pos_integer()
      field :element, atom()
      field :long?, boolean()
      field :coma?, boolean()
      field :knockback_options, keyword()
    end
  end

  @moduledoc """
  Physical (BF_WEAPON) and misc (BF_MISC) offensive skill paths: single-target
  skill strikes, ground-centered physical splashes, line strikes, and trap
  hits/splashes.
  """

  import Bitwise

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Critical
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.LineTargets
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Combat.SkillHitDisplay
  alias Aesir.ZoneServer.Mmo.Combat.SkillLanding
  alias Aesir.ZoneServer.Mmo.Combat.SkillRange
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.Survival
  alias Aesir.ZoneServer.Mmo.Combat.TargetedPenalty
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell, as: SkillUnitCell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombatTarget
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Resource
  alias Aesir.ZoneServer.Unit.SpatialIndex

  # Siege refusals of a target that was never eligible at cast end, so no
  # damage was calculated or paid; the rest reject after calculation.
  @cast_end_refusals [
    :siege_inactive,
    :guild_required,
    :owner_guild,
    :skill_not_allowed
  ]

  @typep damage_calculator ::
           (struct(), struct(), keyword() -> {:ok, map()} | {:error, atom()})

  # The damage-calculation context threaded down to `apply_skill_damage/7`:
  # either bare calculator options (implying `DamageCalculator.calculate_damage/3`)
  # or an explicit `{opts, calculator}` pair for skills using another formula.
  @typep calc_context :: keyword() | {keyword(), damage_calculator()}

  # One resolved attack against one target: whether it connected, its settled
  # total before Devotion forwarding, what the target itself took, the
  # client-visible division count, and its `DamageShared.hit_class/3`.
  @typep resolved_hit :: %{
           hit?: boolean(),
           damage: non_neg_integer(),
           taken: non_neg_integer(),
           divisions: non_neg_integer(),
           class: :miss | :block | :hit
         }

  @typedoc """
  A resolved skill hit as its caller sees it.

    * `hit?` - the hit's additional effects apply: it connected for a total of
      at least 1 and is neither blocked nor a delayed Devotion-forwarded hit.
    * `blocked?` - a blocking status stopped it, or Devotion forwarded it after
      the attack motion.
    * `connected?` - it reached delivery (no miss or flee).
    * `damage` - the settled total before Devotion forwarding.
    * `target_survives?`, `coma?` - the target's logical survival and coma.
    * `landed?` - prepared hits only: delivery succeeded before returning.
    * `calculated` - misc hits only: the calculated amount after divisions and
      `:max_damage`, before settlement, so a blocked hit still reports it, as does
      a capped hit lost after calculation; a suppressed hit reports 0.
  """
  @type hit_report() :: %{
          required(:hit?) => boolean(),
          required(:blocked?) => boolean(),
          required(:connected?) => boolean(),
          required(:damage) => non_neg_integer(),
          required(:target_survives?) => boolean(),
          required(:coma?) => boolean(),
          optional(:landed?) => boolean(),
          optional(:calculated) => non_neg_integer()
        }

  @doc """
  Executes a single-target offensive skill from a caster against a target.

  Reuses the melee range check and the unified damage calculator (passing the
  skill's ratio), broadcasts a ZC_NOTIFY_SKILL packet, then applies damage.

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:skill_ratio` - percent of base attack the skill deals, or `{:target, fun}`
      with `fun` a one-arity function of the struck target's `Combatant` returning
      that percent (a ratio that reads the target's stats)
    - `:skip_crit` - skip the critical roll (most skills don't crit)
    - `:critical` - opt into a critical roll before flee; a critical bypasses
      flee and forces the calculator, a failed roll prevents a second roll.
      Wins over `:skip_crit` / `:force_crit`; callers should not mix them.
    - `:critical_rate_bonus` - flat critical percentage points (default `0`)
    - `:critical_divisor` - divides the critical chance before the bonus is added
      (Soul Destroyer's 2, default `1`)
    - `:critical_max_weapon` - retain maximum weapon damage on criticals
      (default `true`); `false` keeps normal weapon variance
    - `:force_crit` - guarantee a critical, applying the crit multiplier without
      rolling (Auto Counter's counter strike); wins over `:skip_crit`
    - `:bonus_atk` - flat ATK added after the skill ratio, before defense
    - `:status_damage_rate` - percent one of a player attacker's statuses adds
      to the damage before DEF, as `DamageCalculator.calculate_damage/3`
      documents (default `0`)
    - `:post_defense_rate` - renewal only: percent the skill adds to a player's
      damage right after DEF, as `DamageCalculator.calculate_damage/3` documents
      (default `0`)
    - `:base_atk_rate` - percent of the Renewal non-mastery attack core (default `100`)
    - `:weight_atk` - flat weapon equipment ATK from item weight (default `0`)
    - `:ignore_size` - bypass weapon-size penalty for this hit (default `false`)
    - `:base_damage` - non-negative integer replacing only the unit-specific
      base attack roll; the normal ratio/modifier/defense pipeline still applies
    - `:fixed_damage` - deal exactly this value, bypassing weapon/defense/flee
    - `:hit_divisions` - the attack's signed hit divisions (default `1`): one
      hit/flee roll and one damage calculation, whose result is repeated for a
      positive count or floored to an equal split for a negative one
      (`DamageShared.normalize_damage_divisions/2`); the normalized count is
      the packet division. The caller resolves the source's runtime overrides
      (target size, weapon, spheres) before passing it.
    - `:hit_rate_bonus_pct` - relative percent bonus applied to the raw hit
      rate, before its clamp, for this attack's hit/flee roll only (e.g. a
      skill's own `+5%` per level accuracy bonus), not a flat addition to the
      `hit` stat (default `0`, see `HitCalculations.calculate_hit_rate/2`)
    - `:hit_rate_bonus_flat` - flat percentage points added to the hit rate
      after the clamp and the relative bonuses (Rapid Smiting's +20)
      (default `0`)
    - `:raw_hit_rate_bonus` - flat percentage points the skill adds to the raw
      hit rate, before the clamp (Back Stab's renewal +level) (default `0`)
    - `:element` - forces the attack element for this hit, overriding the
      weapon element (e.g. Envenom's poison, Sand Attack's earth)
    - `:mastery_atk_bonus` - renewal only: the skill's own mastery ATK for a
      player, added with the masteries before the skill ratio and never
      element-scaled (Throw Shuriken's Shuriken Training ATK) (default `0`)
    - `:post_element_atk` - pre-renewal only: `{atk, element}`, the skill's own
      flat ATK added after the attribute step, then one more `element` step on
      the whole running damage, negatives allowed; it also applies to a fled
      attack (Throw Shuriken, Throw Kunai) (default none)
    - `:late_atk_bonus` - a player's own flat ATK for the skill, added after
      the attribute step and its 0 cap: in pre-renewal with Weapon Research and
      Hilt Binding, before the attacker's cards; in renewal after the critical
      bonus. A fled attack takes it too (default `0`)
    - `:dmg_type` - the damage kind the delivered hit carries to every flag
      consumer (absorbing and blocking statuses, procs, on-hit and vanish
      effects, reflection, kill classification): `:physical` (default) or
      `:misc` for a hit calculated as a weapon attack but flagged as misc (a
      monster's Spiral Pierce). The calculation itself is unchanged.
    - `:skip_range` - skip only the distance check (which gates on the caster's
      *weapon* attack range) for a cast whose skill range the interpreter
      already validated; map, life, and enemy-relation checks still run
      (default `false`)
    - `:report_hit` - when `true`, returns the `t:hit_report/0` (default `false`)
    - `:notify_on_survive` - a `{pid, module, payload}` notice for a connected
      hit (`hit?`): once the hit settled and left the target alive, the
      target's own damage handler sends it to `pid` (the attacker's session),
      which runs `module.deferred(payload, attacker)`; the notice reads the
      target's actual outcome rather than its pre-hit snapshot, and a skill
      unit, which holds no statuses, never sends it (default none)
    - `:notify_on_landing` - a `{pid, module, payload}` notice sent to `pid` when
      a connected hit (`hit?`) lands, whether or not the target survives it,
      for an effect of the hit on its attacker (default none)
    - `:notify_on_block` - also attach `:notify_on_survive` to a hit a blocking
      status stopped (or Devotion took after the attack motion), whose effects
      still apply (default `false`)
    - `:ignore_flee` - when `true`, skips the hit/flee roll while retaining
      validation, damage preparation, and delivery, so the strike
      always connects (e.g. Occult Impaction, Asura Strike) (default `false`)
    - `:fled` - when `true`, the caller already rolled this attack's hit and the
      target fled it (an attack replacement): the roll is skipped, the damage a
      fled attack still deals lands as a hit, and a fled attack that deals
      nothing reports `hit?: false` without miss feedback, which the caller owns
      (default `false`)
    - `:simple_defense` - when `true`, the target's DEF is dropped as a flat
      hard+soft subtraction instead of the renewal DEF curve (e.g. Asura
      Strike) (default `false`)
    - `:ignore_defense` - when `true`, the target's DEF is skipped entirely
      (classic Asura Strike) (default `false`)
    - `:skip_status_atk` - when `true`, the attacker's flat status ATK bonuses
      are not applied to this hit; the ATK percent and the generic damage
      multiplier still are.
      Only honoured by the ordinary pipeline, i.e. together with `:base_damage`
      (Sacrifice, whose base is a share of max HP) (default `false`)
    - `:base_distance` - native knockback cells (default `0`)
    - `:origin` - native/equipment knockback origin; `nil` uses the attacker's
      position (default `nil`)
    - `:native_enabled` - whether native distance participates (default `true`)
    - `:native_target_types` - target types eligible for native distance
      (default all target types)
    - `:native_requires_survival` - require the logical target to survive before
      native distance participates (default `false`)

      Native restrictions gate only `:base_distance`; equipment distance for the
      named landed skill participates independently.
    - `:equipment_blow` - `false` drops the equipment knockback distance too,
      for a hit that carries no knockback at all (default `true`)
    - `:knockback_direction` - a fixed 0..7 direction every pushed target moves
      toward, instead of away from `:origin` (default `nil`)
    - `:delivery` - how the hit reached the target (`t:Targeting.delivery/0`,
      default `:direct`); a recipient refused by
      `Targeting.validate_delivery/4` is neither calculated nor struck
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)

  A hit the caster's own Gravitation Field suppresses
  (`StatusInterpreter.can_deal_skill_damage?/4`) is not calculated either: it
  reports `hit?: false` with no packet, rider, knockback or proc, and the
  caller's costs stay spent.

  ## Returns
    - :ok if the skill was dispatched (regardless of whether any hit
      connected), when `:report_hit` is not set
    - `{:ok, hit_report()}` when `:report_hit` is `true`
    - {:error, reason} if the target was invalid, friendly, dead, or out of range
  """
  @spec execute_skill_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_skill_attack(caster_state, target_id, opts) do
    execute_single_target_attack(caster_state, target_id, opts, calculator(opts))
  end

  defp calculator(opts) do
    cond do
      Keyword.get(opts, :ignore_defense, false) ->
        &DamageCalculator.calculate_damage_ignoring_defense/3

      Keyword.get(opts, :simple_defense, false) ->
        &DamageCalculator.calculate_damage_simple_defense/3

      true ->
        &DamageCalculator.calculate_damage/3
    end
  end

  @doc """
  Executes a physical hit owned by a supported player field.

  This restricted entry preserves the ordinary validation, calculation, hooks,
  and settlement path while replacing only enemy authorization with the exact
  source group's field authorization. The supplied skill id and level must
  match the authoritative group. The field is the hit's actual source, so
  `:delivery` defaults to `:unit`.
  """
  @spec execute_field_skill_attack(struct(), Ref.t(), Group.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_field_skill_attack(caster_state, target_ref, %Group{} = group, opts) do
    calculator = calculator(opts)

    with :ok <- validate_field_skill_opts(group, opts) do
      execute_single_target_attack(
        caster_state,
        target_ref,
        Keyword.put_new(opts, :delivery, :unit),
        calculator,
        &Targeting.validate_field_target(group, &1, &2)
      )
    end
  end

  @doc """
  Executes Sonic Blow through `execute_skill_attack/3`.

  When `:accelerated` is true, the attack also takes the `:acceleration` options
  (by default the renewal Sonic Acceleration bonus: 90% of the hit rate left
  after the target's flee and 90% of the damage after DEF).
  """
  @spec execute_sonic_blow_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_sonic_blow_attack(caster_state, target_id, opts) do
    {accelerated?, opts} = Keyword.pop(opts, :accelerated, false)

    {acceleration, opts} =
      Keyword.pop(opts, :acceleration, hit_rate_bonus_pct: 90, post_defense_rate: 90)

    opts = if accelerated?, do: opts ++ acceleration, else: opts
    execute_skill_attack(caster_state, target_id, opts)
  end

  @doc """
  Executes Stave Crasher through the ordinary single-target weapon path.

  The caster's MATK band is rolled once, half-open, before validation, and that
  roll reaches `DamageCalculator.calculate_stave_crasher_damage/3`. Every other
  option, gate and delivery step is `execute_skill_attack/3`'s.
  """
  @spec execute_stave_crasher_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_stave_crasher_attack(caster_state, target_id, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    matk = DamageInputs.roll_matk(attacker.combat_stats)

    calculator = fn attacker, defender, calc_opts ->
      DamageCalculator.calculate_stave_crasher_damage(
        attacker,
        defender,
        Keyword.put(calc_opts, :matk, matk)
      )
    end

    execute_single_target_attack(caster_state, target_id, opts, calculator)
  end

  @doc """
  Executes the forced-hit, no-attacker-card physical path used by Venom Knife.

  This narrow entry forces neutral damage. Every ordinary damage-delivery hook
  stays active; a skill whose definition sets `ignore_auto_guard` is exempt
  from Guard alone.
  """
  @spec execute_forced_no_card_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_forced_no_card_attack(caster_state, target_id, opts) do
    opts = Keyword.merge(opts, ignore_flee: true, element: :neutral)

    execute_single_target_attack(
      caster_state,
      target_id,
      opts,
      &DamageCalculator.calculate_damage_ignoring_attacker_cards/3
    )
  end

  @doc """
  Prepares one connected physical skill hit without delivering it.

  This dedicated seam performs target validation, one hit/flee decision, and the
  ordinary raw physical damage calculation. Miss feedback is broadcast
  immediately. A connected hit is returned as an opaque descriptor; no
  pre-delivery status hook, damage packet, target damage, or on-hit effect runs
  until `deliver_prepared_skill_hit/1` is called. Combined knockback options from
  `execute_skill_attack/3` are retained until that delivery completes.

  A hit the caster's own Gravitation Field suppresses returns `{:ok, :suppressed}`
  before any roll; `deliver_prepared_skill_hit/1` accepts it and does nothing.
  """
  @spec prepare_staged_skill_attack(struct(), integer() | Ref.t(), keyword()) ::
          {:ok, :miss | :suppressed | PreparedHit.t()} | {:error, atom()}
  def prepare_staged_skill_attack(caster_state, target_id, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    hit_rate_bonus_pct = Keyword.get(opts, :hit_rate_bonus_pct, 0)

    calc_opts = physical_skill_calc_opts(caster_state, opts)
    validator_opts = physical_skill_validator_opts(opts)

    with {:ok, _target_pid, target_state, target_type} <- TargetResolver.resolve(target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- AttackValidator.validate(attacker, target, validator_opts),
         :ok <- Targeting.validate_enemy(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id) do
      Origin.mark_skill_attack()

      prepare_staged_skill_hit(
        {attacker, target_type, target},
        skill_id,
        skill_level,
        calc_opts,
        %{
          hit_divisions: Keyword.get(opts, :hit_divisions, 1),
          hit_rate_bonus_pct: hit_rate_bonus_pct,
          hit_rate_bonus_flat: Keyword.get(opts, :hit_rate_bonus_flat, 0),
          raw_hit_rate_bonus: Keyword.get(opts, :raw_hit_rate_bonus, 0),
          ignore_flee: Keyword.get(opts, :ignore_flee, false),
          knockback_options: knockback_options(opts)
        }
      )
    else
      :suppressed -> {:ok, :suppressed}
      error -> error
    end
  end

  @doc """
  Delivers one opaque hit returned by `prepare_staged_skill_attack/3`.

  The hit was calculated when it was prepared, so it is not gated again: a
  caster whose Gravitation Field started since still lands it. A `:suppressed`
  preparation delivers nothing, nor does one whose target is gone.

  With `report_hit: true` returns `{:ok, t:hit_report/0}`. A scheduled hit
  reports its class at cast but only an already delivered hit sets `landed?`.
  `:delayed_counter` updates a Homunculus's owning session when a scheduled
  hit lands, even if the target dies.
  """
  @spec deliver_prepared_skill_hit(PreparedHit.t() | :suppressed, keyword()) ::
          :ok | {:ok, hit_report()}
  def deliver_prepared_skill_hit(prepared, opts \\ [])

  def deliver_prepared_skill_hit(:suppressed, opts),
    do: suppressed_result(Keyword.get(opts, :report_hit, false))

  def deliver_prepared_skill_hit(%PreparedHit{} = prepared, opts) do
    %PreparedHit{
      attacker: prepared_attacker,
      target_type: target_type,
      target: prepared_target,
      skill_id: skill_id,
      skill_level: skill_level,
      damage_result: damage_result,
      divisions: divisions,
      element: element,
      long?: long?,
      coma?: coma?,
      knockback_options: knockback_options
    } = prepared

    delivery =
      with {:ok, target_pid, target_state, ^target_type} <-
             TargetResolver.resolve({target_type, prepared_target.unit_id}),
           :ok <- TargetResolver.ensure_targetable(target_state, target_type),
           target <- target_state.__struct__.to_combatant(target_state),
           {:ok, _attacker_pid, attacker_state, attacker_type} <-
             TargetResolver.resolve({prepared_attacker.unit_type, prepared_attacker.unit_id}),
           ^attacker_type <- prepared_attacker.unit_type,
           attacker <- attacker_state.__struct__.to_combatant(attacker_state),
           :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}) do
        hit =
          deliver_calculated_skill_hit(
            attacker,
            {target_type, target_pid, target},
            skill_id,
            skill_level,
            damage_result,
            %{
              divisions: divisions,
              element: element,
              long?: long?,
              coma?: coma?,
              target_state: target_state,
              delivery: :direct
            }
          )

        result = logical_skill_result(hit, target_state, coma?)

        push =
          maybe_apply_skill_knockback(attacker, target, skill_id, hit, result, knockback_options)

        hit = SkillLanding.settle(attacker, hit, push, opts[:delayed_counter])
        {:delivered, hit, result}
      end

    prepared_delivery_result(delivery, Keyword.get(opts, :report_hit, false))
  end

  defp prepared_delivery_result({:delivered, hit, result}, true),
    do: {:ok, Map.put(hit_report(hit, result), :landed?, match?(%{delivery: :ok}, hit))}

  defp prepared_delivery_result(_undelivered, true), do: suppressed_result(true)
  defp prepared_delivery_result(_delivery, false), do: :ok

  @doc """
  Executes Acid Terror through the weapon-damage path with its own defense.

  All ordinary skill-attack validation, hit delivery, and on-hit handling remain
  active. Renewal omits only the status-DEF term; classic ignores DEF and takes
  the target's soft DEF off the base attack before the skill ratio.
  """
  @spec execute_acid_terror_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok
          | {:ok, hit_report()}
          | {:error, atom()}
  def execute_acid_terror_attack(caster_state, target_id, opts) do
    execute_single_target_attack(caster_state, target_id, opts, acid_terror_calculator())
  end

  defp acid_terror_calculator do
    case GameMode.mode() do
      :renewal -> &DamageCalculator.calculate_damage_ignoring_status_def/3
      :pre_renewal -> &DamageCalculator.calculate_damage_soft_defense_only/3
    end
  end

  defp execute_single_target_attack(
         caster_state,
         target_id,
         opts,
         damage_calculator
       ) do
    execute_single_target_attack(
      caster_state,
      target_id,
      opts,
      damage_calculator,
      &validate_physical_skill_target/2
    )
  end

  # Which skill units an attack may reach is decided where its targets are
  # chosen (cast-end checks, splash selection); a struck cell only answers to
  # its placer's combat permissions.
  defp validate_physical_skill_target(attacker, %{unit_type: :skill_unit} = target),
    do: skill_unit_target(attacker, target)

  defp validate_physical_skill_target(attacker, target),
    do: Targeting.validate_enemy(attacker, target)

  defp execute_single_target_attack(
         caster_state,
         target_id,
         opts,
         damage_calculator,
         authorize_target
       ) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    report_hit? = Keyword.get(opts, :report_hit, false)
    hit_rate_bonus_pct = Keyword.get(opts, :hit_rate_bonus_pct, 0)

    calc_opts = physical_skill_calc_opts(caster_state, opts)
    validator_opts = physical_skill_validator_opts(opts)

    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_id),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- AttackValidator.validate(attacker, target, validator_opts),
         :ok <- authorize_target.(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <-
           Targeting.validate_delivery(
             attacker,
             target,
             skill_id,
             Keyword.get(opts, :delivery, :direct)
           ),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id) do
      mark_skill_attack(Keyword.get(opts, :delivery, :direct))
      calc_opts = Keyword.replace_lazy(calc_opts, :skill_ratio, &target_term(&1, target))

      hit_opts = %{
        hit_divisions: Keyword.get(opts, :hit_divisions, 1),
        hit_rate_bonus_pct: hit_rate_bonus_pct,
        hit_rate_bonus_flat: Keyword.get(opts, :hit_rate_bonus_flat, 0),
        raw_hit_rate_bonus: Keyword.get(opts, :raw_hit_rate_bonus, 0),
        ignore_flee: Keyword.get(opts, :ignore_flee, false),
        fled: Keyword.get(opts, :fled, false),
        target_state: target_state,
        delivery: Keyword.get(opts, :delivery, :direct),
        display: display_overrides(opts),
        dmg_type: Keyword.get(opts, :dmg_type, :physical),
        notify_on_survive: Keyword.get(opts, :notify_on_survive),
        notify_on_block: Keyword.get(opts, :notify_on_block, false),
        notify_on_landing: Keyword.get(opts, :notify_on_landing)
      }

      {hit, coma?} =
        apply_skill_damage(
          attacker,
          {target_type, target_pid, target},
          skill_id,
          skill_level,
          {calc_opts, damage_calculator},
          hit_opts
        )

      result = logical_skill_result(hit, target_state, coma?)

      push =
        maybe_apply_skill_knockback(
          attacker,
          target,
          skill_id,
          hit,
          result,
          knockback_options(opts)
        )

      hit = SkillLanding.settle(attacker, hit, push)

      case {opts[:observer], push} do
        {{_, _}, {:error, _} = error} -> error
        _ when report_hit? -> {:ok, hit_report(hit, result)}
        _ -> :ok
      end
    else
      :suppressed ->
        if opts[:observer], do: {:error, :suppressed}, else: suppressed_result(report_hit?)

      error ->
        error
    end
  end

  # A suppressed hit never reached the target, which therefore survives it.
  defp suppressed_result(false), do: :ok

  defp suppressed_result(true),
    do:
      {:ok,
       %{
         hit?: false,
         blocked?: false,
         connected?: false,
         damage: 0,
         target_survives?: true,
         coma?: false
       }}

  @doc """
  Executes a self/ground-centered splash skill against every offensive target in
  `radius` cells of `{x, y}`.

  Selects targets via `SplashTargets.select/4`, then runs each through the
  shared single-target damage path **without** the per-target attack-range
  gate — the radius already bounds the hit set. Each target rolls its own
  hit/flee check. Returns the ids of the targets the hit's additional effects
  apply to (`t:hit_report/0`'s `hit?`), for the skill's own riders.

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:skill_ratio` - percent of base attack the skill deals, or a one-arity
      function of the target's Chebyshev distance from `{x, y}` returning that
      percent, for a skill whose ratio falls off with distance (Magnum Break's
      inner and outer rings)
    - `:element` - optional attack-element override
    - `:critical`, `:critical_rate_bonus`, `:critical_max_weapon` - critical
      pre-roll options documented by `execute_skill_attack/3`
    - `:skip_crit` - skip the critical roll
    - `:hit_rate_bonus_pct` - relative percent bonus applied to each target's
      already-clamped hit rate, as documented by `execute_skill_attack/3`
      (default `0`)
    - `:hit_divisions` - each target's signed hit divisions, resolved as one
      logical attack per target (default `1`, see `execute_skill_attack/3`)
    - `:typed_results` - returns `{unit_type, unit_id}` refs instead of bare ids
      from the same execution (default `false`)
    - `:target_skill_units` - additionally admits targetable enemy trap cells
      reached by the splash (default `false`)
    - `:hits_ice_wall` - admits Ice Wall cells as enemies of any caster, for a
      search that reaches skill units (default `false`)
    - `:shoot_range_los` - skip targets behind a wall from the splash center
    - `:area_los` - skip targets behind a wall from the middle of the splash
      square clipped to the map, for a search over an area rather than a range
    - `:split` - divides each target's base damage, before the skill ratio, by
      the enemy characters counted around `center` (`SplashTargets.count_enemies/4`,
      at least 1) (default `false`)
    - `:delivery` - how the splash reached each target (default `:direct`, see
      `execute_skill_attack/3`)
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:notify_on_survive` - a `{pid, module, payload}` notice, sent for each
      target as `execute_skill_attack/3` documents with `{payload, target_ref}`
      as its payload
    - `:base_distance`, `:origin`, `:native_enabled`, `:native_target_types`, and
      `:native_requires_survival` - combined knockback options documented by
      `execute_skill_attack/3`
  """
  @spec execute_splash_attack(struct(), {integer(), integer()}, non_neg_integer(), keyword()) ::
          [integer() | Ref.t()]
  def execute_splash_attack(caster_state, center, radius, opts) do
    execute_splash_with(
      caster_state,
      center,
      radius,
      opts,
      &DamageCalculator.calculate_damage/3
    )
  end

  @doc """
  Executes a physical splash owned by a supported player field.

  Selection and delivery both validate the exact source group. Connected
  targets are always returned as typed references for field follow-up effects.
  The field is the hits' actual source, so `:delivery` defaults to `:unit`.
  """
  @spec execute_field_splash_attack(
          struct(),
          {integer(), integer()},
          non_neg_integer(),
          Group.t(),
          keyword()
        ) :: [Ref.t()]
  def execute_field_splash_attack(caster_state, center, radius, %Group{} = group, opts) do
    case validate_field_skill_opts(group, opts) do
      :ok ->
        attacker = caster_state.__struct__.to_combatant(caster_state)
        {skill_id, skill_level, calc_opts} = multi_target_opts(opts)

        group
        |> SplashTargets.select_field(
          center,
          radius,
          attacker,
          Keyword.take(opts, [:shoot_range_los])
        )
        |> hit_targets(
          attacker,
          skill_id,
          skill_level,
          calc_opts,
          %{
            ignore_flee?: Keyword.get(opts, :ignore_flee, false),
            typed_results?: true,
            knockback_options: knockback_options(opts),
            hit_rate_bonus_pct: Keyword.get(opts, :hit_rate_bonus_pct, 0),
            hit_rate_bonus_flat: Keyword.get(opts, :hit_rate_bonus_flat, 0),
            raw_hit_rate_bonus: Keyword.get(opts, :raw_hit_rate_bonus, 0),
            hit_divisions: Keyword.get(opts, :hit_divisions, 1),
            delivery: Keyword.get(opts, :delivery, :unit),
            display: display_overrides(opts),
            notify_on_survive: Keyword.get(opts, :notify_on_survive)
          },
          &Targeting.validate_field_target(group, &1, &2)
        )

      {:error, _reason} ->
        []
    end
  end

  @doc """
  Executes a forced-hit physical splash while omitting attacker cardfix only.

  This is the restricted delivery path for Venom Splasher. It preserves every
  damage-delivery hook, including Auto Guard.
  """
  @spec execute_forced_no_card_splash(
          struct(),
          {integer(), integer()},
          non_neg_integer(),
          keyword()
        ) :: [integer() | Ref.t()]
  def execute_forced_no_card_splash(caster_state, center, radius, opts) do
    execute_splash_with(
      caster_state,
      center,
      radius,
      Keyword.put(opts, :ignore_flee, true),
      &DamageCalculator.calculate_damage_ignoring_attacker_cards/3
    )
  end

  defp execute_splash_with(caster_state, center, radius, opts, damage_calculator) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    {skill_id, skill_level, calc_opts} = multi_target_opts(opts)

    calc_opts =
      split_divisor(calc_opts, attacker, center, radius, Keyword.get(opts, :split, false))

    result_opts = %{
      ignore_flee?: Keyword.get(opts, :ignore_flee, false),
      typed_results?: Keyword.get(opts, :typed_results, false),
      knockback_options: knockback_options(opts),
      hit_rate_bonus_pct: Keyword.get(opts, :hit_rate_bonus_pct, 0),
      hit_rate_bonus_flat: Keyword.get(opts, :hit_rate_bonus_flat, 0),
      raw_hit_rate_bonus: Keyword.get(opts, :raw_hit_rate_bonus, 0),
      hit_divisions: Keyword.get(opts, :hit_divisions, 1),
      splash_center: center,
      delivery: Keyword.get(opts, :delivery, :direct),
      display: display_overrides(opts),
      notify_on_survive: Keyword.get(opts, :notify_on_survive)
    }

    selection_opts =
      Keyword.take(opts, [:target_skill_units, :hits_ice_wall, :shoot_range_los, :area_los])

    attacker.map_name
    |> SplashTargets.select(center, radius, attacker, false, selection_opts)
    |> hit_targets(
      attacker,
      skill_id,
      skill_level,
      {calc_opts, damage_calculator},
      result_opts
    )
  end

  @doc """
  Executes a line skill against the primary target plus every offensive
  target standing on the straight line of cells between the caster and it
  (inclusive of the target's own cell).

  Selects targets via `LineTargets.select/5`, then runs each through the
  shared single-target damage path **without** the per-target attack-range
  gate - the line already bounds the hit set. Each target rolls its own
  hit/flee check independently and resolves combined skill knockback once.
  Returns the ids of the targets it dealt damage to (the total before Devotion
  forwarding).

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:skill_ratio` - percent of base attack the skill deals
    - `:skip_crit` - skip the critical roll
    - `:critical`, `:critical_rate_bonus`, `:critical_max_weapon` - critical
      pre-roll options documented by `execute_skill_attack/3`
    - `:length` / `:width` - use an eight-direction lane with the supplied
      length and half-width, starting `:offset` rows out (default 0), hitting
      only targets in the caster's line of sight; without both, use the
      Bresenham line
    - `:target_skill_units` - a monster caster's lane also reaches enemy traps,
      as `LineTargets.select/5` documents (default `false`)
    - `:hits_ice_wall` - a monster caster's lane also reaches Ice Wall cells,
      as `LineTargets.select/5` documents (default `false`)
    - `:hit_divisions` - each target's signed hit divisions (default `1`)
    - `:delivery` - `:direct` (default), `:splash` or `:area`: how the line
      reached each target, as the same-named `t:Targeting.delivery/0` whose
      primary is the line's own target
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:notify_on_survive` - a per-target survival notice, as
      `execute_splash_attack/4` documents
    - `:base_distance`, `:origin`, `:native_enabled`, `:native_target_types`, and
      `:native_requires_survival` - combined knockback options documented by
      `execute_skill_attack/3`
  """
  @spec execute_line_attack(struct(), integer() | Ref.t(), keyword()) :: [integer()]
  def execute_line_attack(caster_state, target_id, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    {skill_id, skill_level, calc_opts} = multi_target_opts(opts)

    case TargetResolver.resolve_target_position(target_id) do
      {:ok, target_type, {tx, ty, _map_name}} ->
        {sx, sy} = attacker.position
        primary = line_primary(target_type, target_id)

        attacker.map_name
        |> LineTargets.select(
          {sx, sy},
          {tx, ty},
          attacker,
          Keyword.take(opts, [:length, :width, :offset, :target_skill_units, :hits_ice_wall])
        )
        |> hit_targets(attacker, skill_id, skill_level, calc_opts, %{
          ignore_flee?: false,
          typed_results?: false,
          results: :damaged,
          knockback_options: knockback_options(opts),
          hit_rate_bonus_pct: Keyword.get(opts, :hit_rate_bonus_pct, 0),
          hit_rate_bonus_flat: Keyword.get(opts, :hit_rate_bonus_flat, 0),
          raw_hit_rate_bonus: Keyword.get(opts, :raw_hit_rate_bonus, 0),
          hit_divisions: Keyword.get(opts, :hit_divisions, 1),
          delivery: line_delivery(Keyword.get(opts, :delivery, :direct), primary),
          display: display_overrides(opts),
          notify_on_survive: Keyword.get(opts, :notify_on_survive)
        })

      {:error, _reason} ->
        []
    end
  end

  defp line_primary(_target_type, {_unit_type, _unit_id} = ref), do: ref
  defp line_primary(target_type, target_id), do: {target_type, target_id}

  defp line_delivery(:direct, _primary), do: :direct
  defp line_delivery(kind, primary) when kind in [:splash, :area], do: {kind, primary}

  defp display_overrides(opts), do: SkillHitDisplay.overrides(opts)

  # Resolves the shield damage base for a `damage_base: :shield` skill: the worn
  # shield contributes `4×refine + weight/10` on top of the caster's stat batk,
  # replacing the weapon ATK. Player-only — a mob caster carries no shield and
  # falls through to its plain weapon/batk base. A player with no shield equipped
  # (guarded against by the skill's cast validation) likewise falls through.
  defp shield_base_opts(%{inventory: inventory, stats: stats}, opts) do
    if Keyword.get(opts, :damage_base) == :shield do
      inventory = Map.values(inventory)

      case PlayerStats.shield_stats(stats.equipment, inventory) do
        {weight, refine} -> [shield_base: 4 * refine + div(weight, 10)]
        nil -> []
      end
    else
      []
    end
  end

  defp shield_base_opts(_caster_state, _opts), do: []

  defp physical_skill_calc_opts(caster_state, opts) do
    Keyword.take(opts, [
      :skill_ratio,
      :skip_crit,
      :force_crit,
      :critical,
      :critical_rate_bonus,
      :critical_divisor,
      :critical_max_weapon,
      :bonus_atk,
      :envenom_atk,
      :mastery_atk_bonus,
      :post_element_atk,
      :late_atk_bonus,
      :status_damage_rate,
      :post_defense_rate,
      :base_atk_rate,
      :weight_atk,
      :ignore_size,
      :refine_atk,
      :base_damage,
      :fixed_damage,
      :element,
      :skill_id,
      :skip_status_atk,
      :spirit_spheres,
      :misc_part
    ]) ++ shield_base_opts(caster_state, opts)
  end

  # The cast-end walk-path refusal is the interpreter's (it applies to every
  # damage cast, not only to a ranged weapon).
  defp physical_skill_validator_opts(opts), do: Keyword.take(opts, [:skip_range])

  defp split_divisor(calc_opts, attacker, center, radius, true) do
    count = SplashTargets.count_enemies(attacker.map_name, center, radius, attacker)
    Keyword.put(calc_opts, :splash_divisor, max(1, count))
  end

  defp split_divisor(calc_opts, _attacker, _center, _radius, false), do: calc_opts

  defp multi_target_opts(opts) do
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)

    calc_opts =
      Keyword.take(opts, [
        :skill_ratio,
        :skip_crit,
        :force_crit,
        :critical,
        :critical_rate_bonus,
        :critical_divisor,
        :critical_max_weapon,
        :skill_id,
        :element,
        :late_atk_bonus
      ])

    {skill_id, skill_level, calc_opts}
  end

  defp validate_field_skill_opts(%Group{skill_id: skill_id, level: level}, opts) do
    case {Keyword.fetch(opts, :skill_id), Keyword.fetch(opts, :skill_level)} do
      {{:ok, ^skill_id}, {:ok, ^level}} -> :ok
      _mismatch -> {:error, :field_skill_mismatch}
    end
  end

  defp hit_targets(
         targets,
         attacker,
         skill_id,
         skill_level,
         calc_opts,
         result_opts,
         authorize_target \\ fn _attacker, _target -> :ok end
       ) do
    Enum.flat_map(targets, fn {_unit_type, _target_id} = target_ref ->
      apply_splash_hit(
        attacker,
        target_ref,
        skill_id,
        skill_level,
        calc_opts,
        result_opts,
        authorize_target
      )
    end)
  end

  defp apply_splash_hit(
         attacker,
         target_ref,
         skill_id,
         skill_level,
         calc_opts,
         %{
           ignore_flee?: ignore_flee?,
           typed_results?: typed_results?,
           knockback_options: knockback_options,
           hit_rate_bonus_pct: hit_rate_bonus_pct
         } = result_opts,
         authorize_target
       ) do
    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         target <- target_state.__struct__.to_combatant(target_state),
         :ok <- authorize_target.(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <-
           Targeting.validate_delivery(
             attacker,
             target,
             skill_id,
             Map.get(result_opts, :delivery, :direct)
           ),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id) do
      mark_skill_attack(Map.get(result_opts, :delivery, :direct))

      hit_opts = %{
        hit_divisions: Map.get(result_opts, :hit_divisions, 1),
        hit_rate_bonus_pct: hit_rate_bonus_pct,
        hit_rate_bonus_flat: Map.get(result_opts, :hit_rate_bonus_flat, 0),
        raw_hit_rate_bonus: Map.get(result_opts, :raw_hit_rate_bonus, 0),
        ignore_flee: ignore_flee?,
        target_state: target_state,
        delivery: Map.get(result_opts, :delivery, :direct),
        display: Map.get(result_opts, :display, []),
        notify_on_survive: target_notice(Map.get(result_opts, :notify_on_survive), target_ref)
      }

      calc_opts = resolve_distance_ratio(calc_opts, result_opts, target_state)

      {hit, coma?} =
        apply_skill_damage(
          attacker,
          {target_type, target_pid, target},
          skill_id,
          skill_level,
          calc_opts,
          hit_opts
        )

      result = logical_skill_result(hit, target_state, coma?)

      push =
        maybe_apply_skill_knockback(attacker, target, skill_id, hit, result, knockback_options)

      attacker
      |> SkillLanding.settle(hit, push)
      |> listed?(Map.get(result_opts, :results, :hit))
      |> connected_target_result(target_ref, typed_results?)
    else
      _ -> []
    end
  end

  # A splash skill whose per-level ratio depends on how far the victim stands
  # from the centre (Magnum Break's inner and outer rings) passes `:skill_ratio`
  # as a one-arity function of that Chebyshev distance. Every other caller
  # passes a plain percent, which falls through untouched.
  defp resolve_distance_ratio({opts, calculator}, result_opts, target_state) do
    with {cx, cy} <- Map.get(result_opts, :splash_center),
         ratio_fun when is_function(ratio_fun, 1) <- Keyword.get(opts, :skill_ratio) do
      distance = Geometry.chebyshev_distance(cx, cy, target_state.x, target_state.y)
      {Keyword.put(opts, :skill_ratio, ratio_fun.(distance)), calculator}
    else
      _not_distance_keyed -> {opts, calculator}
    end
  end

  defp resolve_distance_ratio(calc_opts, _result_opts, _target_state), do: calc_opts

  # A skill whose ratio or misc base reads the struck target's own state passes
  # `{:target, fun}`; it is resolved once the target's combatant is built, so
  # the calculation and the term read the same snapshot.
  defp target_term({:target, fun}, target) when is_function(fun, 1), do: fun.(target)

  defp target_term(value, _target), do: value

  # A multi-target attack's survival notice names the target it rides on.
  defp target_notice({pid, module, payload}, target_ref), do: {pid, module, {payload, target_ref}}
  defp target_notice(nil, _target_ref), do: nil

  # A splash lists the targets its additional effects apply to; a line lists
  # those it dealt damage to (the reference sums each target's dealt damage).
  defp listed?(hit, :hit), do: hit.class == :hit
  defp listed?(hit, :damaged), do: hit.damage > 0

  defp connected_target_result(false, _target_ref, _typed_results?), do: []
  defp connected_target_result(true, target_ref, true), do: [target_ref]
  defp connected_target_result(true, target_ref, false), do: [elem(target_ref, 1)]

  @doc """
  Executes a single-target BF_MISC skill (trap) from a caster against a target.

  Routes the caller-supplied `:base_damage` through `MiscDamageCalculator`
  (the target's cards, the skill rates and the element step; no DEF or MDEF), broadcasts a `ZC_NOTIFY_SKILL`
  packet, then applies the misc damage. Unlike the magic path there is no
  caster-target range check: a trap fires on contact regardless of where its
  owner stands. Hostility (owner/ally exclusion) is decided by the trap's
  `on_touch` before this is called.

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:base_damage` - the skill's per-level base damage (required), or `{:target,
      fun}` with `fun` a one-arity function of the struck target's `Combatant`
    - `:element` - the skill's attack element (default `:neutral`)
    - `:hit_divisions` - signed divisions of the one calculated hit (default `1`);
      the packet shows the normalized count
    - `:weapon_flag` - the hit also counts as a weapon attack (Throw Stone), for
      every check that reads its battle flag (default `false`)
    - `:bypass_reductions` - deliver without magic reduction or absorbing
      statuses (pre-renewal Gravitation Field, Gloria Domini) (default `false`)
    - `:report_hit` - return settled damage and logical target survival (default `false`),
      without waiting for the target's asynchronous HP mutation
    - `:notify_on_survive` - as `execute_skill_attack/3` documents
    - `:max_damage` - caps the calculated hit after its divisions, before
      settlement (Throw Zeny's thrown zeny) (default no cap). The capped amount
      is owed once calculated: with `:report_hit`, a hit lost afterwards (an
      unapproved guild on an Emperium, an expired skill unit) reports
      `hit?: false` and `damage: 0` with its `calculated` instead of the error.
      A siege refusal of a target ineligible at cast end stays an error
    - `:delivery` - how the hit reached the target (default `:direct`, see
      `execute_skill_attack/3`)
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:same_map` - refuse the hit with `{:error, :different_map}` when the
      target snapshot it would strike, or the target's placement, is not on the
      caster's map, and with `{:error, :target_not_found}` when the target is no
      longer placed on any map (a warp detached it) (default `false`: a trap
      fires wherever its owner stands)
    - `:fix_damage` - deal it as a straight fixed hit, at once (default
      `false`): the target takes the base amount without card, skill-rate,
      element, absorption, siege or Devotion adjustments. It can cause coma,
      but not equipment vanish, walk delay, additional or counter effects
    - `:base_distance`, `:origin`, `:native_enabled`, `:native_target_types`, and
      `:native_requires_survival` - combined knockback options documented by
      `execute_skill_attack/3`

  A hit the caster's own Gravitation Field suppresses reports `hit?: false`
  like `execute_skill_attack/3`; Gravitation Field's own ticks are exempt.
  """
  @spec execute_misc_attack(struct(), integer() | Ref.t(), keyword()) ::
          :ok | {:ok, hit_report()} | {:error, atom()}
  def execute_misc_attack(caster_state, target_id, opts) do
    authorize_target =
      if Keyword.get(opts, :same_map, false),
        do: &validate_enemy_on_map/2,
        else: &Targeting.validate_enemy/2

    execute_misc_attack_with(caster_state, target_id, opts, authorize_target)
  end

  @doc """
  Resolves Blessing and Increase AGI on a transformed player. The support cast
  already selected its target, so the one-point hit does not require hostility.
  At one HP the buff is still withheld, but the hit is skipped.
  """
  @spec undead_support(Skill.Active.caster(), Ref.t(), pos_integer(), Skill.Definition.t()) ::
          :handled | :normal
  def undead_support(caster, {:player, id} = ref, level, %{name: name} = definition)
      when name in [:al_blessing, :al_incagi] do
    if StatusStorage.has_status?(:player, id, :sc_changeundead) do
      with {:ok, hp} when hp > 1 <- Resource.read(ref, :hp) do
        opts = [skill_id: definition.id, skill_level: level, base_damage: :undead_support]
        execute_misc_attack_with(caster, ref, opts, &validate_support_map/2)
      end

      :handled
    else
      :normal
    end
  end

  def undead_support(_caster, _target, _level, _definition), do: :normal

  defp validate_support_map(%{map_name: map}, %{map_name: map}), do: :ok
  defp validate_support_map(_, _), do: {:error, :different_map}

  defp validate_enemy_on_map(%{map_name: map} = attacker, %{map_name: map} = target) do
    case TargetResolver.resolve_target_position({target.unit_type, target.unit_id}) do
      {:ok, _type, {_x, _y, ^map}} -> Targeting.validate_enemy(attacker, target)
      {:ok, _type, _elsewhere} -> {:error, :different_map}
      {:error, _reason} = error -> error
    end
  end

  defp validate_enemy_on_map(_attacker, _target), do: {:error, :different_map}

  @doc """
  Executes one misc hit owned by a supported player field.

  The exact group authorizes the target at delivery time; all misc calculation,
  hooks, packets, and settlement remain shared with `execute_misc_attack/3`.
  The field is the hit's actual source, so `:delivery` defaults to `:unit`.
  """
  @spec execute_field_misc_attack(struct(), Ref.t(), Group.t(), keyword()) ::
          :ok | {:ok, hit_report()} | {:error, atom()}
  def execute_field_misc_attack(caster_state, target_ref, %Group{} = group, opts) do
    with :ok <- validate_field_skill_opts(group, opts) do
      execute_misc_attack_with(
        caster_state,
        target_ref,
        Keyword.put_new(opts, :delivery, :unit),
        &Targeting.validate_field_target(group, &1, &2)
      )
    end
  end

  defp execute_misc_attack_with(caster_state, target_ref, opts, authorize_target) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    base_damage = Keyword.fetch!(opts, :base_damage)
    element = Keyword.get(opts, :element, :neutral)

    report_hit? = Keyword.get(opts, :report_hit, false)

    case apply_misc_hit(
           attacker,
           target_ref,
           skill_id,
           skill_level,
           element,
           base_damage,
           Keyword.get(opts, :hit_divisions, 1),
           %{
             authorize_target: authorize_target,
             weapon_flag?: Keyword.get(opts, :weapon_flag, false),
             owner_derived_trap?: false,
             report_hit?: report_hit?,
             bypass_reductions?: Keyword.get(opts, :bypass_reductions, false),
             knockback_options: knockback_options(opts),
             delivery: Keyword.get(opts, :delivery, :direct),
             display: display_overrides(opts),
             fix_damage?: Keyword.get(opts, :fix_damage, false),
             max_damage: Keyword.get(opts, :max_damage),
             notify_on_survive: Keyword.get(opts, :notify_on_survive)
           }
         ) do
      :suppressed when report_hit? ->
        undelivered_report(0)

      :suppressed ->
        :ok

      result ->
        result
    end
  end

  @doc """
  Executes a center+radius BF_MISC splash (Blast Mine) against every offensive
  target in range.

  Mirrors `execute_magic_splash/4` but routes each target through
  `MiscDamageCalculator` with the caller-supplied `:base_damage`. Returns the
  list of hit target ids.

  ## Options
    - `:skill_id` / `:skill_level` - identify the skill for the damage packet
    - `:base_damage` - the skill's per-level base damage (required)
    - `:element` - the skill's attack element (default `:neutral`)
    - `:hit_divisions` - signed divisions of each target's one calculated hit
      (default `1`); the packet shows the normalized count
    - `:split` - divide one supplied base by the selected living-enemy count
      before target-specific damage processing (default `false`)
    - `:target_skill_units` - include only live targetable traps (default `false`)
    - `:hits_ice_wall` - also include Ice Wall cells (default `false`)
    - `:shoot_range_los` - require projectile line of sight from the splash center
    - `:authorize` - `(attacker, target -> boolean)` replacing the living-enemy
      relation for selection and for each hit (default: enemies, and traps)
    - `:damage_source` - `(target_type -> source)` naming the damage's source for
      each target's damage log, for a caster that dies with its own blast
      (default: the attacker)
    - `:delivery` - how the splash reached each target (default `:direct`, see
      `execute_skill_attack/3`); the split divisor counts every selected target,
      refused or not
    - `:display_type`, `:level_display`, `:splash_recipient` and
      `:display_skill_id` - display overrides (see `SkillHitDisplay`)
    - `:base_distance`, `:origin`, `:native_enabled`, `:native_target_types`, and
      `:native_requires_survival` - combined knockback options documented by
      `execute_skill_attack/3`
  """
  @spec execute_misc_splash(struct(), {integer(), integer()}, non_neg_integer(), keyword()) ::
          [integer()]
  def execute_misc_splash(caster_state, center, radius, opts) do
    attacker = caster_state.__struct__.to_combatant(caster_state)
    skill_id = Keyword.fetch!(opts, :skill_id)
    skill_level = Keyword.fetch!(opts, :skill_level)
    base_damage = Keyword.fetch!(opts, :base_damage)
    element = Keyword.get(opts, :element, :neutral)
    target_skill_units? = Keyword.get(opts, :target_skill_units, false)

    authorize = Keyword.get(opts, :authorize)

    targets =
      SplashTargets.select(attacker.map_name, center, radius, attacker, false,
        target_skill_units: target_skill_units?,
        hits_ice_wall: Keyword.get(opts, :hits_ice_wall, false),
        shoot_range_los: Keyword.get(opts, :shoot_range_los, false),
        authorize: authorize
      )

    base_damage = split_base_damage(base_damage, targets, Keyword.get(opts, :split, false))

    Enum.flat_map(targets, fn {_unit_type, target_id} = target_ref ->
      case apply_misc_hit(
             attacker,
             target_ref,
             skill_id,
             skill_level,
             element,
             base_damage,
             Keyword.get(opts, :hit_divisions, 1),
             %{
               authorize_target: hit_authorization(authorize),
               owner_derived_trap?: target_skill_units?,
               knockback_options: knockback_options(opts),
               delivery: Keyword.get(opts, :delivery, :direct),
               display: display_overrides(opts),
               damage_source: Keyword.get(opts, :damage_source)
             }
           ) do
        :ok -> [target_id]
        _ -> []
      end
    end)
  end

  @doc """
  Executes a split-capable misc splash owned by a supported player field.

  The exact group authorizes selection and each actual delivery. Split damage
  counts the targetable enemies around the field, dead or behind walls alike,
  independently of the field's delivery category. The function
  preserves the existing misc splash geometry and settlement behavior and
  returns after dispatching all eligible targets. The field is the hits' actual
  source, so `:delivery` defaults to `:unit`.
  """
  @spec execute_field_misc_splash(
          struct(),
          {integer(), integer()},
          non_neg_integer(),
          Group.t(),
          keyword()
        ) :: :ok
  def execute_field_misc_splash(caster_state, center, radius, %Group{} = group, opts) do
    if validate_field_skill_opts(group, opts) == :ok do
      attacker = caster_state.__struct__.to_combatant(caster_state)
      skill_id = group.skill_id
      skill_level = group.level
      authorize_target = &Targeting.validate_field_target(group, &1, &2)

      targets =
        group
        |> SplashTargets.select_field(center, radius, attacker,
          shoot_range_los: Keyword.get(opts, :shoot_range_los, false)
        )
        |> eligible_misc_targets(attacker, skill_id, authorize_target)

      split? = Keyword.get(opts, :split, false)

      split_targets =
        if split?, do: field_split_targets(group, center, radius, attacker), else: []

      base_damage =
        opts
        |> Keyword.fetch!(:base_damage)
        |> split_base_damage(split_targets, split?)

      Enum.each(targets, fn target_ref ->
        apply_misc_hit(
          attacker,
          target_ref,
          skill_id,
          skill_level,
          Keyword.get(opts, :element, :neutral),
          base_damage,
          Keyword.get(opts, :hit_divisions, 1),
          %{
            authorize_target: authorize_target,
            owner_derived_trap?: false,
            knockback_options: knockback_options(opts),
            delivery: Keyword.get(opts, :delivery, :unit),
            display: display_overrides(opts)
          }
        )
      end)
    end

    :ok
  end

  defp field_split_targets(group, {x, y}, radius, attacker) do
    group.map_name
    |> SpatialIndex.get_all_units_in_range(x, y, radius)
    |> Enum.filter(fn
      {type, _id} = ref when type in [:player, :mob, :homunculus] ->
        with {:ok, target} <- TargetResolver.resolve_combatant(ref),
             true <- Targeting.targetable?(target),
             :ok <- Targeting.validate_field_status(group, target),
             :ok <- Targeting.validate_enemy_relation_allow_dead(attacker, target) do
          true
        else
          _ -> false
        end

      _ref ->
        false
    end)
  end

  defp eligible_misc_targets(targets, attacker, skill_id, authorize_target) do
    Enum.filter(targets, fn target_ref ->
      with {:ok, _target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
           :ok <- TargetResolver.ensure_targetable(target_state, target_type),
           {:ok, target} <- misc_target_combatant(target_state, false),
           :ok <- authorize_target.(attacker, target),
           :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}) do
        true
      else
        _ineligible -> false
      end
    end)
  end

  defp split_base_damage(base_damage, [], true), do: base_damage
  defp split_base_damage(base_damage, targets, true), do: div(base_damage, length(targets))
  defp split_base_damage(base_damage, _targets, false), do: base_damage

  defp apply_misc_hit(
         attacker,
         target_ref,
         skill_id,
         skill_level,
         element,
         base_damage,
         hit_divisions,
         misc_opts
       ) do
    with {:ok, target_pid, target_state, target_type} <- TargetResolver.resolve(target_ref),
         :ok <- TargetResolver.ensure_targetable(target_state, target_type),
         :ok <- Targeting.ensure_skill_vulnerable(target_state),
         {:ok, target} <-
           misc_target_combatant(target_state, misc_opts.owner_derived_trap?),
         target_id <- target.unit_id,
         :ok <- misc_opts.authorize_target.(attacker, target),
         :ok <- Rules.validate_target(attacker, target, %{skill_id: skill_id}),
         :ok <- Targeting.validate_delivery(attacker, target, skill_id, misc_opts.delivery),
         :ok <- StatusInterpreter.authorize_skill_damage(attacker, target, skill_id),
         range = SkillRange.classify(attacker, target, skill_id, skill_level),
         attack_flag = misc_attack_flag(range, misc_opts),
         {:ok, %{damage: damage}} <-
           MiscDamageCalculator.calculate_misc_damage(
             attacker,
             target,
             misc_damage_opts(
               target_term(base_damage, target),
               element,
               skill_id,
               attack_flag,
               misc_opts
             )
           ) do
      {damage, divisions} = DamageShared.normalize_damage_divisions(damage, hit_divisions)
      calculated = cap_damage(damage, Map.get(misc_opts, :max_damage))

      source = misc_damage_source(misc_opts, attacker, target_type)
      fixed? = Map.get(misc_opts, :fix_damage?, false)
      immediate? = fixed? or EquipProcDispatch.immediate?(skill_id, misc_opts.delivery)

      hit_info = %{
        dmg_type: :misc,
        is_short: range == :short,
        element: element,
        skill_id: skill_id,
        skill_level: skill_level,
        coma?: false,
        div: divisions
      }

      hit_info =
        if BattleFlags.weapon?(attack_flag),
          do: Map.put(hit_info, :weapon_flag?, true),
          else: hit_info

      hit_info =
        if fixed? do
          Map.merge(hit_info, %{walk_delay?: false, div: 0, pre_delivery_prepared?: true})
        else
          mark_skill_attack(misc_opts.delivery)

          proc =
            EquipProcDispatch.spec(attacker, target, target_state, attack_flag,
              divisions: divisions,
              skill_id: skill_id,
              immediate?: immediate?
            )

          Map.merge(hit_info, %{
            proc: proc,
            on_settled: DamageApplication.roll_vanish(attacker, target, target_pid, attack_flag),
            defer_devotion?: true,
            bypass_reductions: Map.get(misc_opts, :bypass_reductions?, false)
          })
        end

      {damage, hit_info} =
        if fixed?,
          do: {calculated, hit_info},
          else:
            DamageApplication.prepare_unit_damage(
              target_type,
              target_id,
              calculated,
              hit_info,
              source
            )

      shown_divisions = DamageShared.display_divisions(attacker, hit_info, damage, divisions)

      display =
        SkillHitDisplay.resolve(
          skill_id,
          target,
          misc_opts.delivery,
          shown_divisions,
          Map.get(misc_opts, :display, [])
        )

      packet =
        if display[:type] == :attack,
          do:
            PacketFactory.build_attack_packet(attacker, target, %{
              damage: damage,
              is_critical: false
            }),
          else:
            PacketFactory.build_splash_damage_packet(
              attacker.unit_id,
              target_id,
              skill_id,
              skill_level,
              damage,
              [div: shown_divisions] ++ display
            )

      DamageApplication.broadcast_nearby(target, packet)

      hit_info =
        DamageApplication.record_skill_copy(
          target_type,
          target_pid,
          hit_info,
          damage,
          target_state
        )

      land =
        &land_misc_hit(
          &4,
          {target, misc_opts},
          {target_type, target_pid, source},
          immediate?,
          {&1, &2, &3}
        )

      hit = SkillLanding.connected_hit(damage, hit_info, divisions, immediate?)

      landing = %{
        target_type: target_type,
        target_pid: target_pid,
        target: target,
        target_state: target_state,
        damage: damage,
        hit_info: hit_info,
        source: source,
        skill_id: skill_id,
        delivery: misc_opts.delivery,
        immediate?: immediate?,
        land: land,
        attacker: attacker
      }

      {delivery, report} = settle_misc_hit(hit, landing, misc_opts)
      misc_hit_result(delivery, misc_opts, report, calculated)
    end
  end

  defp settle_misc_hit(hit, landing, %{fix_damage?: true}) do
    {delivery, coma?} =
      landing.land.(landing.damage, landing.hit_info, landing.target_state, landing.attacker)

    result = logical_skill_result(hit, landing.target_state, coma?)
    {delivery, hit_report(hit, result)}
  end

  defp settle_misc_hit(hit, landing, misc_opts) do
    hit = SkillLanding.pending(hit, landing)
    result = logical_skill_result(hit, landing.target_state, Map.get(hit, :coma?, false))

    push =
      maybe_apply_skill_knockback(
        landing.attacker,
        landing.target,
        landing.skill_id,
        hit,
        result,
        misc_opts.knockback_options
      )

    hit = SkillLanding.settle(landing.attacker, hit, push)
    delivery = Map.get_lazy(hit, :delivery, fn -> settled_delivery(landing.hit_info) end)
    {delivery, hit_report(hit, result)}
  end

  # A misc hit's landing against the target as it stands when it lands.
  defp land_misc_hit(attacker, {cast_target, misc_opts}, target_ref, immediate?, landing) do
    {target_type, target_pid, source} = target_ref
    {damage, hit_info, target_state} = landing

    target =
      case misc_target_combatant(target_state, misc_opts.owner_derived_trap?) do
        {:ok, target} -> target
        _unresolved -> cast_target
      end

    coma? = landing_coma?(hit_info, attacker, target, %{coma?: nil}, immediate?)

    hit_info =
      hit_info
      |> SkillLanding.refresh_proc(attacker, target, target_state)
      |> Map.put(:coma?, coma?)

    delivery =
      DamageApplication.apply_unit_damage(
        target_type,
        target_pid,
        target.unit_id,
        damage,
        put_survival_rider(hit_info, misc_opts, damage, immediate?),
        source
      )

    if delivery == :ok do
      SkillLanding.note_remaining({target_type, target.unit_id}, target_state, damage, coma?)
      OnHitEffects.after_hit(hit_info, damage)
    end

    EquipProcDispatch.dispatch_delivered(delivery, hit_info, damage)
    {delivery, coma?}
  end

  # A hit that lands later reports its cast: refused when its settlement
  # already refused it, delivered otherwise.
  defp settled_delivery(%{settlement_error: reason}), do: {:error, reason}
  defp settled_delivery(_hit_info), do: :ok

  defp misc_hit_result(:ok, %{report_hit?: true}, report, calculated),
    do: {:ok, Map.put(report, :calculated, calculated)}

  defp misc_hit_result({:error, reason} = refused, _misc_opts, _report, _calculated)
       when reason in @cast_end_refusals,
       do: refused

  # A capped hit lost after it was calculated (siege approval, an expired skill
  # unit) still owes the amount, but nothing reached the target.
  defp misc_hit_result(
         {:error, _late},
         %{report_hit?: true, max_damage: max},
         _report,
         calculated
       )
       when is_integer(max),
       do: undelivered_report(calculated)

  defp misc_hit_result(delivery, _misc_opts, _report, _calculated), do: delivery

  defp undelivered_report(calculated) do
    {:ok, report} = suppressed_result(true)
    {:ok, Map.put(report, :calculated, calculated)}
  end

  defp cap_damage(damage, nil), do: damage
  defp cap_damage(damage, max_damage), do: min(damage, max_damage)

  defp prepare_staged_skill_hit(
         {attacker, target_type, target},
         skill_id,
         skill_level,
         calc_opts,
         hit_opts
       ) do
    %{
      hit_divisions: hit_divisions,
      knockback_options: knockback_options
    } = hit_opts

    {hit_result, calc_opts} = skill_hit_result(attacker, target, skill_id, calc_opts, hit_opts)
    skill = {skill_id, skill_level}

    case {hit_result, fled_damage(hit_result, attacker, target, skill, calc_opts, hit_opts)} do
      {:miss, :none} ->
        {0, divisions} = DamageShared.normalize_damage_divisions(0, hit_divisions)
        broadcast_skill_miss(attacker, target, skill, divisions, {:direct, []})
        {:ok, :miss}

      {:perfect_dodge, _fled} ->
        DamageApplication.broadcast_nearby(
          target,
          PacketFactory.build_perfect_dodge_packet(attacker, target)
        )

        {:ok, :miss}

      {_connected, fled} ->
        long? = long_range?(attacker, target, skill_id, skill_level)
        calc_opts = Keyword.put(calc_opts, :ranged, long?)

        case fled_or_calculated(fled, attacker, target, calc_opts) do
          {:ok, damage_result} ->
            Fusion.charge(attacker, target_type, hit_result, damage_result)
            {damage_result, divisions} = normalize_divisions(damage_result, hit_divisions)

            {:ok,
             %PreparedHit{
               attacker: attacker,
               target_type: target_type,
               target: target,
               skill_id: skill_id,
               skill_level: skill_level,
               damage_result: damage_result,
               divisions: divisions,
               element: physical_attack_element(attacker, calc_opts),
               long?: long?,
               coma?: decide_coma(attacker, target, damage_result.damage),
               knockback_options: knockback_options
             }}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  # A skill attack ends the caster's combo window only when the caster is the
  # damage's own source, so a field unit's hits - which carry the unit as their
  # source - never end it. A fixed-damage misc hit is not a skill attack either,
  # so it does not end it.
  defp mark_skill_attack(:unit), do: :ok
  defp mark_skill_attack(_delivery), do: Origin.mark_skill_attack()

  defp misc_target_combatant(%SkillUnitCell{} = cell, true) do
    if SkillUnitCell.flag?(cell, :icewall),
      do: {:ok, CombatTarget.to_combatant(cell)},
      else: TrapCombatTarget.to_combatant(cell)
  end

  defp misc_target_combatant(%SkillUnitCell{} = cell, false),
    do: {:ok, CombatTarget.to_combatant(cell)}

  defp misc_target_combatant(target_state, _owner_derived_trap?),
    do: {:ok, target_state.__struct__.to_combatant(target_state)}

  defp misc_damage_source(%{damage_source: source_for}, _attacker, target_type)
       when is_function(source_for, 1),
       do: source_for.(target_type)

  defp misc_damage_source(_misc_opts, attacker, target_type),
    do: damage_source(attacker, target_type)

  defp hit_authorization(nil), do: &validate_trap_splash_enemy/2

  defp hit_authorization(authorize) when is_function(authorize, 2) do
    fn attacker, target ->
      if authorize.(attacker, target), do: :ok, else: {:error, :invalid_target}
    end
  end

  defp validate_trap_splash_enemy(attacker, %{unit_type: :skill_unit} = target),
    do: skill_unit_target(attacker, target)

  defp validate_trap_splash_enemy(attacker, target),
    do: Targeting.validate_enemy(attacker, target)

  defp skill_unit_target(attacker, target) do
    if SplashTargets.skill_unit_permitted?(attacker, target),
      do: :ok,
      else: {:error, :invalid_target}
  end

  # The amount is fixed, but this is still a skill hit with ordinary delivery and reactions.
  defp misc_damage_opts(:undead_support, _element, _skill_id, _attack_flag, _misc_opts),
    do: [fixed_damage: 1]

  defp misc_damage_opts(base_damage, element, skill_id, attack_flag, misc_opts) do
    opts = [
      base_damage: base_damage,
      element: element,
      skill_id: skill_id,
      attack_flag: attack_flag
    ]

    if Map.get(misc_opts, :fix_damage?, false),
      do: Keyword.put(opts, :fixed_damage, base_damage),
      else: opts
  end

  # A weapon-flagged misc hit (Throw Stone) also counts as a weapon attack.
  defp misc_attack_flag(range, %{weapon_flag?: true}),
    do: BattleFlags.build(:misc, range, true) ||| BattleFlags.type_bit(:weapon)

  defp misc_attack_flag(range, _misc_opts), do: BattleFlags.build(:misc, range, true)

  # Resolves one logical attack: one hit/flee roll, one damage calculation
  # normalized over the attack's signed divisions, and its delivery, whose
  # damage stage holds the target's blockers (Guard, Parrying among them). A
  # miss broadcasts its own feedback. Returns the resolved hit and the target's
  # coma decision.
  @spec apply_skill_damage(
          struct(),
          {:player | :mob | :homunculus | :skill_unit, pid(), struct()},
          integer(),
          pos_integer(),
          calc_context(),
          map()
        ) :: {resolved_hit(), boolean()}
  defp apply_skill_damage(
         attacker,
         {_target_type, _target_pid, target} = target_context,
         skill_id,
         skill_level,
         calc_context,
         %{fled: true} = hit_opts
       ) do
    case fled_damage(:miss, attacker, target, {skill_id, skill_level}, calc_context, hit_opts) do
      :none ->
        {missed_hit(hit_opts), missed_coma(attacker, target_context, skill_id, hit_opts)}

      {:ok, _fled} ->
        resolve_skill_hit(
          attacker,
          target_context,
          skill_id,
          skill_level,
          calc_context,
          hit_opts
        )
    end
  end

  defp apply_skill_damage(
         attacker,
         target_context,
         skill_id,
         skill_level,
         calc_context,
         hit_opts
       ),
       do:
         resolve_skill_hit(
           attacker,
           target_context,
           skill_id,
           skill_level,
           calc_context,
           hit_opts
         )

  # An attack that reaches the target for nothing (a miss, a perfect dodge)
  # still rolls the attacker's coma; returns that decision.
  # A miss rolls the attacker's coma when it would have landed.
  defp missed_coma(attacker, {target_type, target_pid, target}, skill_id, hit_opts) do
    SkillLanding.land_miss(
      attacker,
      target,
      target_pid,
      [skill_id: skill_id, delivery: Map.get(hit_opts, :delivery, :direct)],
      &DamageApplication.apply_missed_coma(&1, &2, target_pid, damage_source(&1, target_type))
    )
  end

  # A missed skill hit shows as a zero-damage skill hit of one division for a
  # player, or as a missed normal attack for a skill shown as one.
  defp broadcast_skill_miss(
         attacker,
         target,
         {skill_id, skill_level},
         divisions,
         {delivery, overrides}
       ) do
    shown_divisions = DamageShared.display_divisions(attacker, %{}, 0, divisions)
    display = SkillHitDisplay.resolve(skill_id, target, delivery, shown_divisions, overrides)

    packet =
      if display[:type] == :attack,
        do: PacketFactory.build_miss_packet(attacker, target),
        else:
          PacketFactory.build_skill_damage_packet(
            attacker,
            target,
            skill_id,
            skill_level,
            %{damage: 0, is_critical: false},
            [div: shown_divisions, missed: true] ++ display
          )

    DamageApplication.broadcast_nearby(target, packet)
  end

  defp missed_hit(%{hit_divisions: hit_divisions}) do
    {0, divisions} = DamageShared.normalize_damage_divisions(0, hit_divisions)
    %{hit?: false, damage: 0, taken: 0, divisions: divisions, class: :miss}
  end

  defp resolve_skill_hit(
         attacker,
         {_target_type, _target_pid, target} = target_context,
         skill_id,
         skill_level,
         calc_context,
         hit_opts
       ) do
    {hit_result, calc_context} =
      skill_hit_result(attacker, target, skill_id, calc_context, hit_opts)

    skill = {skill_id, skill_level}

    case {hit_result, fled_damage(hit_result, attacker, target, skill, calc_context, hit_opts)} do
      {:miss, {:ok, fled}} ->
        {calc_opts, _calculator} = damage_calculation(calc_context)
        fled = Map.put(fled, :fled?, true)

        deliver_skill_hit(
          attacker,
          target_context,
          skill_id,
          skill_level,
          {calc_opts, fn _attacker, _target, _opts -> {:ok, fled} end},
          hit_opts
        )

      {:miss, :none} ->
        missed = missed_hit(hit_opts)

        unless Map.get(hit_opts, :fled, false) do
          broadcast_skill_miss(
            attacker,
            target,
            skill,
            missed.divisions,
            {Map.get(hit_opts, :delivery, :direct), Map.get(hit_opts, :display, [])}
          )
        end

        {missed, missed_coma(attacker, target_context, skill_id, hit_opts)}

      {:perfect_dodge, _fled} ->
        DamageApplication.broadcast_nearby(
          target,
          PacketFactory.build_perfect_dodge_packet(attacker, target)
        )

        {missed_hit(hit_opts), missed_coma(attacker, target_context, skill_id, hit_opts)}

      {:hit, _fled} ->
        deliver_skill_hit(
          attacker,
          target_context,
          skill_id,
          skill_level,
          calc_context,
          hit_opts
        )
    end
  end

  # A fled weapon attack still deals what follows its hit block
  # (`DamageCalculator.calculate_fled_damage/3`) and connects when that,
  # repeated over its divisions, totals at least 1. Returns that raw result, or
  # `:none` when it deals nothing or the roll was not a flee.
  defp fled_damage(:miss, attacker, target, {skill_id, skill_level}, calc_context, hit_opts) do
    calc_opts =
      calc_context
      |> calc_opts()
      |> Keyword.put(:ranged, long_range?(attacker, target, skill_id, skill_level))

    {:ok, fled} = DamageCalculator.calculate_fled_damage(attacker, target, calc_opts)

    case normalize_divisions(fled, hit_opts.hit_divisions) do
      {%{damage: damage}, _divisions} when damage >= 1 -> {:ok, fled}
      # Classic Soul Destroyer's INT part always lands; its settlement decides.
      _nothing -> if Map.has_key?(fled, :misc_part), do: {:ok, fled}, else: :none
    end
  end

  defp fled_damage(_hit_result, _attacker, _target, _skill, _calc_context, _hit_opts),
    do: :none

  defp fled_or_calculated({:ok, fled}, _attacker, _target, _calc_opts), do: {:ok, fled}

  defp fled_or_calculated(:none, attacker, target, calc_opts),
    do: DamageCalculator.calculate_damage(attacker, target, calc_opts)

  # Of all skills only Sacrifice can be perfect-dodged, before anything else.
  # The critical is decided next and always hits; only a non-critical hit that
  # does not ignore flee rolls its accuracy. Returns the calculation context
  # with the critical decided.
  defp skill_hit_result(attacker, target, skill_id, calc_context, hit_opts) do
    critical = fn -> skill_critical?(attacker, target, calc_opts(calc_context)) end
    target_stats = skill_flee_stats(target, skill_id)

    result =
      cond do
        Map.get(hit_opts, :fled, false) -> :miss
        hit_opts.ignore_flee -> forced_hit_result(target_stats, critical)
        true -> rolled_hit_result(attacker, target_stats, critical, hit_opts)
      end

    case result do
      :critical -> {:hit, decided_critical(calc_context, true)}
      other -> {other, decided_critical(calc_context, false)}
    end
  end

  defp forced_hit_result(target_stats, critical) do
    cond do
      HitCalculations.perfect_dodge_triggered?(target_stats) -> :perfect_dodge
      critical.() -> :critical
      true -> :hit
    end
  end

  defp rolled_hit_result(attacker, target_stats, critical, hit_opts) do
    attacker
    |> hit_stats(hit_opts)
    |> Map.put(:critical, critical)
    |> HitCalculations.calculate_hit_result(target_stats)
  end

  # A critical skill (`critical: true`) rolls its chance with its own bonus; a
  # forced critical (Auto Counter's strike) stays; any other skill never crits.
  defp skill_critical?(attacker, target, opts) do
    cond do
      Keyword.get(opts, :critical, false) ->
        bonus = Keyword.get(opts, :critical_rate_bonus, 0) * 10
        divisor = Keyword.get(opts, :critical_divisor, 1)
        Critical.roll?(attacker, target, skill_bonus: bonus, skill_divisor: divisor)

      Keyword.get(opts, :force_crit, false) ->
        true

      true ->
        false
    end
  end

  defp calc_opts({opts, _calculator}), do: opts
  defp calc_opts(opts), do: opts

  defp decided_critical({opts, calculator}, critical?),
    do: {decided_critical(opts, critical?), calculator}

  defp decided_critical(opts, critical?) do
    opts
    |> Keyword.drop([:critical, :force_crit, :skip_crit])
    |> Keyword.put(if(critical?, do: :force_crit, else: :skip_crit), true)
  end

  defp deliver_skill_hit(
         attacker,
         {_target_type, _target_pid, target} = target_context,
         skill_id,
         skill_level,
         calc_context,
         hit_opts
       ) do
    %{hit_divisions: hit_divisions} = hit_opts
    {calc_opts, damage_calculator} = damage_calculation(calc_context)
    element = physical_attack_element(attacker, calc_opts)
    long? = long_range?(attacker, target, skill_id, skill_level)
    calc_opts = Keyword.put(calc_opts, :ranged, long?)

    case damage_calculator.(attacker, target, calc_opts) do
      {:ok, damage_result} ->
        Fusion.charge(attacker, target.unit_type, :hit, damage_result)
        {damage_result, divisions} = normalize_divisions(damage_result, hit_divisions)

        hit =
          deliver_calculated_skill_hit(
            attacker,
            target_context,
            skill_id,
            skill_level,
            damage_result,
            %{
              divisions: divisions,
              element: element,
              long?: long?,
              coma?: nil,
              target_state: Map.get(hit_opts, :target_state),
              delivery: Map.get(hit_opts, :delivery, :direct),
              display: Map.get(hit_opts, :display, []),
              dmg_type: Map.get(hit_opts, :dmg_type, :physical),
              notify_on_survive: Map.get(hit_opts, :notify_on_survive),
              notify_on_block: Map.get(hit_opts, :notify_on_block, false),
              notify_on_landing: Map.get(hit_opts, :notify_on_landing)
            }
          )

        {hit, Map.get(hit, :coma?, false)}

      {:error, _reason} ->
        {missed_hit(hit_opts), false}
    end
  end

  # One range classification per hit feeds the calculator's range channels and
  # the delivered hit.
  defp long_range?(attacker, target, skill_id, skill_level),
    do: SkillRange.classify(attacker, target, skill_id, skill_level) == :long

  # The one calculated damage becomes the attack's logical total before any
  # mutable target status sees it; the packet shows the normalized count.
  defp normalize_divisions(damage_result, hit_divisions),
    do: DamageCalculator.normalize_divisions(damage_result, hit_divisions)

  defp damage_source(%{unit_type: unit_type, unit_id: unit_id}, :player),
    do: {unit_type, unit_id}

  defp damage_source(%{unit_type: unit_type, unit_id: unit_id}, target_type)
       when unit_type == :homunculus or target_type in [:homunculus, :skill_unit],
       do: {unit_type, unit_id}

  defp damage_source(%{unit_id: unit_id}, _target_type), do: unit_id

  defp deliver_calculated_skill_hit(
         attacker,
         {target_type, target_pid, target},
         skill_id,
         skill_level,
         damage_result,
         hit_metadata
       ) do
    %{divisions: divisions, element: element, long?: long?, coma?: coma?} = hit_metadata
    dmg_type = Map.get(hit_metadata, :dmg_type, :physical)
    immediate? = EquipProcDispatch.immediate?(skill_id, hit_metadata.delivery)

    attack_flag =
      BattleFlags.build(flag_type(dmg_type), if(long?, do: :long, else: :short), true)

    hit_info = %{
      dmg_type: dmg_type,
      is_short: not long?,
      element: element,
      skill_id: skill_id,
      skill_level: skill_level,
      coma?: coma? || false,
      on_settled: DamageApplication.roll_vanish(attacker, target, target_pid, attack_flag),
      defer_devotion?: true,
      div: divisions,
      proc:
        EquipProcDispatch.spec(attacker, target, hit_metadata.target_state, attack_flag,
          divisions: divisions,
          skill_id: skill_id,
          immediate?: immediate?,
          arrow_attack?: immediate? and arrow_skill?(attacker, skill_id, hit_metadata.delivery)
        )
    }

    hit_info =
      hit_info
      |> DamageApplication.mark_infinite_defense(damage_result)
      |> put_misc_part(damage_result)

    source = damage_source(attacker, target_type)

    {damage, hit_info} =
      DamageApplication.prepare_unit_damage(
        target_type,
        target.unit_id,
        damage_result.damage,
        hit_info,
        source
      )

    if fled_misc_miss?(damage_result, damage, hit_info) do
      broadcast_skill_miss(
        attacker,
        target,
        {skill_id, skill_level},
        divisions,
        {hit_metadata.delivery, Map.get(hit_metadata, :display, [])}
      )

      %{hit?: false, damage: 0, taken: 0, divisions: divisions, class: :miss}
    else
      deliver_prepared_calculated_hit(
        attacker,
        {target_type, target_pid, target},
        {skill_id, skill_level},
        {damage_result, damage, hit_info},
        {attack_flag, divisions, immediate?, source},
        hit_metadata
      )
    end
  end

  defp put_misc_part(hit_info, %{misc_part: misc}), do: Map.put(hit_info, :misc_part, misc)
  defp put_misc_part(hit_info, _damage_result), do: hit_info

  # A fled weapon part whose INT part settled to nothing stays the miss it was,
  # unless the weapon part itself was blocked.
  defp fled_misc_miss?(%{fled?: true, misc_part: _misc}, 0, hit_info),
    do: not Map.get(hit_info, :blocked?, false)

  defp fled_misc_miss?(_damage_result, _damage, _hit_info), do: false

  defp deliver_prepared_calculated_hit(
         attacker,
         {target_type, target_pid, target},
         {skill_id, skill_level},
         {damage_result, damage, hit_info},
         {attack_flag, divisions, immediate?, source},
         hit_metadata
       ) do
    shown_divisions = DamageShared.display_divisions(attacker, hit_info, damage, divisions)

    display =
      SkillHitDisplay.resolve(
        skill_id,
        target,
        hit_metadata.delivery,
        shown_divisions,
        Map.get(hit_metadata, :display, [])
      )

    packet =
      if display[:type] == :attack,
        do:
          PacketFactory.build_attack_packet(attacker, target, %{damage_result | damage: damage}),
        else:
          PacketFactory.build_skill_damage_packet(
            attacker,
            target,
            skill_id,
            skill_level,
            %{damage_result | damage: damage},
            [div: shown_divisions] ++ display
          )

    DamageApplication.broadcast_nearby(target, packet)

    hit_info =
      DamageApplication.record_skill_copy(
        target_type,
        target_pid,
        hit_info,
        damage,
        hit_metadata.target_state
      )

    land =
      &land_weapon_hit(
        &4,
        {target_type, target_pid, source},
        {skill_id, attack_flag, immediate?},
        hit_metadata,
        {&1, &2, &3}
      )

    hit = SkillLanding.connected_hit(damage, hit_info, divisions, immediate?)

    SkillLanding.pending(hit, %{
      target_type: target_type,
      target_pid: target_pid,
      target: target,
      target_state: hit_metadata.target_state,
      damage: damage,
      hit_info: hit_info,
      source: source,
      skill_id: skill_id,
      delivery: hit_metadata.delivery,
      immediate?: immediate?,
      land: land,
      attacker: attacker
    })
  end

  # A hit's landing: the coma roll, the HP loss and the hit's effects, against
  # the target as it stands when the hit lands. Returns the coma decision.
  defp land_weapon_hit(
         attacker,
         {target_type, target_pid, source},
         {skill_id, attack_flag, immediate?},
         hit_metadata,
         {damage, hit_info, target_state}
       ) do
    target = target_state.__struct__.to_combatant(target_state)

    hit_info =
      landing_hit_info(hit_info, attacker, target, target_state, hit_metadata, immediate?)

    delivery =
      DamageApplication.apply_unit_damage(
        target_type,
        target_pid,
        target.unit_id,
        damage,
        put_survival_rider(hit_info, hit_metadata, damage, immediate?),
        source
      )

    if delivery == :ok do
      SkillLanding.note_remaining(
        {target_type, target.unit_id},
        target_state,
        damage,
        hit_info.coma?
      )

      event = EquipProcDispatch.hit_event(hit_info, damage)

      OnHitEffects.after_hit(attacker, target, event,
        attack_flag: attack_flag,
        skill_id: skill_id
      )

      EquipProcDispatch.dispatch_breaks(
        attacker,
        %{type: target_type, id: target.unit_id, pid: target_pid, state: target_state},
        event,
        attack_flag,
        skill_id
      )

      notify_landing(hit_metadata, hit_info, damage, immediate?)
    end

    EquipProcDispatch.dispatch_delivered(delivery, hit_info, damage)
    {delivery, hit_info.coma?}
  end

  # A connected hit's effect on its attacker runs when it lands, whether or not
  # the target survives it.
  defp notify_landing(%{notify_on_landing: {pid, module, payload}}, hit_info, damage, immediate?) do
    if DamageShared.hit_class(hit_info, damage, immediate?) == :hit,
      do: Skill.notify(pid, module, payload)
  end

  defp notify_landing(_hit_metadata, _hit_info, _damage, _immediate?), do: :ok

  # The proc spec reads the target as it stands at landing, and the coma roll
  # happens there, unless the hit was prepared with its decision.
  defp landing_coma?(%{devotion_rerouted?: true}, _attacker, _target, _metadata, true), do: false

  defp landing_coma?(_hit_info, attacker, target, %{coma?: nil}, _immediate?),
    do: decide_coma(attacker, target, nil)

  defp landing_coma?(hit_info, _attacker, _target, _metadata, _immediate?), do: hit_info.coma?

  defp landing_hit_info(hit_info, attacker, target, target_state, hit_metadata, immediate?) do
    hit_info
    |> SkillLanding.refresh_proc(attacker, target, target_state)
    |> Map.put(:coma?, landing_coma?(hit_info, attacker, target, hit_metadata, immediate?))
  end

  # A hit whose effects apply carries the caster's survival notice: a connected
  # one, or a blocked one when the skill's effects outlive a block.
  defp put_survival_rider(
         hit_info,
         %{notify_on_survive: {_pid, _module, _payload} = notice} = hit_metadata,
         damage,
         immediate?
       ) do
    case {DamageShared.hit_class(hit_info, damage, immediate?), hit_metadata} do
      {:hit, _metadata} -> Map.put(hit_info, :notify_on_survive, notice)
      {:block, %{notify_on_block: true}} -> Map.put(hit_info, :notify_on_survive, notice)
      _no_effects -> hit_info
    end
  end

  defp put_survival_rider(hit_info, _hit_metadata, _damage, _immediate?), do: hit_info

  defp flag_type(:physical), do: :weapon
  defp flag_type(:misc), do: :misc

  # The arrow-attack state holds only while a player's arrow skill resolves its
  # own cast: an arrow skill's immediate hits from the caster itself. The skill
  # declares an ammo type, so the equipped stack is the ammunition it fired; the
  # per-level amount decides the units, never whether the state applies.
  defp arrow_skill?(%{unit_type: :player}, skill_id, delivery) when delivery != :unit,
    do: match?({:ok, %{require_ammo: [_ | _]}}, Catalog.by_id(skill_id))

  defp arrow_skill?(_attacker, _skill_id, _delivery), do: false

  defp damage_calculation({calc_opts, damage_calculator}),
    do: {calc_opts, damage_calculator}

  defp damage_calculation(calc_opts),
    do: {calc_opts, &DamageCalculator.calculate_damage/3}

  defp physical_attack_element(attacker, calc_opts) do
    Keyword.get(calc_opts, :element) ||
      DamageShared.endow_element(
        ModifierCalculator.get_battle_modifiers(attacker.unit_type, attacker.unit_id)
      ) || attacker.weapon.element
  end

  defp decide_coma(attacker, target, _damage), do: EquipComa.trigger?(attacker, target)

  # Whether the target outlives a connected hit; the knockback stage's view.
  defp logical_skill_result(%{hit?: hit?, taken: taken}, target_state, coma?) do
    %{
      hit?: hit?,
      target_survives?:
        coma? or not hit? or taken == 0 or Survival.outlives?(target_state, taken),
      coma?: coma?
    }
  end

  # A hit that already landed reports its coma roll, which leaves the target
  # alive; one that lands later does not know it yet.
  defp hit_report(hit, result) do
    coma? = Map.get(hit, :coma?, false) or result.coma?

    Map.merge(result, %{
      hit?: hit.class == :hit,
      blocked?: hit.class == :block,
      connected?: hit.hit?,
      damage: hit.damage,
      coma?: coma?,
      target_survives?: Map.get(hit, :survives?, result.target_survives?) or coma?
    })
  end

  # A hit pushes only when it dealt at least one damage per division, unless the
  # skill pushes on any connected hit (Palm Strike).
  defp maybe_apply_skill_knockback(
         attacker,
         target,
         skill_id,
         %{hit?: true, damage: damage, divisions: divisions},
         result,
         opts
       ) do
    if damage >= divisions or Catalog.flag?(skill_id, :knockback_on_any_hit),
      do: Knockback.skill(attacker, target, skill_id, result, opts),
      else: observe_stationary(attacker, target, opts)
  end

  defp maybe_apply_skill_knockback(attacker, target, _skill_id, _hit, _result, opts),
    do: observe_stationary(attacker, target, opts)

  # Queue behind immediate damage even when there is no displacement.
  defp observe_stationary(attacker, %{unit_type: :mob, unit_id: id}, opts) do
    if opts[:observer],
      do:
        Knockback.request_blow(
          :mob,
          id,
          attacker.position,
          0,
          Keyword.take(opts, [:stamp, :observer])
        ),
      else: :ok
  end

  defp observe_stationary(_, _, _), do: :ok

  defp knockback_options(opts) do
    Keyword.take(opts, [
      :base_distance,
      :origin,
      :native_enabled,
      :native_target_types,
      :native_requires_survival,
      :equipment_blow,
      :observer,
      :stamp,
      :knockback_direction
    ])
  end

  # The cast skill's own accuracy bonus and the attacker's standing bonus stay
  # separate: they compound on the raw hit rate rather than summing.
  defp hit_stats(attacker, hit_opts) do
    %{
      hit: attacker.combat_stats.hit,
      char_id: attacker.unit_id,
      unit_type: attacker.unit_type,
      perfect_hit: EquipmentBonuses.perfect_hit_rate(attacker),
      raw_hit_rate_bonus: Map.get(hit_opts, :raw_hit_rate_bonus, 0),
      skill_hit_rate_bonus_pct: hit_opts.hit_rate_bonus_pct,
      hit_rate_bonus_pct: Map.get(attacker.combat_stats, :hit_rate_bonus_pct, 0),
      hit_rate_bonus_flat: hit_opts.hit_rate_bonus_flat
    }
  end

  defp skill_flee_stats(target, skill_id) do
    %{
      flee: TargetedPenalty.flee(target),
      perfect_dodge:
        if(Catalog.flag?(skill_id, :allow_perfect_dodge),
          do: target.combat_stats.perfect_dodge,
          else: 0
        ),
      unit_id: target.unit_id,
      body_state: HitCalculations.body_state(target)
    }
  end
end
