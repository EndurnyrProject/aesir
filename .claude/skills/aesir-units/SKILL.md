---
name: aesir-units
description: How units and their GenServer sessions work in Aesir - the PlayerSession/MobSession routing-shell architecture, the Unit behaviour, the shared runtime views, StatusStorage as the single-writer exception, deferred effects with epoch/token invalidation, and the cross-session deadlock rules. Load before touching any player/mob session, handler, or unit mutation.
---

# Units and their sessions in Aesir

Never add inline domain logic to a session module.

## The Unit behaviour

Combat/status/skills consume units through the `Unit` behaviour, not by pattern-matching
concrete struct keys; do the same in new code so a skill/status stays caster-generic across
players and mobs.

## Shared runtime views

Sessions publish to and read from ETS-backed shared views; these are the only correct way to
observe another unit without messaging its process.

## PlayerSession handlers

The handlers live in `unit/player/handlers/`, one module per domain. List the directory and
extend the owning handler before adding a new one.

## Single-writer rule

- **`StatusStorage` is the deliberate exception**: debuffs write a target's status rows
  cross-process, and immobilization is pull-based (`can_move?`/`can_attack?` checked per
  action/tick), so no session needs a synchronous notification.
- When an effect must be granted exactly once, use the synchronous atomic claim
  `StatusStorage.take_status/3` inside the acting process, then write both sides' rows
  directly; let ticks + finite durations self-heal a dead peer.
- **Cross-session synchronous calls need an explicit ownership/order design.** Example: MVP
  reward delivery runs *outside* the dying mob's process (`unit/mob/mvp_reward.ex`)
  specifically to avoid a reciprocal player↔mob deadlock during the death path.

## Deferred effects and invalidation

Deferred / delayed work that can be invalidated must carry an **epoch or token** captured at
schedule time and re-checked at run time. When you add delayed work whose target may vanish or
move on, stamp and check one of these rather than assuming the world is unchanged.

## `session_hygiene_test`

If a change to a session module trips `session_hygiene_test`, the fix is almost always "move
this into a handler / behind the deferred seam", not "loosen the test".
