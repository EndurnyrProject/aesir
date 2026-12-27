defmodule Aesir.ZoneServer.Mmo.StatusEffect.Definition do
  @moduledoc """
  Behaviour and macro for defining status effects as plain Elixir modules.

  A status effect module declares its static metadata (properties, immunities,
  relationships with other statuses) through `use` options, validated with Peri
  at compile time, and implements its behavior through optional callbacks.

  ## Example

      defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Poison do
        use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
          id: :sc_poison,
          properties: [:debuff, :damage_over_time],
          calc_flags: [:def],
          immunity: [:boss, :plant],
          tick_interval: 1_000

        @impl true
        def defense_step(:def, _entry, value, %{unit_type: :player}), do: value
        def defense_step(_channel, _entry, value, _context), do: div(value * 75, 100)

        @impl true
        def on_tick(target, instance, context) do
          # plain Elixir, full pattern matching and tooling
          {:ok, instance}
        end
      end

  ## Metadata options

    - `:id` - the status identifier atom (required, e.g. `:sc_poison`)
    - `:metadata` - status-specific metadata exposed to consumers
    - `:properties` - list of known properties (`:buff`, `:debuff`, etc.);
      `:prevents_items`, `:prevents_chat`, and `:prevents_equip_change` block
      the corresponding player actions while the status is active
    - `:calc_flags` - stat recalculation flags
    - `:flags` - behavior flags; `:no_pick_item` stops a player holder picking
      up items and `:no_interact` drops its sit and stand requests; `:failed_mado`
      refuses a no-avoid start while the target carries the Madogear option;
      `:force_sit` seats the player and prevents voluntary standing until the
      last such status ends; `:stop_attacking` stops the holder's attack when
      the status starts, `:on_touch` re-runs
      the touch check of a player's cell when the status ends, and
      `:remove_on_move` ends the status on every position change on the
      holder's map, its own cell included, but not on a warp; `:send_look`
      redraws a player holder's looks when the status starts and ends
      (`DyeHandler`);
      `:no_forced_end` (with `:no_clear_buff`) refuses a script's `sc_end`;
      `:recalc_now_on_start` and `:recalc_now_on_end` recalculate a player
      holder's stats at once when the status starts or ends, even while delayed
      hits are pending; `:waive_gemstones` waives a player holder's gemstone
      catalysts
    - `:prevented_by` - statuses that prevent this one from being applied
    - `:conflicts_with` - statuses that cannot coexist with this one
    - `:end_on_start` - statuses removed when this one is applied
    - `:end_on_end` - statuses ended when this one ends, on every end path,
      after its own end logic (an infinite Endure stays)
    - `:end_return` - statuses that end the application instead: when any of them is
      active, they are all removed and the application reports success without
      storing this status (re-applying Confusion cures it)
    - `:allow_skills` - skill ids exempt from this status' `:prevents_skills`, e.g.
      the skill that toggles the status off (Play Dead recasts NV_TRICKDEAD)
    - `:blocked_skills` - skill ids denied even when the status does not broadly
      prevent skills
    - `:immunity` - races/elements/special flags immune to this status
    - `:cleanse` - statuses that cure this one
    - `:bypass_resistance` - the status has no defense recipe: an application
      only rolls its chance (see `StatusEffect.Resistance`)
    - `:initial_phase` - starting phase for multi-phase statuses
    - `:tick_interval` - default tick interval in milliseconds
    - `:duration` - base duration in milliseconds
    - `:permanent` - when true, the status never auto-expires (ignores duration)
    - `:no_save` - when true, the status is not persisted across logout
    - `:no_save_infinite` - when true, a logout ends the status before saving
      while it is infinite (`val4` set or no expiry)
    - `:dye` - when true, a player's start hides the view clothes palette and
      its end draws the hidden colour again (`Handlers.DyeHandler`)
    - `:remove_on_map_change` - when true, the status ends through the ordinary
      removal path whenever its holder leaves its map: every warp, the same map
      included (`Interpreter.remove_on_map_change/2`). Mode-keyable
    - `:remove_on_death` - when true (the default), death ends the status through
      the ordinary removal path. Set it to false only for finite statuses designed
      to keep their remaining duration through death
    - `:target_types` - unit types eligible to hold the status. Defaults to
      players, mobs, and Homunculi; narrow it only when the callback depends on
      player-only state such as equipment or player SP delivery.
    - `:require_weapon` - list of weapon type atoms (mirrors rAthena's
      `SCF_REQUIREWEAPON`); when non-empty, the status ends the moment none of
      its holder's wielded weapons (either hand when dual-wielding) is in the
      list. Enforced by
      `Interpreter.enforce_weapon_requirements/3`, called after equipment
      changes and job changes; use it for a self-buff that only functions
      with a specific weapon class (e.g. Two-Hand Quicken and a two-handed
      sword)
    - `:no_dispel` - **required**; when true, the status survives Dispel (mirrors
      rAthena's `SCF_NODISPELL` status flag). There is no default: dispel
      disposition is a per-status gameplay decision that must be made
      deliberately, so a new status cannot silently become dispellable. Note
      that this is *not* a buff/debuff distinction - rAthena's `SA_DISPELL`
      walks every entry in `status_db` and ends everything that lacks the flag,
      so Poison, Stun, Curse, Silence, Blind, Bleeding, Freeze and Stone are all
      dispellable. Mirror the `NoDispell` flag of the matching entry in each
      mode's rAthena `status.yml`. A status with no entry in a mode is `true`
      there, and an `:engine_only` status is always `true`: Dispel never
      reaches what it models.
    - `:no_clear_buff` - **required**; when true, clearing a unit's buffs
      (Gospel, Hermode, Tarot's High Priestess) never ends the status, whatever
      the clearing asks for. Mirrors the `NoClearbuff` flag of the matching entry
      in each mode's rAthena `status.yml`; a status with no entry in a mode is
      `true` there.
    - `:clear_buff_flags` - the status's flags that clearing buffs reads:
      `:debuff` (cleared as a debuff, never as a buff), `:remove_on_refresh`,
      `:remove_chemical_protect` and `:remove_on_hermode`, mirroring the
      `Debuff`, `RemoveOnRefresh`, `RemoveChemicalProtect` and
      `RemoveOnHermode` flags. Independent of `:properties`.
    - `:engine_only` - when true, the status has no rAthena status behind it (an
      option, a link or a marker Aesir keeps as a status), so it never counts as
      a held status where the reference checks whether a unit has any.
    - `:icon` - `:efst` id atom for the buff/debuff icon bar (resolved via `Mmo.Efst`)
    - `:opt1` - sprite body state, e.g. `:stone | :freeze` (`Mmo.Opt1`, single-valued)
    - `:opt2` - sprite health state, e.g. `:poison | :curse` (`Mmo.Opt2`, bitmask)
    - `:option` - sprite effect state, e.g. `:hide | :cloak` (`Mmo.Option`, bitmask);
      a list sets every bit in it, e.g. `[:cloak, :chasewalk]`
    - `:opt3` - sprite virtue state (`Mmo.Opt3`, bitmask)
    - `:on_apply_effect` - `:ef_*` one-shot effect fired on apply (`Mmo.EffectId`)
    - `:overlap_ignore_level` - when true, a new application always replaces the
      held one, whatever its level (mirrors the `OverlapIgnoreLevel` flag of
      `status.yml`); otherwise `c:overlap/3` decides
    - `:reference_status` - for one of the variants Aesir splits a single
      reference status into (the reference tells them apart by a value): the
      status id every variant of that reference status names, its own included.
      A unit holds at most one variant: a new one meets the held one through
      `c:overlap/3` as the same status would, and replaces it there. A script
      naming the reference status starts the variant `c:script_variant/2`
      selects and ends whichever is held (`StatusEffect.SplitStatus`).

  `:end_on_start`, `:end_on_end`, `:end_return`, `:prevented_by`, `:no_save`, `:duration`,
  `:no_dispel`, `:no_clear_buff`, `:clear_buff_flags` and `:immunity` also accept `[renewal: value, pre_renewal: value]` for mode-specific values.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.DefinitionValidation
  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.Skill.Definition, as: SkillDefinition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Defense
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref

  @typedoc "The unit a status effect is attached to."
  @type target :: {Unit.unit_type(), integer()}

  @typedoc "Inputs supplied to a hook; the available keys depend on the event."
  @type context :: %{
          optional(:unit_type) => Unit.unit_type(),
          optional(:target_id) => integer(),
          optional(:caster_id) => integer() | nil,
          optional(:target) => map(),
          optional(:caster) => map(),
          optional(:state) => map(),
          optional(:val1) => integer(),
          optional(:val2) => integer(),
          optional(:val3) => integer(),
          optional(:val4) => integer(),
          optional(:duration) => integer() | nil,
          optional(:loaded) => boolean(),
          optional(atom()) => term()
        }

  @typedoc "Validated status options for one game mode, with the module added by the registry."
  @type metadata :: %{
          required(:id) => atom(),
          required(:properties) => [atom()],
          required(:flags) => [atom()],
          required(:target_types) => [Unit.unit_type()],
          required(:prevented_by) => [atom()],
          required(:conflicts_with) => [atom()],
          required(:end_on_start) => [atom()],
          required(:end_on_end) => [atom()],
          required(:end_return) => [atom()],
          required(:immunity) => [atom()],
          required(:duration) => pos_integer() | nil,
          required(:tick_interval) => pos_integer() | nil,
          required(:no_dispel) => boolean(),
          required(:no_clear_buff) => boolean(),
          required(:overlap_ignore_level) => boolean(),
          optional(:module) => module(),
          optional(atom()) => term()
        }

  @typedoc """
  A skill the status asks the engine to cast on its holder's behalf, naming the
  skill by its catalog name. Drained by the combat path that fired the hook.
  """
  @type auto_cast :: {:auto_cast, atom(), pos_integer(), {:unit, integer()}}

  @typedoc "A typed aggregate-local heal emitted by an attacker-side status proc."
  @type local_heal :: {:local_heal, Ref.t(), pos_integer(), Ref.t()}

  @typedoc "A player action committed after validation and before execution."
  @type committed_action :: :normal_attack | {:skill, pos_integer()}

  @typedoc "Bounded Poison metadata attached to one ordinary swing."
  @type poison_rider :: %{
          chance: 1..100,
          level: pos_integer(),
          duration: pos_integer()
        }

  @typedoc "Bounded damage and Poison changes claimed for one ordinary swing."
  @type normal_attack_modifier :: %{
          required(:damage_rate) => non_neg_integer(),
          optional(:poison) => poison_rider()
        }

  @typedoc "Result of an attacker-side ordinary-swing callback."
  @type before_normal_attack_result ::
          :continue | {:claim, normal_attack_modifier()}

  @typedoc "A follow-up action a lifecycle callback asks the engine to run after it returns."
  @type follow_up :: {atom(), keyword()} | auto_cast() | local_heal()

  @typedoc """
  Result of a lifecycle callback.

  The 3-element form lets a hook request follow-ups the engine drains once the
  triggering event has settled: `{status_id, params}` applies another status
  (`on_damage`), `{:auto_cast, skill_name, level, target}` casts a skill for the
  holder (`on_dealt_damage`).
  """
  @type hook_result ::
          {:ok, StatusEntry.t()}
          | {:ok, StatusEntry.t(), [follow_up()]}
          | :remove
          | {:error, term()}

  @doc "Returns the status identifier atom."
  @callback id() :: atom()

  @doc "Returns the validated static metadata for this status."
  @callback metadata() :: metadata()

  @doc "Returns the stat modifiers granted by this status for the given instance."
  @callback modifiers(StatusEntry.t(), context()) :: map()

  @doc """
  Runs ordered start actions before held-level overlap is checked.

  A cure-only result succeeds without replacing an existing instance. Continue
  actions end only the named statuses before normal overlap and initialization.
  A refusal fails the application with its reason, ending and storing nothing,
  whatever instance is held.
  The early context carries `:loaded`; values are available on the instance.
  """
  @callback before_overlap(target(), StatusEntry.t(), context()) ::
              :continue
              | {:continue, [{:end_status, atom()}]}
              | {:end_only, [atom()]}
              | {:refuse, term()}

  @doc """
  Invoked when the status is applied, before it is stored; the returned
  `val1`-`val4`, `state` and `phase` are kept, so the values the status sets
  when it starts are stored and persisted with it. The context carries the
  resolved `:duration` (nil for a permanent status) and `:loaded` (true when
  restoring a saved status). May veto the application by returning :remove.
  Ordered cure-only and linked-status start actions belong in before_overlap/3.
  """
  @callback on_apply(target(), StatusEntry.t(), context()) :: hook_result()

  @doc """
  Invoked when the status is removed or expires, and to undo `c:on_apply/3`
  for an application that was never stored (its `generation` is nil).
  """
  @callback on_expire(target(), StatusEntry.t(), context()) :: :ok

  @doc """
  Invoked on every tick while the status is active; the returned `val1`-`val4`,
  `state` and `phase` are kept, so a value the tick changes is persisted.
  """
  @callback on_tick(target(), StatusEntry.t(), context()) :: hook_result()

  @doc """
  Invoked in a player holder's session right after it paid the SP upkeep a
  tick charged (`StatusEffect.Upkeep`), with the SP it has left; `:remove`
  ends the status. Defaults to `:ok`.
  """
  @callback after_upkeep(target(), StatusEntry.t(), non_neg_integer()) :: :ok | :remove

  @typedoc """
  How a new application meets the instance its holder already has: `:replace`
  it (optionally with the instance adjusted, e.g. merged values), `:keep` the
  held one (the application succeeds without changing it), or `:fail` the
  application.
  """
  @type overlap :: :replace | {:replace, StatusEntry.t()} | :keep | :fail

  @doc """
  Decides how a new application meets the held instance of the same status,
  after the statuses it ends on start are gone and before `c:on_apply/3`.

  Defaults to the reference rule: the held instance stays when its `val1` is
  greater than the new one's, unless the status ignores levels
  (`:overlap_ignore_level`).
  """
  @callback overlap(target(), StatusEntry.t(), StatusEntry.t()) :: overlap()

  @doc """
  Resolves the stored lifetime of a new application from its resistance-adjusted duration.

  Runs once before `c:on_apply/3` and may also set the values the instance stores. Restores
  of persisted statuses skip it. Defaults to the given duration, unchanged.
  """
  @callback resolve_duration(StatusEntry.t(), pos_integer()) :: {pos_integer(), StatusEntry.t()}

  @doc "Target-aware duration and value initialization, used instead of resolve_duration/2 when present."
  @callback resolve_duration(target(), StatusEntry.t(), pos_integer()) ::
              {pos_integer(), StatusEntry.t()}
  @doc """
  For a status that survives death (`remove_on_death: false`), whether this
  instance still ends with its holder, decided from its values (Elemental
  Change survives only while Holy or Dark). Optional.
  """
  @callback ends_on_death?(StatusEntry.t()) :: boolean()

  @optional_callbacks resolve_duration: 3, ends_on_death?: 1

  @doc """
  For a variant of a split reference status (`:reference_status`), whether a
  script starting that reference status on `holder_id` with the reference's
  `params` (`val1`-`val4`, `duration`, ...) starts this variant, and with which
  params in this variant's value layout. Exactly one variant of a family
  answers `{:ok, params}` for any params in each game mode. Defaults to
  `:other`.
  """
  @callback script_variant(integer(), keyword()) :: {:ok, keyword()} | :other

  @doc """
  Invoked only when the status runs out its duration naturally, after it was removed.

  Cures, dispels, replacement and death do not call it. Returned `{status_id, params}`
  follow-ups are applied to the same holder afterwards. Defaults to none.
  """
  @callback on_timeout(target(), StatusEntry.t(), context()) :: [{atom(), keyword()}]

  @doc """
  Invoked in the status clock when the duration ran out, before the status
  ends: `:renewed` when the callback stored a later deadline on the instance,
  which the clock then arms, so nothing ends. It must never wait on another
  process, as every status shares the clock. Defaults to `:end`.
  """
  @callback on_run_out(target(), StatusEntry.t()) :: :renewed | :end

  @typedoc """
  How a status meets a request to end it: `{:end, after_end}` ends it,
  `{:keep, instance, after_end}` keeps it as `instance`. `after_end` runs once
  the outcome is stored.
  """
  @type end_request_result ::
          {:end, (-> any())} | {:keep, StatusEntry.t(), (-> any())}

  @doc """
  Invoked when something ends the status before it runs out (a cure, a cleanse,
  death, another effect ending it); never when its duration runs out.

  The engine stores the outcome only while the instance it read is still the
  current one, asking again otherwise, so the callback must not have side
  effects of its own: it returns them as `after_end`. `on_expire` still runs
  when the status ends. Defaults to `{:end, fn -> :ok end}`.
  """
  @callback on_end_request(target(), StatusEntry.t(), context()) :: end_request_result()

  @doc "Invoked when the unit holding this status takes damage."
  @callback on_damage(target(), StatusEntry.t(), map(), context()) :: hook_result()

  @doc "Invoked when the status holder makes movement contact with another unit."
  @callback on_contact(target(), StatusEntry.t(), target(), context()) :: hook_result()

  @doc "Invoked once when the status holder submits a valid movement command."
  @callback on_movement_intent(target(), StatusEntry.t(), map(), context()) :: hook_result()

  @doc "Invoked once after a player attack or skill has committed successfully."
  @callback on_committed_action(target(), StatusEntry.t(), committed_action(), context()) ::
              hook_result()

  @doc """
  Invoked on the attacker holding this status after one of its weapon hits commits.

  The attacker-side counterpart of `c:on_damage/4`, fired only for basic/weapon
  attacks - never for magic or skill damage. `hit_info` carries the `:target`,
  the `:damage` dealt and the weapon `:element`. Returning
  `{:auto_cast, skill_name, level, target}` follow-ups makes the engine cast
  those skills for the holder once the triggering hit has settled.

  Statuses that do not implement it are excluded from dispatch entirely: the
  registry indexes the implementers (`__status_capabilities__/0`), so a hit by
  an attacker holding no implementing status costs one registry read.
  """
  @callback on_dealt_damage(target(), StatusEntry.t(), map(), context()) :: hook_result()

  @doc """
  Reacts to an ordinary weapon swing before it selects a replacement (Triple
  Attack, Sacrifice) or rolls its hit: Auto Counter, Poison React, Blade Stop.

  The hook may atomically consume a single-use entry of the target (the
  `StatusStorage.take_status/3` claim pattern the Lex Aeterna hit path uses) and
  return `{:intercept, result}` to end the swing without damage, or `:continue`
  to leave the hit untouched. The first status returning an interception wins,
  and calls the attack info's `:show_miss` where the swing shows as a miss.
  A block that depends on the hit connecting (Guard, Parrying) belongs in
  `absorb_damage/4` instead, which runs after the hit roll.
  """
  @callback before_weapon_hit(target(), StatusEntry.t(), map(), context()) ::
              :continue | {:intercept, term()}

  @doc """
  Atomically claims a bounded modifier for the holder's next ordinary swing.

  Returning `{:claim, modifier}` asks the interpreter to remove this exact
  status generation before exposing the modifier. Only damage-rate and Poison
  metadata are accepted; callbacks cannot request casts or arbitrary effects.
  """
  @callback before_normal_attack(target(), StatusEntry.t(), map(), context()) ::
              before_normal_attack_result()

  @doc """
  Invoked on the target holding this status when a normal attack is about to be
  calculated against it: after the swing reactions (`c:before_weapon_hit/4`) and
  the replacements (`c:attack_replacement/3`), before the hit roll, once per
  swing.

  Runs inside the attacker's process, which delivers the swing's damage later,
  so a cast to the holder's own session arrives before that damage. Optional:
  only implementers are dispatched (the registry indexes them), so a target
  holding none costs one exact lookup per implementing status.
  """
  @callback before_normal_hit(target(), StatusEntry.t(), context()) :: :ok

  @optional_callbacks before_normal_hit: 3

  @typedoc "Result of an attacker-side basic-attack replacement callback."
  @type attack_replacement_result ::
          :normal | {:skill_attack, keyword()} | {:magic_attack, keyword()}

  @doc """
  Replaces the holder's pending ordinary swing with a skill attack.

  Runs inside the attacker's own session, before hit calculation, so side
  effects must be `StatusStorage` writes or fire-and-forget casts, never a
  synchronous call into that session. Returning `{:skill_attack, opts}` makes
  the swing run through `Combat.execute_skill_attack/3` with `opts` and settle
  as a plain swing (no combo stage). `{:magic_attack, opts}` instead uses the
  magic path without a weapon accuracy roll. `:normal` leaves the attack untouched.
  Learned passive replacements are checked before status replacements. The registry
  indexes the implementers, so an attacker holding none costs one registry read.
  """
  @callback attack_replacement(target(), StatusEntry.t(), context()) ::
              attack_replacement_result()

  @doc """
  Post-damage hook fired on the victim after a delivered hit reduced its HP.

  Runs inside the attacker's process for every positive delivered hit. Each
  status filters the damage shape it owns. `:remove` expires the exact status
  generation, and `:ok` does nothing. `hit_info` carries the delivered
  `:damage`, typed `:attacker`, and the hit's `:dmg_type`, `:is_short` and
  `:element`.

  Statuses that do not implement it are excluded from dispatch entirely (the
  registry indexes the implementers), so a hit on a victim holding none costs
  one registry read.
  """
  @callback after_damage_taken(target(), StatusEntry.t(), map(), context()) :: :ok | :remove

  @doc """
  The damage the holder returns to its attacker for one hit, decided when the
  hit is calculated, before it lands.

  Runs inside the attacker's process. `hit_info` carries the hit's settled
  `:damage`, typed `:attacker`, `:dmg_type`, `:is_short` and `:skill_id`; each
  status filters the hit shape it returns. Returns the amount, 0 for none.
  Only implementers are dispatched (the registry indexes them).
  """
  @callback damage_return(target(), StatusEntry.t(), map(), context()) :: non_neg_integer()

  @doc """
  Whether the holder sends a spell back to its caster.

  Runs once per hit, in whichever process deals it, after everything else the
  target does to the spell and after its equipment failed to reflect it, and only
  when some damage is left. `attacker` is the spell's caster, the owner of a
  placed field. `hit_info` carries the `:damage` left and `:from_caster?`, false
  for a field's hit. Spending what the reflection costs is part of the answer, so
  a callback claims it on the stored entry before returning `:reflect`.
  Only implementers are dispatched (the registry indexes them).
  """
  @callback reflect_magic(target(), StatusEntry.t(), attacker :: Combatant.t(), map()) ::
              :reflect | :continue

  @doc """
  Final step of a weapon hit on the holder, after its damage statuses and the
  siege map rate, before the hit is delivered.

  Runs inside the attacker's process, only for statuses the interpreter places
  in its final weapon stage (see `Interpreter.final_weapon_hit/4`). Receives the
  positive running damage (the right hand's part of a dual-wield swing) and the
  hit's `hit_info` with its typed `:attacker`. Returns `:continue`, or
  `{:counter, damage, owed}` to set the damage and deal `owed` back to the
  attacker at once. Status writes must be `StatusStorage` claims.
  """
  @callback final_weapon_hit(target(), StatusEntry.t(), non_neg_integer(), map()) ::
              :continue | {:counter, non_neg_integer(), non_neg_integer()}

  @doc """
  Pre-damage hook that may reduce or block an incoming hit before HP is applied.

  Only statuses the interpreter places at a fixed damage stage are dispatched, in
  that stage order (see `Interpreter.absorb_damage/4`); the registry indexes the
  implementers, and an implementer without a stage is rejected by the catalog
  tests. Status ticks and HP costs never reach the attack stages.

  Receives the running `damage` (already changed by the stages before it) in
  `hit_info` and returns the (possibly changed) damage plus an updated instance,
  `{:remove, damage}` to set the damage and expire the status, or `:remove` to
  pass the hit through unchanged and expire the status.

  `hit_info` describes the hit:

    * `:damage` - the running damage, injected by the interpreter;
    * `:dmg_type` - `:physical`, `:magic` or `:misc` (rAthena's `BF_*` flag);
    * `:weapon_flag?` - true for a misc hit also classified as a weapon hit;
    * `:is_short` - whether the hit is melee-ranged;
    * `:element` - the hit's attack element;
    * `:skill_id` / `:skill_level` - the incoming skill, `nil` for a basic attack;
    * `:earthquake_flag?` - true only on an Earthquake field's first strike;
    * `:from_caster?` - true when the damage source is the caster themselves
      (rAthena's `src == dsrc`): a direct cast including its splash, or a basic
      attack. False for a placed skill unit's tick and status DoTs. Asserted on
      the magic and physical paths; absent on the misc paths, where traps and
      direct throws share one entry point. A hook that must not over-absorb
      should match it positively rather than assume it.

  Implementations must tolerate absent keys: match the hits they act on and let
  everything else fall through a catch-all clause.
  """
  @callback absorb_damage(target(), StatusEntry.t(), map(), context()) ::
              {:ok, integer(), StatusEntry.t()} | {:remove, integer()} | :remove

  @doc """
  Derives an `Option` sprite bit from this status' live instance.

  Unlike the static `:option` metadata (fixed per definition), this lets a
  status pick its sprite bits from the instance's stored values, so the same
  status can light up different sprites (e.g. the cart tier). A list sets every
  bit in it. Defaults to `nil`, meaning the status contributes nothing beyond
  its static opt metadata.
  """
  @callback dynamic_option(StatusEntry.t()) :: atom() | [atom()] | nil

  @doc """
  The cast-time input this status gives its holder, as one
  `Skill.CastTime.statuses()` key and value, or `nil` (the default). The value
  is the status's percent, flat delay, count or presence; the mode formula
  decides whether the key applies.
  """
  @callback cast_time_input(StatusEntry.t()) :: CastTime.status_input() | nil

  @doc """
  The percent this status takes off its holder's after-cast delay for the
  skill `definition` (negative adds delay). Defaults to 0.
  """
  @callback after_cast_delay_reduction(StatusEntry.t(), SkillDefinition.t()) :: integer()

  @doc """
  Applies a cast-time reaction the holder's cast earned (see
  `Skill.CastTime.reaction()`) to this status, when it is the one the reaction
  spends. Defaults to doing nothing.
  """
  @callback cast_reaction(CastTime.reaction(), target(), StatusEntry.t()) :: :ok

  @doc """
  Reacts to HP the living holder lost without a hit, from `before` to `hp`.
  `:remove` ends the status. Defaults to `:ok`.
  """
  @callback on_hp_loss(target(), StatusEntry.t(), integer(), integer()) :: :ok | :remove

  @typedoc "The kind of heal a holder receives: a healing skill's or an item's."
  @type heal_kind :: :skill | :item

  @doc """
  The percent this status adds to a `kind` heal its holder receives. Defaults
  to 0.
  """
  @callback received_heal_bonus(heal_kind(), StatusEntry.t()) :: integer()

  @doc """
  The percent this status takes off the heals its holder receives, or
  `{:set, percent}` to replace every status's penalty. Defaults to 0.
  """
  @callback heal_penalty(StatusEntry.t()) :: non_neg_integer() | {:set, non_neg_integer()}

  @doc "Changes the running physical defense, or sets it and stops later changes."
  @callback defense_step(:def | :def2, StatusEntry.t(), integer(), Defense.context()) ::
              integer() | {:set, integer()}

  @known_target_types [:player, :mob, :homunculus]

  @known_properties [
    :buff,
    :debuff,
    :damage_over_time,
    :prevents_movement,
    :prevents_skills,
    :prevents_support_skills,
    :prevents_items,
    :prevents_chat,
    :prevents_equip_change,
    :prevents_attack,
    :untargetable,
    :conceals
  ]

  @clear_buff_flags [:debuff, :remove_on_refresh, :remove_chemical_protect, :remove_on_hermode]

  @list_defaults %{
    properties: [],
    calc_flags: [],
    flags: [],
    prevented_by: [],
    conflicts_with: [],
    end_on_start: [],
    end_on_end: [],
    end_return: [],
    allow_skills: [],
    blocked_skills: [],
    immunity: [],
    cleanse: [],
    require_weapon: [],
    clear_buff_flags: [],
    target_types: [:player, :mob, :homunculus]
  }

  @scalar_defaults %{
    metadata: %{},
    bypass_resistance: false,
    initial_phase: nil,
    tick_interval: nil,
    duration: nil,
    permanent: false,
    no_save: false,
    no_save_infinite: false,
    dye: false,
    remove_on_map_change: false,
    remove_on_death: true,
    engine_only: false,
    icon: nil,
    opt1: nil,
    opt2: nil,
    option: nil,
    opt3: nil,
    on_apply_effect: nil,
    overlap_ignore_level: false,
    reference_status: nil
  }

  @metadata_schema %{
    id: {:required, :atom},
    metadata: :map,
    properties: {:list, {:enum, @known_properties}},
    calc_flags: {:list, :atom},
    flags: {:list, :atom},
    prevented_by: {:list, :atom},
    conflicts_with: {:list, :atom},
    end_on_start: {:list, :atom},
    end_on_end: {:list, :atom},
    end_return: {:list, :atom},
    allow_skills: {:list, :integer},
    blocked_skills: {:list, {:integer, {:gt, 0}}},
    immunity: {:list, :atom},
    cleanse: {:list, :atom},
    require_weapon: {:list, :atom},
    target_types: {:list, {:enum, @known_target_types}},
    bypass_resistance: :boolean,
    initial_phase: :atom,
    tick_interval: {:integer, {:gt, 0}},
    duration: {:integer, {:gt, 0}},
    permanent: :boolean,
    no_save: :boolean,
    no_save_infinite: :boolean,
    dye: :boolean,
    remove_on_map_change: :boolean,
    remove_on_death: :boolean,
    no_dispel: {:required, :boolean},
    no_clear_buff: {:required, :boolean},
    clear_buff_flags: {:list, {:enum, @clear_buff_flags}},
    engine_only: :boolean,
    icon: :atom,
    opt1: :atom,
    opt2: :atom,
    option: {:either, {:atom, {:list, :atom}}},
    opt3: :atom,
    on_apply_effect: :atom,
    overlap_ignore_level: :boolean,
    reference_status: :atom
  }

  @typedoc """
  A hook a status module opts into by implementing it, published for the
  registry to index. Only hooks whose dispatch is on a hot path are tracked;
  the rest are called unconditionally through their no-op defaults.
  """
  @type capability ::
          :before_weapon_hit
          | :before_normal_attack
          | :before_normal_hit
          | :attack_replacement
          | :on_dealt_damage
          | :on_damage
          | :after_damage_taken
          | :damage_return
          | :reflect_magic
          | :final_weapon_hit
          | :on_movement_intent
          | :on_committed_action
          | :on_timeout
          | :on_end_request
          | :absorb_damage

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      alias Aesir.Commons.GameMode
      alias Aesir.ZoneServer.Mmo.StatusEffect.Definition

      @behaviour Aesir.ZoneServer.Mmo.StatusEffect.Definition
      @before_compile Aesir.ZoneServer.Mmo.StatusEffect.Definition

      @status_effect_metadata_by_mode %{
        renewal:
          opts
          |> Aesir.ZoneServer.Mmo.StatusEffect.Definition.resolve_mode(:renewal)
          |> Aesir.ZoneServer.Mmo.StatusEffect.Definition.validate_metadata!(__MODULE__),
        pre_renewal:
          opts
          |> Aesir.ZoneServer.Mmo.StatusEffect.Definition.resolve_mode(:pre_renewal)
          |> Aesir.ZoneServer.Mmo.StatusEffect.Definition.validate_metadata!(__MODULE__)
      }

      @impl true
      def id, do: @status_effect_metadata_by_mode.renewal.id

      @impl true
      def metadata, do: Map.fetch!(@status_effect_metadata_by_mode, GameMode.mode())

      @impl true
      def modifiers(_instance, _context), do: %{}

      @impl true
      def before_overlap(_target, _instance, _context), do: :continue

      @impl true
      def on_apply(_target, instance, _context), do: {:ok, instance}

      @impl true
      def on_expire(_target, _instance, _context), do: :ok

      @impl true
      def on_run_out(_target, _instance), do: :end

      @impl true
      def on_tick(_target, instance, _context), do: {:ok, instance}

      @impl true
      def after_upkeep(_target, _instance, _sp_left), do: :ok

      @impl true
      def resolve_duration(instance, duration), do: {duration, instance}

      @impl true
      def on_contact(_target, instance, _contact, _context), do: {:ok, instance}

      @impl true
      def dynamic_option(_instance), do: nil

      @impl true
      def cast_time_input(_instance), do: nil

      @impl true
      def after_cast_delay_reduction(_instance, _definition), do: 0

      @impl true
      def cast_reaction(_reaction, _target, _instance), do: :ok

      @impl true
      def on_hp_loss(_target, _instance, _before, _hp), do: :ok

      @impl true
      def received_heal_bonus(_kind, _instance), do: 0

      @impl true
      def heal_penalty(_instance), do: 0

      @impl true
      def overlap(_target, held, incoming),
        do: Definition.level_overlap(metadata(), held, incoming)

      @impl true
      def defense_step(_channel, _entry, value, _context), do: value

      @impl true
      def script_variant(_holder_id, _params), do: :other

      defoverridable defense_step: 4,
                     script_variant: 2,
                     modifiers: 2,
                     before_overlap: 3,
                     on_apply: 3,
                     on_expire: 3,
                     on_run_out: 2,
                     on_tick: 3,
                     after_upkeep: 3,
                     resolve_duration: 2,
                     on_contact: 4,
                     dynamic_option: 1,
                     cast_time_input: 1,
                     after_cast_delay_reduction: 2,
                     cast_reaction: 3,
                     on_hp_loss: 4,
                     received_heal_bonus: 2,
                     heal_penalty: 1,
                     overlap: 3
    end
  end

  @doc """
  The reference overlap rule: a held instance with a greater `val1` stays,
  unless the status ignores levels.
  """
  @spec level_overlap(metadata(), StatusEntry.t(), StatusEntry.t()) :: overlap()
  def level_overlap(%{overlap_ignore_level: true}, _held, _incoming), do: :replace

  def level_overlap(_metadata, %StatusEntry{val1: held}, %StatusEntry{val1: incoming})
      when is_integer(held) and is_integer(incoming) and held > incoming,
      do: :keep

  def level_overlap(_metadata, _held, _incoming), do: :replace

  @doc """
  The overlap of a buff whose caster's own copy a recipient's copy cannot
  replace (Adrenaline Rush, Weapon Perfection, Over Thrust): `val2` is set only
  on the caster's own skill application, and an application with a lower `val2`
  than the held one fails. Levels are not compared.
  """
  @spec self_cast_overlap(target(), StatusEntry.t(), StatusEntry.t()) :: overlap()
  def self_cast_overlap(_target, %StatusEntry{val2: held}, %StatusEntry{val2: incoming})
      when is_integer(held) and is_integer(incoming) and held > incoming,
      do: :fail

  def self_cast_overlap(_target, _held, _incoming), do: :replace

  @doc false
  defmacro __before_compile__(env) do
    damage? = Module.defines?(env.module, {:on_damage, 4})
    dealt_damage? = Module.defines?(env.module, {:on_dealt_damage, 4})
    before_weapon_hit? = Module.defines?(env.module, {:before_weapon_hit, 4})
    before_normal_attack? = Module.defines?(env.module, {:before_normal_attack, 4})
    before_normal_hit? = Module.defines?(env.module, {:before_normal_hit, 3})
    attack_replacement? = Module.defines?(env.module, {:attack_replacement, 3})
    after_damage_taken? = Module.defines?(env.module, {:after_damage_taken, 4})
    damage_return? = Module.defines?(env.module, {:damage_return, 4})
    reflect_magic? = Module.defines?(env.module, {:reflect_magic, 4})
    final_weapon_hit? = Module.defines?(env.module, {:final_weapon_hit, 4})
    movement_intent? = Module.defines?(env.module, {:on_movement_intent, 4})
    committed_action? = Module.defines?(env.module, {:on_committed_action, 4})
    timeout? = Module.defines?(env.module, {:on_timeout, 3})
    end_request? = Module.defines?(env.module, {:on_end_request, 3})
    absorb? = Module.defines?(env.module, {:absorb_damage, 4})

    damage_default = damage_default(damage?)

    dealt_damage_default =
      unless dealt_damage? do
        quote do
          @impl true
          def on_dealt_damage(_target, instance, _hit_info, _context), do: {:ok, instance}
        end
      end

    before_weapon_hit_default =
      unless before_weapon_hit? do
        quote do
          @impl true
          def before_weapon_hit(_target, _instance, _attack_info, _context), do: :continue
        end
      end

    before_normal_attack_default = before_normal_attack_default(before_normal_attack?)
    attack_replacement_default = attack_replacement_default(attack_replacement?)

    after_damage_taken_default =
      unless after_damage_taken? do
        quote do
          @impl true
          def after_damage_taken(_target, _instance, _hit_info, _context), do: :ok
        end
      end

    damage_return_default = damage_return_default(damage_return?)
    reflect_magic_default = reflect_magic_default(reflect_magic?)
    final_weapon_hit_default = final_weapon_hit_default(final_weapon_hit?)
    movement_intent_default = movement_intent_default(movement_intent?)
    committed_action_default = committed_action_default(committed_action?)

    timeout_default = timeout_default(timeout?)
    end_request_default = end_request_default(end_request?)
    absorb_default = absorb_default(absorb?)

    capabilities =
      []
      |> maybe_add_capability(before_weapon_hit?, :before_weapon_hit)
      |> maybe_add_capability(before_normal_attack?, :before_normal_attack)
      |> maybe_add_capability(before_normal_hit?, :before_normal_hit)
      |> maybe_add_capability(attack_replacement?, :attack_replacement)
      |> maybe_add_capability(dealt_damage?, :on_dealt_damage)
      |> maybe_add_capability(damage?, :on_damage)
      |> maybe_add_capability(after_damage_taken?, :after_damage_taken)
      |> maybe_add_capability(damage_return?, :damage_return)
      |> maybe_add_capability(reflect_magic?, :reflect_magic)
      |> maybe_add_capability(final_weapon_hit?, :final_weapon_hit)
      |> maybe_add_capability(movement_intent?, :on_movement_intent)
      |> maybe_add_capability(committed_action?, :on_committed_action)
      |> maybe_add_capability(timeout?, :on_timeout)
      |> maybe_add_capability(end_request?, :on_end_request)
      |> maybe_add_capability(absorb?, :absorb_damage)

    quote do
      unquote(damage_default)
      unquote(dealt_damage_default)
      unquote(before_weapon_hit_default)
      unquote(before_normal_attack_default)
      unquote(attack_replacement_default)
      unquote(after_damage_taken_default)
      unquote(damage_return_default)
      unquote(reflect_magic_default)
      unquote(final_weapon_hit_default)
      unquote(movement_intent_default)
      unquote(committed_action_default)
      unquote(timeout_default)
      unquote(end_request_default)
      unquote(absorb_default)

      @doc false
      def __status_capabilities__, do: unquote(capabilities)
    end
  end

  defp maybe_add_capability(capabilities, true, capability), do: [capability | capabilities]
  defp maybe_add_capability(capabilities, false, _capability), do: capabilities

  defp damage_default(true), do: nil

  defp damage_default(false) do
    quote do
      @impl true
      def on_damage(_target, instance, _damage_info, _context), do: {:ok, instance}
    end
  end

  defp before_normal_attack_default(true), do: nil

  defp before_normal_attack_default(false) do
    quote do
      @impl true
      def before_normal_attack(_target, _instance, _attack_info, _context), do: :continue
    end
  end

  defp attack_replacement_default(true), do: nil

  defp attack_replacement_default(false) do
    quote do
      @impl true
      def attack_replacement(_target, _instance, _context), do: :normal
    end
  end

  defp movement_intent_default(true), do: nil

  defp movement_intent_default(false) do
    quote do
      @impl true
      def on_movement_intent(_target, instance, _position, _context), do: {:ok, instance}
    end
  end

  defp damage_return_default(true), do: nil

  defp damage_return_default(false) do
    quote do
      @impl true
      def damage_return(_target, _instance, _hit_info, _context), do: 0
    end
  end

  defp reflect_magic_default(true), do: nil

  defp reflect_magic_default(false) do
    quote do
      @impl true
      def reflect_magic(_target, _instance, _attacker, _hit_info), do: :continue
    end
  end

  defp final_weapon_hit_default(true), do: nil

  defp final_weapon_hit_default(false) do
    quote do
      @impl true
      def final_weapon_hit(_target, _instance, _damage, _hit_info), do: :continue
    end
  end

  defp absorb_default(true), do: nil

  defp absorb_default(false) do
    quote do
      @impl true
      def absorb_damage(_target, instance, %{damage: damage}, _context),
        do: {:ok, damage, instance}
    end
  end

  defp end_request_default(true), do: nil

  defp end_request_default(false) do
    quote do
      @impl true
      def on_end_request(_target, _instance, _context), do: {:end, fn -> :ok end}
    end
  end

  defp timeout_default(true), do: nil

  defp timeout_default(false) do
    quote do
      @impl true
      def on_timeout(_target, _instance, _context), do: []
    end
  end

  defp committed_action_default(true), do: nil

  defp committed_action_default(false) do
    quote do
      @impl true
      def on_committed_action(_target, instance, _action, _context), do: {:ok, instance}
    end
  end

  @mode_keyable [
    :icon,
    :flags,
    :calc_flags,
    :allow_skills,
    :end_on_start,
    :end_on_end,
    :end_return,
    :prevented_by,
    :no_save,
    :duration,
    :no_dispel,
    :no_clear_buff,
    :clear_buff_flags,
    :immunity,
    :remove_on_map_change,
    :remove_on_death
  ]

  @doc "Resolves the mode-keyable metadata options for the selected mode."
  @spec resolve_mode(keyword(), :renewal | :pre_renewal) :: keyword()
  def resolve_mode(opts, mode) do
    Enum.map(opts, fn
      {field, value} when field in @mode_keyable and is_list(value) ->
        if Keyword.keyword?(value) and Enum.sort(Keyword.keys(value)) == [:pre_renewal, :renewal] do
          {field, Keyword.fetch!(value, mode)}
        else
          {field, value}
        end

      pair ->
        pair
    end)
  end

  @doc """
  Validates `use` options against the metadata schema and fills in defaults.

  Raises `ArgumentError` at compile time when the metadata is invalid, naming
  the offending module and fields.
  """
  @spec validate_metadata!(keyword(), module()) :: metadata()
  def validate_metadata!(opts, module) do
    validate_blocked_skill_ids!(opts, module)
    opts = Keyword.put_new(opts, :remove_on_death, not Keyword.get(opts, :permanent, false))

    DefinitionValidation.validate!(
      @metadata_schema,
      opts,
      module,
      Map.merge(@list_defaults, @scalar_defaults)
    )
  end

  defp validate_blocked_skill_ids!(opts, module) do
    case Map.get(Map.new(opts), :blocked_skills) do
      skills when is_list(skills) ->
        if Enum.all?(skills, &(is_integer(&1) and &1 > 0)) do
          :ok
        else
          raise ArgumentError,
                "invalid definition metadata in #{inspect(module)}: blocked_skills must contain only positive integers"
        end

      _ ->
        :ok
    end
  end
end
