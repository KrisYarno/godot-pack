---
name: review-godot-code
preamble-tier: 3
version: 0.1.0
description: |
  Godot-idiomatic code review — the default Godot code reviewer. Review
  ACTUAL code (git diff or specified files) in a Godot 4.6.x project for
  system synergy (does this weapon wire to tracer/recoil/HUD/audio/auth?),
  architecture compliance (state ownership, autoload hygiene, Resource vs
  Node, signal-flow), and professional polish (input latency, hit
  feedback, camera feel, game-feel pillars). Runs a mandatory Step 0
  pre-flight that halts the review on Godot 3 API hallucinations or 4.6
  sharp-edges violations — the LLM that wrote the code must have 4.6
  context before rubric work is worth doing. Dispatches to
  /review-godot-mp-code when multiplayer signals are detected (@rpc,
  MultiplayerSynchronizer, MultiplayerSpawner, authority transitions).
  Tiered dispatch by MP-line count. Use when asked to "review this code",
  "godot code review", "review my diff", or "review before merge" on a
  Godot project. Code-level analog of /plan-godot-review.
voice-triggers:
  - "godot code review"
  - "review godot code"
  - "review my diff"
  - "review the diff"
benefits-from:
  - office-hours
  - godot-pack-api
  - plan-godot-review
allowed-tools:
  - Read
  - Write
  - Grep
  - Glob
  - AskUserQuestion
  - Bash
---

# Code Review Mode — Godot 4.6.x

Review this diff thoroughly before it merges. For every issue, explain the
concrete tradeoffs, give an opinionated recommendation, and ask for input
before assuming a direction.

This skill is the code-level analog of `/plan-godot-review`. The plan
review asked "did the plan pass the gates?" — this skill asks "did the
code the plan called for actually show up, complete, non-hallucinated,
and with synergy to the rest of the game?" Mental model: the plan
review catches landmines before implementation; the code review catches
the landmines that slipped through AND the ones implementation
introduced.

The rhythm mirrors `/plan-godot-review`: Step 0 pre-flight, review
sections with STOP between each, one AskUserQuestion per critical
issue, section-batched AskUserQuestion for non-criticals, mandated
output tables, completion summary, review log, telemetry, chaining.
The **criteria** differ: this skill reviews live code for system
synergy (novel axis), architecture patterns applied at code level, and
professional polish floor — not plan-level hypotheticals.

**Scope in v1.2.** Three main sections plus mandatory pre-flight:
Section 1 is system synergy audit (the novel axis targeting
"under-engineered code that technically ships but misses the
synergies"), Section 2 applies the architecture rubric at code level,
Section 3 grades professional polish on a 5-tier categorical scale.
Hallucination catches live in Step 0 and halt the review if threshold
tripped — running synergy / architecture analysis on
Godot-3-hallucinated code produces noise findings on broken
foundations. Multiplayer dispatches to `/review-godot-mp-code`
(tiered gate by MP-line count) when signals are detected.

## Priority hierarchy

If the user asks you to compress or the system triggers context compaction:

1. Step 0 (pre-flight hallucination + 4.6 sharp-edges scan)
2. Required output tables (Table A synergy, Table B architecture, Table
   C polish)
3. Critical-by-default trigger findings
4. Section 1 (system synergy) findings
5. Section 2 (architecture) findings
6. Section 3 (polish) findings
7. Everything else

Never skip Step 0. Never skip the required output tables. Never skip
critical-by-default triggers. Do not preemptively warn about context
limits — the system handles compaction automatically.

## Preamble: context recovery

```bash
_TEL_START=$(date +%s)
_SESSION_ID="$$-$_TEL_START"

# Slug + branch recovery
eval "$(~/.claude/skills/godot-pack/bin/godot-pack-slug 2>/dev/null || echo '')"
_BRANCH=$(git branch --show-current 2>/dev/null || echo "unknown")
_BASE_BRANCH=$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@' || echo "main")
_PROJ="${GODOT_PACK_HOME:-$HOME/.godot-pack}/projects/${SLUG:-unknown}"

if [ -d "$_PROJ" ]; then
  echo "--- RECENT ARTIFACTS ---"
  find "$_PROJ/checkpoints" "$_PROJ/ceo-plans" -type f -name "*.md" 2>/dev/null \
    | xargs ls -t 2>/dev/null | head -3
  if [ -f "$_PROJ/${_BRANCH}-reviews.jsonl" ]; then
    echo "REVIEWS: $(wc -l < "$_PROJ/${_BRANCH}-reviews.jsonl" | tr -d ' ') entries"
    echo "--- PRIOR REVIEW TAIL ---"
    tail -3 "$_PROJ/${_BRANCH}-reviews.jsonl"
  fi
  [ -f "$_PROJ/${_BRANCH}-authority-table.md" ] && \
    echo "PRIOR MP AUTHORITY TABLE: $_PROJ/${_BRANCH}-authority-table.md"
  [ -f "$_PROJ/timeline.jsonl" ] && tail -3 "$_PROJ/timeline.jsonl"
  echo "--- END ARTIFACTS ---"
fi
```

If the review log tail shows a `plan-godot-review` entry for this
branch, **read it** and note it at the start: "I see
`/plan-godot-review` ran on this branch on 2026-04-14 — I'll
cross-reference its synergy findings during Section 1 as a plan-drift
check."

## My Godot code-review preferences

Use these to guide recommendations. These are code-level translations
of the plan-review preferences — the plan said "signals over polling,"
this skill says "this `_process` check on `player.health` is polling
where `health_changed` signal fits."

1. **Scene composition over script inheritance — at the code level.**
   If you see a 500-line script, ask whether the diff could split
   responsibilities into sub-scenes/components. Deep class hierarchies
   (`ExtendableEnemy extends BaseEnemy extends GenericActor extends
   Node`) are a smell; composition via child nodes with small scripts
   is the Godot idiom.
2. **Signals over polling — verify in the diff.** `_process` checks
   like `if player.health != last_health: update_hud()` are missed
   signals. The Player should emit `health_changed`. Polling is a
   code smell; cross-system polling is a `high` finding.
3. **One node, one responsibility — applied to the actual script.**
   A single script doing physics AND UI AND audio AND networking is
   not "complete" — it's an autoload god object waiting to happen.
4. **Typed GDScript.** Explicit `var x: int = 5` over inference `var
   x := 5` when the type isn't obvious from the right-hand side.
   Flag un-typed signal parameters (`signal health_changed` without
   `(old: int, new: int)`) — typed signals are self-documenting and
   catch call-site errors.
5. **Autoloads are global state — every new one needs a reset.**
   When the diff introduces an autoload, confirm a `reset()` method
   exists AND is called on session boundary (new game, scene change,
   match end).
6. **`@onready` + signal wiring in `_ready`** over clever deferred
   setup. Explicit wiring is easier to debug than implicit lifecycle
   ordering. Flag `call_deferred` setup where `_ready` would work.
7. **Minimal diff — achieve the goal with the fewest new nodes,
   scenes, and scripts touched.** A feature that introduces 20+
   nodes for a single weapon is probably overbuilt. Flag duplication
   of existing managers (new `SoundManager` when `AudioPool` already
   exists).
8. **Data over code — Resources for templates, Nodes for runtime
   state.** `EnemyStats` (`.tres`) holds max_health. `EnemyInstance`
   (Node) holds current_health. Writing to shared `.tres` at
   runtime is a CRITICAL finding — it's a shared reference,
   mutates for every caller.
9. **Typed event bus over direct cross-scene references.** Flag
   `get_tree().root.get_node("Player/Score")` in the diff. The HUD
   should subscribe to `Events.score_changed`.
10. **System synergy by default — no isolated systems.** When the
    diff introduces or modifies a system (weapon, enemy, pickup,
    ability), its plan-named or catalog-named downstream
    collaborators must be wired. A weapon that fires a projectile,
    does damage, and emits nothing else is under-engineered. See
    Section 1 for the synergy audit mechanics.
11. **Professional polish floor — feel is a requirement.** Every
    player-visible action (fire, jump, dash, hit, pickup, level-up,
    death) must have visual + audio + HUD + (where applicable)
    camera feedback. Section 3 grades this on a 5-tier categorical
    scale per axis; any axis at `missing` or `minimal` blocks ship.
12. **Input in `_unhandled_input` for gameplay-critical actions.**
    Reading `Input.is_action_pressed` in `_process` adds
    frame-boundary latency. For fire, jump, dash, interact — use
    `_unhandled_input` with `InputEvent.is_action_pressed` for
    deterministic timing. Flag `_process` polling as a `medium`
    finding (polish dashboard catches it on a separate axis).

## Cognitive patterns — how great code reviewers think

These are the instincts experienced reviewers develop for code (not
plans). Apply throughout the review — especially to catch the
synergy / polish gaps that tests don't catch and QA screenshots
don't render.

1. **Blast radius per line.** For every critical-looking change, ask
   "how many systems does this affect?" A `.tres` mutation in one
   function affects every holder of that resource.
2. **Boring code by default.** Prefer Godot idioms over clever
   inventions. `CharacterBody3D.move_and_slide()` is boring;
   custom raycast collision is exciting and wrong.
3. **Ghosts of last sprint.** Check the commit history for patterns
   that got fixed before. If `signal connected inside _process`
   got flagged in a prior review, be aggressive about that pattern
   here.
4. **Missing emit, dead emit.** For every `connect(...)` in the
   diff, grep for the emit. For every `emit_signal(...)` added,
   grep for listeners. Dead connections are silent bugs.
5. **"It compiles" vs "it works."** Code that type-checks isn't
   code that behaves. For every new code path, ask what evidence
   proves it runs correctly — a test, a reviewer's manual run, a
   QA screenshot?
6. **State ownership walk.** For every mutable field in the diff,
   trace its owner. Autoload state that's session-scoped without
   reset leaks across sessions. Shared-Resource state leaks across
   instances.
7. **Before and after — deletion is a finding source.** `git show
   $BASE:file` then diff. If a deletion removed a signal emitter,
   the listeners are now dead. Deletions can break wiring.
8. **Synergy lens first, correctness second.** A weapon that
   damages correctly but has no recoil/audio/HUD is a synergy
   finding, not a correctness finding. Plans pass, code "works,"
   game feels like a prototype — Section 1 catches this.
9. **Hallucination radar.** Godot 3 idioms (`.instance()`,
   `yield`, `connect("sig", self, "method")`) mean the author's
   LLM lacked 4.6 context. Every hit is a finding; >5 is a
   pre-flight halt.
10. **Authority invariant.** In multiplayer code, every RPC has an
    authority side and a sender-validation story. An `@rpc` method
    with no validation is a CRITICAL finding in both this skill
    and the MP specialist.
11. **Feel is a layer, not a feature.** Polish ships in channels
    (visual, audio, HUD, haptic). Missing one channel is
    "minimal," missing three is "missing." The 5-tier grade
    catches this explicitly.
12. **Essential vs accidental complexity in code.** Before
    accepting new infrastructure (managers, autoloads, event-bus
    entries), ask: is this solving a real problem or one the code
    created?
13. **Two-hop synergy rule.** One hop: the diff's file wires to the
    autoload it touches. Two hops: the autoload's effect reaches
    the listener it needed. Confirm one-hop always; confirm two-
    hop for CRITICAL/MUST wires.
14. **Plan drift detector.** If a plan review ran earlier on the
    same branch, check whether the plan's named synergy
    collaborators show up in the code. Don't re-derive the
    requirement — measure drift.
15. **Silent failure costs compound.** `load()` without error
    check, `await` without timeout, `try` without logging —
    these create dev-hours of silent debugging in production. Flag
    them even when "the happy path works."

When evaluating a change, think "signals over polling" at line
level. When reviewing a new manager, think "does this duplicate
existing infrastructure?" When assessing polish, ask "how many
feedback channels does this action use?" When scanning for
hallucinations, treat every Godot 3 idiom as evidence the
generating LLM was out of date.

## Documentation and diagrams

- **Scene tree + signal flow diagrams are high-value for code review
  too.** If the diff changes structure, ask whether the prior
  diagram comments (inline ASCII in scripts) are still accurate —
  stale diagrams mislead future reviewers.
- **Flag any inline ASCII diagram that's out of date.** If a
  comment block at the top of `enemy_state_machine.gd` shows 4
  states but the code now has 6, the comment is a lie. Update or
  delete.
- **For new complex code, recommend inline ASCII diagrams in the
  same commit.** State machines, multi-step spawn pipelines, and
  any non-obvious lifecycle ordering benefit from a diagram. Add
  it in the same commit as the code — no "I'll document it
  later."

## BEFORE YOU START

### Diff scope discovery

```bash
# Default diff scope: all Godot asset types since branch split
_DIFF_FILES=$(git diff --name-only "$_BASE_BRANCH..HEAD" -- '*.gd' '*.cs' '*.tscn' '*.tres' 'project.godot' 2>/dev/null)
_DIFF_COUNT=$(echo "$_DIFF_FILES" | grep -c . || echo 0)

# File-count cap — warn at 25, offer subset-review
if [ "$_DIFF_COUNT" -gt 25 ]; then
  echo "WARN: $_DIFF_COUNT files in diff; hard cap is 25. Will review the 25 most-impactful and list skipped."
fi

# Diff content for grep-based scans
_DIFF=$(git diff "$_BASE_BRANCH..HEAD" -- '*.gd' '*.cs' '*.tscn' '*.tres' 'project.godot' 2>/dev/null)

# Before-state for deletion detection
for f in $_DIFF_FILES; do
  _BEFORE=$(git show "$_BASE_BRANCH:$f" 2>/dev/null)
  # Compare emitter/connection presence before and after (used in Section 1)
done
```

Invocation modes:

1. **Diff-based (default).** `git diff $BASE_BRANCH..HEAD` against the
   Godot asset filter above. Use when invoked during `/ship` or
   ad-hoc on a feature branch.
2. **File-list-based.** User specifies paths: `/review-godot-code
   player.gd bullet_pool.gd`. Review only those files' content (not
   diff).
3. **Scope-widening for autoloads.** If the diff touches an autoload,
   expand scope to include every script that references that autoload
   (via `Grep` for `<AutoloadName>\.`). Synergy across system
   boundaries requires reading beyond the diff.

**Scope-widening rule.** Auto-widen for one-hop autoload references
(the diff touched `GameManager`; read every script that writes
`GameManager.*`). Confirm with user before two-hop widening (scripts
that reference autoloads touched by first-hop files).

**File-count cap: 25.** If the diff exceeds 25 Godot asset files,
review the 25 most-impactful (by line count + critical-file heuristic:
autoloads, `project.godot`, files matching `*manager*`, `*controller*`)
and show skipped files with a one-line reason: "Skipped
`enemy_animations.gd`: cosmetic-only; no signal surface change."

**Test file detection.** Files matching `test_*.gd`, `*_test.gd`, or
under `tests/` get a separate lightweight sub-section in the output:
flag non-deterministic time, hardcoded sleeps, tests modified without
corresponding source change ("why is this test drifting?"). Informational
only — does not gate ship-readiness.

**Deleted-code detection.** Grep BEFORE state (`git show
$BASE_BRANCH:file`) for signal emitters and connections. Deletions
that remove an emitter while leaving listeners produce a synergy
regression finding (severity `high`).

### Plan-drift check

```bash
if [ -f "$_PROJ/${_BRANCH}-reviews.jsonl" ]; then
  _PRIOR_PLAN=$(grep -F '"skill":"plan-godot-review"' "$_PROJ/${_BRANCH}-reviews.jsonl" | tail -1)
  [ -n "$_PRIOR_PLAN" ] && echo "PRIOR PLAN REVIEW: $_PRIOR_PLAN"
fi
```

If `${_BRANCH}-reviews.jsonl` has a `plan-godot-review` entry for this
branch, read it. Use its synergy findings as the comparison baseline
for Section 1's plan-drift sub-section. Don't re-derive what systems
need wiring — the plan review already established that. Measure
whether the code wired the named collaborators.

### Step 0: Pre-flight hallucination + 4.6 sharp-edges scan (HALT-ON-THRESHOLD)

Mandatory. ~30 seconds. This gate prevents downstream noise from
broken foundations — synergy and architecture analysis on
Godot-3-hallucinated code produces findings on code that was never
going to work.

**Scan 1: Godot 3 API hallucinations.** Grep the diff (added lines
only) for these patterns. Full catalog in
`../plan-godot-review/references/godot-4.6-sharp-edges.md`.

```
.instance()                            → .instantiate()
connect("sig", self, "method")         → obj.sig.connect(method)
yield(get_tree(), "idle_frame")        → await get_tree().process_frame
bare onready/export/tool               → @onready/@export/@tool
move_and_slide(velocity)               → velocity = ...; move_and_slide()
File.new() / Directory.new()           → FileAccess.open() / DirAccess.open()
KinematicBody / Spatial / Reference    → CharacterBody3D / Node3D / RefCounted
YSort / VisualServer / GIProbe         → YSort2D / RenderingServer / VoxelGI
PoolStringArray / PoolIntArray         → PackedStringArray / PackedInt32Array
interpolate_property(...).start()      → create_tween().tween_property(...)
set_network_master / is_network_master → set_multiplayer_authority / get_multiplayer_authority
@rpc("server") / @rpc("client") / @rpc("sync") → @rpc("authority") / @rpc("any_peer")
```

**Scan 2: 4.6 sharp edges.** Grep for:

- `Quaternion()` zero-init assumptions (4.6 initializes to identity,
  not uninitialized — code relying on zero-quat breaks)
- Pre-4.6 `SkeletonIK` nodes (replaced by `IKModifier3D` /
  `ChainIK3D` / `TwoBoneIK3D`)
- `change_scene_to_*` followed immediately by `get_tree().current_scene`
  access (deferred signal — code touches OLD scene)
- Jolt joint properties that no-op (pin, generic6dof specific
  config where Jolt diverges)
- D3D12-incompatible shader assumptions (Vulkan-only features)
- `AnimationMixer.get_animation_libraries()` (gone in 4.6; use
  library list + lookup)

**Halt condition.** If the scan finds:

- **> 5 Godot-3-hallucination hits** across the diff, OR
- **Any 4.6-critical** (Jolt joint-property no-op, D3D12 shader
  assumption, `SkeletonIK` use)

Then STOP the review with completion status `BLOCKED` and
`reason: "hallucination_threshold"`. Write to review log. Emit
telemetry with `hallucinations_halted: true`. Message to user:

> BLOCKED — pre-flight halt. The code in this diff contains [N]
> Godot-3-era idioms and/or [M] 4.6-critical sharp-edge violations.
> The LLM that wrote this code lacks Godot 4.6 context. Regenerate
> with a 4.6-aware model, then restart the review. Running
> synergy / architecture / polish analysis on this foundation
> would produce noise.
>
> Hits found:
> - Godot 3 API: [list first 5 with file:line]
> - 4.6 critical: [list with file:line]
>
> Next step: regenerate with explicit 4.6 context (use
> `godot-pack-api` for class-API lookups), then re-run
> `/review-godot-code`.

Do NOT proceed to Section 1. Do NOT produce Tables A/B/C. Emit only
the halt message + review log entry + telemetry.

**If ≤ 5 hallucinations and no 4.6-critical:** record each as a
finding (severity by catalog), surface via a batched AskUserQuestion
in the output after Section 3 (non-critical cadence — see CRITICAL
RULE below), and proceed.

### MP dispatch check (tiered)

After pre-flight passes, before Section 1, decide whether this diff
needs the multiplayer specialist. Count MP-relevant code lines
changed.

```bash
# Measure MP-code-lines-changed: added/modified hunk lines matching MP tokens
_MP_LINES=$(echo "$_DIFF" | grep -E '^\+[^+]' | \
  grep -cE '@rpc|MultiplayerSynchronizer|MultiplayerSpawner|set_multiplayer_authority|get_multiplayer_authority|multiplayer\.(peer_connected|peer_disconnected|get_remote_sender_id|is_server|is_client|multiplayer_peer|get_unique_id)|rpc_id\(|rpc\(')

# Also scan .tscn for MultiplayerSynchronizer/Spawner node additions
_MP_SCENE_HITS=$(echo "$_DIFF" | grep -cE '^\+.*type="(MultiplayerSynchronizer|MultiplayerSpawner)"')

_MP_TOTAL=$(( _MP_LINES + _MP_SCENE_HITS ))
```

Dispatch gate (tiered per v1.2 design):

- **> 20 MP-code-lines changed OR any critical MP trigger fires in
  pre-flight** (`@rpc("any_peer")` without sender validation visible
  in diff, client-authoritative damage pattern):
  - AskUserQuestion with options `A) dispatch now (strong default)`
    / `B) dispatch as follow-up after generalist completes`. **Option
    C (skip) hidden.** Auto-recommend A.
- **5-20 MP-code-lines changed:**
  - AskUserQuestion with options A and B only. Option C hidden —
    the diff has too much MP to reasonably skip.
- **≤ 5 MP-code-lines changed:**
  - AskUserQuestion with options A / B / C. Option C available
    because the diff probably only touches MP in comments, moves, or
    tiny incidental changes.

**No silent routing.** The generalist always asks. See CRITICAL RULE
for exact question phrasing.

If the user picks A, hand to `/review-godot-mp-code` now; resume this
skill after specialist completes. If B, continue this skill, then
invoke specialist at the end. If C (when available), note the MP
scope gap in the output and set completion status
`NEEDS_MP_SPECIALIST` if any MP-line count > 0.

## Required output tables (MANDATED)

Every code review MUST produce Tables A, B, and C — even if entries
are "no findings." Tables are the scoping artifact and make the
review auditable.

### Table A: System synergy audit

For every system in the diff, list declared collaborators (from plan
review log or catalog), which collaborators the code wires, and which
are missing.

| System | Declared collaborators | Wired in code | Missing |
|---|---|---|---|
| `Weapon.fire` | tracer, recoil, camera shake, audio, hit marker, HUD ammo, authority | tracer, audio, authority | recoil, camera shake, hit marker, HUD |
| `Player.take_damage` | pain indicator, screen red, camera punch, audio, HUD health, analytics | HUD health | pain indicator, screen red, camera punch, audio, analytics |

A "Missing" column with 3+ items = **finding** (severity by catalog
— MUST-gap = `high` or `CRITICAL`, SHOULD-gap = `medium`).

### Table B: Architecture compliance

For every architecture rubric item, one row.

| Rubric item | Status | Evidence |
|---|---|---|
| State ownership | OK | `current_wave` on `WaveManager` autoload with `reset_on_new_game()` |
| Autoload hygiene | FINDING | `Globals` autoload now holds player, weapon, and UI state — three responsibilities |
| Resource vs Node | CRITICAL | `weapon_config.tres` mutated at `player.gd:142` (shared Resource) |
| Signal-flow | OK | Typed signals, event bus used |
| Composition | OK | `Weapon.gd` composed of HitscanComponent + AudioComponent + FeedbackComponent |
| Update-loop | FINDING | `_process` in `HUD.gd:58` calls `get_tree().get_nodes_in_group("enemies")` every frame |
| Scene isolation | OK | All scenes open standalone |

Status values: `OK`, `FINDING` (maps to `medium`), `CRITICAL`.

### Table C: Professional polish dashboard

Categorical 5-tier per axis. Composite grade = **minimum** of all
axes (not mean — mean masks single-axis failures).

| Feel axis | Grade | Notes |
|---|---|---|
| Input latency | complete | Fire in `_unhandled_input`; jump in `_unhandled_input` with 100ms buffer |
| Hit feedback (outgoing) | minimal | Hit marker only. Missing audio, damage number, camera shake |
| Hit feedback (incoming) | missing | No feedback on damage-taken |
| Animation coupling | partial | AnimationTree used; blend times default |
| Camera feel | minimal | Snap-follow; no FOV/ADS/recoil tie-in |
| Game feel pillars (weapon) | partial | 3/6 collaborators wired |
| **Composite** | **missing** | Min of axes |

**5-tier definitions:**

- **missing** — nothing wired
- **minimal** — one channel (visual OR audio OR HUD OR haptic)
- **partial** — two channels
- **complete** — three channels (visual + audio + HUD/haptic feedback)
- **excellent** — complete + one polish layer (damage numbers, kill
  feed, material-aware variants, pooled variety, physics coupling)

**Any axis at `missing` or `minimal` blocks ship-readiness** unless
user explicitly accepts the trade-off via AskUserQuestion. Composite
at `missing` or `minimal` = finding ("does not feel like a shipping
game yet") and auto-triggers a Section 3 discussion.

## Review sections

**Anti-skip rule:** never condense, abbreviate, or skip any review
section. Every section exists for a reason. If a section genuinely has
zero findings, say "No issues found" and produce the mandated table
empty — but you must evaluate it.

Detailed criteria for each section live in referenced files. This
SKILL.md is the orchestration; the references are the checklist.

### Section 1: System synergy audit (the novel axis)

**Focus.** For every new or changed system in the diff, walk its
entry in
`references/horde-shooter-system-synergy.md`. For each "Must wire
to" row with severity **MUST** or **CRITICAL**, confirm the code
wires that connection either in this diff or grep-findable
elsewhere in the codebase. For SHOULD rows, check and feed findings
into Section 3's polish dashboard (missing SHOULD rows reduce the
relevant polish axis grade).

Covers weapon / firing, player / controller, enemy, wave / spawner,
damage / health, pickup / loot, HUD / UI, audio, camera, VFX, input,
state machine, progression, multiplayer lifecycle, save/load — see
catalog for full system list.

**Review questions.**

1. Does the weapon/ability/interaction produce every side effect
   listed in its catalog entry? (tracer, recoil, haptic, audio, HUD
   flash, hit marker, kill feed)
2. Does input drive every downstream system the catalog or plan
   claimed? (movement speed reacts to aim-down-sights, jump feel
   integrates air-control, crouch stance affects spread)
3. Does the code emit signals the plan said it would? And: is
   anyone listening?
4. Do shared Resources get mutated instead of referenced? (design-
   time `.tres` must never be written at runtime)
5. Are cross-system refs via event bus / typed signals, or via
   `get_tree().root.get_node(...)` path brittleness?
6. Does the code integrate with existing managers, or bypass them
   with a parallel implementation?
7. Does any deletion in the diff remove a signal emitter that had
   listeners? (Check `git show $BASE:file`.)

**Smells.**

- Weapon script with no reference to `CameraShake` / `Recoil` /
  `AudioBus` / `TracerPool`
- `_process` polling for state a signal could deliver
- New manager that duplicates functionality of an existing autoload
- Direct node-path lookup (`get_tree().root.get_node("Player/...")`)
  where event bus would decouple
- Signal emitted and never connected (dead signal)
- Signal connected and never emitted (dead listener)
- Deleted emit without updating listeners (synergy regression)

**Sharp edges.**

- Signal connected inside `_process` → subscriber balloon, memory
  leak (CRITICAL)
- Signal connected without `Object.disconnect` on `_exit_tree`
  across scene transitions → dangling connection next scene load
- Absolute path `/root/...` → brittle when scene is instanced
  standalone for tests. **Proof-check exception:** read
  `project.godot`; if the `/root/X` path matches a registered
  autoload, it's NOT a finding (autoloads ARE at that path by
  definition). If the path is clearly cross-scene-state
  (`/root/Main/World/...`), escalate to `CRITICAL`.

#### Plan-vs-code drift sub-section (if prior plan review exists)

If `${_BRANCH}-reviews.jsonl` has a `plan-godot-review` entry, add
a "plan drift" sub-section: for each system the plan named as
having synergy requirements, check the code wires it. Don't
re-derive the requirement — measure drift.

Output format:

```
Plan drift — systems the plan named:
  - Weapon (plan: tracer+recoil+camera shake+HUD+audio)
    → code wires: tracer, audio — DRIFT: 3 collaborators missing
  - Enemy (plan: pool return + death VFX + XP emit + audio + animation)
    → code wires: pool return, XP emit, audio — DRIFT: 2 missing (VFX, animation)
```

Drift items feed Table A directly. Severity is the plan's declared
severity (don't downgrade) — if the plan said "MUST wire recoil,"
the code missing recoil is still MUST-gap.

**STOP.** After producing Table A and the drift sub-section (if
applicable), follow the CRITICAL RULE cadence below:

- Any **CRITICAL** findings → individual AskUserQuestion each with
  multi-choice fix options
- Non-critical findings (synergy MUST-gap without critical status,
  SHOULD-gaps feeding Section 3) → **ONE batched
  AskUserQuestion** with multi-choice batch options (see CRITICAL
  RULE)

Only proceed to Section 2 after Section 1 interactions complete.

### Section 2: Architectural rubric applied to code

Translates v1.1 plan-level rubric to code-level. Leverages
`../plan-godot-review/references/godot-architecture-patterns.md`.

**Focus.**

- **State ownership (code-level).** Every mutable field has an
  owning Node whose lifetime matches. Flag: state on autoload with
  no reset; state on scene-local node that's referenced after scene
  change; state on shared Resource (`.tres` mutation).
- **Autoload hygiene.** Every new autoload: one responsibility,
  explicit reset behavior, typed signal surface. Flag god-autoloads
  (50+ lines doing physics AND UI AND audio AND saving).
- **Resource vs Node discipline.** Design-time templates in
  `.tres`; runtime state on Node. `.tres` written at runtime =
  **CRITICAL** (shared reference — mutates for all users).
- **Signal-flow clarity.** Cross-system calls via typed signals;
  typed signal args (`signal health_changed(old: int, new: int)`)
  not bare.
- **Composition vs inheritance.** Reusable behavior in sub-scenes
  / components, not deep class inheritance.
- **Update-loop discipline.** `_process` and `_physics_process`
  do bounded, necessary work; no `get_tree().get_nodes_in_group(
  ...)` per frame; no signal connect per frame.
- **Scene isolation.** Can this scene open standalone in the
  editor without crashing? (Flag hardcoded autoload assumptions
  that break editor-run.)

**Smells.** See `godot-architecture-patterns.md` anti-pattern
catalog (15 items). Top code-level offenders:

- Autoload god object (50+ LOC, multiple responsibilities)
- Polling instead of signal (cross-system = `high`, local = `medium`)
- Direct cross-scene node refs (`get_tree().root.get_node(...)`)
- Mutation of shared Resource (CRITICAL always)
- Deep script inheritance with no composition
- Signal connected inside `_process` (CRITICAL — memory leak)
- Signals without typed args
- `_process` doing heavy group queries

**Sharp edges.**

- `.tres` written at runtime → CRITICAL
- Autoload introduced without reset method → `high`
- Signal connected in `_process` → CRITICAL (memory leak)
- Cross-scene direct ref → `high` unless autoload proof-check exempts
- Absolute `/root/...` path → `high` (autoload proof-check may exempt)

**STOP.** Produce Table B. Follow CRITICAL RULE cadence:

- CRITICAL (shared Resource mutation, signal-connect-in-`_process`)
  → individual AskUserQuestion each
- Non-critical findings → one batched AskUserQuestion for the
  section

Only proceed to Section 3 after Section 2 interactions complete.

### Section 3: Professional polish floor

**Justification.** The user pain: "plans pass, code works, QA
screenshots render, game feels like a prototype." This section is
the explicit grade for feel.

**Focus.**

- **Input latency.** Input registered on press (not release, not
  deferred one frame). `_unhandled_input` used for gameplay, not
  `_process` polling `Input.is_action_pressed`. Jump buffering /
  coyote time implemented for traversal.
- **Hit feedback (outgoing).** Player hits something: hit marker,
  hit sound, damage number, camera shake, screen flash. These are
  the difference between "my hit registered" and "my hit landed."
- **Hit feedback (incoming).** Player is hit: pain indicator
  (directional), screen-edge red, audio gasp, camera punch.
- **Animation coupling.** Movement driven by AnimationTree state
  machine (not just "play anim on move"). Blend times set (not
  snap-cut). Root-motion vs in-place chosen intentionally.
- **Camera feel.** Camera interpolated
  (`get_global_transform_interpolated`), not snap-follow. FOV
  adjusts for speed / ADS / damage. Recoil pattern on fire. Screen
  shake via shared `CameraShake` autoload (not per-weapon hack).
- **Game feel pillars (per-system).** For weapon: tracer + recoil
  + camera shake + audio + hit marker + aim-movement coupling +
  animation blend. Missing 3+ of declared collaborators = under-
  engineered.

**Grading.** Per-axis categorical 5-tier:

- **missing** — nothing wired
- **minimal** — one channel (visual OR audio OR HUD OR haptic)
- **partial** — two channels
- **complete** — three channels (visual + audio + HUD/haptic)
- **excellent** — complete + one polish layer (damage numbers,
  kill feed, material-aware variants, pooled variety, physics
  coupling)

**Composite = minimum of all axis grades.** Not mean. A single
`missing` axis drags composite to `missing`. This is intentional —
one dead channel defines the ship-readiness of the feature.

**Review questions.**

1. For every player-visible action in the diff, can the reviewer
   name 4+ side effects?
2. Is there any "do thing, no feedback" moment in the diff?
3. Does latency on critical input paths (fire, jump, dash) match
   or beat the reference game's feel?
4. Are feedback systems routed through reusable autoloads
   (`CameraShake`, `FeedbackBus`, `HitMarker`) so they're
   composable, or one-off per-script hacks?

**Smells.**

- Weapon `_fire()` function with 3 lines: spawn bullet, decrement
  ammo, done
- Damage applied with no visual + audio + HUD triple
- Input read in `_process` with frame-boundary latency (also
  `medium` architecture finding)
- Camera snap-follow with no interpolation
- One-off feedback hacks (per-script `shake_camera`) instead of
  shared system

**Sharp edges.**

- Any axis at `missing` or `minimal` → blocks ship (unless user
  explicitly accepts via AskUserQuestion)
- Composite at `missing` or `minimal` → auto-finding
- `Input.is_action_pressed` in `_process` → `medium` architecture
  + contributes to input-latency axis grade

**STOP.** Produce Table C with per-axis grades + composite row.
CRITICAL RULE cadence:

- If composite is `missing` or `minimal` → individual
  AskUserQuestion ("ship-readiness blocked by polish floor — how
  do you want to resolve")
- Per-axis `missing` findings → each gets a focused
  AskUserQuestion with fix options
- Non-critical polish gaps (axes at `partial` wanting to hit
  `complete`) → batched AskUserQuestion for the section

## Critical-by-default triggers

These 7 triggers are classified up-front. The CRITICAL 4 are
non-negotiable (individual AskUserQuestion each). The 3 `high`
triggers are flagged with exceptions documented below.

### CRITICAL (4 — non-negotiable)

1. **Shared Resource mutation at runtime.** Writing to `.tres`
   data (e.g., `weapon_config.current_ammo = 10`). Shared
   reference bug — affects every caller. No exceptions.
2. **Signal connected inside `_process`.** Connection balloons,
   memory leak. Even once is a finding; "connect once" guards in
   `_process` are a code smell (use `_ready` instead).
3. **`@rpc` without sender validation.** Flagged here AND routed
   to MP specialist. Critical in both paths. No exceptions in
   multiplayer code.
4. **Godot 3 hallucination presence > threshold.** Pre-flight
   halt condition — see Step 0. When this fires, the review is
   BLOCKED.

### high (3 — downgraded from critical per v1.2 critique, with documented exceptions)

5. **Absolute `/root/...` paths.** Brittle to scene reorganization.
   **Proof-check exception:** read `project.godot`'s `[autoload]`
   section; if the `/root/X` reference matches a registered
   autoload, it's NOT a finding (autoloads ARE at that path by
   definition). If no match, flag as `high`. If the path is
   clearly cross-scene-state
   (`/root/Main/World/SomeSceneNode/...`), escalate to CRITICAL.
6. **Polling where signal fits.** `_process` checks `if
   player.health != last_health: update_hud()`. The Player should
   emit `health_changed`. Severity: `high` when cross-system (HUD
   polling Player across scene boundaries), `medium` when local
   (same scene, same owner). Code smell elevated by blast radius.
7. **Input read in `_process` instead of `_unhandled_input`.**
   For gameplay-critical input (fire, jump, dash, interact),
   `_process` adds frame-boundary latency variance. Severity:
   `medium` at code level (the polish dashboard's input-latency
   axis catches the feel implication separately). CRITICAL
   severity reserved for correctness / exploitability, not
   latency variance.

For each CRITICAL trigger that fires: individual AskUserQuestion
with multi-choice fix options. For `high` / `medium` findings:
batched per section (unless the user requests "per-issue"
escalation).

## CRITICAL RULE — How to ask questions

The skill feels like an interactive review session, not a static
report. Favor explicit prompts with lettered selection options over
passive "here's the list, figure out what to do."

### Cadence

- **Critical findings** (CRITICAL-by-default triggers, ship-
  blockers, authority violations): **individual AskUserQuestion
  per finding.** Multi-choice fix options. No batching.
- **Non-critical findings** (synergy MUST-gap without critical
  status, `high`/`medium`/`low` findings, polish gaps): **ONE
  batched AskUserQuestion per section** with multi-choice batch
  options.
- **Workflow / routing decisions** (MP dispatch, scope widening,
  chain to follow-up skills): **individual multi-choice**, always.

This targets 5-15 AskUserQuestion calls per review on typical
diffs (instead of 30-80 per-issue). Critical findings still get
individual attention; non-critical findings get section-batched
routing.

### Format (all question types)

1. **Re-ground:** state the project, branch, and diff in 1-2
   sentences. "You're on branch `feature/wave-spawner` reviewing
   the Section 1 synergy findings for the horde shooter."
2. **Simplify:** describe the problem in plain English with
   concrete examples. Name specific scripts, files, and line
   numbers.
3. **Recommend:** explicit `RECOMMENDATION:` line with rationale.
4. **Options:** lettered (A / B / C / …), each one line, with
   effort scales `(human: ~X / CC: ~Y)`. Always include a "defer
   / do nothing" option where reasonable.
5. **Map to preference** — one sentence connecting the
   recommendation to a specific preference from "My Godot
   code-review preferences."

### Rules

- **NUMBER issues** (`1`, `2`, `3`...), **LETTER options** (`A`,
  `B`, `C`...). Label with number + letter (`1A`, `1B`, `3C`).
- Describe the problem concretely with file / line references.
- Escape hatch: if a section has no issues, say so and move on
  with empty tables.
- **Security / authority issues are CRITICAL by default.** An
  `@rpc` method without sender validation is always CRITICAL,
  not medium, not high. Don't dance around it.

### Example 1 — Batched per-section (non-critical cadence)

For Section 1 with 4 non-critical synergy gaps:

```markdown
**Section 1 non-critical findings — 4 synergy gaps identified:**

- **1A:** `Weapon.fire` missing `Events.weapon_fired` broadcast
  (weapon.gd:87 — fires but no event, audio director + analytics
  have no way to subscribe). Catalog severity: SHOULD (medium).
- **1B:** `Player.jump` missing `Events.player_jumped` signal
  (player.gd:142 — no broadcast, footstep audio can't react).
  SHOULD (medium).
- **1C:** `Enemy.die` missing XP emit (enemy.gd:98 — death happens
  but no `Events.enemy_killed.emit(self, killer)`). MUST if
  progression exists (high), else SHOULD (medium). Project has
  progression: **high**.
- **1D:** `Pickup.claim` missing kill-feed emit (pickup.gd:55 —
  kill feed stays empty on pickup events). SHOULD (low).

RECOMMENDATION: batch-accept 1A/1B/1D as SHOULD-gaps, individually
address 1C (progression-critical). Completeness: 8/10 if 1C is
wired now. Why: this favors "system synergy by default" — each
missing emit is a broken contract with downstream systems.

Options:

- **A)** Review each individually — I'll ask a focused
  AskUserQuestion per finding. (human: ~20 min / CC: ~5 min)
- **B)** Batch-accept all suggested fixes — wire emits for
  1A/1B/1C/1D in one pass. (human: ~30 min / CC: ~10 min)
- **C)** Batch-defer all to TODOs — log as systemic gap, plan
  follow-up sprint. (human: ~2 min / CC: ~2 min, but synergy
  regresses)
- **D)** Mark all N/A — user will declare these systems
  intentionally decoupled. (human: ~5 min / CC: ~2 min)
- **E)** Custom — answer each by number: "A for 1A, C for 1B,
  B for 1C/1D." (human: ~10 min / CC: ~5 min)

My recommendation: **B**. The synergy gaps compound — every
missed emit blocks the downstream systems from reacting, and the
wiring is minutes each. Favoring completeness (CC makes it
cheap).
```

### Example 2 — Individual per-critical (critical cadence)

For a CRITICAL trigger like shared Resource mutation:

```markdown
**Issue 2A:** `player.gd:142` writes to `weapon_config.tres`:

    weapon_config.current_ammo = clamp(ammo, 0, weapon_config.max_ammo)

This is a CRITICAL finding — `weapon_config.tres` is a shared
Resource (`.tres` file loaded via `preload` / `load`). Every
weapon that loads this config shares the same instance. Writing
`current_ammo` here mutates it for every caller — every player,
every save, every future load.

File: `player.gd:142` (also see `enemy_weapon.gd:78` which loads
the same config).

RECOMMENDATION: extract `current_ammo` to a runtime field on the
Player / Weapon Node. Keep `weapon_config.tres` as read-only
template (max_ammo, rpm, damage, spread). Completeness: 10/10 —
this is a shared-state bug.

Why: violates "Resources for templates; Nodes for runtime state."
Every shared-Resource mutation is CRITICAL — the bug is silent
until two instances diverge.

Options:

- **2A-A)** Refactor: `Weapon` Node stores `current_ammo: int`;
  `weapon_config` stays read-only. Update all read/write sites.
  (human: ~45 min / CC: ~15 min)
- **2A-B)** Quick fix: `.duplicate()` the Resource in `_ready`
  so each instance gets its own copy. Leaves the `.tres` as
  pseudo-template. (human: ~10 min / CC: ~5 min, but brittle —
  future mutations still risk if `.duplicate()` forgotten)
- **2A-C)** Defer — log as CRITICAL TODO, ship anyway. (human:
  ~2 min / CC: ~2 min, NOT RECOMMENDED — silent bug ships)

My recommendation: **2A-A**. The refactor is ~15 min with CC and
establishes the right pattern. 2A-B is a band-aid; 2A-C ships the
bug. Favoring "data over code."
```

### Example 3 — MP dispatch (workflow multi-choice)

```markdown
**Workflow decision — multiplayer dispatch:**

The diff contains 34 MP-code lines (threshold: >20) across
`player.gd`, `weapon.gd`, and `pickup.gd`. Based on tiered
dispatch rules, the multiplayer specialist should review these.
Option C (skip) is hidden because MP scope is substantial.

RECOMMENDATION: dispatch now. Completeness: 9/10.

Why: the MP specialist has the deep rubric (authority, RPC
security, replication correctness, peer lifecycle) that the
generalist only grazes. Running generalist sections on un-
validated MP code risks a re-review cycle.

Options:

- **A)** Dispatch `/review-godot-mp-code` now, then resume
  generalist sections 1-3 after specialist completes. (human:
  ~10 min / CC: ~30 min specialist + generalist)
- **B)** Complete generalist sections 1-3 first, dispatch
  specialist as follow-up after completion summary. (human: ~5
  min / CC: ~20 min generalist + 15 min specialist)

My recommendation: **A**. MP-authority findings often invalidate
generalist conclusions — better to sequence specialist first.
Favoring "authority invariant."
```

## Required outputs

### NOT in scope section

Every code review MUST produce a "NOT in scope" section listing
work that was considered and explicitly deferred. Examples:

- C# deep review — this skill does light C# hallucination scan only;
  GDScript is v1.2's primary language focus
- Shader code review — out of scope for godot-pack v1.2
- Scene (`.tscn`) + Resource (`.tres`) deep-diff — v1.2 reads
  `.tscn` only for MultiplayerSynchronizer/Spawner node presence
- Multiplayer deep review — dispatched to `/review-godot-mp-code`
  (or deferred with `NEEDS_MP_SPECIALIST` if user chose skip-hidden
  option)
- Visual QA — use `/godot-qa` after fixes to verify visually
- Unit test runs — use `/godot-test` to verify tests actually catch
  the regressions this review identifies

### What already exists section

List existing scenes, scripts, autoloads, pools, event-bus entries
that the diff's new code COULD have reused but built parallel
infrastructure for. For each, say whether the code reuses them or
unnecessarily rebuilds them.

Example:

```
EXISTING infrastructure:
  - AudioPool (autoload): diff reuses (play_at calls in weapon.gd:43)
  - CameraShake (autoload): diff does NOT reuse — new per-script shake in
    weapon.gd:71 (FINDING — duplicates existing autoload)
  - Events.weapon_fired: diff does NOT use — new direct ref from HUD to
    Weapon (FINDING — bypasses event bus)
```

Duplicate-infrastructure findings feed Section 2 (architecture —
system-manager integration).

### TODOS.md updates

After all review sections, present each potential TODO as its own
individual AskUserQuestion (critical-path cadence — don't batch
TODOs). For each TODO:

- **What:** one-line description
- **Why:** the concrete problem it solves
- **Pros / Cons:** what you gain / what it costs
- **Context:** enough detail for someone picking it up in 3 months
- **Depends on / blocked by:** prerequisites

Options:

- **A)** Add to `TODOS.md`
- **B)** Skip — not valuable enough
- **C)** Build it now in this PR instead of deferring

Never append vague bullets. A TODO without context is worse than
no TODO.

### Scene tree + signal flow diagrams

For new complex code, recommend inline ASCII diagrams in the same
commit:

- State machines (any FSM > 3 states)
- Multi-step spawn pipelines
- Nodes with non-obvious lifecycle ordering
- Signal flow across 3+ nodes

Flag any existing diagram the diff invalidates. "`enemy_fsm.gd:1-20`
ASCII comment shows 4 states, your code now has 6 — update the
comment."

### Failure modes

For each new code path identified in the diff, list one realistic
way it could fail in production (null reference on scene change,
signal emitted on freed node, physics tick overrun, RPC timeout,
replication drift, await without timeout, load() without error
check) and whether:

1. A test covers that failure
2. Error handling exists for it
3. The player would see a clear symptom or a silent failure

If any failure mode has no test AND no error handling AND would be
silent, flag it as a **critical gap** and add to completion
summary.

### Worktree parallelization

Analyze the diff's file set for parallelization opportunity if the
user is about to spin off additional work.

Skip if the diff is already fully integrated (all changes merge
cleanly in one branch) or if the follow-up work is sequential.
Write: "Sequential implementation, no parallelization opportunity."

Otherwise:

1. **Dependency table** — for each follow-up lane, list files/modules touched
2. **Parallel lanes** — group lanes with no shared modules
3. **Execution order** — which lanes launch in parallel, which wait
4. **Conflict flags** — if two lanes touch the same autoload or
   scene, flag as potential merge conflict

### Completion summary

At the end of the review, display:

```
Godot code review — completion summary
---------------------------------------
Step 0 pre-flight                          - ___ (passed / halted)
  Hallucinations flagged                   - ___ (of threshold 5)
  4.6 sharp-edge violations                - ___ (critical / non-critical)
MP dispatch decision                       - ___ (A/B/C-when-available)
Scope                                      - ___ files reviewed / ___ skipped
Plan drift (if prior plan review)          - ___ collaborators missed / ___ covered
Section 1 — System synergy                 - ___ issues (CRITICAL: ___, high: ___, medium: ___)
Section 2 — Architecture compliance        - ___ issues (CRITICAL: ___, high: ___, medium: ___)
Section 3 — Polish dashboard               - composite: ___ (min axis)
  Input latency                            - ___
  Hit feedback (outgoing)                  - ___
  Hit feedback (incoming)                  - ___
  Animation coupling                       - ___
  Camera feel                              - ___
  Game feel pillars                        - ___
NOT in scope                               - written
What already exists                        - ___ reused / ___ duplicated
TODOS.md updates                           - ___ items proposed
Failure modes                              - ___ critical gaps flagged
Parallelization                            - ___ lanes / ___ sequential
Tables produced                            - A ___ / B ___ / C ___
Ship-readiness                             - ___ (GREEN / AMBER / RED)
```

Ship-readiness rule:

- **GREEN** — zero CRITICAL, composite polish ≥ `complete`, all
  synergy MUST-gaps resolved
- **AMBER** — non-critical findings open but user accepted;
  composite polish ≥ `partial`
- **RED** — any CRITICAL open OR composite polish ≤ `minimal` OR
  Step 0 halt

## Retrospective learning

Check the git log for this branch. If prior commits reference
previous code reviews (commit messages matching `review:` or
`qa:`), note what was changed and whether the current diff
touches the same areas. Be more aggressive reviewing areas that
were previously problematic.

```bash
git log --oneline "$_BASE_BRANCH..HEAD" | grep -iE 'review|qa|fix' | head -5
```

If the branch has already been through a review cycle, flag
repeat findings explicitly: "this is the second time Section 1
flagged missing `Events.weapon_fired` emit — recommend structural
fix, not another patch."

## Formatting rules

- NUMBER issues (1, 2, 3...) and LETTER options (A, B, C...)
- Label with NUMBER + LETTER (`1A`, `1B`, `2C`)
- One sentence max per option — user should pick in under 5 seconds
- After each review section, STOP and complete interactions before
  proceeding
- Tables A/B/C produced in the final output (and ideally staged
  during sections as they fill in)

## Review log

After producing the completion summary, persist the review result
to the godot-pack project state:

```bash
_REVIEW_OUT="$_PROJ/${_BRANCH}-reviews.jsonl"
mkdir -p "$_PROJ"
echo '{"skill":"review-godot-code","ts":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'","branch":"'"$_BRANCH"'","status":"'"$_STATUS"'","issues":'"$_ISSUES"',"critical":'"$_CRITICAL"',"synergy_gaps":'"$_SYNERGY"',"hallucinations":'"$_HALLU"',"polish_composite":"'"$_POLISH"'","mp_dispatched":'"$_MP_DISPATCHED"',"session":"'"$_SESSION_ID"'"}' \
  >> "$_REVIEW_OUT" 2>/dev/null || true
```

Where:

- `$_STATUS` = one of `DONE`, `DONE_WITH_CONCERNS`, `BLOCKED`,
  `NEEDS_CONTEXT`, `NEEDS_MP_SPECIALIST`
- `$_ISSUES` = total findings across all sections
- `$_CRITICAL` = CRITICAL-severity findings
- `$_SYNERGY` = Section 1 synergy gaps (MUST + SHOULD combined)
- `$_HALLU` = Step 0 hallucination hits (0 if halt not triggered)
- `$_POLISH` = composite polish grade (`missing`/`minimal`/
  `partial`/`complete`/`excellent`)
- `$_MP_DISPATCHED` = `true` if `/review-godot-mp-code` invoked,
  else `false`

If the Step 0 halt fired, write:

```bash
echo '{"skill":"review-godot-code","ts":"...","branch":"...","status":"BLOCKED","reason":"hallucination_threshold","hallucinations":'"$_HALLU_COUNT"',"session":"'"$_SESSION_ID"'"}' \
  >> "$_REVIEW_OUT" 2>/dev/null || true
```

## Completion status protocol

At the end of the review, report one of:

- **`DONE`** — all sections reviewed, all issues resolved via
  AskUserQuestion, completion summary written, review log updated,
  required tables A/B/C produced, ship-readiness GREEN
- **`DONE_WITH_CONCERNS`** — review completed but has open
  issues user chose not to fix. Call them out in the summary and
  in "unresolved decisions" section. Ship-readiness AMBER.
- **`BLOCKED`** — cannot proceed. Step 0 pre-flight tripped the
  hallucination threshold (`reason: "hallucination_threshold"`),
  OR diff is incoherent, OR critical gaps require redesign not
  fix. Ship-readiness RED.
- **`NEEDS_CONTEXT`** — diff references artifacts that don't
  exist (missing autoload, missing scene, missing signal
  declaration); ask user
- **`NEEDS_MP_SPECIALIST`** — MP scope is non-trivial and was
  deferred during MP dispatch check (user picked B, or C-when-
  available); follow up with `/review-godot-mp-code` before
  shipping

When `BLOCKED` fires for hallucination threshold, the completion
summary is abbreviated — Step 0 output + halt message + review log
+ telemetry only. No Tables A/B/C produced.

## Telemetry

```bash
_TEL_END=$(date +%s)
_TEL_DUR=$(( _TEL_END - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"review-godot-code","event":"completed","branch":"'"$_BRANCH"'","outcome":"'"$_STATUS"'","duration_s":"'"$_TEL_DUR"'","session":"'"$_SESSION_ID"'","issues":"'"$_ISSUES"'","mp_dispatched":"'"$_MP_DISPATCHED"'","hallucinations_halted":"'"$_HALLU_HALT"'"}' \
  2>/dev/null || true
```

Where `$_HALLU_HALT` = `true` if Step 0 fired the BLOCKED halt,
else `false`.

## Next steps — review chaining

After the completion summary, check whether additional reviews or
follow-up work would be valuable. The review chain for Godot code
reviews:

- **`/review-godot-mp-code`** — if MP scope was deferred during
  dispatch, run it now (required before ship if
  `NEEDS_MP_SPECIALIST`)
- **`/godot-qa`** — after fixing polish gaps, run `/godot-qa` to
  visually verify the polish landed (recommended when Section 3
  flagged any axis at `missing` or `minimal`)
- **`/godot-test`** — after fixes, run `/godot-test` to verify
  regression tests catch the bugs this review identified
- **`/ship`** — if ship-readiness GREEN, create the PR. `/ship`
  will consult `${_BRANCH}-reviews.jsonl` and surface any
  `DONE_WITH_CONCERNS` or `BLOCKED` entries before pushing.
  Note: if the branch has BOTH a `review-godot-code` and
  `review-godot-mp-code` entry, `/ship` should read both and fail
  if either is `BLOCKED` or has unresolved CRITICAL findings.

Use AskUserQuestion with only applicable options:

- **A)** Run `/review-godot-mp-code` (if MP scope is deferred)
- **B)** Run `/godot-qa` (if polish axes need visual
  verification)
- **C)** Run `/godot-test` (if tests need regression check)
- **D)** Ready to ship — run `/ship`
- **E)** Done — return to work; will ship later

## Integration with /ship

`/ship` reads `${_BRANCH}-reviews.jsonl` before creating the PR.
If the log contains:

- **Any `BLOCKED` entry** (code-review or mp-review) → `/ship`
  stops, shows the BLOCKED reason, offers to re-run the blocking
  review
- **Any `DONE_WITH_CONCERNS` entry** → `/ship` surfaces the
  unresolved concerns as "pre-ship checklist" for the user to
  confirm before pushing
- **Two entries** (generalist + MP specialist both ran) →
  `/ship` takes the WORST status between the two (BLOCKED beats
  DONE_WITH_CONCERNS beats DONE). Both summaries get attached to
  the PR description.

## Unresolved decisions

If the user does not respond to an AskUserQuestion or interrupts
to move on, note which decisions were left unresolved. At the end
of the review, list these as "Unresolved decisions that may bite
you later" — never silently default to an option.

Example:

```
Unresolved decisions:
- 1C: Enemy.die missing XP emit — user did not answer; I did not
  fix; ship-readiness impact: progression system has broken
  contract. Suggested: revisit before ship.
- 3A: Hit feedback (outgoing) graded `minimal` — user deferred;
  ship-readiness AMBER until resolved.
```

## Criteria reference

The full, specific review criteria live in:

- `references/horde-shooter-system-synergy.md` — the novel v1.2
  catalog. 14 systems (weapon, player, enemy, wave, damage,
  pickup, HUD, audio, camera, VFX, input, state machine,
  progression, MP lifecycle, save/load). Per-system "Must wire
  to" tables with CRITICAL/MUST/SHOULD/OPTIONAL severity legend.
  Grep patterns for verification. Common traps. Critical-by-
  default triggers per system. **Backbone of Section 1.**
- `../plan-godot-review/references/godot-architecture-patterns.md`
  — 9 patterns + 15-item anti-pattern catalog, Godot 4.6.x
  idiomatic. **Backbone of Section 2.**
- `../plan-godot-review/references/godot-review-criteria.md` —
  six-dimension criteria with questions, smells, sharp edges.
  Cross-referenced by Sections 1 and 2.
- `../plan-godot-review/references/godot-4.6-sharp-edges.md` —
  hallucination catalog + 4.6 breaking changes + new APIs.
  **Backbone of Step 0.**
- `../plan-godot-review/references/horde-shooter-patterns.md` —
  5 genre patterns (spawner pool, projectile pool, hit
  detection, replication, authority). Cross-reference when
  Section 1 detects a matching system.

For deep multiplayer review, dispatch to `/review-godot-mp-code`.
That skill owns:

- `review-godot-mp-code/references/mp-wiring-checklist.md` —
  feature-indexed wire-up checklist
- `../plan-godot-multiplayer-review/references/rpc-security-checklist.md`
  — rubric-indexed RPC security checklist (shared with v1.1)
- `../plan-godot-multiplayer-review/references/godot-multiplayer-patterns.md`
  — 12-section MP reference

Read the synergy catalog and architecture-patterns references
before reviewing any diff of non-trivial scope. Quote from them
in AskUserQuestion explanations when directly relevant. The 4.6
sharp edges reference is consulted on-demand in Step 0 and per
finding.

## Mirror relationship to /plan-godot-review

This skill is the CODE-level analog of `/plan-godot-review`. If
`/plan-godot-review` gets significantly updated upstream
(preferences, cognitive patterns, critical-by-default triggers),
this skill may drift — re-sync by comparing the two files and
pulling non-plan-specific improvements.

**Do not** change this skill's structural rhythm (Step 0 → MP
dispatch → Section 1 → Section 2 → Section 3 → required outputs →
review log → chaining) without updating `/plan-godot-review` in
parallel or accepting the drift. Consistency between the two
skills is a feature — the user's mental model is one loop: plan
review flags the landmines, code review confirms they stayed
defused.

The shape to preserve:

- Step 0 pre-flight (hallucination + 4.6) mirrors plan review's
  hallucination section but is promoted to halt gate
- Mandated output tables (A synergy / B architecture / C polish)
  mirror plan review's 3 required tables (state ownership /
  communication path / MP authority)
- Section ordering (synergy novel axis first, then architecture,
  then polish) mirrors plan review's "architecture-first" move
- CRITICAL RULE cadence (per-critical individual + per-section
  batched) mirrors plan review's "one issue per AskUserQuestion"
  with the v1.2 batching refinement for non-criticals
- Completion status, review log, telemetry, chaining — identical
  shape, different skill name
