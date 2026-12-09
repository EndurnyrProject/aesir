# AGENTS.md

Aesir is a Ragnarok Online emulator written in Elixir. The server talks to a custom Rust client
over QUIC using a Protobuf wire protocol (it is not the legacy kRO TCP/packet protocol).

## Mechanics Parity: rAthena Is the Reference

Game mechanics must be **identical to rAthena** in both modes. This is a hard requirement,
not a goal to approximate. It covers formulas and their rounding, step order, chances and how
they are rolled, durations, costs and when they are spent, targeting, failure behaviour, and
interactions with other skills and statuses.

The rAthena checkout location varies per machine: recall it from memory, otherwise ask the
user, and never assume a path. Docs and skills write it as `<rathena>`.

- **The source decides, not the spec.** A design, task brief, review finding or existing Aesir
  code is never evidence of how a mechanic works. Read the rAthena source for it: the skill's
  file under `src/map/skills/`, its cases in `battle.cpp`, `skill.cpp`, `status.cpp`, `unit.cpp`,
  and both modes' `db/{re,pre-re}/skill_db.yml` and `status.yml`. When a spec and the
  reference disagree, the reference wins; tell the user and fix the spec.
- **No accepted divergences.** Never record a mechanical difference as a ruling, a deferred
  minor, or a "cost if wrong" note and move on. Fix it, or stop and ask the user. A divergence
  written down is still a bug.
- **Never simplify a mechanic.** "Simplest solution" (ponytail, YAGNI) applies to how the code
  is written, never to what the game does. Edge cases in the reference (failure paths, SP spent
  on a failed cast, per-cell lifetimes, caps, exceptions for specific skills) are requirements.
- **Extend the engine, do not work around it.** When the engine cannot express the reference
  behaviour (a callback that cannot fail, no per-cell lifetime, a missing hook), extend the
  engine. Bending the skill to fit the engine changes the mechanic.
- **Pre-existing divergences you touch are fixed too** (boy scout rule). Engine-wide ones are
  raised with the user to scope.

## Architecture Rules

- **Single writer, no cross-session transactions**: a player or mob is mutated only through its
  own session (`PlayerSession`, `MobSession`); never build offer/claim or two-phase-commit
  protocols between sessions. `StatusStorage` is the deliberate exception.
- Always validate sessions before processing user requests.
- Always pass the rAthena root explicitly to importers; the built-in default `../rathena` does
  not resolve. Read the transpiler section of the **aesir-npc** skill before running
  `mix aesir.import.npcs`.

## Testing

- **Test logic, not data or wiring.** Unit test formulas and mechanics, parsers and compilers,
  handlers with real branching, catalog invariants (one test over the whole catalog), and
  regressions. Do not test definition metadata, one-line delegations, imported or generated data,
  NPC content, or Mimic `expect`s that only mirror the implementation's call sequence.
  Integration tests cover feature paths that cross a session boundary, not one per skill or status.
- **Mechanics tests assert rAthena's numbers**, derived from the source in both modes, never from
  the implementation.
- **Gates: directed tests, never the whole suite.** While iterating, the touched files. Before
  finishing, the tests that exercise the change: the touched modules' tests, their callers' tests
  and the tests of the mechanics they feed (find them with the graph or `rg -l <Module> test`),
  in each mode the change affects, plus `mix format` and `mix credo --strict`. Do not run the
  whole suite (`mix test.re`, `mix test.pre_re` or the integration aliases without paths)
  unless the user asks for it.
- **Integrations are expensive** (about 10 minutes per mode): only the integration files that
  cover the changed path, one mode at a time, and never a re-run of passing files to check a fix.
- **Run a test command once, read its log many times.** Write the output to a file
  (`mix test.re <paths> > /tmp/aesir-test.log 2>&1`), then `rg` the file for `Result:`,
  `==> ` and `^\s+\d+\) test` as often as needed. Never pipe a run through `tail` or a
  filter and re-run it because the summary was cut off or the pattern missed: the umbrella
  prints one summary per app, so the last lines are never the zone_server result.
- **Never loosen production types for tests.** A spec or function head that takes a struct names
  the struct; do not widen it to `map()`/`%{}` so a test can pass a partial value. Build the real
  struct (extend the factory).
- **Never edit an existing test to make it pass** without asking the user.

## Code Style

- **Error Handling**: Avoid exceptions for control flow; return `{:ok, result}` / `{:error, reason}`.
- **Typespecs**: Restate a spec on an `@impl` callback only when it narrows it
  (`:: no_return()`, one caster struct instead of the union).
- **Keep carried types shallow**: Dialyzer expands a type in full at every mention, so anything
  reachable from `PlayerState`, `SessionState` or `Script.Ctx` is paid for in thousands of specs,
  and a recursive type there also defeats Dialyzer's size cap. A struct that only carries a value
  for another module, without reading it, uses that module's shallow type
  (`EquipScript.compiled()`, `Ctx.inline_session()`), never a recursive one.
- **No superfluous comments**: Prefer module/function docs; comment inline only when genuinely needed.
- **Tell, don't ask**: Avoid `get`/`put` patterns; prefer passing state through function calls.
- **Reduce coupling**: Prefer `Phoenix.PubSub` to decouple subsystems when possible; broadcast events
  rather than calling another subsystem's modules directly, so producers and consumers stay independent.
- **Keep compile times low**: Avoid baking large/derived data into compile-time module attributes or
  generated functions: they recompile every dependent module on change. Prefer loading data at runtime
  and caching it in `:persistent_term` (with a `reload/0`).

## Tools and Delegation

- For Elixir/Hex library documentation, prefer the docs MCP tooling over guessing from memory.
- Use `Explore` or `scout` for read-only lookups, and pass `model: "haiku"` for mechanical search
  or extraction work. Never run concurrent builds or suites in the same checkout; each jj
  workspace has its own test database.
