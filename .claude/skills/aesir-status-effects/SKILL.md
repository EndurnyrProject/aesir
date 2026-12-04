---
name: aesir-status-effects
description: How to implement status effects (SC_*) in Aesir - the Definition behaviour and flags, modifier conventions and their guard tests, apply/persistence semantics, and the deadlock/merge hazards specific to this subsystem. Use when adding buffs, debuffs, endows, or any SC_ status.
---

# Implementing status effects in Aesir

## Parity first

A status must match rAthena in both modes (`AGENTS.md`, "Mechanics Parity"): read its
`status_change_start` / `status_calc_*` / `status_change_end` cases in `status.cpp`, where
`battle.cpp` applies it to damage, and both modes' `status.yml` (flags, `EndOnStart`,
immunities). Put each effect at the step the reference applies it: a per-hit damage
reduction belongs in `absorb_damage/4` (or the hit pipeline), not a stat modifier key, and a
MATK/ATK rate applies where `status_calc_matk` applies it (mode order differs). Rolls, held
durations (e.g. Blind held while in fog), and what ending the status does to other statuses
are part of the mechanic.

### Damage stages

`StatusInterpreter.absorb_damage/4` runs once per prepared logical hit (never per division),
with the held statuses' `absorb_damage` hooks in the reference's stage order, so one hit spends
one charge (Energy Coat SP, Kyrie, Safety Wall). Reductions, blockers and interceptions (Magic
Rod, Wink of Charm's removal, `RemoveOnDamaged`) happen in the owning recipient's damage
notification, not in the attacker's process. `StatusInterpreter.can_deal_skill_damage?/4` is
the gate for statuses that suppress the holder's other skill damage (classic Gravitation).

## Where effects live and how they register

- One module per effect:
  `apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/<name>.ex`, using
  `use Aesir.ZoneServer.Mmo.StatusEffect.Definition, id: :sc_<name>, ...`.
- There is no registration step: `StatusEffect.Effects` discovers every module under the
  `Effects` namespace. If the status is referenced by item scripts, add the `SC_*` symbol to
  `@statuses` in `mmo/item_management/rathena_script/resolver.ex` **in the same commit**: a resolved
  symbol without a module fails at runtime with `{:error, :unknown_status}`.
  `resolver_completeness_test.exs` guards this rule.
- `StatusEffect.Registry` indexes definitions; live instances are in `StatusStorage` (ETS),
  ticked by `StatusTickManager`.
- Never trust `end_on_start`/`prevented_by` lists as proof a status exists; check
  `effects/` for the actual file.

## Definition options and flags

`use ... Definition` takes `id:`, `properties:` (`[:buff]`, `[:debuff]`, ...),
`calc_flags:`, `icon:`, `prevented_by:`, `end_on_start:`, plus behavior flags:

- `no_save: true`: not persisted at logout (map-bound, warp-cleared, or rebuilt statuses).
- `no_dispel: true`: survives Dispel (Dispel ends everything else, debuffs included).
- `no_clear_buff:` (required, mode-keyable) and `clear_buff_flags:`: mirror the
  `NoClearbuff` and `Debuff`/`RemoveOnRefresh`/`RemoveChemicalProtect`/`RemoveOnHermode`
  flags of each mode's `status.yml`; `StatusEffect.ClearBuffs` (Gospel, Hermode, Tarot's
  High Priestess) reads only these, never `properties`.
- `engine_only: true`: no rAthena status behind it (an option, link or marker); it never
  counts as a held status and must be `no_clear_buff: true`.
- `bypass_boss_immunity: true`: external application to boss-flagged units normally
  rejects; this flag pierces it.
- `remove_on_map_change: true`: cleared by WarpHandler on cross-map warp only.
- `flags: [:remove_on_damaged]`: the reference `RemoveOnDamaged`: the holder's own
  damage notification (`Interpreter.on_damage/3`) ends it on active damage
  (`DamageShared.active_damage?/1`), for every unit type. Never hand-write an
  `on_damage` returning `:remove` for it.
- `tick_interval:`: **mandatory for any effect overriding `on_tick`**; tickless statuses
  (`tick <= 0`) get `next_tick_at: nil` and never tick. `StatusTickManager` arms one exact
  timer per status (next tick or expiry, whichever is earlier); ticks are anchored to their
  deadline (`started_at + k * tick`), a tick landing on the expiry runs before it, and the
  `on_tick` instance's `next_tick_at` is the deadline of the step being run. A status whose
  interval tail ends it on a step (Stone) snaps its duration in `resolve_duration/2`.

`end_on_start` is **directional** (fires when the *new* status applies): mutual exclusion
requires declarations in both directions on both modules, tested pairwise in both orders
(see `weapon_endow_test.exs` for the generated-pairs pattern; the seven weapon-endow
statuses all name each other).

## Callbacks

`id/0` and `metadata/0` come from the macro. Optional hooks (see `definition.ex`):
`modifiers/2`, `on_apply/3`, `on_expire/3`, `on_tick/3`, `on_damage/4` (victim-side),
`on_dealt_damage/4` (attacker-side procs: runs in the attacker's own process; do not
convert to PubSub), `before_weapon_hit/4` (`:continue | {:intercept, term}`: a reaction to
an ordinary swing, before Trifecta and the hit roll: Auto Counter, Poison React, Blade Stop),
`absorb_damage/4` (the damage stage, after the hit roll; shield blocks such as Guard and
Parrying live here, in `Interpreter`'s `@block_stage` after Basilica; it runs once per hand of
a dual-wield or katar swing, so a callback spending a session-owned resource must count the
spends the holder's session has not applied yet, as Energy Coat does with its claimed `:charged`
total against the published `coat_debits`, and effects on another unit's session go
through `Helpers` casts such as `walk_delay/2`), `on_contact/4`,
`dynamic_option/1`, `cast_time_input/1`, `after_cast_delay_reduction/2`.

**A status owns its effect on other subsystems.** Anything another subsystem needs from a
status comes from a callback on the status module, never from a `case entry.type` table in
the consumer. Example: a status that changes cast time implements `cast_time_input/1`,
returning its `Skill.CastTime.statuses()` key and the value rAthena reads (`val` field or
presence); `CastTime.held_statuses/1` only folds the answers. A status that shortens
after-cast delay implements `after_cast_delay_reduction/2` (it receives the skill definition,
for reductions limited to some skills). When a new status needs a hook
that does not exist, add an optional callback with a neutral default to `Definition`.

**Process placement**: `on_apply` runs inside the applier's session (self-call hazards:
resolve units via `TargetResolver`, never GenServer-call your own session); `on_tick` runs
in `StatusTickManager`. `StatusStorage` is deliberately not single-writer: cross-process
writes to a target's rows are the norm, and immobilization-style effects are pull-based
(`can_move?`/`can_attack?` checked per action). For one-shot claims (Lex Aeterna, Root),
use the atomic `StatusStorage.take_status/3`.

## Modifiers

`modifiers/2` returns a map of **additive numeric deltas** merged by `ModifierCalculator`
(numeric collisions sum; non-numeric take the newer value). Conventions:

- val1-driven magnitude: `%{key: instance.val1}`; fixed magnitude: a literal `@modifiers`
  map. Match how the source data drives it.
- Established keys include flat `aspd`, `aspd_rate`, `max_hp_rate`/`max_sp_rate`,
  `atk_rate`/`matk_rate`/`def_rate`/`mdef_rate`, `phys/magic_damage_reduction`,
  `exp_rate`, `varcast_rate`, `sp_cost_rate`, `attack_element`, `element_override`.
- **A key nobody reads is a silent no-op**: when introducing a genuinely new key, wire its
  reader in combat/stats AND add it to `modifier_readers_test.exs`'s `@read_keys`: that
  test statically extracts every emitted key and fails on dead ones.

## Re-applying a held status

A new application first ends its `end_on_start` statuses and, for a body state
(`opt1`), every held body state. It then meets the held instance of the same status
through `overlap/3`: by default the held one stays (the application still returns
`:ok`) when its `val1` is greater, unless the status sets `overlap_ignore_level:
true` (status.yml `OverlapIgnoreLevel`). Override `overlap/3` for the source's
special cases: `:fail` refuses (`{:error, :overlap_refused}`), `{:replace, instance}`
adjusts the new instance (Joint Beat's stacked breaks), and
`Definition.self_cast_overlap/3` keeps a caster's own buff from a recipient copy.
Keep `val1` as the reference's `val1` (usually the skill level), since the rule
compares it.

## Applying and caster identity

- Apply via `StatusEffect.Interpreter.apply_status(unit_type, unit_id, status_id, params)`.
- `loaded: true` (persistence restore) skips immunity/prevention/conflict/resistance gates
  and uses duration as-is.
- **Cross-type appliers must pass `source_type:`** (mob applying to player passes `:mob`;
  ground-unit statuses pass `group.caster_type`). Default resolution assumes a cross-unit
  caster is a player. `ContextBuilder` tolerates a despawned caster (`%{}` stats); the
  target lookup still raises by design.

## Persistence

`PlayerSession.terminate/2` saves persistable statuses to `character_statuses` (consumed on
login by `StatusPersistence.restore_on_spawn/1`: loaded then deleted). Durations persist
as `remaining_ms` (nil = permanent or infinite), and a ticking status persists the time
left until its next tick as `next_tick_ms`, restored as its `first_tick`. `source_type` is
persisted with `source_id`, so a status a monster applied restores with that monster as its
source. `val1`-`val4` are persisted, including the values `on_apply` and `on_tick` return
(both are stored), so a value the status sets or counts down belongs in a val, not in
`state`. `state`/`phase` are NOT persisted: `on_apply` must be able to rebuild them.

## Testing

- Test the logic an effect adds: `modifiers/2` values, `on_tick`/`on_damage` behaviour,
  conflict pairs, persistence rebuild. Do not test metadata (`id`, `properties`, `icon`,
  flags, "is registered"): `resolver_completeness_test`, `modifier_readers_test`, and the
  registry tests already guard it. A purely declarative effect needs no test file.
- Regression tests for apply-path bugs must run the **real** `apply_status` (no boundary
  stub on the function under suspicion) against real unit shapes.
- When fixing one status's bug (dead key, missing flag, missing resolver entry), grep the
  whole `effects/` tree for structural siblings: this subsystem's bugs come in classes.
- Session-driving tests (the `StatusPersistence` stub), fixture shapes and Mimic traps are in
  `aesir-testing`.

## Game modes

Several SC_ behaviors diverge between renewal and pre-renewal (element-field skills like
Volcano/Deluge/Violent Gale, Steel Body, Kyrie, Angelus scaling, endows). Element bonuses are
named `modifiers` of `Mechanics.Elements.adjust_damage/2` (per-mode arithmetic in
`aesir-skills`, "Integer element arithmetic"). Where pre-re still runs renewal behaviour for
one of these, that is a parity bug: fix it when you touch the status.
