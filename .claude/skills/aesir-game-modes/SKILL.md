---
name: aesir-game-modes
description: How to identify renewal vs pre-renewal (trans-era classic) content and mechanics - the rAthena research method (#ifdef RENEWAL, Mode-tagged dbs, npc overlays), a divergence cheat sheet, the Aesir mode seam (data + mechanics), and the writing rules for mode-aware code. Use when researching any mechanic in rAthena, deciding whether a formula/item/skill/status/NPC differs between modes, or working on mode-scoped data and content.
---

# Renewal vs pre-renewal in Aesir

Aesir serves two first-class rulesets from one artifact: **renewal** and **pre-renewal**
(trans-era classic: levels 99/70, 2-2 + trans classes, no 3rd/4th jobs, no trait substats).

## Identifying mode differences in rAthena (the research method)

rAthena (`<rathena>`) implements both modes with a compile-time split. When researching ANY
mechanic, read the source (never recall it) and always check whether it is mode-gated:

- **Code**: grep the mechanic for `#ifdef RENEWAL` / `#ifndef RENEWAL` /
  `#ifdef RENEWAL_<SUB>` in `src/map/` (densest: `battle.cpp`, `status.cpp`, `pc.cpp`,
  `skill.cpp`). The `#ifndef RENEWAL` / `#else` branch is the pre-renewal formula.
  A mechanic with no `RENEWAL` guard anywhere is mode-shared.
- **The seven toggles** (`src/config/renewal.hpp`): `RENEWAL` (master formula switch),
  `RENEWAL_CAST` (VCT/FCT split), `RENEWAL_DROP` / `RENEWAL_EXP` (level-gap penalties),
  `RENEWAL_LVDMG` (>99 level damage scaling), `RENEWAL_ASPD`, `RENEWAL_STAT` (stat cost /
  HP-SP model).
- **Macro helpers** (`src/config/const.hpp`): `RE_LVL_DMOD`/`RE_LVL_MDMOD` (renewal skill
  level scaling), `VARCAST_REDUCTION`, `MOB_HIT`/`MOB_FLEE` (mode-dependent mob baselines),
  `MAP_DEFAULT_*` (start map: renewal `iz_int`, pre-re `new_1-1`).
- **Data**: shared root `db/*.yml` declare `Imports:` rows tagged `Mode: Renewal` /
  `Mode: Prerenewal` pointing into `db/re/` / `db/pre-re/`. A table present only under
  `db/re/` (e.g. `level_penalty.yml`, `elemental_db.yml`) means the system does not exist
  in pre-re at all: absence is the mechanic.
- **NPCs/scripts**: `npc/` root categories are shared; `npc/re/` and `npc/pre-re/` are mode
  overlays selected by
  `npc/{re,pre-re}/scripts_main.conf`. The `re/`-only delta is mostly 3rd-job content,
  instances, and newer quests.
- **Runtime escapes** (rare): `battle.conf` toggles whose defaults differ per mode
  (`enable_baseatk` vs `enable_baseatk_renewal`) and per-map flags
  (`norenewalexppenalty`, `norenewaldroppenalty`).

## Divergence cheat sheet (what changes between modes)

- **Element modifiers**: skill element bonuses (Volcano, Oratio, endow-adjacent effects)
  apply differently per mode.
- **Era content**: pre-re = trans-era. No 3rd/4th jobs, their skills, their gear, doram,
  instances, or renewal-era quests. Those modules/data simply are not reachable in pre-re
  (excluded by skill trees / job data / content sets), not deleted.

## The Aesir seam

Orchestration (`stats.ex`, damage calculators, interpreter) stays shared; only leaf formulas
dispatch. Design: `specs/2026-08-24-pre-renewal-mode/` in the vault.

## Writing rules for mode-aware work

- Describe the mechanic in code docs (`@moduledoc`, `@doc`, comments) in its own terms: no
  function, constant, flag or `val` field names from the reference.
- A skill/status whose behaviour differs by mode implements both behaviours, and its
  `@moduledoc` describes both.
- Mode-specific tests: a divergence gets one test pair on the formula impl modules
  (`async: true`, no global state), not a `game_mode` tag on every consumer test.
  Orchestration tests use explicit inputs or private process-local Mimic.
- Trans-era boundary check for content: if it requires a 3rd/4th job, a trait stat, or a
  renewal-era system (instances, doram), it is renewal-only content; keep it out of
  pre-re data/skill trees rather than guarding it in code.
