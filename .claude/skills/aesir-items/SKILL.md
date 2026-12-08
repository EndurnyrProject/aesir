---
name: aesir-items
description: How to work on items in Aesir - the script_overrides seam, item scripts, equip bonus keys, itemskill casts, and importer hazards. Use when adding items, consumable scripts, equipment bonuses, or bonus keys.
---

# Items, scripts, and equip bonuses in Aesir

Read the reference `pc_bonus` / script command handling before adding or changing a bonus key.

## The item database

- Use `items/script_overrides.yml` only for scripts the transpiler genuinely cannot emit; if
  the transpiler *should* handle it, fix the transpiler instead.
- `_transpile_report.md` (coverage/stub report) is gitignored: a coverage regression leaves
  no diff; sanity-check counts after importer changes.

## Script format

- Never move `on_equip` (or anything else of ~6k+ clauses) into generated clauses.

## Bonus keys

After adding a new `bXxx` key, re-run the importer and check the resolved-coverage count
actually moved.

## Random options

- Never key options by id (duplicates are legal and order is the run order).
- Scripts compare a signed or forged item by `ItemCraft.card_words/1` (the reference's
  CARD0_CREATE/CARD0_FORGE card values), never by Aesir's raw card fields.

## itemskill

- Only a `delay_consume` or a `no_consume` item can actually cast: the reference's
  cast-begin item branch (`skill_check_condition_castbegin`) refuses any other item's pending
  cast silently, because an immediately consumed item no longer has a claimable slot.
- An out-of-range item cast spends the item and casts nothing (the source never walks an item cast
  into range, and its step-action retry fails because the item index is gone). There is no
  server-side approach for item skills; the client must walk first.
- `item_cast/4` remains the direct entry for tests and non-client paths; it runs the same stages
  with no claim callback. Don't route player item casts through `cast/4`.
