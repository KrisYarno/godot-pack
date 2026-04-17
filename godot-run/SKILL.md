---
name: godot-run
preamble-tier: 1
version: 0.2.0
description: |
  Run a Godot 4.6.x project as a persistent child process and drive it via a
  file-based command channel. Launch (optionally off-screen + at specific
  resolution), take on-demand screenshots of any scene, navigate between
  scenes, simulate input, and inspect engine state. Use when you need to
  visually verify a Godot scene, sweep screenshots across a project, or
  smoke-test a build without opening the editor. v1.2: adds --off-screen
  flag (no focus-steal during sprint-loop work), --resolution WxH flag
  (native-res capture for Opus 4.7 vision, up to 2560x1440), and status
  project-path persistence (works from any CWD after launch).
allowed-tools:
  - Bash
  - Read
---

# godot-run: drive a Godot 4.6.x project from Claude Code

`/godot-run` mirrors gstack's `/browse` architecture — a persistent "server"
process plus a thin CLI — but the server is Godot itself with a custom
autoload (`godot_pack_channel.gd`) that polls a file-based command channel
every 50 ms.

Screenshots are captured on-demand inside Godot via
`get_viewport().get_texture().get_image().save_png()`, deferred to
`RenderingServer.frame_post_draw` so every capture reflects a fully-drawn
frame. This is **Option A** from the planning phase — works on Windows 11
without xvfb, without `--headless` (which has no rendering context on
Windows), and without an external capture library.

## Setup check

```bash
_GODOT_PACK_ROOT="${GODOT_PACK_ROOT:-$HOME/.claude/skills/godot-pack}"
_GODOT_RUN="$_GODOT_PACK_ROOT/godot-run/bin/godot-pack-run"

if [ ! -x "$_GODOT_RUN" ]; then
  echo "NEEDS_SETUP: $_GODOT_RUN missing or not executable"
  echo "  Run: ls -la $_GODOT_PACK_ROOT/godot-run/bin/"
else
  echo "READY: $_GODOT_RUN"
fi

# Godot binary discovery (required before launch)
if [ -z "${GODOT_PACK_GODOT_BIN:-}" ] && ! command -v godot >/dev/null 2>&1; then
  echo "GODOT_BIN not found. Set GODOT_PACK_GODOT_BIN to your Godot executable:"
  echo "  export GODOT_PACK_GODOT_BIN=/path/to/Godot_v4.6.2-stable_win64_console.exe"
fi

# Project detection
if [ -f "$PWD/project.godot" ]; then
  echo "Project: $PWD (autodetected)"
elif [ -n "${GODOT_PACK_PROJECT:-}" ]; then
  echo "Project: $GODOT_PACK_PROJECT (from env)"
else
  echo "No Godot project detected. Run from a directory containing project.godot,"
  echo "pass --project PATH, or set GODOT_PACK_PROJECT."
fi
```

## One-time target-project setup

The target Godot project (the horde shooter, or whatever you're driving)
needs the `godot_pack_channel.gd` autoload installed and registered.

```bash
bash "$_GODOT_PACK_ROOT/godot-run/install-autoload.sh" /path/to/godot/project
```

The script copies the autoload to `<project>/addons/godot_pack/` and prints
the exact line to add under `[autoload]` in `project.godot`:

```
GodotPackChannel="*res://addons/godot_pack/godot_pack_channel.gd"
```

After registration, `/godot-run launch` should hit `ready` within ~2 seconds
against a typical project.

## Command reference

All commands go through the `godot-pack-run` wrapper, which handles process
lifecycle (spawn, PID tracking, stale cleanup, clean quit) and the file
channel protocol (atomic writes, sequence matching, timeouts).

```bash
RUN="$_GODOT_RUN"

# ─── Lifecycle ────────────────────────────────────────────
$RUN launch [--project PATH] [--off-screen] [--resolution WxH|N]
                                  # spawn Godot, wait for ready marker
                                  # --off-screen: window at 4000,4000
                                  #   (renders but off any monitor, no focus-steal)
                                  # --resolution: set window size; accepts
                                  #   "2560x1440" or bare height like "1440"
                                  #   (auto-maps 1440→2560x1440, 1080→1920x1080)
$RUN status                       # slug, pid, project (persisted), channel,
                                  #   resolution, heartbeat; works from any CWD
$RUN quit                         # graceful shutdown + cleanup (incl. state file)

# ─── Probes (Godot must be running) ───────────────────────
$RUN ping                         # liveness check, returns {pong: true}
$RUN get-state                    # scene, node count, viewport, fps, pid

# ─── Capture ──────────────────────────────────────────────
$RUN screenshot NAME              # PNG → channel/screenshots/NAME.png
$RUN screenshot NAME --out-dir PATH

# ─── Navigation / interaction ─────────────────────────────
$RUN goto res://scenes/Main.tscn  # change_scene_to_packed
$RUN click X Y                    # simulate left-click at viewport coord
$RUN type "some text"             # simulate keyboard typing
$RUN wait-frames 10               # skip N frames (let animations settle)
```

Every command returns a single JSON object on stdout with fields:
`seq`, `cmd`, `ok`, `result`, `error`, `duration_ms`, `ts`.

Exit codes: `0` on success, `1` on command error (ok: false), `2` if Godot
isn't running when a probe is called, `3` on command timeout.

## Golden-path workflows

**Screenshot a single scene**

```bash
$RUN launch
$RUN goto res://scenes/MainMenu.tscn
$RUN wait-frames 10
$RUN screenshot main_menu
$RUN quit
```

Read the PNG path from the screenshot result and describe the contents.

**Sweep screenshots across every scene in `res://scenes/`**

Ask the user to list scenes (or grep the project for `.tscn` files), then:

```bash
$RUN launch
for scene in res://scenes/MainMenu.tscn res://scenes/HUD.tscn res://scenes/GameOver.tscn; do
  $RUN goto "$scene"
  $RUN wait-frames 15
  name=$(echo "$scene" | sed 's|res://||; s|/|_|g; s|\.tscn$||')
  $RUN screenshot "$name"
done
$RUN quit
```

All screenshots land in `~/.godot-pack/projects/{slug}/godot-run-channel/screenshots/`.

**Smoke-test a build: does the project even start?**

```bash
$RUN launch
# if this returns within ~2 s with a "ready" marker, parsing + autoload + main
# scene loaded successfully
$RUN get-state
$RUN quit
```

A failed launch (no ready marker after 15 s) prints the Godot log tail so
compile errors or missing autoloads are visible.

**Inspect engine state mid-session**

```bash
$RUN launch
$RUN goto res://scenes/GameScene.tscn
$RUN wait-frames 60   # let physics + spawns initialize
$RUN get-state        # fps, node count, viewport — sanity check
$RUN screenshot game_running
$RUN quit
```

## Troubleshooting

- **"GODOT_BIN not found"** — Set `GODOT_PACK_GODOT_BIN` to your Godot
  executable path before calling `launch`. Use the `_console.exe` variant on
  Windows so stdout/stderr come back.
- **"Godot exited before ready marker"** — The log tail from Godot is
  printed automatically. Common causes: autoload not registered in
  project.godot, missing `res://addons/godot_pack/` files, a main-scene
  parse error in the target project, or Godot version mismatch. Open the
  full log at `~/.godot-pack/projects/{slug}/godot-run-channel/godot.log`.
- **"timeout waiting for seq=N"** — Godot is alive but the autoload isn't
  polling (or a command hung mid-execution). `$RUN status` should still
  show heartbeat updates. If the heartbeat is also stale, force-quit with
  `$RUN quit`; the wrapper falls back to SIGKILL after 10 s.
- **`save_png err=7` or "could not create directory"** — The channel dir
  path wasn't normalized to Windows-native form (`C:/...`). The wrapper
  handles this automatically via `posix_to_windows()`, but if you override
  `GODOT_PACK_CHANNEL_DIR` manually, use a Windows path.
- **Screenshot is black or torn** — the autoload already defers to
  `frame_post_draw`, so this shouldn't happen with the shipped autoload. If
  it does, `wait-frames 5` before the capture almost always fixes it.
- **Godot window pops up and takes focus** — **fixed in v1.2.** Pass
  `--off-screen` to `launch` to position the window at (4000,4000). The
  window still renders (viewport is active, screenshots work), but it
  doesn't appear on any typical monitor and doesn't steal focus.
- **`status` shows "project: not detected" when run from a different CWD
  than launch** — **fixed in v1.2.** Launch now writes a state file
  (`godot-run-state.json`) with the project path. Status reads the
  state file first, falls back to CWD-detection if state is missing.
  A CWD mismatch is shown as an informational note.

## State files

```
~/.godot-pack/projects/{slug}/
├── godot-run.pid                      # running Godot PID
├── godot-run.seq                      # monotonic sequence counter
├── godot-run-state.json               # v1.2: launch metadata
│                                      #   (project, godot_bin, pid,
│                                      #    launched_at, resolution,
│                                      #    off_screen, channel_dir)
│                                      #   — enables `status` from any CWD,
│                                      #   cleared on clean quit or stale pid
└── godot-run-channel/
    ├── ready                          # handshake marker from autoload
    ├── heartbeat                      # refreshed every 1 s
    ├── command.json                   # most recent command (transient)
    ├── command.processing             # autoload has claimed it
    ├── result.json                    # most recent result (overwritten)
    ├── godot.log                      # full stdout/stderr of Godot
    └── screenshots/
        └── *.png
```

`status` shows all of these paths in one call.

## Completion status protocol

At the end of a `/godot-run` workflow, report one of:

- **`DONE`** — launch + requested probes + captures + quit all succeeded,
  evidence paths cited.
- **`DONE_WITH_CONCERNS`** — completed but something interesting was
  observed (e.g. a screenshot shows a visual glitch, or fps was below 30, or
  a get-state revealed an unexpectedly high node count). Call it out.
- **`BLOCKED`** — cannot proceed: Godot binary not found, autoload not
  installed in target project, or launch returned no ready marker.
- **`NEEDS_CONTEXT`** — caller asked something ambiguous. Examples: "check
  the UI" without specifying which scene; "screenshot the game" without the
  game being in a deterministic state.

## Telemetry

At the end of the workflow, log completion to the shared gstack timeline:

```bash
_TEL_DUR=$(( $(date +%s) - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"godot-run","event":"completed","branch":"'$(git branch --show-current 2>/dev/null || echo unknown)'","outcome":"success","duration_s":"'"$_TEL_DUR"'"}' \
  2>/dev/null || true
```

## Performance characteristics (measured)

From Phase 3B + 3C integration tests on Windows 11 + Godot 4.6.2 + GL
Compatibility renderer + Intel Iris Xe integrated GPU:

| operation | typical latency |
|---|---|
| `launch` cold start (Godot process → ready marker) | ~1.75 s |
| trivial command (`ping`, `get_state`) | 1–3 ms |
| `screenshot` round-trip | 66–91 ms |
| `goto_scene` + `change_scene_to_packed` | 2–4 ms |
| `wait-frames N` at 60 fps | `N * 16.67 ms` (precise) |
| `quit` (command sent → process exits) | 250–750 ms |
| 8-command end-to-end smoke | ~3 s |

Cold-start is dominated by Godot's own startup (autoload init, main scene
parse, first frame render). Screenshot latency is dominated by frame-wait
(~1 frame at 60 fps) + PNG encoding + disk I/O.

## Multi-peer mode (v1.2) — `godot-pack-run-mp`

For cross-peer multiplayer QA, a sibling wrapper launches 2-4 Godot instances
with local-only ENet transport, bypassing the project's production Steam
transport. Target project must have the `dev_netcode.gd` autoload installed
(see `install-dev-netcode.sh` or copy from a previously-wired project).

```bash
MP="$_GODOT_PACK_ROOT/godot-run/bin/godot-pack-run-mp"

# ─── Lifecycle ────────────────────────────────────────────
$MP launch --project PATH [--peers 2] [--port 7777] [--resolution 1440]
                                  # spawns N instances. #0 is host, #1..N-1 clients.
                                  # Each uses slug "{parent-slug}-mp-{i}" so
                                  # state dirs / PIDs don't collide.
$MP status                        # status of every active instance
$MP quit                          # graceful shutdown of all

# ─── Cross-peer probes ────────────────────────────────────
$MP cmd INSTANCE COMMAND...       # pass-through: any godot-pack-run cmd on one peer
$MP screenshot NAME               # parallel screenshot on every peer
                                  #   → NAME-peer0.png .. NAME-peerN.png
$MP qa-snapshot NAME              # cross-peer structural QA:
                                  #   get-state + screenshot from every peer,
                                  #   compare scene / node-count / fps,
                                  #   produce markdown report + PASS/WARN/FAIL
```

**Structural lockstep, not pixel lockstep.** Per-peer screenshots differ by
camera position (each peer controls a different spawn pod), particle seeds,
and frame skew. The QA snapshot compares structurally: same scene path, node
count within 10% spread, fps above 30 on every peer. Pixel-identical
screenshots across peers is not a meaningful bar for a real MP project.

**Target-project requirements (one-time):**

1. Install `godot_pack_channel.gd` autoload (normal `/godot-run` setup).
2. Add `dev_netcode.gd` autoload that parses `--dev-netcode=server|client`,
   `--dev-netcode-port=PORT`, `--dev-netcode-peers=N` flags. The autoload
   must swap `multiplayer.multiplayer_peer` to an ENet peer and populate the
   project's own peer-registry bookkeeping (because the Steam-specific
   `get_steam_id_for_peer_id()` path cannot run under ENet).
3. Add a guard in the project's `SteamManager._initialize_steam()` that
   early-exits when `--dev-netcode` is present on the command line. Steam
   does not support multiple concurrent `steamInitEx()` from the same user,
   so all N instances must skip Steam init.

See the horde-shooter project
(`scripts/autoloads/dev_netcode.gd`) for a reference implementation.

**Performance caveat:** 4 × D3D12 Godot instances on an Intel Iris Xe
integrated GPU can push the client's fps down toward the 30-fps floor.
Options: launch with `--rendering-driver opengl3`, or lower the resolution,
or start with 2 peers and scale up only after that's stable.

## Known limitations / future work

- **Window is visible and takes focus on launch.** Production use should
  move off-screen (`window_set_position(-10000, -10000)`) or minimize
  (`window_set_mode(WINDOW_MODE_MINIMIZED)`). Track in
  `docs/phase-3-godot-run-qa.md`.
- **CLAUDE.md config reading** not yet wired. For now, use env vars.
- **C# autoload variant** not yet shipped (GDScript is the canonical
  version per the project's primary-language decision). C# port is future
  work.
- **Click-by-node-ref** not yet implemented (currently only click by
  viewport coordinate). Godot scene-tree `@n1, @n2, ...` refs modeled on
  `/browse`'s `@e1` refs would be a v2 addition.
- **Network server mode** (TCP/WebSocket instead of file channel) is a v2
  optimization if the 50 ms polling floor becomes a real bottleneck.
