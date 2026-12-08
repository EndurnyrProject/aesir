---
name: aesir-protocol
description: How to add or change wire messages in Aesir - Envelope numbering and when NOT to add a message. Use when a feature needs new client-server communication.
---

# Wire protocol changes in Aesir

## First question: do you actually need a new message?

A new message is a **cross-repo contract**: the Rust client (lifthrasir) must implement it
too, so a server-only feature that adds a message ships unplayable until the client catches
up. Exhaust the existing routes first:

- Player-visible state changes: existing authoritative messages (`UnitStateChange`, status
  icon packets, snapshot deltas).
- NPC/script output: the Script DSL primitives (`mes`/`select`/`npctalk`/...).
- Skill menus: the generic `SkillMenu`/`SkillMenuReply` pair (`Skill.Menu` behaviour, see
  `aesir-skills`); skill text prompts: `SkillTextInputRequest`/`SkillTextInputReply`.

When a menu-like need recurs, extend a generic message pair over adding per-feature ones.

## Adding a message

- Envelope field numbers 16-63 are full: new messages of either direction take the next
  number after the highest field already used in the `Envelope`.
- **Server→client** sends: no-op gracefully when `char_id` is nil (detached script contexts).
- Coordinate the Rust client: prost regenerates from the same schema; client-side handling
  is a separate change in lifthrasir. Note which packet is load-bearing for the client
  (e.g. it derives cart/mount state purely from `UnitStateChange` effect bits).
