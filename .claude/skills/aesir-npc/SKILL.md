---
name: aesir-npc
description: How to create and refactor NPCs in Aesir - module documentation and credits, behavior-preserving refactors, and importer ownership protection. Use when writing, porting, documenting, or refactoring NPCs, warps, or NPC script buildins.
---

# Creating NPCs in Aesir

## Hand-written NPCs

Restrict a body's `scope:` explicitly when its behavior belongs to one mode.

## Testing

Imported scripts are verified by the diff harness below, not by ExUnit. The engine seams are
tested once in `test/aesir/zone_server/{script,npc}/`; add a test there only when you change
engine behaviour. The existing `content/npc/woe/*` tests predate this rule; do not use them as a
template.

## NPC module documentation

Add a short `Behavior` section for meaningful interactions, progression, rewards, or transfers;
omit it for simple signs and greetings. Describe actual behavior, not implementation helpers.
Keep maps and coordinates in `spawn`, rather than duplicating them in documentation.

For imported NPCs, verify authors against the original script's author header and changelog;
do not infer authorship from the latest Git committer. Preserve verified credits and accurately state the Elixir adaptation's provenance:

```elixir
@moduledoc """
ONE SENTENCE

## Behavior

- Behaviour 1
- Behaviour 2
- ...

## Credits

- Original from rAthena, authors and Contributors 
  - Author 1
  - Author 2
  - ...

## Adaptation

- Transpiled by mix aesir.import.npcs from rAthena script
- LLM-assisted Elixir refactor reviewed by <your name>
"""
```

Use each NPC's verified authors, and include the LLM note only when it describes the actual
adaptation. Do not label original Aesir content as imported.

## Refactoring imported NPCs

1. **Read the complete flow first.** Use the manifest to locate the original source and compare
   the generated module with it. Flag odd but working quirks (typos, strange rewards, text that
   disagrees with the code) and keep them; do not change them silently.

   **Fix obvious upstream script bugs; do not port them.** When the rAthena script clearly
   breaks its own intent (a condition that can never be true, such as `X == 4 && X == 5`),
   fix it to the intent. Do not keep it and do not delete it. Derive the intent from the
   source, never by guessing: checks inside the dead branch, sibling scripts, and the quest's
   variable progression. Add an `## Adaptation` bullet naming the original expression and the
   fix, and report it. The harness then mismatches only on the fixed paths; confirm that is the
   only difference. If the intent is not obvious, ask. This covers NPC script bugs only; engine
   mechanics stay identical to rAthena (see AGENTS.md).
2. **Use ordinary Elixir.** Replace generated `ctx = ...; ctx` wrappers and `loop_1`-style
   helpers with pipelines, function clauses, and small purpose-named private functions. Share
   genuinely repeated dialogue locally. Prefer interpolation for known strings; retain
   compatibility conversions when their coercion matters. Do not introduce a new interpreter or
   generic framework to refactor a handful of NPCs.
3. **Preserve exits and effect order.** Generated `throw({:script_end, ctx})` calls implement
   early exits. Replace them with terminal branches or helper returns, not simple deletion that
   allows fallthrough. Keep post-close effects such as `savepoint` and `warp` reachable, preserve
   page/menu boundaries, and retain existing fallback branches and random-choice behavior.
4. **Keep placements intact, and check them.** Identical coordinates on different maps are
   distinct placements, not duplicates to remove. Map renaming is a separate explicit change:
   check the actual map cache and agree on the mapping first.
   Before touching the body, verify the `spawn:` list against the reference script with
   `RATHENA_ROOT=<rathena> elixir .agents/skills/aesir-npc/scripts/npc_placements_check.exs <module path> [...]`
   (recall the checkout from memory or ask the user). Report a stale manifest record in the
   backlog.
5. **Keep importer protection intact.** Do not regenerate the corpus as a refactoring step.
6. **Verify proportionally.** Review dialogue/exit paths, reward and variable changes, and all
   placement records against the pre-refactor version, then run the harness in step 7. For
   documentation-only edits, `mix format` and confirm runtime code is unchanged; do not run
   gameplay suites.
7. **Diff behavior with the harness** (`scripts/npc_diff_harness.exs`). Require
   `mismatches=0`. Treat shared `error_outcomes` as harness gaps, except calls that really
   raise, such as `Todo` stubs. It is a refactoring aid, not a test; never add it to the suite.

## Script buildins

Decide whether a new buildin fails (goes on) or halts from its reference body, per failure
path, not by instinct.

## The rAthena transpiler

- Generated and hand-written files share `content/npc`. A manifest record alone does not make a
  file safe to delete: it may have been hand-refactored since generation. For any explicitly
  approved cleanup, remove only files whose current hash still matches the recorded generated
  `output_hash`; preserve edited files and their records. Do not delete the directory or discard
  the manifest to work around conflicts. Corpus regeneration is separate from NPC refactoring.
- A hand-written helper module that touches `.@` locals keeps its `call/2` wrapper; a refactor
  must not pass values back through shared locals.
