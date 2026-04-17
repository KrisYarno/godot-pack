# Godot QA Report: {PROJECT_NAME}

| Field | Value |
|---|---|
| **Date** | {DATE} |
| **Project** | {PROJECT_PATH} |
| **Godot version** | {GODOT_VERSION} |
| **Branch** | {BRANCH} |
| **Tier** | Quick / Standard / Exhaustive |
| **Scenes visited** | {SCENE_COUNT} |
| **Duration** | {DURATION_S} s |

## Health Score: {SCORE}/100

| Category | Score | Weight |
|---|---|---|
| Scene tree integrity | {0-100} | 15% |
| Physics | {0-100} | 15% |
| Rendering | {0-100} | 15% |
| Audio | {0-100} | 5% |
| UI / UX | {0-100} | 10% |
| Networking / multiplayer | {0-100} | 20% |
| Performance (FPS, tick budget) | {0-100} | 15% |
| Autoload state hygiene | {0-100} | 5% |

Subtract per issue: critical -15, high -8, medium -3, low -1. Clamp to 0.

## Top 3 Things to Fix

1. **ISSUE-001: {title}** — {one-line}
2. **ISSUE-002: {title}** — {one-line}
3. **ISSUE-003: {title}** — {one-line}

## Issues

### ISSUE-001: {Short title}

| Field | Value |
|---|---|
| **Severity** | critical / high / medium / low |
| **Category** | scene tree integrity / physics / rendering / audio / ui-ux / networking / performance / autoload |
| **Scene** | `res://scenes/{scene}.tscn` |
| **Node** | `{node path, if applicable}` |

**Description:** {What is wrong, expected vs actual. Be specific about Godot APIs: "`CharacterBody3D.move_and_slide()` reports `is_on_floor()==true` on slopes greater than `floor_max_angle`", not "collisions are broken".}

**Repro steps:**

1. `godot-pack-run goto res://scenes/{scene}.tscn`
2. `godot-pack-run wait-frames 30`
3. `godot-pack-run screenshot issue_001_before`
   ![Before](./screenshots/issue_001_before.png)
4. `godot-pack-run click {x} {y}`
5. `godot-pack-run screenshot issue_001_after`
   ![After](./screenshots/issue_001_after.png)

**Evidence from `get_state` or Godot log:**

```
{paste relevant JSON or log excerpt}
```

**Suggested fix:** {concrete, with file + line if you found it. If you
cannot find the root cause, say "root cause unknown; see log at
$CHANNEL/godot.log".}

**Risk if deferred:** {what breaks, who notices, how loud}

---

(repeat block per issue)

## Ship Readiness

| Metric | Value |
|---|---|
| Health score | {before} → {after} ({delta}) |
| Critical issues | {count} (fixed: {N}, deferred: {N}) |
| High issues | {count} (fixed: {N}, deferred: {N}) |
| Medium / low | {count} total |
| Regression tests written | yes / no / partial |
| Decision | **SHIP** / **HOLD** / **NEEDS_REVIEW** |

## Evidence directory

All screenshots and logs referenced above live in:

```
~/.godot-pack/projects/{slug}/godot-run-channel/
├── screenshots/
└── godot.log
```

Commit evidence into the target project's `test/qa-runs/{date}/` if the
project uses that convention, or leave in the gstack channel dir for
transient runs.

## Notes and follow-ups

{anything the human should know but doesn't belong as a formal issue:
surprising behavior, "this works but I'm suspicious", ideas for future
tests, flaky tests that need investigation}
