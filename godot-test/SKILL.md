---
name: godot-test
preamble-tier: 2
version: 0.1.0
description: |
  Run a Godot 4.6.x project's GUT test suite headless on Windows, parse
  the JUnit XML output, and produce a gstack-compatible test report the
  sprint loop can consume. Wraps GUT 9.6.0+ via the godot-pack-test CLI.
  Use when you need to run unit tests, check a regression, or verify
  test coverage before shipping.
allowed-tools:
  - Bash
  - Read
  - Write
---

# godot-test: headless GUT test runs for Godot 4.6.x projects

`/godot-test` is the Godot analog of a sprint-loop `/test` command. It
wraps GUT (Godot Unit Test, `bitwes/Gut`) 9.6.0+ with the exact headless
flag set that works on Windows 11 + Godot 4.6.2, parses the JUnit XML
output via `junit_parse.py`, and produces a machine-parseable result
the `/ship` skill can read without modification.

**Why GUT over gdUnit4** — see `research/test-framework-decision.md` for
the full rationale. Short version: GUT ships a native headless mode
(`-s res://addons/gut/gut_cmdln.gd -gexit`), a one-flag JUnit XML option
(`-gjunit_xml_file=res://...`), and doesn't require a `GODOT_BIN` env
var or a Windows registry edit to run. gdUnit4 is a sharper framework
in absolute terms, but its Windows CLI ergonomics are worse.

## Setup check

```bash
_GODOT_PACK_ROOT="${GODOT_PACK_ROOT:-$HOME/.claude/skills/godot-pack}"
_GODOT_TEST="$_GODOT_PACK_ROOT/godot-test/bin/godot-pack-test"

if [ ! -x "$_GODOT_TEST" ]; then
  echo "NEEDS_SETUP: $_GODOT_TEST missing or not executable"
  exit 2
fi
if [ -z "${GODOT_PACK_GODOT_BIN:-}" ] && ! command -v godot >/dev/null 2>&1; then
  echo "GODOT_BIN not found. Set GODOT_PACK_GODOT_BIN to your Godot executable."
  exit 2
fi
echo "READY: $_GODOT_TEST"
```

## One-time target-project setup

GUT must be installed in the target Godot project. The recommended
install path is a git submodule pinned at `v9.6.0` (NOT via the Godot
Asset Library — the Asset Library entry is stale at v6.0.0 / Godot 4.5
and will break on 4.6.x).

```bash
cd /path/to/target/godot/project
git submodule add -b v9.6.0 https://github.com/bitwes/Gut.git addons/gut
git submodule update --init --recursive
```

If the project doesn't use submodules, a plain clone also works — just
remember to bump the version manually:

```bash
cd /path/to/target/godot/project
git clone --depth 1 --branch v9.6.0 https://github.com/bitwes/Gut.git addons/gut
rm -rf addons/gut/.git  # optional: drop GUT's own git history
```

Write tests under `res://tests/` (or any directory — pass `--tests
res://other-path` if you use a different layout). Test files must
follow GUT's convention:

```gdscript
# res://tests/test_player.gd
extends GutTest


func test_player_moves_forward():
    var player = Player.new()
    player.move_forward()
    assert_eq(player.position.x, 1.0, "player should have moved one unit")


func test_placeholder():
    pending("implement after the movement system lands")
```

The test method name must start with `test_`. The test script must
extend `GutTest`. `pending()` marks a test as skipped with a message.

## Command reference

```bash
TEST="$_GODOT_TEST"

# Golden path: autodetects project.godot in CWD, runs res://tests,
# writes JUnit XML to res://test-results/results.xml, prints summary
$TEST

# Explicit project + custom tests dir
$TEST --project /path/to/project --tests res://my-tests

# JSON output for programmatic consumption
$TEST --json

# Skip the one-time `godot --headless --import` pass (faster re-runs
# after the class registry is already populated)
$TEST --skip-import

# Longer timeout for big suites
$TEST --timeout 900
```

All options:

| Option | Default | Purpose |
|---|---|---|
| `--project PATH` | `project.godot` in CWD or `$GODOT_PACK_PROJECT` | target Godot project dir |
| `--tests res://PATH` | `res://tests` | test directory for GUT's `-gdir` |
| `--junit-out res://PATH` | `res://test-results/results.xml` | where GUT writes the JUnit XML |
| `--timeout N` | 300 s | kill Godot if GUT hangs |
| `--skip-import` | off | skip the first-run class-registry import (saves ~5 s on warm runs) |
| `--json` | off | print full JSON from `junit_parse.py` instead of the human summary |
| `-h`, `--help` | — | show usage |

## Exit codes

| code | meaning |
|---|---|
| 0 | all tests passed |
| 1 | one or more tests failed |
| 2 | setup error - Godot binary missing, project not found, GUT not installed (`NEEDS_SETUP`), JUnit XML not produced, Python 3 unavailable |
| 3 | timeout - GUT didn't finish within `--timeout` seconds |
| 4 | `NO_TESTS_FOUND` - the tests directory exists but has zero `test_*.gd` files, or the directory doesn't exist at all. Distinct from exit 0 (which means tests ran and passed) so `/ship` can distinguish "no test coverage yet" from "tests clean" |

**Exit-code chaining footgun.** The exit code is the first signal `/ship` reads. Don't chain other commands after `$TEST` without capturing the exit code first — `$TEST; echo done` loses it (echo always returns 0). Use `$TEST && echo done || echo fail` or `$TEST; ec=$?; echo done; exit $ec`.

**Side effect: `GODOT_PACK_DISABLE_CHANNEL=1` is exported** before Godot is invoked. If the target project also has `/godot-run` installed, that skill's `godot_pack_channel.gd` autoload respects this env var and stays dormant during test runs — no polling, no heartbeat files, no background noise. Projects that only have `/godot-test` installed are unaffected (the env var has no effect without the autoload).

## Output: the summary

Example from the test fixture's sample suite (4 pass + 1 intentional
fail + 1 intentional pending):

```
=== godot-pack-test summary ===
  result:   FAIL
  tests:    6 total, 4 passed, 1 failed, 1 skipped
  duration: 0.0086s

  Suites (2):
    [FAIL] tests/test_example.gd - 4t / 1f / 1s (0.007536s)
    [OK]   tests/test_math.gd    - 2t / 0f / 0s (0.001092s)

  Failures (1):
    - tests/test_example.gd::test_failing_intentional (0.003268s)
        [4] expected to equal [5]: intentional failure: 2+2 is not 5
        at line 24

  Skipped (1):
    - tests/test_example.gd::test_pending_not_implemented - ...

  Slowest 5:
    [   fail] 0.0033s  tests/test_example.gd::test_failing_intentional
    [pending] 0.0022s  tests/test_example.gd::test_pending_not_implemented
    [   pass] 0.0011s  tests/test_example.gd::test_passing_basic_arithmetic
    ...

  junit: C:/.../test-results/results.xml
  log:   /c/.../test-results/godot-test.log
```

For a report that `/ship` can consume, fill the template at
`$_GODOT_PACK_ROOT/godot-test/templates/godot-test-report-template.md`
with the summary content and write it to:

```
~/.godot-pack/projects/{slug}/test-runs/{YYYY-MM-DD}-godot-test.md
```

## Golden-path workflows

**"Run all tests and tell me if the branch is ready to ship"**

```bash
$TEST
```

If exit 0, report `DONE`. If exit 1, read the summary, extract the
failing tests, decide whether each failure is a real regression or a
flaky test, suggest next steps per failure.

**"Just run one test file"**

GUT supports `-gtest=res://tests/test_player.gd` as the argument, but
our wrapper currently passes `-gdir` instead. Workaround for v1: move
or symlink the test file into an isolated temporary directory and pass
`--tests res://tmp_test_dir`. v2 should add `--test-file` as a
first-class arg.

**"Re-run until the flaky test stabilizes"**

```bash
for i in 1 2 3 4 5; do
  echo "=== run $i ==="
  $TEST --skip-import || echo "failed on run $i"
done
```

If a test fails on some runs and passes on others, it's flaky. Log the
test name in the report's "Notes and follow-ups" section.

**"Check whether adding a regression test for a recently-fixed bug
catches the bug"**

1. Write the regression test referencing the bug's repro
2. Revert the fix on a branch
3. `$TEST` — verify the test fails (red)
4. Re-apply the fix
5. `$TEST` — verify the test passes (green)

This is the TDD discipline for post-hoc regression coverage.

## Troubleshooting

- **`NEEDS_SETUP: GUT is not installed in the target project`** - the
  wrapper's pre-flight check fired. Follow the `git submodule add` /
  `git clone` command printed in the error output. If the GUT addon
  lives under a non-standard path (not `addons/gut/gut_cmdln.gd`),
  v1 of this skill won't find it - track as a feature request.
- **`NO_TESTS_FOUND: no test_*.gd files under res://tests`** - the
  tests directory has no GUT-conventioned test files. Add at least one
  `test_example.gd` extending `GutTest` with a `func test_*()` method,
  or pass `--tests res://other-dir` if your tests live elsewhere. Exit
  code is **4** (not 0, not 1) so `/ship` can treat "no coverage" as a
  distinct signal from "tests clean."
- **"Some GUT class_names have not been imported"** - GUT needs a
  first-time import pass to populate Godot's class registry. The
  wrapper runs `godot --headless --import` automatically before the
  test run; if that's slow or flaky, set `--skip-import` on warm runs.
- **"Could not create export file res://test-results/results.xml"** -
  GUT doesn't create the parent directory for its JUnit output. The
  wrapper pre-creates it; if you see this error it means the wrapper's
  `mkdir -p` failed (permissions on the target project dir). Fix the
  permissions and re-run.
- **"GUT timed out after 300s"** - the default timeout is 300 s. For
  large suites, pass `--timeout 900` or higher. If the suite takes
  more than 15 minutes headless, you probably have a hanging test
  (missing `await` on a signal, infinite loop). Check the run log at
  `$PROJECT/test-results/godot-test.log` for the last-running test.
- **"GUT 9.5.0 doesn't support Godot 4.6"** - GUT has a one-version-
  per-Godot-minor compatibility mapping. 9.6.0 -> 4.6.x, 9.5.0 ->
  4.5.x. If the project upgrades Godot, bump GUT to the matching
  version. The error message is usually very loud.
- **"Intel GPU can't run OpenGL 3.3"** - rare but possible. On
  Windows, GUT's headless CLI uses `--display-driver headless
  --audio-driver Dummy`, which sidesteps GPU driver entirely. Verified
  in Phase 1 smoke (`godot --headless --display-driver headless
  --audio-driver Dummy --version` works).

## Completion status protocol

- **`DONE`** - all tests passed, result PASS, evidence paths cited.
- **`DONE_WITH_CONCERNS`** - all tests passed but something's off:
  slowest test near the tick budget, one flaky test that passed this
  run, ambiguous skipped-test reason, XML parser emitted warnings.
- **`NO_TESTS_FOUND`** - the tests directory is empty or missing. Not
  a pass and not a fail - the project has no test coverage in the
  requested location. Exit code 4. `/ship` should probably treat this
  as a hold unless coverage is explicitly not required for this work.
- **`NEEDS_SETUP`** - GUT is not installed in the target project. The
  error output includes the exact git command to run. Exit code 2.
- **`BLOCKED`** - Godot binary missing, import pass failed, or GUT
  hung and timed out. Distinct from `NEEDS_SETUP` (the project is
  correctly configured; something upstream is broken).
- **`NEEDS_CONTEXT`** - caller asked "run the tests" but the project
  uses a non-standard test layout; ask which directory or pattern
  to run.

## Telemetry

```bash
_TEL_DUR=$(( $(date +%s) - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"godot-test","event":"completed","branch":"'$(git branch --show-current 2>/dev/null || echo unknown)'","outcome":"'"$OUTCOME"'","duration_s":"'"$_TEL_DUR"'","total":"'"$TOTAL"'","failed":"'"$FAILED"'"}' \
  2>/dev/null || true
```

## Downstream contract with /ship

When `/godot-test` completes, `/ship` looks at the report for:

- `Result` field (PASS / FAIL)
- `Total failed` count (must be 0 to ship)
- `Flaky tests` count (if > 0, flag for manual review)
- `Regression tests for recently-fixed bugs` (yes/no — a fresh bug fix
  should ship with a regression test)
- `Decision` (SHIP / HOLD / NEEDS_REVIEW)

The template's "Ship readiness" table is the machine-parseable handoff;
keep its shape intact.

## Known limitations

- **No single-test runner** yet (`--test-file res://tests/test_x.gd`).
  Workaround: isolate the test in a separate dir and pass `--tests`.
- **No coverage data** — GUT doesn't produce coverage natively. If you
  need coverage, consider a v2 godot-test-cov skill that parses GDScript
  execution traces.
- **GUT version pinning** — 9.6.0 for Godot 4.6.x. Bump both together.
- **No watch mode** — re-running for each change is manual. `bun run
  gen:skill-docs` style auto-rebuild would be a v2 addition.
- **No gdUnit4 fallback** — if the target project uses gdUnit4, this
  skill won't run its tests. A `--framework gdunit4` alternative is a
  v2 addition (see `research/test-framework-decision.md` for where the
  decision could flip).
