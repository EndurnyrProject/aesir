---
name: aesir-status-effects
description: How to implement status effects (SC_*) in Aesir - where effects belong, process placement, modifier conventions, and the hazards specific to this subsystem. Use when adding buffs, debuffs, endows, or any SC_ status.
---

# Implementing status effects in Aesir

## Parity first

Read the status's `status_change_start` / `status_calc_*` / `status_change_end` cases in
`status.cpp`, where `battle.cpp` applies it to damage, and both modes' `status.yml` (flags,
`EndOnStart`, immunities). Put each effect at the step the reference applies it: a per-hit
damage reduction belongs in `absorb_damage/4` (or the hit pipeline), not a stat modifier key,
and a MATK/ATK rate applies where `status_calc_matk` applies it (mode order differs). Rolls,
held durations (e.g. Blind held while in fog), and what ending the status does to other
statuses are part of the mechanic.

### Damage stages

`StatusInterpreter.absorb_damage/4` runs once per prepared logical hit (never per division),
with the held statuses' `absorb_damage` hooks in the reference's stage order, so one hit spends
one charge (Energy Coat SP, Kyrie, Safety Wall). Reductions, blockers and interceptions (Magic
Rod, Wink of Charm's removal, `RemoveOnDamaged`) happen in the owning recipient's damage
notification, not in the attacker's process.

## Definition flags

- `flags: [:remove_on_damaged]`: never hand-write an `on_damage` returning `:remove` for it.
- `end_on_start`: mutual exclusion requires declarations in both directions on both modules.

## Callbacks

- `on_dealt_damage/4` (attacker-side procs) runs in the attacker's own process; do not convert
  it to PubSub.
- `absorb_damage/4` runs once per hand of a dual-wield or katar swing, so a callback spending a
  session-owned resource must count the spends the holder's session has not applied yet, as
  Energy Coat does with its claimed `:charged` total against the published `coat_debits`, and
  effects on another unit's session go through `Helpers` casts such as `walk_delay/2`.

When a new status needs a hook that does not exist, add an optional callback with a neutral
default to `Definition`.

**Process placement**: `on_apply` runs inside the applier's session (self-call hazards:
resolve units via `TargetResolver`, never GenServer-call your own session); `on_tick` runs
in `StatusTickManager`. Immobilization-style effects are pull-based (`can_move?`/`can_attack?`
checked per action).

## Modifiers

val1-driven magnitude: `%{key: instance.val1}`; fixed magnitude: a literal `@modifiers` map.

## Re-applying a held status

Keep `val1` as the reference's `val1` (usually the skill level), since the overlap rule
compares it.

## Applying and caster identity

**Cross-type appliers must pass `source_type:`** (mob applying to player passes `:mob`;
ground-unit statuses pass `group.caster_type`). Default resolution assumes a cross-unit
caster is a player.

## Persistence

`val1`-`val4` are persisted, including the values `on_apply` and `on_tick` return (both are
stored), so a value the status sets or counts down belongs in a val, not in `state`.

## Testing

- A purely declarative effect needs no test file.
- Regression tests for apply-path bugs must run the **real** `apply_status` (no boundary
  stub on the function under suspicion) against real unit shapes.
- When fixing one status's bug (dead key, missing flag, missing resolver entry), grep the
  whole `effects/` tree for structural siblings: this subsystem's bugs come in classes.

## Game modes

Several SC_ behaviors diverge between renewal and pre-renewal (element-field skills like
Volcano/Deluge/Violent Gale, Steel Body, Kyrie, Angelus scaling, endows).
