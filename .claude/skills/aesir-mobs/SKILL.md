---
name: aesir-mobs
description: How to work on mobs in Aesir - mob data, mob casting, and the mob skill system (one skill system, derived castability, targeting gotchas). Use when adding mobs, spawns, mob AI behavior, or mob skill rows.
---

# Mobs and mob skills in Aesir

Mob skills are real skills: an `NPC_*` module must match rAthena exactly, including the ratio
per level, hit-rate bonuses, status chance and the skill's own duration. A mob row naming a
skill with no module is skipped, which is itself a gap to fill.

Boss/MVP classification is data-driven (two-axis: boss-flag vs MVP).

## Mob skills: one skill system, not two

There is no separate mob-skill implementation layer.

- Making a skill mob-castable means giving it a caster-generic path and removing the
  requirement, not editing rows.
- `Targeting.validate_enemy/2` blocks mob→mob (PvE faction rule); this is the only thing
  keeping mob-cast ground groups from friendly fire; `apply_skill_unit_damage` has no gate
  of its own. Splash enumeration via `Combat.splash_targets` must receive the **resolved
  caster combatant**: a bare int id is assumed to be a player id and silently drops targets.
- Mob→player utility casts are PvE content (mobs cast Dispel etc.) even while the
  player→player equivalents stay PvP-gated.
- Mob-originated statuses on players must pass `source_type: :mob` when applying (see
  `aesir-status-effects`).

## Testing

- Mob skill rows are data: test `Executor` dispatch and `mob_cast/5` logic, not that a row
  exists. Cast lifecycle (interrupt, cooldown) is session behaviour and belongs in one
  integration test per path, not per skill.
