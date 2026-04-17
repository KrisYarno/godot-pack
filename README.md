# godot-pack

A Godot-aware skill suite for Claude Code. Drive Godot 4.6.x projects
directly from Claude: look up class APIs without loading them into the
main context, run the engine as a child process, capture on-demand
screenshots, do visual QA with inline vision analysis, run GUT test
suites, and review plans + code against a Godot-specific criteria
catalog.

**Target platform:** Godot 4.6.x on Windows 11 + Git Bash. Linux and
macOS should work with minor adjustments but aren't primary-tested.

**Status:** v1.2 shipped + validated. Eight skills, A/B/C harness-
validated on a real Godot 4.6.x multiplayer horde shooter.

---

## The eight skills

| Skill | Tier | One-line purpose |
|---|---|---|
| [`/godot-pack-api`](./godot-api/SKILL.md) | 1 | Lazy-loaded class API lookup (1000+ Godot 4.6.x classes: core + all modules including MultiplayerSynchronizer, MultiplayerSpawner, @GlobalScope, @GDScript; both GDScript and C#) |
| [`/godot-run`](./godot-run/SKILL.md) | 1 | Launch Godot as a child process; drive it via a file-based command channel. `--off-screen`, `--resolution WxH`, CWD-persistent `status`. Sibling `godot-pack-run-mp` launches 2-4 peers for local-only ENet multiplayer tests |
| [`/godot-qa`](./godot-qa/SKILL.md) | 4 | Visual + behavioral QA driving `/godot-run`; produces a ship-readiness report. Fine-detail rendering artifact taxonomy for Opus 4.7 native-res vision (font AA, sub-pixel UI, particle edge bleed, shader banding, texture filtering, physics interpolation) |
| [`/godot-test`](./godot-test/SKILL.md) | 2 | Headless GUT 9.6.0+ test runner with JUnit XML parser |
| [`/plan-godot-review`](./plan-godot-review/SKILL.md) | 3 | Default Godot plan review: architecture folded in as first-pass, required output tables for state ownership + communication path + MP authority summary, active hallucination scanner, 4.6 sharp edges, MP dispatch to specialist |
| [`/plan-godot-multiplayer-review`](./plan-godot-multiplayer-review/SKILL.md) | 3 | Deep multiplayer plan specialist: authority, RPC hygiene, replication, spawning, prediction/reconciliation, lag compensation, peer lifecycle, interest management, bandwidth. 27-question MP checklist; critical-by-default on missing sender validation / unbounded rewind / client-authoritative damage |
| [`/review-godot-code`](./review-godot-code/SKILL.md) | 4 | **Flagship code review.** Reviews *actual* code (git diff or specified files) against a 14-system synergy catalog, architecture rubric, and 5-tier polish dashboard. Mandatory Step 0 pre-flight halts on Godot-3 hallucinations / 4.6-critical violations (>5 threshold). Tiered MP dispatch to `/review-godot-mp-code`. 7 critical-by-default triggers |
| [`/review-godot-mp-code`](./review-godot-mp-code/SKILL.md) | 4 | **Flagship MP code review.** Code-level MP specialist: RPC wire-up completeness, authority + sender validation (before-await, rate limit, anti-replay), replication correctness (double-write detection, synchronizer/spawner hygiene, Resource/RID traps), peer lifecycle + disconnect cleanup. 4 mandated tables, 10 critical-by-default triggers |

**Tier scale:** 1 = read-only inspection, 2 = read+write files, 3 = may
propose code changes, 4 = heaviest, actively modifies code.

---

## Prerequisites

- **Godot 4.6.x** from [godotengine.org](https://godotengine.org) (or a
  [GodotSteam](https://godotsteam.com) build if your project uses
  Steam). We pin against `4.6.2-stable` in `/godot-pack-api`'s
  doc_api bootstrap, but any 4.6.x works at runtime.
- **git** on `PATH` — used for the sparse clone of Godot source in
  `/godot-pack-api` and for installing GUT in `/godot-test`.
- **bash** — Git Bash on Windows, native bash on Linux/macOS.
- **Python 3.10+** on `PATH` (any of `python3`, `python`, or `py -3`
  works). Required by `/godot-pack-api`'s XML-to-markdown converter.
- **Claude Code** to invoke the skills.

**That's it.** No Node.js, no Bun, no Playwright, no compiled
dependencies. The suite is pure bash + Python + a small GDScript
autoload.

---

## Installation

### 1. Clone the repo

Clone into `~/.claude/skills/godot-pack/` so setup can resolve its
own path and Claude Code discovers the registered skills.

```bash
cd ~/.claude/skills
git clone https://github.com/KrisYarno/godot-pack.git
cd godot-pack
```

(Replace the URL with wherever you host the repo.)

### 2. Run setup

```bash
./setup
```

Setup is idempotent. It:

- Verifies Python + git are on `PATH`.
- Copies each skill's `SKILL.md` + `references/` + `templates/` into
  `~/.claude/skills/{skill-name}/` so Claude Code auto-discovers them.
- Makes the bin scripts executable.
- Bootstraps `godot-api/doc_api/` on first run (~30–60s, one-time —
  sparse clones Godot 4.6.2-stable source, runs the XML-to-Markdown
  converter for GDScript + C#, leaves `doc_api/gdscript/` and
  `doc_api/csharp/` populated with ~1001 files each, ~14 MB total).

Re-run `./setup` after every `git pull` — it overwrites registered
skills with the current versions.

### 3. Point to your Godot binary

In your shell profile (`~/.bashrc` for Git Bash, `~/.zshrc` for zsh):

```bash
# REQUIRED for /godot-run, /godot-qa, /godot-test
# On Windows, use the _console.exe variant so stdout/stderr are visible.
export GODOT_PACK_GODOT_BIN="/c/path/to/Godot_v4.6.2-stable_win64_console.exe"

# OPTIONAL: default target project. Overridden per-call with --project.
export GODOT_PACK_PROJECT="/c/path/to/your/godot/project"
```

Open a new terminal (or `source ~/.bashrc`) for the env vars to take
effect.

### 4. Verify

From a fresh Claude Code session (any directory), ask:

```
Use godot-pack-api to explain CharacterBody3D.move_and_slide in Godot 4.6.
```

If the skill loads and cites `doc_api/gdscript/CharacterBody3D.md`,
installation is correct. If it reports `NEEDS_SETUP`, re-run the
bootstrap manually:

```bash
bash ~/.claude/skills/godot-pack/godot-api/tools/ensure_doc_api.sh
```

---

## One-time per-project setup

To use `/godot-run`, `/godot-qa`, or `/godot-test` against a real Godot
project, you need two things inside that project:

### A. Install the godot-pack command channel autoload (for /godot-run + /godot-qa)

```bash
bash ~/.claude/skills/godot-pack/godot-run/install-autoload.sh /path/to/your/godot/project
```

This copies `godot_pack_channel.gd` into
`<project>/addons/godot_pack/` and prints the line you need to add
under `[autoload]` in `project.godot`:

```
GodotPackChannel="*res://addons/godot_pack/godot_pack_channel.gd"
```

The installer deliberately does **NOT** auto-patch `project.godot` —
Godot's ini-ish format is tricky enough that a sed/awk error could
corrupt the file. Copy-paste the line yourself. Verify with:

```bash
godot-pack-run launch --project /path/to/your/godot/project
# → "ready" marker should appear within ~2 seconds
```

### B. Install GUT 9.6.0+ (for /godot-test)

```bash
cd /path/to/your/godot/project
git submodule add -b v9.6.0 https://github.com/bitwes/Gut.git addons/gut
git submodule update --init --recursive
```

Or without submodules:

```bash
git clone --depth 1 --branch v9.6.0 https://github.com/bitwes/Gut.git addons/gut
rm -rf addons/gut/.git  # optional — drop GUT's own git history
```

**Do NOT install GUT via the Godot Asset Library.** The Asset Library
entry is stale at v6.0.0 / Godot 4.5 and will not work on 4.6.x. Save
yourself the debug time.

Add at least one test file at `res://tests/`:

```gdscript
# res://tests/test_example.gd
extends GutTest


func test_passing():
    assert_eq(1 + 1, 2, "basic arithmetic")
```

### C. (Multi-peer only) Install the dev-netcode bypass autoload

If you want to run 2-4 instances together for cross-peer QA, the target
project needs a `dev_netcode.gd` autoload that parses
`--dev-netcode=server|client` flags and swaps
`multiplayer.multiplayer_peer` to an ENet peer. See `godot-run/SKILL.md`
("Multi-peer mode") for the reference implementation — ~110 lines of
GDScript, coexists with Steam.

---

## Quick-start examples

### Look up a Godot class

```
Use godot-pack-api to show the full API of AnimationTree in Godot 4.6,
including the state machine transition properties.
```

The skill reads `doc_api/gdscript/AnimationTree.md` (~0.5 KB) without
loading the rest of the 14 MB reference into the main context.

### Take a screenshot of a scene

```
Use godot-run to launch my horde shooter, navigate to
res://scenes/MainMenu.tscn, wait 30 frames, capture a screenshot,
and describe what you see.
```

### Run the unit tests

```
Use godot-test to run my GUT suite and summarize the result.
```

### QA a scene for ship readiness

```
Use godot-qa to do a standard-tier QA pass on my main menu, HUD,
and first playable scene.
```

### Review a plan before implementing

```
Use plan-godot-review on my docs/plans/wave-spawner.md. I want to
catch architectural issues before I write code.
```

### Review actual code before merging

```
Use review-godot-code on my staged diff. Flag architecture, MP, and
polish issues before I merge.
```

The skill runs Step 0 (halts if >5 Godot-3 hallucinations), produces
the 3 mandated tables (synergy / architecture / polish dashboard),
dispatches to `/review-godot-mp-code` if the diff has >20 MP-signal
lines, and returns a GREEN/AMBER/RED ship-readiness verdict.

### Run a 2-4 peer multiplayer test

```bash
export GODOT_PACK_GODOT_BIN="/c/path/to/godot-with-steam.exe"
MP="$HOME/.claude/skills/godot-pack/godot-run/bin/godot-pack-run-mp"

$MP launch --project <path> --peers 2
$MP cmd 0 wait-frames 60          # let both peers stabilize
$MP qa-snapshot first-frame        # → PASS/WARN/FAIL + per-peer evidence
$MP screenshot after-wave-1        # → NAME-peer0.png .. NAME-peerN.png
$MP quit
```

Cross-peer QA uses **structural** lockstep (same scene path, node
count within 10% spread, fps ≥ 30 per peer), not pixel lockstep.
Different camera positions per peer are expected and not a defect.

---

## Environment variables

| Variable | Required | Default | Effect |
|---|---|---|---|
| `GODOT_PACK_GODOT_BIN` | for `/godot-run`, `/godot-qa`, `/godot-test` | none — exits with error | Path to the Godot executable. On Windows, use the `_console.exe` variant. |
| `GODOT_PACK_PROJECT` | no | `project.godot` in CWD | Default target Godot project directory. Overridden by `--project PATH`. |
| `GODOT_PACK_ROOT` | no | `~/.claude/skills/godot-pack` | Override the repo install root. Only needed if you cloned somewhere else. |
| `GODOT_PACK_HOME` | no | `~/.godot-pack` | Override the state directory (PID, state JSON, channel dir, timeline). |
| `GODOT_PACK_CHANNEL_DIR` | no | `${GODOT_PACK_HOME}/projects/{slug}/godot-run-channel/` | Override just the file-channel directory. Useful for isolating concurrent runs. |
| `GODOT_PACK_SLUG` | no | resolved from git repo basename | Override the slug used for the state dir. Used by `godot-pack-run-mp` to isolate per-instance state. |
| `GODOT_PACK_EXTRA_ARGS` | no | unset | Space-separated extra args injected into the Godot CLI. Used by `godot-pack-run-mp` to pass per-instance flags. |
| `GODOT_PACK_DISABLE_CHANNEL` | no | unset | Set to `1` to make the channel autoload stay dormant. `/godot-test` sets this automatically during test runs so GUT doesn't fight the autoload. |

---

## State directory layout

All state lives under `$GODOT_PACK_HOME` (default `~/.godot-pack/`):

```
~/.godot-pack/
├── slug-cache/                        ← project-path → slug cache
└── projects/
    └── {slug}/
        ├── godot-run.pid              ← running Godot PID
        ├── godot-run.seq              ← monotonic command sequence counter
        ├── godot-run-state.json       ← launch metadata (project, resolution, off-screen)
        ├── godot-run-channel/
        │   ├── ready                  ← handshake marker from autoload
        │   ├── heartbeat              ← refreshed every 1 s
        │   ├── command.json           ← most recent command
        │   ├── result.json            ← most recent result
        │   ├── godot.log              ← full stdout/stderr
        │   └── screenshots/           ← PNG captures
        ├── qa-runs/                   ← /godot-qa ship-readiness reports
        ├── test-results/              ← /godot-test JUnit XML + parsed JSON
        └── timeline.jsonl             ← append-only skill-event log
```

For multi-peer sessions, each instance uses slug `{parent-slug}-mp-{i}`
so state dirs don't collide.

---

## Troubleshooting

### `/godot-pack-api` reports `NEEDS_SETUP`

```bash
bash ~/.claude/skills/godot-pack/godot-api/tools/ensure_doc_api.sh
```

First run takes ~30–60s (sparse clone + 2× conversion). Idempotent.

### `/godot-run` says `GODOT_BIN not found`

Set `GODOT_PACK_GODOT_BIN` in your shell profile (see Installation step 3),
then open a new terminal.

### `/godot-run launch` hangs, no `ready` marker

1. Is the `godot_pack_channel.gd` autoload registered in `project.godot`
   under `[autoload]`?
2. Does `<project>/addons/godot_pack/godot_pack_channel.gd` exist?
3. Does `$GODOT_PACK_GODOT_BIN --version` run cleanly outside Claude?
4. Read the full log at
   `~/.godot-pack/projects/{slug}/godot-run-channel/godot.log` —
   compile errors in the main scene show up here.
5. Windows path normalization: if you've overridden
   `GODOT_PACK_CHANNEL_DIR`, use a `C:/...` path, not `/c/...`. The
   wrapper normalizes automatically but a manual override doesn't.

### `/godot-test` says `NEEDS_SETUP: GUT not installed`

Install GUT per "One-time per-project setup" step B. The error message
includes the exact `git submodule add` command.

### `/godot-test` says `NO_TESTS_FOUND`

Add a test file under `res://tests/` following GUT's naming convention
(`test_*.gd`, extends `GutTest`).

### "Some GUT class_names have not been imported"

Godot needs a first-time import pass to register GUT's custom classes.
`/godot-test` runs `godot --headless --import` automatically; if that's
failing, run it manually:

```bash
"$GODOT_PACK_GODOT_BIN" --headless --import --path /path/to/project
```

### Screenshots are blank / all-black

The autoload captures the main viewport. Scenes without a Camera3D (3D)
or CanvasItem (2D) render nothing. Wrap the scene in a probe scene
with a camera, or screenshot only scenes that already have one.

### Python 3 errors on Windows

If `python3` points at the Microsoft Store App Execution Alias (exits
49 with a nag), install Python from python.org and ensure `python`
(without the 3) resolves to it. The wrappers detect `python3` →
`python` → `py -3` automatically.

---

## Architecture notes

```
~/.claude/skills/godot-pack/
├── README.md                           ← this file
├── setup                               ← idempotent skill-registration installer
├── .gitignore
├── bin/
│   ├── godot-pack-slug                 ← project-slug resolver (pure bash)
│   └── godot-pack-timeline-log         ← append-only telemetry (pure bash)
├── godot-api/                          ← registered as /godot-pack-api
│   ├── SKILL.md
│   ├── csharp.md
│   ├── gdscript.md
│   ├── tools/
│   │   ├── ensure_doc_api.sh           ← bootstraps doc_api/ from Godot source
│   │   ├── godot_api_converter.py      ← XML → markdown (from godogen)
│   │   └── class_list.py
│   └── doc_api/                        ← generated, gitignored, ~14 MB total
├── godot-run/                          ← registered as /godot-run
│   ├── SKILL.md
│   ├── install-autoload.sh
│   ├── bin/
│   │   ├── godot-pack-run              ← single-instance bash CLI wrapper
│   │   └── godot-pack-run-mp           ← 2-4 peer launcher + qa-snapshot
│   └── test-fixture/                   ← minimal Godot project for development
├── godot-qa/                           ← registered as /godot-qa
│   ├── SKILL.md
│   ├── references/godot-issue-taxonomy.md
│   └── templates/godot-qa-report-template.md
├── godot-test/                         ← registered as /godot-test
│   ├── SKILL.md
│   ├── bin/godot-pack-test
│   ├── lib/junit_parse.py
│   └── templates/godot-test-report-template.md
├── plan-godot-review/                  ← registered as /plan-godot-review
│   ├── SKILL.md
│   └── references/
│       ├── godot-review-criteria.md
│       ├── horde-shooter-patterns.md
│       ├── godot-architecture-patterns.md
│       └── godot-4.6-sharp-edges.md
├── plan-godot-multiplayer-review/      ← registered as /plan-godot-multiplayer-review
│   ├── SKILL.md
│   └── references/
│       ├── godot-multiplayer-patterns.md
│       └── rpc-security-checklist.md
├── review-godot-code/                  ← registered as /review-godot-code
│   ├── SKILL.md
│   └── references/horde-shooter-system-synergy.md
└── review-godot-mp-code/               ← registered as /review-godot-mp-code
    ├── SKILL.md
    └── references/mp-wiring-checklist.md
```

### Client-server architecture for /godot-run

```
┌──────────────────────────┐    file channel    ┌─────────────────────┐
│ godot-pack-run (bash)    │───command.json────▶│ godot_pack_channel  │
│ CLI wrapper              │◀──result.json──────│ autoload (GDScript) │
└──────────────────────────┘                    │ running inside Godot│
           │                                    └─────────────────────┘
           │  pid file, seq counter, heartbeat
           ▼
   ~/.godot-pack/projects/{slug}/
```

- The CLI wrapper spawns Godot once, tracks its PID, sends commands
  via atomic `.tmp + mv` writes to a channel directory, and reads
  results.
- The autoload inside Godot polls the channel directory at 50 ms
  intervals, executes commands (screenshot, goto_scene, click_at,
  type_text, get_state, wait_frames, quit, ping), and writes results
  atomically.
- Screenshots are deferred to `RenderingServer.frame_post_draw` so
  every capture reflects a fully-drawn frame.
- Idle auto-shutdown after 30 min of no commands.

On Windows, `--headless` Godot has no rendering context and
`get_viewport().get_texture()` returns null, so the suite runs
windowed and captures from inside Godot. Works first-try on
Windows 11 with no xvfb or registry tweaks. For heads-up-free
workflows, pass `--off-screen` to `launch` — the window is pushed
to (4000, 4000), off any typical monitor.

---

## Known limitations

- **GDScript autoload only.** C# port of the channel autoload is
  future work.
- **Click-by-node-ref** (`@n1`, `@n2`) not implemented — only
  click-by-coordinate.
- **`godot-pack-run-mp`** performance caveat: 4 × D3D12 instances on
  integrated GPUs (Intel Iris Xe) can push fps toward the 30-fps
  floor. Workaround: pass `--rendering-driver opengl3` or lower the
  resolution. 2-peer mode is rock-solid on the same hardware.
- **`/godot-qa`** cameraless-scene detection isn't implemented. Scenes
  without a Camera3D render blank; the skill should detect this and
  skip or wrap in a probe scene.
- **`/godot-test`**: no single-test runner (`--test-file`). Workaround:
  pass `--tests res://isolated-test-dir`.
- **`/godot-test`**: no coverage data (GUT doesn't produce it natively).
- **`/godot-test`**: GUT version pinned to Godot minor (9.6.0 → 4.6.x,
  9.5.0 → 4.5.x). Bump both together when upgrading Godot.
- **`/plan-godot-review`**: no scene-tree parsing helper; asks the
  user for a scene tree diagram rather than reading `.tscn` files.
- **`/review-godot-code`**: mandated findings output doesn't include
  per-recommendation effort estimates. Baseline Opus 4.7 reviewers
  produce them spontaneously; the skill should too (v1.3 candidate).
- **No C# variant** for most skills. Primary language is GDScript.

---

## Credits

- **gstack** — MIT, by [Garry Tan](https://github.com/garrytan/gstack).
  godot-pack originally lived as a subfolder inside a gstack fork;
  `godot-pack-slug` and `godot-pack-timeline-log` are minimal ports
  of gstack's equivalents (JSON validation rewritten in pure bash so
  no bun/node is required). The SKILL.md frontmatter and completion-
  status conventions originate from gstack.
- **godogen** — MIT, by [htdt](https://github.com/htdt). The
  GDScript/C# API reference pipeline (`godot_api_converter.py`,
  `class_list.py`, bootstrap flow) is extracted verbatim from
  godogen. Asset generation, multi-hour autonomous runs, and
  Linux-only xvfb capture patterns are NOT included.
- **GUT (Godot Unit Test)** — MIT, by
  [bitwes](https://github.com/bitwes). Expected at v9.6.0 in the
  target project for `/godot-test`. https://github.com/bitwes/Gut
- **Godot Engine** — MIT, by the Godot community. Required at
  runtime. https://godotengine.org

Licensed MIT.

---

## Development

```bash
# Clone + smoke-test against the bundled fixture
cd ~/.claude/skills
git clone <url> godot-pack
cd godot-pack
./setup

export GODOT_PACK_GODOT_BIN="/c/path/to/Godot_v4.6.2-stable_win64_console.exe"
export GODOT_PACK_PROJECT="$HOME/.claude/skills/godot-pack/godot-run/test-fixture"

./godot-run/bin/godot-pack-run launch
./godot-run/bin/godot-pack-run screenshot dev_smoke
./godot-run/bin/godot-pack-run quit

# /godot-test fixture (expects 6/4/1/1 — 4 passed, 1 intentional fail, 1 pending)
./godot-test/bin/godot-pack-test --skip-import
```

After editing any `SKILL.md`, re-run `./setup` to re-register.

### Interop with gstack

godot-pack's state dir defaults to `~/.godot-pack/`. If you also use
[gstack](https://github.com/garrytan/gstack), gstack's `/retro` reads
its own `~/.gstack/projects/*/timeline.jsonl` — it won't see
godot-pack activity unless you set `GODOT_PACK_HOME="$HOME/.gstack"`
(which merges timelines but risks slug collisions if both suites run
against the same project). Most users are fine with separate state
dirs; the timelines are independent logs.
