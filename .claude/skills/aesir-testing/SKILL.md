---
name: aesir-testing
description: How to test Aesir - what to test, the gates per change, running and reading the mode-aware suites, writing tests (factories, async rules, Mimic), integration tests, the determinism (flake) checklist, fixture sharp edges, and the audit bar for existing tests. Load before writing, changing, running, or auditing any test.
---

# Testing Aesir

Every new test costs every future run, so keep each file as cheap and parallel as it can be.

## What to test

- **Integration test**: one per feature path that crosses a session boundary or needs the real
  routing (deadlocks, packet ingress, NPC interaction, warps, quests), driving the real subsystems
  through `IntegrationCase`. Not one per skill or status.
- A new skill or status module needs a test only for the logic it adds. A module whose behaviour
  is entirely declarative needs none.
- Cover the error paths of the logic you add.

## Gates

- While iterating: the touched files, by `file` or `file:line`.
- Before finishing: the tests that exercise the change, in each mode it affects: the touched
  modules' tests, their callers' tests, and the tests of the mechanics they feed. Find them with
  the graph (`trace_path` inbound) or `rg -l <Module> apps/*/test`.
- Never run the whole suite (`mix test.re`, `mix test.pre_re`, `mix test.integration.re`,
  `mix test.integration.pre_re` without paths) unless the user asks for it. A change to the mode
  seam, shared formulas, combat orchestration, test support or data layout widens the directed
  set (more callers, both modes), not into a full run.
- Production code touched by a refactor (struct definitions, specs) also gets the targeted
  integrations that exercise it, in both modes.

## Running tests

- Run the umbrella mode aliases serially, in separate Mix invocations.
- Preview changes since `HEAD` with `mix test.tia.re --dry-run` (units) or
  `mix test.tia.integration.re --dry-run` (integrations). Use `.pre_re` for pre-renewal.
  Drop `--dry-run` only for a directed selection. Each alias has its own LaserBeamTia map;
  `--record` and full-suite fallbacks require explicit approval.
- Run app-level commands with `AESIR_DB_MODE=renewal` or `=pre_renewal` set explicitly:
  `cd apps/zone_server && AESIR_DB_MODE=renewal mix test test/aesir/zone_server/guild`.
- Native includes and `file:line` can override tag exclusions; they never change the runtime
  mode.
- A new migration needs `MIX_ENV=test mix ecto.migrate` once before app-level runs (the
  umbrella aliases migrate; app-level runs do not).
- After changing an importer or codegen, `mix compile` first: mix tasks have run stale beams.

**Reading results: run once, read the report.** A test run is minutes long; never repeat it to
see output you already produced. Every run (umbrella alias or app-level) replaces
`tmp/test-report-<app>.txt` at the umbrella root: nothing for passing tests, each failure with
its location, assertion, only the differing parts of compared values, stacktrace and captured
logs, then one line (`ALL PASSED | ...` or `FAILURES | ... | seed N`).

```sh
mix test.re <paths> > /tmp/aesir-test.log 2>&1
cat tmp/test-report-zone_server.txt
```

A report is written only for the apps that ran, so an older file from another app may still be
there. The console log is for what happens before the suite (compile errors, a boot crash). Never
`tail` a run: the umbrella prints one summary per app and the last lines belong to
`account_server`. Re-run only a failing file, to check a fix.

### Integration runs

- **Waves: integrations only at the end of the wave.** While implementing a wave's tasks run
  unit tests, format and credo only; once every task in the wave is done, run the integrations
  once (targeted only) and fix the fallout before closing the wave.
- **Targeted first.** `rg -l` the touched module, message or skill under
  `apps/zone_server/test/integration` and run only those files, in both modes:
  `mix test.integration.re <files>`, then `mix test.integration.pre_re <files>`.
- **Full suite only when the user asks**, last, after the targeted files are green.
- **After a run fails, re-run only the failing files** in the failing mode to check a fix.
- **One mode, then the other**, never both at once (shared `aesir_test` database). A full run
  exceeds the 600 s tool timeout: start it in the background writing to a log file with a
  completion marker, wait once, then filter the log with the `rg` filter above.
- **Flakes**: re-run the one failing file 2-3 times in isolation before treating a failure as
  real, and compare against the known flakes below.

### Mode tags

- Shared unit tests stay untagged and run in both modes. Pure tests calling both formula
  implementations directly stay untagged.
- Keep paired mode-specific cases in the same file.

## Writing tests

Follow AAA. Use Mimic for boundaries, never for the function under test.

### Factories

- Add a factory when a struct is built in more than one file. Keep a short local helper only
  when it is a one-line parameterisation of a factory call that several tests share.
- **No colliding defaults.** A default must never equal a value a sequence can produce: a
  `master_char_id: 1` default made the first sequenced member the master. Use `0`/`nil` for
  "unset" and let the test set it.
- **No hardcoded ids against sequences.** A "non-member" id of `999` collides once the sequence
  reaches it; derive it (`member.char_id + 1`). Ids a test asserts on are passed explicitly.
- An attribute map gets a precise map type.

### Async by default

Every file is `async: true` unless one of these applies; when it does, say which in a comment
only if it is not obvious from the setup.

- **Shared DB sandbox needed**: the guild Horde `Entry` (started under
  `Cluster.owner_supervisor/0`) runs `Guild.Manager` DB writes inside its reply functions, so
  `Guild.Manager` tests stay sync.
- **Global teardown**: `ClusterTestHelper.clear_all/0` kills every cluster entry, including
  other tests'. Prefer per-test unique keys (`System.unique_integer([:positive])`) and let
  anchors or `on_exit` drop only what the test made.
- **Global Mimic mode**: a stub that must reach a process started outside the test's tree.

Ways to turn a sync file async:

- Unique keys per test instead of a global clear.
- Factory rows instead of hardcoded `userid`/`email`/`name` values: a concurrent insert of the
  same unique key blocks until the other test's sandbox rolls back.
- Split a file when only one describe needs global state, if the rest is meaningful work.

ExUnit runs every async module before the sync ones, so a sync module may mutate global state
safely; an async module never may.

### Mimic

- Keep `defdelegate` seams when splitting modules so existing stubs keep working.

## Integration tests

- In `IntegrationCase`, a module-level global Mimic setup still wins over its private mode.
- Keep the `assert_packet_sent` 100ms default timeout; raising it starves time-sensitive
  follow-up effects.
- Deadlock-class bugs (self-calls inside a session) only reproduce when the cast goes through
  the real session (`simulate_incoming_message`), never when the test process calls
  `Skill.cast/4` directly.

## Determinism (the flake checklist)

Every flake the suite has had traces to one of these. Check them before diagnosing a race.

- **Unpinned infliction rolls** are the most common cause. A status applied through the real
  path as arranged state must be pinned: `vit: 0, luk: 0` on the target (rolls in a
  session/manager process), or `stub(Resistance, :roll_success, fn _ -> true end)` when the
  roll happens in the test process.
- **Unpinned swing rolls**: a critical skips the hit roll, a player defender always has a
  Lucky Dodge chance, and the hit rate never guarantees a miss. A test that needs a hit or a
  miss pins the outcome (`stub(HitCalculations, :calculate_hit_result, ...)`) or the crit
  (`critical_rate: 0`) when the attack runs in the test process.
- Knockback/pull is a `GenServer.cast`. Asserting immediately after arranging a displacement
  races the mover's landing, and whatever occupies the destination cell can fire `on_touch`.
- Snapshotting a whole `SessionState` and pinning it across an operation also pins
  lazily-populated fields (`quest_info_display` is filled by an async post-map-load refresh).
  Let the session settle with `assert_eventually` before the snapshot.
- `spawn(fn -> :ok end)` + `Process.monitor` delivers `:noproc`, not `:normal`, when the
  process exits first; never pin that DOWN reason.
- `ClusterTestHelper.clear_all/0` waits for terminated Horde owners to leave the local ETS;
  anything else tearing down cluster entries needs the same wait.
- Remaining known flake: `test/integration/npc_events_integration_test.exs`
  (OnTimer/OnMyMobDead timing). Ignore when gating on green if it passes in isolation.

## Fixture shapes

- **Use real production shapes** in status/combat tests. Hand-built `attack_info` maps and
  hardcoded entity fixtures have hidden real bugs (wrong field names, boss-flag gates). Insist
  on real `UnitRegistry`/`PlayerState`/`MobState` shapes; bare `%PlayerState{character_id: id}`
  fixtures have `stats: nil`, so keep code nil-tolerant rather than inflating fixtures.
- Fixture values that a mapping test reads must differ from the struct defaults (a `false` flag
  or `0` tax passes even when the field is never mapped).

## Auditing existing tests

- A test must fail when the behaviour breaks and pass when internals are refactored.
- Cut: assertion-free probes, absence-of-export checks (`refute function_exported?`), copied
  data, tests whose negative control passes for an unrelated reason, and duplicates of a kept
  test at the outer boundary. Fold near-duplicates into the shared case.
- Keep: independent contracts, credible regressions, mode-specific parity values.
- The per-module cleanup flow: TypedStruct structs, factories instead of builders, async where
  the rules above allow, then the audit.
