---
name: godot-pack-api
preamble-tier: 1
version: 0.2.0
description: |
  Godot 4.6.x class API reference. Look up methods, properties, signals, enums, and
  constants for any of the 1000+ Godot classes (core + all modules including
  MultiplayerSynchronizer, MultiplayerSpawner, SceneReplicationConfig, @GlobalScope,
  @GDScript). Use when you need to find the right class for a task, look up a
  specific method signature, or confirm an API detail before generating GDScript
  or C# code. Especially valuable for multiplayer class APIs and hallucination-
  prone classes (Tween, FileAccess, DirAccess, CharacterBody2D/3D,
  NavigationAgent2D/3D, AnimationNode*).
allowed-tools:
  - Bash
  - Read
---

# godot-pack-api: Godot 4.6.x class API lookup

Look up Godot engine class APIs without loading the full 1.4 MB reference into
the main context. The skill runs in its own fork so the lookup itself uses
small, targeted reads from `doc_api/`, and only the answer returns to the
caller.

Pinned at **Godot 4.6.2-stable**. Regenerate with
`bash $GODOT_API_SKILL/tools/ensure_doc_api.sh` after bumping the pin in
`tools/ensure_doc_api.sh`.

## Setup check

Run this once before the first lookup. It is idempotent and a no-op when the
doc trees are already present.

```bash
# Locate this skill's install directory (symlink or copy under ~/.claude/skills/)
_SKILL_TARGET="$(readlink -f "$0" 2>/dev/null || echo "")"
if [ -n "$_SKILL_TARGET" ]; then
  GODOT_API_SKILL="$(dirname "$_SKILL_TARGET")"
else
  GODOT_API_SKILL="$HOME/.claude/skills/godot-pack/godot-api"
fi

if [ ! -f "$GODOT_API_SKILL/doc_api/gdscript/_common.md" ] || [ ! -f "$GODOT_API_SKILL/doc_api/csharp/_common.md" ]; then
  echo "doc_api not ready. Bootstrapping..."
  bash "$GODOT_API_SKILL/tools/ensure_doc_api.sh"
fi
echo "GODOT_API_SKILL: $GODOT_API_SKILL"
```

If bootstrap fails, the answer is: check that `python3`, `git`, and internet
are available, then re-run the script directly and read the error.

## How to answer a lookup

The project is primarily GDScript. Default to the GDScript reference, fall
through to C# only if the caller asks about C# specifically.

### Step 1: read the index for the current language

```bash
# GDScript (default):
cat "$GODOT_API_SKILL/doc_api/gdscript/_common.md"   # ~128 most-used classes

# C# (only when caller asks about C# syntax):
cat "$GODOT_API_SKILL/doc_api/csharp/_common.md"
```

### Step 2: if the class is not in `_common.md`, read `_other.md`

```bash
cat "$GODOT_API_SKILL/doc_api/gdscript/_other.md"    # ~730 remaining classes
```

### Step 3: read the class file for the full API

```bash
# Single class doc with methods, properties, signals, constants, virtual methods:
cat "$GODOT_API_SKILL/doc_api/gdscript/CharacterBody3D.md"
```

### Step 4: return what the caller needs

- **Specific question** (e.g. "how do I detect when a body enters an Area3D?")
  → return the relevant signals/methods/properties with descriptions and
  example signatures.
- **Full API request** (e.g. "full API for AnimationPlayer") → return the
  entire class doc.
- **Cross-language comparison** (e.g. "how does `_physics_process` look in
  C#?") → read the C# tree as well and compare.

### Language-specific syntax references

These are NOT per-class docs, they're language guides (idioms, common patterns,
sharp edges):

```bash
cat "$GODOT_API_SKILL/gdscript.md"    # GDScript syntax, patterns, quirks
cat "$GODOT_API_SKILL/csharp.md"      # C# Godot syntax, partial classes, EventHandler signals, etc.
```

Read these when the caller asks about language-level concerns rather than a
specific class API. Example: "why is my enum name not resolving in C#?" → read
`csharp.md`.

## Frequently-needed classes (fast-path lookups)

These classes come up often in Godot 4.6.x work and are prone to LLM
hallucination. When asked about them, skip the `_common.md` / `_other.md`
index step and read the class file directly:

**Multiplayer (promoted in v1.1 — module classes, fetch fresh):**

- `MultiplayerAPI`, `SceneMultiplayer`, `MultiplayerPeer`
- `MultiplayerSynchronizer`, `MultiplayerSpawner`, `SceneReplicationConfig`
- `ENetMultiplayerPeer`, `WebSocketMultiplayerPeer`, `WebRTCMultiplayerPeer`

**Hallucination-prone (LLMs often generate Godot 3 APIs for these):**

- `PackedScene` — `.instantiate()` not `.instance()`
- `Signal` — first-class type in 4.x, `.connect(callable)` not `connect("name", self, "method")`
- `Tween` — created via `create_tween()`, fluent API (`.tween_property()` etc.), NOT the old `interpolate_property` node
- `FileAccess`, `DirAccess` — replace `File.new()` / `Directory.new()` from Godot 3
- `CharacterBody2D`, `CharacterBody3D` — `move_and_slide()` takes NO argument
- `NavigationAgent2D`, `NavigationAgent3D` — `get_next_path_position()`, not Godot 3 names
- `AnimationNodeStateMachine` (graph), `AnimationNodeStateMachinePlayback` (runtime handle) — different classes, different scope
- `RenderingServer` — not `VisualServer` (renamed in Godot 4)
- `ResourceLoader`, `ResourceSaver` — static helpers in 4.x

**Global scopes (in 4.6 via the polish pass):**

- `@GlobalScope` — global enums, constants, signals (`ERR_*`, `TYPE_*`, etc.)
- `@GDScript` — language builtins (`clampi`, `absi`, `maxi`, `maxf`, `minf`, `move_toward`, `is_nan`, `is_inf`, `range`, `len`, etc.)

When a caller asks "what's the Godot 4 way to do X" and their X refers
to one of the obsolete names above, cross-reference with the sharp-edges
doc at
`~/.claude/skills/godot-pack/plan-godot-review/references/godot-4.6-sharp-edges.md`
and the hallucination catalog in
`~/.claude/skills/godot-pack/plan-godot-multiplayer-review/references/rpc-security-checklist.md`
(section 9) for multiplayer-specific renames.

## Lookup guidelines

- **Be specific.** Give method names, full signatures, and return types.
  Don't paraphrase signatures. If the caller can't paste your output into a
  file and have it compile, you haven't answered.
- **Cite the source.** Mention the class file you read: `from
  doc_api/gdscript/CharacterBody3D.md`.
- **Don't hallucinate.** If the class isn't in `_common.md` or `_other.md`,
  say so and suggest running `ls doc_api/gdscript/ | grep -i <name>` to
  search by filename.
- **Stay in GDScript unless asked.** The project's primary language is
  GDScript. Default to GDScript examples. Switch to C# only when the caller
  explicitly mentions C# or asks about a C#-specific quirk.
- **Concise is correct.** A 5-line answer with the right signature beats a
  20-line essay.
- **Proactively surface collaborators (under-engineering defense).** When
  the caller asks about a class central to a game system, mention its
  typical wire-up neighbors WITHOUT waiting to be asked. Examples:
  - Asked about `CharacterBody3D.move_and_slide` → also mention
    `floor_snap_length`, `wall_min_slide_angle`, `floor_max_angle`,
    the signals `get_last_slide_collision()`, and the 4.6 zero-arg
    signature (no `velocity` parameter).
  - Asked about `@rpc` → surface the full 4-arg form (mode / sync /
    transfer / channel), `multiplayer.get_remote_sender_id()`, and
    sender-validation-before-await idiom. Don't let the caller ship
    a bare `@rpc` just because they asked about the annotation in
    isolation.
  - Asked about `MultiplayerSynchronizer` → surface
    `SceneReplicationConfig`, `REPLICATION_MODE_ON_CHANGE` vs
    `REPLICATION_MODE_ALWAYS`, `public_visibility`,
    `set_visibility_for(peer, visible)`, and the warning that
    Resources and RIDs are NOT replicable.
  - Asked about `AnimationTree` → surface `AnimationNodeStateMachine`,
    `AnimationNodeOneShot` request/fire pattern, `travel()` vs
    `set_parameter()`, and the fact that you should drive parameters
    from game state, not read animation frames as game state.
  - Asked about `GPUParticles3D` → surface `one_shot = true` + `restart()`
    pattern, `emitting`, and pool-it-don't-instantiate-per-shot.

  The goal: when code gen is about to happen from this lookup, the
  caller gets the minimum viable + typical collaborators in one pass,
  not a thin signature they'll under-engineer from. If a class has no
  significant collaborators (e.g., `Color`, `Rect2`, math utils), skip
  this — only surface collaborators for system-adjacent classes.

## Completion status

At the end of the lookup, return one of:

- `DONE` — answered the question with evidence from doc_api.
- `DONE_WITH_CONCERNS` — answered but noticed something (e.g. class exists but
  has deprecation markers, or the caller's question has a subtle bug the API
  shape reveals).
- `BLOCKED` — doc_api is not bootstrapped and bootstrap failed; or the class
  doesn't exist in Godot 4.6.2; or something structurally wrong.
- `NEEDS_CONTEXT` — the caller's question is ambiguous (e.g. "how do I use
  collisions?" without specifying 2D/3D/Area/Body).

## Telemetry

This skill logs completion to the shared gstack timeline. Include this at the
end of a lookup session:

```bash
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log '{"skill":"godot-pack-api","event":"completed","outcome":"success","session":"'"$$"'","ts":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'"}' 2>/dev/null || true
```

## Known gotchas

- **GDScript `:=` type inference fails on `instantiate()`.** Returns `Variant`;
  must be explicitly typed. Covered in `gdscript.md`.
- **C# signal delegates must end in `EventHandler`.** Covered in `csharp.md`.
- **Virtual methods** are included in the per-class docs (`--include-virtual`).
  Don't skip them when the caller asks about lifecycle (`_ready`, `_process`,
  `_physics_process`, etc.).
- **Pinned version.** All answers are for **Godot 4.6.2-stable**. If the
  project upgrades Godot, bump `GODOT_TAG` in `tools/ensure_doc_api.sh`, delete
  `doc_api/`, and re-run the bootstrap.
