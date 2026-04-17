---
name: godot-qa
preamble-tier: 4
version: 0.1.0
description: |
  Visual and behavioral QA for a Godot 4.6.x project. Drives /godot-run to
  take screenshots of scenes, analyzes them via Claude vision (inline Read),
  classifies issues against the Godot issue taxonomy (physics, networking,
  rendering, scene tree integrity, autoload state, multiplayer authority,
  performance), and produces a ship-readiness report the gstack sprint loop
  can consume. Mirrors gstack /qa in shape but substitutes Godot-specific
  categories and probes.
allowed-tools:
  - Bash
  - Read
  - Write
  - Edit
  - Glob
  - Grep
  - AskUserQuestion
benefits-from:
  - godot-run
  - plan-godot-review
---

# godot-qa: visual and behavioral QA for Godot 4.6.x projects

`/godot-qa` is the Godot analog of gstack's `/qa`. Where `/qa` drives a
headless Chromium via `/browse` to QA a web app, `/godot-qa` drives a
windowed Godot child process via `/godot-run` to QA a Godot project.
Screenshots are captured on-demand from inside Godot via the command
channel autoload, analyzed inline via the Read tool (Claude vision), and
classified against the Godot issue taxonomy.

**Output:** a markdown report matching the shape of `/qa`'s report so
`/ship` can consume it without changes. Categories differ (Godot-specific),
shape does not.

## Setup check

```bash
_GODOT_PACK_ROOT="${GODOT_PACK_ROOT:-$HOME/.claude/skills/godot-pack}"
_GODOT_RUN="$_GODOT_PACK_ROOT/godot-run/bin/godot-pack-run"
_TEMPLATE="$_GODOT_PACK_ROOT/godot-qa/templates/godot-qa-report-template.md"
_TAXONOMY="$_GODOT_PACK_ROOT/godot-qa/references/godot-issue-taxonomy.md"

for f in "$_GODOT_RUN" "$_TEMPLATE" "$_TAXONOMY"; do
  if [ ! -e "$f" ]; then
    echo "NEEDS_SETUP: missing $f"
  fi
done

# Godot + project checks come from /godot-run itself
"$_GODOT_RUN" status
```

If `/godot-run` reports `NEEDS_SETUP` or the target project doesn't have
the godot_pack autoload installed, call out the blocker and ask the user
whether to run `install-autoload.sh` first.

## Three tiers

Same tier model as `/qa`:

| Tier | Covers | Typical runtime |
|---|---|---|
| **Quick** | Critical + high only. One screenshot per major scene. No vision deep-dive. | 30–60 s |
| **Standard** | Critical + high + medium. Scene sweep + vision analysis for top 5 scenes + physics tick probe via get-state. | 3–5 min |
| **Exhaustive** | All severities. Full scene sweep + input simulation + performance probe at various scene loads. | 10–20 min |

The caller picks a tier via arg or AskUserQuestion.

## Workflow

### Phase 1: launch + initial probe

```bash
$RUN launch --project "$PROJECT"
$RUN status                     # sanity check: pid, heartbeat, channel
$RUN get-state                  # scene, node count, viewport, fps
```

If launch fails (no ready marker), report `BLOCKED` and surface the Godot
log tail. Common causes: autoload not registered, main scene parse error,
missing resources.

### Phase 2: discover scenes

Grep the target project for `.tscn` files. Filter out `test/`,
`addons/`, and `.godot/` caches:

```bash
find "$PROJECT" -name '*.tscn' \
  -not -path '*/addons/*' \
  -not -path '*/test/*' \
  -not -path '*/.godot/*' \
  | sort
```

Ask the user which scenes to QA, or default to the top N based on the tier.

### Phase 3: per-scene checklist

For each scene, run this checklist (adapted from `/qa`'s per-page
checklist):

1. **Load check.** `goto`, `wait-frames 30`, `screenshot {scene}_initial`.
   A failed `goto` or a black screenshot indicates load failure (report as
   critical scene-tree-integrity issue).
2. **Get-state probe.** Capture node count, fps, viewport size. Compare
   against project norms — if the horde shooter's HUD scene suddenly has
   2000 nodes, something regressed.
3. **Vision analysis.** Use the Read tool on the screenshot PNG. Describe
   what's visible. Flag anomalies: missing textures (pink/magenta squares),
   black viewport, broken layouts, obvious physics intersections, UI
   clipping.
4. **Interaction probe** (standard/exhaustive tiers only). Click somewhere
   interactive, wait frames, screenshot, compare. If the after-screenshot
   looks identical to the before, the interaction didn't register — flag
   as a UI/UX or input-handling issue.
5. **Console log scan.** Read `$CHANNEL/godot.log`, grep for `ERROR`,
   `WARNING`, `SCRIPT ERROR`, `Script error`, `Condition` (Godot's
   assertion style). Any of those → issue in the relevant category.

### Phase 4: cross-scene concerns

- **Autoload state hygiene.** After visiting several scenes, `get-state`
  and check whether node count grows unboundedly. If it does, autoload
  cleanup is missing.
- **Fps budget.** If any scene reports fps well below 60 (on this
  hardware) under an empty scene, that's a performance smell.
- **Multiplayer / authority.** Out of scope for single-process `/godot-qa`
  runs. Flag the need for a multiplayer-specific QA pass in follow-ups.

### Phase 5: report generation

Fill the template at `{GODOT_PACK_ROOT}/godot-qa/templates/godot-qa-report-template.md`.
Write the report to:

```
~/.godot-pack/projects/{slug}/qa-runs/{YYYY-MM-DD}-godot-qa-{tier}.md
```

Copy the evidence screenshots alongside the report (from
`{channel}/screenshots/` to `{qa-runs}/screenshots/`) so the report is
self-contained when shared.

### Phase 6: cleanup

```bash
$RUN quit
```

## Vision analysis — how to use Read

For each screenshot, use the Read tool with the PNG path. Claude's vision
is built in — no Gemini detour, no Python helper, no extra API key.

Describe:

- **Is the scene rendering correctly?** Check for black / pink / cyan
  (broken-material colors), missing geometry, wrong lighting.
- **Are UI elements positioned sensibly?** No clipping, no overlap, font
  sizes reasonable, text not truncated.
- **Is there anything the user would flag as "wrong"?** Obvious bugs like
  an enemy embedded in a wall, a character floating above the ground, a
  HUD element at 0,0 instead of its intended anchor.
- **Does the scene match the intent declared in the scene file path?**
  `MainMenu.tscn` should look like a main menu, not like a game view.

Classify anything weird against the taxonomy. Cite the screenshot file path
in the report.

## Issue classification decision tree

See `references/godot-issue-taxonomy.md` for the full category list. Quick
triage:

- Null error / freed-object / signal error in log → **scene tree integrity**
- Collision-related, physics-tick overrun, RigidBody weirdness → **physics**
- Missing texture, wrong lighting, Z-order, Forward+ vs Compat → **rendering**
- Missing sound, bus routing, spatialization → **audio**
- Button unresponsive, focus bug, theme mismatch → **ui-ux**
- RPC failure, replication drift, authority bug → **networking / multiplayer**
- Low fps, tick overrun, memory growth → **performance**
- Carries state between scenes, not cleaned up → **autoload state hygiene**

Severity by impact:

- Blocks the main play loop → **critical**
- Blocks a feature → **high**
- Workaround exists → **medium**
- Cosmetic → **low**

**Security flag:** RPC handlers without sender validation are
**always critical** in a multiplayer horde shooter context, even if the
functional behavior currently looks fine.

## Completion status protocol

- **`DONE`** — QA ran, report written, all evidence present, decision
  set to SHIP / HOLD / NEEDS_REVIEW with rationale.
- **`DONE_WITH_CONCERNS`** — report written but something needs a human
  look: non-deterministic issue, ambiguous vision analysis, flaky scene.
- **`BLOCKED`** — Godot failed to launch, autoload not installed, target
  project doesn't parse, or `/godot-run` threw an error we couldn't recover
  from. Report the blocker and skip report generation.
- **`NEEDS_CONTEXT`** — caller didn't say what to QA, and the project has
  too many scenes to sweep without guidance. Ask which scene(s) or use
  AskUserQuestion.

## Telemetry

```bash
_TEL_DUR=$(( $(date +%s) - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"godot-qa","event":"completed","branch":"'$(git branch --show-current 2>/dev/null || echo unknown)'","outcome":"success","duration_s":"'"$_TEL_DUR"'","tier":"quick"}' \
  2>/dev/null || true
```

## Downstream contract

When `/godot-qa` completes, `/ship` looks at the report for:

- `Health score` delta (dropped → flag, stable → OK, improved → celebrate)
- Critical / High counts (both should be zero to ship)
- Fix verification status (were issues re-tested after the fix?)
- Regression tests written or deferred?
- Decision: `SHIP` / `HOLD` / `NEEDS_REVIEW`

The template's "Ship Readiness" table is the machine-parseable handoff to
`/ship`; keep it intact.

## Scope

**In scope for v1:**

- Visual inspection via screenshots and Claude vision
- Godot-specific issue taxonomy with eight categories
- Per-scene checklist with load check, state probe, vision analysis, log scan
- Standard / quick / exhaustive tiers
- Report writing matching `/qa` template shape

**Out of scope for v1 (planned):**

- Fix-then-verify loop (we currently just write the report; user applies
  fixes manually)
- Multiplayer multi-process QA (requires launching N Godot instances)
- GUT test integration (`/godot-test` is the other skill for this)
- Gemini vision via `visual-qa` helper (Claude inline is sufficient)
- Performance profiling via `performance` autoload data
- Build / export validation
