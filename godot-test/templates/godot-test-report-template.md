# Godot Test Report: {PROJECT_NAME}

| Field | Value |
|---|---|
| **Date** | {DATE} |
| **Project** | {PROJECT_PATH} |
| **Godot version** | {GODOT_VERSION} |
| **GUT version** | {GUT_VERSION} |
| **Branch** | {BRANCH} |
| **Tests dir** | {TESTS_DIR} |
| **Duration** | {DURATION_S} s |

## Result: {OVERALL_RESULT}

| Metric | Value |
|---|---|
| Total tests | {TOTAL} |
| Passed | {PASSED} |
| Failed | {FAILED} |
| Skipped / pending | {SKIPPED} |
| Total assertions | {ASSERTIONS} |

**Decision:** {SHIP / HOLD / NEEDS_REVIEW}

## Failing tests

(repeat per failure; omit section if zero failures)

### {suite}::{test_name}

| Field | Value |
|---|---|
| **Suite** | `{suite}` |
| **Test** | `{test_name}` |
| **Duration** | {time_s} s |
| **Assertions** | {n} |

**Failure message:**

```
{failure message, CDATA body from JUnit XML}
```

**Suggested next step:** {what to investigate — specific file + line if the
message has it, otherwise "re-run with --verbose and attach to issue"}

---

## Skipped / pending tests

(repeat per skipped test; omit section if zero)

- **`{suite}::{test_name}`** - {pending reason}

## Suite summary

| Suite | Tests | Failures | Skipped | Time (s) |
|---|---|---|---|---|
| `{suite_1}` | {n} | {n} | {n} | {n} |
| `{suite_2}` | {n} | {n} | {n} | {n} |

## Slowest 5 tests

| Status | Time (s) | Test |
|---|---|---|
| pass | {n} | `{suite}::{test_name}` |
| ... | ... | ... |

Watch for any test that approaches or exceeds the **physics tick budget**
(16.67 ms at 60 Hz). Slow tests are a smell, even if passing.

## Evidence

```
{junit_xml_path}
{godot_log_path}
```

## Ship readiness

| Metric | Value |
|---|---|
| Overall result | {PASS / FAIL} |
| Failed tests | {count} |
| Regression tests for recently-fixed bugs | yes / no / partial |
| Flaky tests | {count} (re-run needed?) |
| Performance budget respected | yes / no |
| Decision | **SHIP** / **HOLD** / **NEEDS_REVIEW** |

## Notes and follow-ups

{anything the human should know but doesn't belong as a formal issue:
test infrastructure smells, new coverage gaps discovered during the run,
slow tests that need investigation, flaky tests to watch, ideas for
future tests}
