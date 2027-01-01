defmodule Aesir.ZoneServer.Mmo.Skill.Definition do
  @moduledoc """
  Static skill definition (the `skill_db` record).

  Declared inline by each skill module through the single `use Skill` macro and
  validated with Peri at compile time - never loaded from external data. Carries
  every value a skill needs: the cross-cutting fields the interpreter reads
  uniformly (targeting, costs, timing) plus the combat columns mirroring
  rAthena's `skill_db` (`element`, `knockback`, `hit_count`, `splash_radius`,
  `hit_interval`, `unit_duration`) and the optional `status` SC the skill grants
  its caster (mirroring rAthena's `skill_db` field `Status:`), read by the
  job-change/reset cleanup to end a dropped skill's lingering self-buff. A skill's
  behaviour callbacks read these from `definition/0` instead of hardcoding module
  constants.

  `require_weapon` restricts ordinary player casts to the listed equipped
  right-hand weapon subtypes. An empty list (the default) accepts any weapon.

  `require_recovered_weight` mirrors the source's `Requires: State:
  Recover_Weight_Rate`: the cast begins only while the caster is below the
  natural-heal weight rate (70% renewal, 50% pre-renewal), an earlier gate than
  the 90% major-overweight refusal every skill has.

  `require_ammo` lists the ammunition subtypes the cast end accepts in the ammo
  slot, and `ammo_qty` holds the units it requires per level (the skill DB's
  `Requires: Ammo` mask and `AmmoAmount`). An empty `require_ammo`, or a level
  whose amount is not positive, requires no ammunition at all: the cast end
  only checks presence, type and amount when the source's requirement resolved
  a nonzero quantity. Both are mode-keyable; read the required amount through
  `ammo_qty_at_level/2`.

  `defer_ammo` checks the ammunition at cast end but leaves it unspent: the
  skill's ground group consumes it when deleted (the reference's
  `castendPos2` `flag |= 1` and `group->state.ammo_consume`).
  `zeny_paid_by_effect` keeps the cast-begin zeny check but spends no zeny when
  the requirement is consumed (cast end and equipment procs): the skill's effect
  pays the zeny itself (Throw Zeny). It is engine-only: the skill DB has no such
  flag, the reference special-cases the skill.
  `equip_lock_after_cast: :duration1` holds a player's equipment changes for
  the level's `duration` after the cast (`canequip_tick`, Desperado).

  `effect_source` and `effect_level` declare how the skill's own no-damage
  effect shows (see `Skill.Effect`). `effect_source` names the effect's source:
  the caster, the target (a buff that shows from its recipient), or `:none` for
  a skill that shows no effect under its own id; unset, it reads from the cast
  type (`effect_source/1`). `effect_level: :unleveled` shows the effect without
  a level, which hides the skill shout. Both are mode-keyable.

  `keeps_walk` (default `false`) lets a walking player caster walk on through
  the cast's end (Running); every other cast stops the walk there.

  `after_cast_walk_delay` is the source's per-level AfterCastWalkDelay in ms
  (mode-keyable): how long the caster may not walk once its cast ends, on top
  of the 300 ms every player and Homunculus cast holds it. `no_walk_delay`
  (default `false`) drops both, for a skill that makes its caster walk
  (Running). See `Skill.CastPacing.hold_walk/4`.

  `duration2` is the skill DB's per-level `Duration2` (an empty list means 0),
  mode-keyable; read it through `duration2_at_level/2`.

  `fixed_cast_time` is additional to variable `cast_time`. An absent entry is
  zero; a negative sentinel requests the configured fixed/variable split.

  `ignore_status_cast` and `ignore_item_cast` mirror the source's cast-time flags
  IgnoreStatus and IgnoreItemBonus: the skill's cast time ignores status
  reductions, or equipment cast-rate bonuses.

  `ignore_status_delay` and `ignore_item_delay` mirror the same two flags of the
  source's after-cast delay flags: the skill's after-cast delay ignores status
  reductions (Bragi), or the equipment delay bonuses (`bDelayrate`,
  `bSkillDelay`). See `Skill.AfterCastDelay`.

  `ignore_noncrit_atk_bonus` mirrors the source's IgnoreNonCritAtkBonus flag:
  the skill's physical hits never receive the equipment non-critical damage
  rate. It is mode-keyable.

  `critical` mirrors the source's Critical damage flag: a passive multi-hit
  proc carrying this permission may roll criticals. It is mode-keyable.

  `ignore_auto_guard` mirrors the source's IgnoreAutoGuard flag: the skill's
  weapon hits are never blocked by Guard. It is mode-keyable.

  `ignore_gvg_reduction` and `ignore_bg_reduction` mirror the source's
  IgnoreGvgReduction and IgnoreBgReduction flags: the skill's damage keeps its
  full amount on siege and battleground maps instead of taking their damage
  rates. Both are mode-keyable.

  `target_emperium` mirrors the source's TargetEmperium flag: the skill's hits
  may strike the Emperium, which refuses every other skill hit. It is
  mode-keyable.

  `target_trap` mirrors the source's TargetTrap flag: the skill may be aimed at
  an armed trap, which every other attack-type skill fails on at cast end. It
  is mode-keyable.

  `no_trap_primary` refuses a trap as the skill's primary target, silently and
  before any cost, even when `target_trap` lets the skill's hits damage traps.
  It is not a source DB flag and defaults to false.

  `skill_unit_target` marks a ground skill whose source target type is Trap:
  it is also aimed at one unit, a skill unit named by its stored cell id
  included, and acts on exactly that unit. The cell form stays, for clients
  that aim it at the ground. It defaults to false.

  `ignore_cicada` declares whether Cicada-style evasion can intercept the skill.
  It defaults to false and is mode-keyable.

  `cast_cancel` mirrors the source's CastCancel flag (default true): damage to
  the caster cancels the skill's cast. It is mode-keyable.

  `cast_defense_reduction` mirrors the source's CastDefenseReduction (default
  0): the percent of hard DEF a unit loses while its cast bar for the skill runs.

  `ignore_atk_card` mirrors the source's IgnoreAtkCard damage flag. Among other
  things it keeps classic Magnum Break's fire aura out of the skill's hits. It
  is mode-keyable.

  `target_hidden`, `is_npc` and `damage_splash` mirror the source's TargetHidden
  and IsNpc flags and its Splash damage flag. TargetHidden lets the skill reach
  a Hiding target; IsNpc and Splash change how a splash recipient's skill use is
  checked. They are mode-keyable and never inferred from other fields.
  `ignore_hovering` preserves the mode-specific IgnoreHovering flag for
  recipients carrying the Hovering status.

  `damage_kind` is the skill DB `Type` (`:none` when the DB sets none) and
  `damage_type` its `NoDamage` damage flag, both exactly as each mode's DB
  declares them. Neither is the cast type: whether a cast resolves as a damage
  cast also depends on how it is targeted (`cast_type/1`).

  `allow_when_hidden` mirrors the source's AllowWhenHidden flag: a Hiding
  player may use the skill, and its splash or ground hits still land while the
  caster stays hidden. It is mode-keyable.

  `active_instance`, `no_reiteration`, `no_footset`, `unit_layout` and
  `unit_range` mirror the source's ActiveInstance, the NoReiteration and
  NoFootSet unit flags, and the unit Layout and Range (scalar or per level).
  `dummy_unit` marks a skill whose unit is the generic placeholder unit, which
  never keeps an element field off its cell. They decide whether a
  ground placement is refused at cast end (see `Skill.Unit.PlacementCheck`):
  a caster holding `active_instance` groups of the skill, another unit too
  close, or a character standing on the area. A skill declares them only when
  its cast reaches the ground cast end; a skill that places its unit from a
  self cast (classic Basilica) never reads them. `is_trap` mirrors the IsTrap
  flag. All are mode-keyable.

  `ranged_single_unit` mirrors the RangedSingleUnit unit flag: Land Protector
  or Ganbantein removes the whole field only when it covers the field's centre
  cell, and leaves every other cell standing. It is mode-keyable.

  `toggleable` mirrors the source's Toggleable flag: while the skill's own
  `status` is active, using the skill again only ends it, so its cast-begin
  checks after the weight limit and its whole requirement are skipped.
  `no_target_self` mirrors the NoTargetSelf flag: a player cannot aim the skill
  at themselves. Both are mode-keyable. `support` marks a `:target_any` skill
  whose DB TargetType is Support (every `:target_ally` and
  `:target_resurrection` skill is); see `support?/1`.

  The combat exceptions below are engine-only and mode-keyable; each marks a
  skill the damage, proc or range rules treat differently from every other.

  - `masteries` (default `:all`): which flat bonuses a weapon hit stacks.
    `:none` takes no mastery, refine, Star Crumb or spirit sphere bonus and,
    for a player, no ATK percent; `:refine_and_star` keeps only the refine and
    Star Crumb bonuses.
  - `def_piercing` (default `:equipment`): a weapon hit can gain damage from
    the target's DEF through equipment. `:never` blocks it and `:innate`
    pierces without gear, at double strength in pre-renewal.
  - `ignore_status_skill_ratio`: the skill ratio takes no status adds (Over
    Thrust, Frenzy). `ignore_atk_percent`: no caster's ATK percent applies.
  - `ignore_hilt_binding`, `ignore_weapon_element_rate`, `ignore_edp` and
    `ignore_kihop`: the hit takes no Hilt Binding ATK, no weapon element
    property rate, no renewal EDP multiplier, no Kihop rate.
  - `forced_neutral`: the hit takes a neutral attribute step after its own.
  - `element_after_defense`: a component-built player hit re-takes its element
    after defense.
  - `unsplit_on_plant`: the hit keeps its whole hit count against an
    infinite-defense target the ruleset accepts.
  - `no_add_eff`: the hit never rolls the attacker's equipment additional
    effects.
  - `range_class`: overrides the hit's short/long class per caster, as
    `[all: class]`, `[mob: class]` or `[non_player: class]`; the first entry
    matching the caster wins.
  - `no_target_break`: a connected hit rolls no equipment break on its target
    (the attacker's own break rolls stay).
  - `self_hit_weapon`: a hit on its own caster counts as a weapon attack for
    the equipment procs.
  - `knockback_on_any_hit`: a connected hit pushes even below one damage per
    division.
  - `allow_perfect_dodge`: the target's perfect dodge applies to the hit.
  - `ignore_heal_power`: the caster's heal power never raises the skill's
    heal (`Combat.SkillHeal`). `ignore_target_heal_rate`: the target's
    received-heal statuses do not either. `no_heal_matk`: the renewal heal adds
    no MATK part. `unhalved_heal_strike`: a strike with the heal takes its whole
    base.

  `vulture_range` and `snake_eye_range` mark skills whose cast range grows with
  the caster's Vulture's Eye and Snake Eye, respectively. Their learned levels
  are added after the 14-cell server cap for player casters, regardless of
  weapon type. Both flags are mode-invariant and their bonuses add together.

  Any mode-keyable option (see `resolve_mode/2`) may be given as
  `[renewal: value, pre_renewal: value]` instead of a plain value, so a skill
  whose renewal and pre-renewal numbers diverge declares both from the same
  `use Skill` call. `<SkillModule>.definition/1` selects the resolved
  `Definition` for a given `Aesir.Commons.GameMode.t()`; `definition/0` resolves
  the booted mode (`Aesir.Commons.GameMode.mode/0`).

  Use `build!/2` to construct a validated definition from `use` options.
  """

  use TypedStruct

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.DefinitionValidation
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Requirement

  @typedoc "How a skill is targeted (rAthena `inf`)."
  @type target_type ::
          :self
          | :target_enemy
          | :target_ally
          | :target_any
          | :target_corpse
          | :target_resurrection
          | :ground
          | :passive

  @typedoc "The skill DB `NoDamage` damage flag: `:no_damage` when it is set."
  @type damage_type :: :damage | :no_damage

  @typedoc "The skill DB `Type`: weapon, magic, misc, or none."
  @type damage_kind :: :weapon | :magic | :misc | :none

  @typedoc """
  How a completed cast resolves: on the ground, as a no-damage cast, or as a
  damage cast (see `cast_type/1`).
  """
  @type cast_type :: :ground | :no_damage | :damage

  @typedoc """
  Which value feeds the physical base-damage step: the equipped weapon
  (`:weapon`, the default) or the equipped shield (`:shield`, base
  `batk + 4×refine + shield_weight`). A shield-based skill cast by a mob, which
  has no shield, falls back to the plain weapon/batk base.
  """
  @type damage_base :: :weapon | :shield

  @typedoc """
  Attack element atom (rAthena `Element`). `:weapon` is the attacker's weapon
  element and `:endowed` its endow's alone, both resolved when the skill strikes.
  """
  @type element :: atom()

  @typedoc "A catalyst item consumed on cast (rAthena `RequiredItems`)."
  @type item_cost_entry :: %{id: integer(), amount: pos_integer()}

  @typedoc """
  A skill's cast range: a flat cell count, or a per-level list (index 0 is
  level 1) for a skill whose reach grows with level. Read through
  `range_at_level/2` rather than off the struct directly, so both shapes
  resolve the same way.
  """
  @type range :: integer() | [integer()]

  @typedoc """
  A skill's hit divisions (rAthena `HitCount`): a nonzero signed scalar, or a
  per-level list of them (index 0 is level 1). Positive counts repeat the one
  calculated damage, negative counts split it into equal parts. Read through
  `hit_count_at_level/2`; runtime overrides (target size, weapon, spheres) are
  the skill's own branch before normalization.
  """
  @type hit_count :: integer() | [integer()]

  @typedoc """
  How the skill's damage shows by default (the skill DB `Hit`): `:normal`
  (a row without `Hit`), `:single` or `:multi_hit`. Resolved per hit by
  `Combat.SkillHitDisplay`.
  """
  @type hit :: :normal | :single | :multi_hit

  @typedoc "Whose id a skill's own no-damage effect shows as its source, or `:none` for no effect."
  @type effect_source :: :caster | :target | :none

  @typedoc "How a skill's own no-damage effect shows its level: as is, or `:unleveled`."
  @type effect_level :: :level | :unleveled

  typedstruct do
    field :id, integer(), enforce: true
    field :name, atom(), enforce: true
    field :display_name, String.t(), enforce: true
    field :max_level, pos_integer(), enforce: true
    field :target_type, target_type(), default: :self
    field :damage_type, damage_type(), default: :no_damage
    field :range, range(), default: 0
    field :element, element(), default: :neutral
    field :knockback, non_neg_integer() | [non_neg_integer()], default: 0
    field :hit_count, hit_count(), default: 1
    field :hit, hit(), default: :single
    field :splash_radius, non_neg_integer() | [non_neg_integer()], default: 0
    field :hit_interval, non_neg_integer(), default: 0
    field :unit_duration, [non_neg_integer()], default: []
    field :hp_cost, [non_neg_integer()], default: []
    field :hp_cost_rate, [integer()], default: []
    field :sp_cost, [non_neg_integer() | :all], default: []
    field :sphere_cost, [non_neg_integer() | :all], default: []
    field :zeny_cost, [non_neg_integer()], default: []
    field :duration, [non_neg_integer()], default: []
    field :duration2, [non_neg_integer()], default: []
    field :cast_time, [non_neg_integer()], default: []
    field :fixed_cast_time, [integer()], default: []
    field :ignore_dex, boolean(), default: false
    field :ignore_status_cast, boolean(), default: false
    field :ignore_item_cast, boolean(), default: false
    field :ignore_status_delay, boolean(), default: false
    field :ignore_item_delay, boolean(), default: false
    field :ignore_noncrit_atk_bonus, boolean(), default: false
    field :ignore_atk_card, boolean(), default: false
    field :ignore_auto_guard, boolean(), default: false
    field :ignore_gvg_reduction, boolean(), default: false
    field :ignore_bg_reduction, boolean(), default: false
    field :target_emperium, boolean(), default: false
    field :target_trap, boolean(), default: false
    field :no_trap_primary, boolean(), default: false
    field :skill_unit_target, boolean(), default: false
    field :ignore_cicada, boolean(), default: false
    field :ignore_def_card, boolean(), default: false
    field :ignore_devotion, boolean(), default: false
    field :ignore_element, boolean(), default: false
    field :ignore_flee, boolean(), default: false
    field :critical, boolean(), default: false
    field :cast_cancel, boolean(), default: true
    field :cast_defense_reduction, non_neg_integer(), default: 0
    field :target_hidden, boolean(), default: false
    field :is_npc, boolean(), default: false
    field :ignore_hovering, boolean(), default: false
    field :damage_splash, boolean(), default: false
    field :allow_when_hidden, boolean(), default: false
    field :active_instance, non_neg_integer(), default: 0
    field :no_reiteration, boolean(), default: false
    field :no_footset, boolean(), default: false
    field :unit_layout, non_neg_integer(), default: 0
    field :unit_range, non_neg_integer() | [non_neg_integer()], default: 0
    field :is_trap, boolean(), default: false
    field :ranged_single_unit, boolean(), default: false
    field :dummy_unit, boolean(), default: false
    field :defer_ammo, boolean(), default: false
    field :zeny_paid_by_effect, boolean(), default: false
    field :effect_source, effect_source() | nil, default: nil
    field :effect_level, effect_level(), default: :level
    field :keeps_walk, boolean(), default: false
    field :masteries, :all | :none | :refine_and_star, default: :all
    field :def_piercing, :equipment | :never | :innate, default: :equipment
    field :ignore_status_skill_ratio, boolean(), default: false
    field :ignore_atk_percent, boolean(), default: false
    field :ignore_hilt_binding, boolean(), default: false
    field :ignore_weapon_element_rate, boolean(), default: false
    field :ignore_edp, boolean(), default: false
    field :ignore_kihop, boolean(), default: false
    field :forced_neutral, boolean(), default: false
    field :element_after_defense, boolean(), default: false
    field :unsplit_on_plant, boolean(), default: false
    field :no_add_eff, boolean(), default: false
    field :range_class, [{:all | :mob | :non_player, :short | :long}], default: []
    field :no_target_break, boolean(), default: false
    field :self_hit_weapon, boolean(), default: false
    field :knockback_on_any_hit, boolean(), default: false
    field :allow_perfect_dodge, boolean(), default: false
    field :ignore_heal_power, boolean(), default: false
    field :ignore_target_heal_rate, boolean(), default: false
    field :no_heal_matk, boolean(), default: false
    field :unhalved_heal_strike, boolean(), default: false
    field :equip_lock_after_cast, :duration1 | nil, default: nil
    field :after_cast_delay, [non_neg_integer()], default: []
    field :after_cast_walk_delay, [non_neg_integer()], default: []
    field :no_walk_delay, boolean(), default: false
    field :cooldown, [non_neg_integer()], default: []
    field :damage_kind, damage_kind(), default: :weapon
    field :damage_base, damage_base(), default: :weapon
    field :item_cost, [item_cost_entry()], default: []
    # Unannotated skills are player-only; caster-generic skills opt in.
    field :requires, [Requirement.t()], default: [:player_state]
    field :require_ammo, [atom()], default: []
    field :ammo_qty, [non_neg_integer()], default: []
    field :require_weapon, [atom()], default: []
    field :require_recovered_weight, boolean(), default: false
    field :vulture_range, boolean(), default: false
    field :snake_eye_range, boolean(), default: false
    field :status, atom() | nil, default: nil
    field :toggleable, boolean(), default: false
    field :no_target_self, boolean(), default: false
    field :support, boolean(), default: false
    field :quest_skill, boolean(), default: false
    field :quest_owner_job, atom() | nil, default: nil
    # Never learned: a soul link lends it at level 1 (`SkillTree.link_tree/2`).
    field :spirit_skill, boolean(), default: false
  end

  @metadata_schema %{
    id: {:required, :integer},
    name: {:required, :atom},
    display_name: {:required, :string},
    max_level: {:required, {:integer, {:gt, 0}}},
    target_type: {
      :enum,
      [
        :self,
        :target_enemy,
        :target_ally,
        :target_any,
        :target_corpse,
        :target_resurrection,
        :ground,
        :passive
      ]
    },
    damage_type: {:enum, [:damage, :no_damage]},
    range: {:oneof, [:integer, {:list, :integer}]},
    element: :atom,
    knockback: {:oneof, [:integer, {:list, :integer}]},
    hit_count: {:oneof, [{:integer, {:neq, 0}}, {:list, {:integer, {:neq, 0}}}]},
    hit: {:enum, [:normal, :single, :multi_hit]},
    splash_radius: {:oneof, [:integer, {:list, :integer}]},
    hit_interval: :integer,
    unit_duration: {:list, :integer},
    hp_cost: {:list, {:integer, {:gte, 0}}},
    hp_cost_rate: {:list, :integer},
    sp_cost: {:list, {:oneof, [{:integer, {:gte, 0}}, {:literal, :all}]}},
    sphere_cost: {:list, {:oneof, [{:integer, {:gte, 0}}, {:literal, :all}]}},
    zeny_cost: {:list, :integer},
    duration: {:list, :integer},
    duration2: {:list, {:integer, {:gte, 0}}},
    cast_time: {:list, :integer},
    fixed_cast_time: {:list, :integer},
    ignore_dex: :boolean,
    ignore_status_cast: :boolean,
    ignore_item_cast: :boolean,
    ignore_status_delay: :boolean,
    ignore_item_delay: :boolean,
    ignore_noncrit_atk_bonus: :boolean,
    ignore_atk_card: :boolean,
    ignore_auto_guard: :boolean,
    ignore_gvg_reduction: :boolean,
    ignore_bg_reduction: :boolean,
    target_emperium: :boolean,
    target_trap: :boolean,
    no_trap_primary: :boolean,
    skill_unit_target: :boolean,
    ignore_cicada: :boolean,
    ignore_def_card: :boolean,
    ignore_devotion: :boolean,
    ignore_element: :boolean,
    ignore_flee: :boolean,
    critical: :boolean,
    cast_cancel: :boolean,
    cast_defense_reduction: {:integer, {:gte, 0}},
    target_hidden: :boolean,
    is_npc: :boolean,
    ignore_hovering: :boolean,
    damage_splash: :boolean,
    allow_when_hidden: :boolean,
    active_instance: {:integer, {:gte, 0}},
    no_reiteration: :boolean,
    no_footset: :boolean,
    unit_layout: {:integer, {:gte, 0}},
    unit_range: {:oneof, [{:integer, {:gte, 0}}, {:list, {:integer, {:gte, 0}}}]},
    dummy_unit: :boolean,
    is_trap: :boolean,
    ranged_single_unit: :boolean,
    defer_ammo: :boolean,
    zeny_paid_by_effect: :boolean,
    effect_source: {:enum, [:caster, :target, :none]},
    effect_level: {:enum, [:level, :unleveled]},
    keeps_walk: :boolean,
    masteries: {:enum, [:all, :none, :refine_and_star]},
    def_piercing: {:enum, [:equipment, :never, :innate]},
    ignore_status_skill_ratio: :boolean,
    ignore_atk_percent: :boolean,
    ignore_hilt_binding: :boolean,
    ignore_weapon_element_rate: :boolean,
    ignore_edp: :boolean,
    ignore_kihop: :boolean,
    forced_neutral: :boolean,
    element_after_defense: :boolean,
    unsplit_on_plant: :boolean,
    no_add_eff: :boolean,
    range_class:
      {:list, {:tuple, [{:enum, [:all, :mob, :non_player]}, {:enum, [:short, :long]}]}},
    no_target_break: :boolean,
    self_hit_weapon: :boolean,
    knockback_on_any_hit: :boolean,
    allow_perfect_dodge: :boolean,
    ignore_heal_power: :boolean,
    ignore_target_heal_rate: :boolean,
    no_heal_matk: :boolean,
    unhalved_heal_strike: :boolean,
    equip_lock_after_cast: {:enum, [nil, :duration1]},
    after_cast_delay: {:list, :integer},
    after_cast_walk_delay: {:list, {:integer, {:gte, 0}}},
    no_walk_delay: :boolean,
    cooldown: {:list, :integer},
    damage_kind: {:enum, [:weapon, :magic, :misc, :none]},
    damage_base: {:enum, [:weapon, :shield]},
    item_cost: {:list, %{id: {:required, :integer}, amount: {:required, {:integer, {:gt, 0}}}}},
    requires: {:list, {:enum, Requirement.all()}},
    require_ammo: {:list, :atom},
    ammo_qty: {:list, {:integer, {:gte, 0}}},
    require_weapon: {:list, :atom},
    require_recovered_weight: :boolean,
    vulture_range: :boolean,
    snake_eye_range: :boolean,
    status: :atom,
    toggleable: :boolean,
    no_target_self: :boolean,
    support: :boolean,
    quest_skill: :boolean,
    quest_owner_job: :atom,
    spirit_skill: :boolean
  }

  @max_skill_level 13

  @mode_keyable [
    :target_type,
    :range,
    :element,
    :damage_type,
    :damage_kind,
    :knockback,
    :hit_count,
    :hit,
    :splash_radius,
    :hit_interval,
    :unit_duration,
    :hp_cost,
    :hp_cost_rate,
    :sp_cost,
    :sphere_cost,
    :zeny_cost,
    :duration,
    :duration2,
    :cast_time,
    :fixed_cast_time,
    :ignore_item_cast,
    :ignore_noncrit_atk_bonus,
    :ignore_atk_card,
    :ignore_auto_guard,
    :ignore_gvg_reduction,
    :ignore_bg_reduction,
    :target_emperium,
    :target_trap,
    :ignore_cicada,
    :ignore_def_card,
    :ignore_devotion,
    :status,
    :ignore_element,
    :ignore_flee,
    :critical,
    :cast_cancel,
    :target_hidden,
    :is_npc,
    :ignore_hovering,
    :damage_splash,
    :allow_when_hidden,
    :active_instance,
    :no_reiteration,
    :no_footset,
    :unit_layout,
    :unit_range,
    :is_trap,
    :ranged_single_unit,
    :after_cast_delay,
    :after_cast_walk_delay,
    :cooldown,
    :item_cost,
    :require_weapon,
    :require_recovered_weight,
    :toggleable,
    :no_target_self,
    :require_ammo,
    :ammo_qty,
    :max_level,
    :masteries,
    :def_piercing,
    :ignore_status_skill_ratio,
    :ignore_atk_percent,
    :ignore_hilt_binding,
    :ignore_weapon_element_rate,
    :ignore_edp,
    :ignore_kihop,
    :forced_neutral,
    :element_after_defense,
    :unsplit_on_plant,
    :no_add_eff,
    :range_class,
    :no_target_break,
    :self_hit_weapon,
    :knockback_on_any_hit,
    :allow_perfect_dodge,
    :ignore_heal_power,
    :ignore_target_heal_rate,
    :no_heal_matk,
    :unhalved_heal_strike,
    :effect_source,
    :effect_level
  ]

  @doc """
  Builds a validated `Definition` from `use`-macro options.

  Validates against the metadata schema and fills defaults; raises
  `ArgumentError` at compile time on unknown keys or invalid values, naming the
  offending module.
  """
  @spec build!(keyword(), module()) :: t()
  def build!(opts, module) do
    metadata = DefinitionValidation.validate!(@metadata_schema, opts, module)
    definition = struct!(__MODULE__, metadata)
    validate_quest_owner!(definition, module)
    definition
  end

  @doc """
  Resolves mode-keyed values in `opts` for `mode`.

  A value on a field listed in `@mode_keyable` is mode-keyed only when it is
  a keyword list whose keys are exactly `:renewal` and `:pre_renewal`, in
  either order; such a value resolves to its entry for `mode`. Every other
  value - a plain value, a malformed keyed list, or a keyed value on a field
  that isn't mode-keyable - passes through unchanged, so `build!/2`'s schema
  validation rejects it downstream and names the offending module.
  """
  @spec resolve_mode(keyword(), GameMode.t()) :: keyword()
  def resolve_mode(opts, mode) do
    Enum.map(opts, fn {field, value} -> {field, resolve_value(field, value, mode)} end)
  end

  defp resolve_value(field, value, mode) when field in @mode_keyable do
    if mode_keyed?(value), do: Keyword.fetch!(value, mode), else: value
  end

  defp resolve_value(_field, value, _mode), do: value

  defp mode_keyed?(value) do
    Keyword.keyword?(value) and Enum.sort(Keyword.keys(value)) == [:pre_renewal, :renewal]
  end

  defp validate_quest_owner!(%{quest_skill: true, quest_owner_job: nil}, module) do
    raise ArgumentError, "quest skill in #{inspect(module)} requires quest_owner_job"
  end

  defp validate_quest_owner!(%{quest_owner_job: nil}, _module), do: :ok
  defp validate_quest_owner!(%{quest_skill: true, quest_owner_job: :all}, _module), do: :ok

  defp validate_quest_owner!(%{quest_owner_job: owner}, module) do
    case AvailableJobs.job_name_to_id(owner) do
      {:ok, _job_id} ->
        :ok

      {:error, :unknown_job} ->
        raise ArgumentError, "unknown quest_owner_job #{inspect(owner)} in #{inspect(module)}"
    end
  end

  @doc "Whether the skill's DB TargetType is Support."
  @spec support?(t()) :: boolean()
  def support?(%__MODULE__{target_type: type}) when type in [:target_ally, :target_resurrection],
    do: true

  def support?(%__MODULE__{support: support}), do: support

  @doc """
  The skill's cast type: a ground skill is `:ground`; a self or support skill,
  or one flagged as dealing no damage, is `:no_damage`; every other skill is
  `:damage`. An enemy-aimed combo is declared `:target_enemy`, so it resolves as
  a damage cast; a `:target_any` skill resolves by its no-damage flag.
  """
  @spec cast_type(t()) :: cast_type()
  def cast_type(%__MODULE__{target_type: :ground}), do: :ground

  def cast_type(%__MODULE__{target_type: type})
      when type in [:self, :target_ally, :target_resurrection],
      do: :no_damage

  def cast_type(%__MODULE__{damage_type: :no_damage}), do: :no_damage
  def cast_type(%__MODULE__{}), do: :damage

  @doc """
  The cast type of one request. A `skill_unit_target` skill aimed at a unit or
  at its caster is a no-damage cast, checked as any unit-aimed support skill
  is; aimed at a cell it is a ground cast. Every other skill has `cast_type/1`.
  """
  @spec cast_type(t(), term()) :: cast_type()
  def cast_type(%__MODULE__{target_type: :ground, skill_unit_target: true}, target)
      when target == :self or (is_tuple(target) and elem(target, 0) == :unit),
      do: :no_damage

  def cast_type(%__MODULE__{} = definition, _target), do: cast_type(definition)

  @doc """
  Whose id the skill's own no-damage effect shows as its source: the declared
  `effect_source`, else the caster for a `:no_damage` cast type and `:none`
  for any other.
  """
  @spec effect_source(t()) :: effect_source()
  def effect_source(%__MODULE__{effect_source: nil} = definition) do
    if cast_type(definition) == :no_damage, do: :caster, else: :none
  end

  def effect_source(%__MODULE__{effect_source: source}), do: source

  @doc """
  Resolves a skill's declared range to a plain cell count for `level`.

  A flat `range` (the common case, including the `-1` "use the weapon's
  range" sentinel) is returned unchanged regardless of level. A per-level
  list is read with `table_at_level/2`; an unlearned preview (`level` `0`)
  reads the first level's entry.
  """
  @spec range_at_level(t(), non_neg_integer()) :: integer()
  def range_at_level(%__MODULE__{range: range}, _level) when is_integer(range), do: range

  def range_at_level(%__MODULE__{range: range}, level) when is_list(range),
    do: table_at_level(range, max(level, 1))

  @doc """
  Resolves a scalar or per-level unit range, a list read with
  `table_at_level/2`. A unit whose range is 0 or less covers its own cell.
  """
  @spec unit_range_at_level(t(), non_neg_integer()) :: non_neg_integer()
  def unit_range_at_level(%__MODULE__{unit_range: range}, _level) when is_integer(range),
    do: range

  def unit_range_at_level(%__MODULE__{unit_range: ranges}, level) when is_list(ranges),
    do: table_at_level(ranges, max(level, 1))

  @doc "Resolves a scalar or per-level splash radius, a list read with `table_at_level/2`."
  @spec splash_radius_at_level(t(), non_neg_integer()) :: non_neg_integer()
  def splash_radius_at_level(%__MODULE__{splash_radius: radius}, _level)
      when is_integer(radius), do: radius

  def splash_radius_at_level(%__MODULE__{splash_radius: radii}, level) when is_list(radii),
    do: table_at_level(radii, max(level, 1))

  @doc """
  Resolves a skill's declared signed hit divisions for `level`.

  A scalar count applies to every level; a per-level list is read with
  `table_at_level/2`, with level `0` reading the first entry.
  """
  @spec hit_count_at_level(t(), non_neg_integer()) :: integer()
  def hit_count_at_level(%__MODULE__{hit_count: count}, _level) when is_integer(count),
    do: count

  def hit_count_at_level(%__MODULE__{hit_count: counts}, level) when is_list(counts),
    do: table_at_level(counts, max(level, 1))

  @doc """
  Resolves the ammunition units a skill level requires in the ammo slot, read
  with `requirement_at_level/2`.

  Returns `0` when the skill declares no ammo type, or when the level's amount
  is not positive: the source only checks ammunition when the resolved
  quantity is nonzero, so a declared type alone requires nothing.
  """
  @spec ammo_qty_at_level(t(), non_neg_integer()) :: non_neg_integer()
  def ammo_qty_at_level(%__MODULE__{require_ammo: []}, _level), do: 0

  def ammo_qty_at_level(%__MODULE__{ammo_qty: amounts}, level) do
    case requirement_at_level(amounts, max(level, 1)) do
      qty when is_integer(qty) and qty > 0 -> qty
      _none -> 0
    end
  end

  @doc """
  The skill's `Duration2` at `level`, 0 when it declares none, read with
  `level_value/2`.
  """
  @spec duration2_at_level(t(), pos_integer()) :: non_neg_integer()
  def duration2_at_level(%__MODULE__{duration2: []}, _level), do: 0

  def duration2_at_level(%__MODULE__{duration2: durations}, level),
    do: level_value(durations, level)

  @doc """
  Reads a nonempty per-level table at `level`.

  A level past the declared list reads it the way the skill DB fills its
  tables: up to level 13 the list continues its linear trend (the first step
  size whose difference repeats over the whole list, a fall below 1 held at 1)
  or repeats its last value, and above level 13 the last three entries project
  the growth. A table holding `:all` repeats its last entry at every level.
  """
  @spec level_value(nonempty_list(integer() | :all), pos_integer()) :: integer() | :all
  def level_value(values, level) do
    table = fill_levels(values, @max_skill_level)
    [a, b, c] = Enum.slice(table, (@max_skill_level - 3)..(@max_skill_level - 1))

    if level > @max_skill_level and is_integer(c) and c > 1,
      do:
        c + div((level - @max_skill_level + 1) * (b - a), 2) +
          div((level - @max_skill_level) * (c - b), 2),
      else: Enum.at(table, min(level, @max_skill_level) - 1)
  end

  @doc """
  Reads a per-level table (cast times, delays, cooldowns, an SP cost an effect
  or a display reads) at `level` the way the skill DB serves it: 0 for an
  empty table, a declared level as written, and any other level through
  `level_value/2`, which fills the list to level 13 and projects above it.
  """
  @spec table_at_level([integer() | :all], pos_integer()) :: integer() | :all
  def table_at_level([], _level), do: 0
  def table_at_level(values, level) when level <= length(values), do: Enum.at(values, level - 1)
  def table_at_level(values, level), do: level_value(values, level)

  @doc """
  Reads a per-level requirement table (SP, HP, spheres, zeny) at `level`
  the way a cast's requirement does: `table_at_level/2` with the level held at
  13, so a level above it reads the filled level-13 value, never a projection.
  """
  @spec requirement_at_level([integer() | :all], pos_integer()) :: integer() | :all
  def requirement_at_level(values, level),
    do: table_at_level(values, min(level, @max_skill_level))

  @doc """
  Fills a nonempty per-level list up to the requested level, continuing its
  trend or repeating its last value. A list holding `:all` has no trend and
  repeats its last value.
  """
  @spec fill_levels(nonempty_list(integer() | :all), pos_integer()) :: [integer() | :all]
  def fill_levels(values, max_level) when length(values) >= max_level,
    do: Enum.take(values, max_level)

  def fill_levels(values, max_level) do
    n = length(values)

    trend_step =
      Enum.all?(values, &is_integer/1) && Enum.find(1..div(n, 2)//1, &trend?(values, n, &1))

    case trend_step do
      step when is_integer(step) ->
        trend_fill(
          values,
          max_level,
          step,
          Enum.at(values, n - 1) - Enum.at(values, n - step - 1)
        )

      _no_trend ->
        values ++ List.duplicate(List.last(values), max_level - n)
    end
  end

  defp trend?(values, n, step) do
    diff = Enum.at(values, n - 1) - Enum.at(values, n - step - 1)
    Enum.all?(step..(n - 1), &(Enum.at(values, &1) - Enum.at(values, &1 - step) == diff))
  end

  defp trend_fill(values, max_level, _step, _diff) when length(values) >= max_level, do: values

  defp trend_fill(values, max_level, step, diff) do
    next = Enum.at(values, length(values) - step) + diff

    if next < 1 and List.last(values) >= 0,
      do: values ++ List.duplicate(1, max_level - length(values)),
      else: trend_fill(values ++ [next], max_level, step, diff)
  end

  @doc """
  The monotonic deadline until which a cast at `level` ending at `now` holds
  equipment changes, or `nil` when the skill holds none.
  """
  @spec equip_lock_until(t(), pos_integer(), integer()) :: integer() | nil
  def equip_lock_until(
        %__MODULE__{equip_lock_after_cast: :duration1, duration: durations},
        level,
        now
      ),
      do: now + Enum.at(durations, level - 1, 0)

  def equip_lock_until(%__MODULE__{}, _level, _now), do: nil
end
