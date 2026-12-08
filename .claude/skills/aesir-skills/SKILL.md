---
name: aesir-skills
description: How to implement job/player skills in Aesir - Interpreter entry points, ground skill units, mob casting, and testing conventions. Use when adding or changing game skills (SM_BASH, MG_COLDBOLT, ...).
---

# Implementing skills in Aesir

## Parity first

Before coding, read both modes' `skill_db.yml` rows (including `CastTimeFlags`, `DamageFlags`,
`Flags`, `Unit`).

Recurring traps, each a past bug:

- **Cost timing.** SP is spent before the effect runs (`skill_consume_requirement` type 1;
  `SKILL_NOCONSUME_REQ` spares items only). A skill that fails after the
  requirement step (missed roll, immune target, already affected, HP charge too high) still
  spends SP. When the effect reads the caster's SP, use the `dynamic_cost/4` pattern
  (`sp: 0` + `sp_requirement`) and deduct the resolved cost in `cast` first (`CgTarotcard`).
- **Validate vs cast end.** Checks the reference makes at cast end (immunity, undead, target
  state) belong in `cast`, not `validate/4`, or the SP and the cast bar behave differently.
- **Cast end status check.** No status cancels a cast when it starts.
- **Level modifier.** Use `Combat.LevelModifier.skill_ratio/2` wherever the reference uses
  `RE_LVL_DMOD`.
- **Ground cells.** Ground units can have per-cell lifetimes and per-cell placement failures;
  units already standing in a new group's cells are affected at placement.

A skill absent from a mode's skill tree is unreachable in that mode; that's how era-gating
works (see `aesir-game-modes`).

## Interpreter entry points (never add bypass booleans)

A new restricted cast path = a new narrow entry point with a doc listing exactly what it
skips.

**Range gate**: the Interpreter is the authority on skill range (checked at begin_cast AND
complete_cast). The combat layer re-checks distance with the caster's *weapon* range
(rod = 1), so any direct-target skill whose range the interpreter validated must pass
`skip_range: true` in its `Combat.execute_magic_attack`/`execute_skill_attack` opts, or
casts silently fizzle at range (the fizzle is a debug-level log only). Bow skills with
`range: -1` are safe. Physical skill attacks roll hit/flee; pass `report_hit: true` and gate
rider effects on the returned `hit?` when the skill has on-hit riders.

## Engine contracts the skill code relies on

- **After-cast delay.** The skill delay never gates a normal attack.
- **Autocast flag.** Read it with `Origin.autocast?/1`, never infer it from the invocation kind.
- **Logical attacks and divisions.** Status absorption, procs and charges see one logical hit.
  Separate attacks in the reference (Fire Wall strikes, meteors, Water Ball balls, periodic
  field events) stay separate deliveries, never divisions.
- **Targeting.** Splash, unit and timer deliveries carry the primary target and source kind so
  only the qualifying paths check.
- **Procs belong to their owner.** Never roll a recipient's proc in the attacker's process.

## Ground skills (skill units)

- **`on_place/1` runs inside the caster's own PlayerSession**: any caster lookup there
  (e.g. `Combat.resolve_combatant(caster_id)`) is a self-call deadlock. Read the caster cell
  from `%Group{origin: {px, py}}`. `on_interval`/`on_touch` run in `Skill.Unit.Manager` and may
  resolve the caster safely.

Deferred effects and invalidatable delayed work (epoch or token): see `aesir-units`.

## Skill menus and dialogs

When a skill needs the player to pick from a list (Identify, Auto Spell, Weapon Repair,
Weapon Refine, Create Converter, ...), implement `Skill.Menu` next to `Active`. The older
`PlayerState.pending_interaction` path remains only for NPC-style dialog flows (Arrow
Crafting). Reuse these before inventing new wire messages.

## Mob casting

If the reference lets monsters cast it, support it; never narrow targets (players only, mobs
only) unless the reference does. When writing a skill, either keep `cast/4` caster-generic or
add a `mob_cast/5` clause; a skill that genuinely needs a player facility declares it in
`requires:`. Never narrow `requires:` beyond what the reference needs: an over-declared
requirement silently removes mob rows.

## Testing conventions

- `catalog_discovery_test.exs` already guards every discovered skill's metadata. A skill whose
  behaviour is fully declarative (`use` args plus a shared helper) needs no test file.
