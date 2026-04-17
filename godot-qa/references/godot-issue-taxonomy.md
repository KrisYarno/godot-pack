# Godot Issue Taxonomy

Classification for Godot 4.6.x bugs surfaced by `/godot-qa`. Mirrors the
shape of `gstack/qa/references/issue-taxonomy.md` but substitutes
Godot-specific categories for the web-focused ones.

## Severity

- **critical** — Engine cannot continue, data loss, or a core flow is
  completely blocked. Crashes, infinite loops, black screen, "can't move",
  "game never starts", RPC that writes bad state to the server. Always
  blocks ship.
- **high** — A major feature is broken with no workaround. Player can't
  jump, enemies spawn in walls, UI is unresponsive, multiplayer de-syncs.
  Blocks ship unless the feature is explicitly out of scope.
- **medium** — Feature works but with problems. Wrong sound effect plays,
  particles clip through a wall, physics tick occasionally spikes, a UI
  element is misaligned at 4K. Ship with a note or fix.
- **low** — Cosmetic. Typo, minor color drift, tween timing slightly off.
  Never blocks ship.

## Categories

### Scene tree integrity

- Null node references (`@onready` firing before the node exists, or
  referencing a node that was freed)
- Signal disconnect on free missing → "attempting to emit to freed object"
- `_ready` vs `_init` ordering mistakes (autoloads depending on other
  autoloads via `@onready`)
- `queue_free()` vs `free()` misuse (freeing mid-signal, freeing still-referenced
  nodes)
- Parent-child ordering mistakes (child `_ready` running before parent is
  initialized)
- Scene instantiation in `_init` (should be `_ready` or later)
- Duplicated node names in a single parent (Godot silently uniquifies)

### Physics

- `CharacterBody2D/3D` wall/slope/ceiling detection edge cases (especially
  `floor_max_angle`, `floor_snap_length`, `slide_on_ceiling`)
- `move_and_slide` called outside `_physics_process`
- `RigidBody` mass / gravity / linear-damp / angular-damp weirdness
- Collision layers and masks mismatched (e.g. bullets set to layer that
  nothing scans)
- Area enter/exit signal timing (the "fires twice" or "fires for frames"
  class of bugs)
- Physics tick budget overruns (> 16 ms per tick at 60 Hz)
- Static vs animatable vs kinematic body confusion

### Rendering

- Missing textures, broken import chains, `.import` cache drift
- Forward+ vs GL Compatibility differences (some shaders / light modes
  render differently)
- Z-order / depth issues (transparent things sorting wrong)
- Lighting probe / GI baking out of date
- Occlusion culling false positives (objects disappearing behind nothing)
- Post-processing artifacts (SSAO halos, bloom blow-out)
- Particles visible through walls or culled incorrectly
- `MeshInstance3D` not using instancing for repeated meshes

### Audio

- Missing sound effects (stream not loaded, path typo)
- 3D audio spatialization broken (`AudioStreamPlayer3D` vs
  `AudioStreamPlayer2D` vs `AudioStreamPlayer` confusion)
- Audio bus routing mistakes
- Loop artifacts / clicks at loop points
- Cross-fade glitches

### UI / UX

- Controls unresponsive
- Focus bugs (gamepad can't navigate a menu)
- Theme mismatches between controls
- Text overflow or clipping at certain languages / font sizes
- Responsive layout broken at non-16:9 resolutions
- Anchor / margin / grow confusion in Control nodes
- `mouse_filter` blocking events unexpectedly
- Modal dialog stealing input from the wrong layer

### Networking and multiplayer (horde shooter specific)

- RPC failures — callback never fires, or fires on the wrong peer
- Replication drift (client state differs from server state)
- Authority model confusion (client trying to do server work, or vice
  versa — most common on `MultiplayerSynchronizer`)
- Lag compensation missing for hit detection (player feels cheated)
- `MultiplayerSynchronizer` misconfiguration (replicating the wrong props,
  or missing important ones)
- **Security: RPC handlers that don't validate sender identity.** In a
  horde shooter a compromised client can call `deal_damage(target, 99999)`
  if the server trusts the call unconditionally. Flag this as **critical**.
- `scene_multiplayer.send_bytes` vs typed RPC — typed RPCs are preferred
  for clarity; `send_bytes` is easy to mess up

**Observable desync symptoms** (single-process QA can surface these;
deeper MP correctness needs `/plan-godot-multiplayer-review`):

- Position jumps (peer's character snaps back / teleports briefly) —
  indicates replication drift and snapback correction, often too
  aggressive
- Stale HUD / health display after damage application — synchronizer
  not replicating or RPC not reaching local peer
- Visual duplication (same enemy rendered twice, or phantom enemy
  after wave end) — spawner didn't despawn on disconnect, or authority
  reassignment missed
- Rubber-banding / input delay that doesn't match transport RTT —
  prediction/reconciliation not wired or mis-tuned
- "Action rejected" toast without a visible cause — authority rejected
  the RPC (rate limit, validation, unauthorized); log should show why

**Authority mismatch symptoms:**

- Local damage shows then reverts (client predicted but server
  rejected) — prediction/reconciliation loop mis-tuned or authority
  boundary unclear
- Score updates on client but not others — client-authoritative where
  server-authoritative expected
- Pickup grabbed locally but still visible to others — authority
  transition missed or not broadcast

`/godot-qa` flags these as observable symptoms but cannot prove MP
correctness — that requires a multi-peer test runner (out of scope
for v1).

### Performance

- FPS below target (30 for mobile, 60 for desktop)
- GPU overload — too many draw calls, shader too expensive, transparency
  blending
- Physics tick budget overrun (> 16 ms per tick)
- Script tick overrun (`_process` or `_physics_process` doing too much;
  often an `in node_group` loop or a bad `get_children()` scan)
- Memory leaks (unfreed nodes/resources; often signal connections holding
  strong refs)
- Particle count exceeding budget (GPUParticles vs CPUParticles choice
  matters)
- Load-time stalls on scene change (heavy instantiation in `_ready`)

### Autoload state hygiene

- Dirty state carried between scenes (autoload holds `current_level`
  reference that's freed on scene change → dangling reference)
- Singletons with no reset mechanism
- Cross-scene references to freed nodes
- Global signals not disconnected on scene change → emit-to-freed errors
- Autoload order dependency (`Foo` uses `Bar` in `_ready` but the
  `project.godot` autoload list has `Bar` after `Foo`)
- **"New game" leak** — autoload state survives restart when it
  shouldn't (observable: wave counter resumes from last session, or
  unlock state carries over)
- Heavyweight mutable Resources held on autoloads without an explicit
  `.duplicate()` → mutations leak into later sessions

### Scene transition lifecycle

Observable issues that surface during `SceneTree.change_scene_to_*`
transitions. The 4.6 `scene_changed` signal is deferred — code after
the call still runs on the OLD scene until end-of-frame.

- Visible frame of old-scene UI over new-scene content (didn't
  `await scene_changed` before hiding UI)
- Audio from old scene bleeding into new (audio bus / sfx player
  lifetime not tied to scene)
- `_process` / `_physics_process` continuing on old-scene nodes after
  transition (nodes not freed, or signals still firing)
- Null-reference errors immediately after transition (code assumed
  new scene's nodes exist when it's still on old scene)
- Transition "stutter" — scene load blocks main thread (should use
  `ResourceLoader.load_threaded_request` for heavy scenes)
- HUD / overlay doesn't reset on transition (HUD is scene-local but
  was autoloaded, or vice versa)

### Fine-detail rendering artifacts (4.7 vision — 1440p native capture)

Observable issues at pixel-level detail now catchable on Opus 4.7's
2576px-long-edge vision without downscaling. Previously these fell
below resolution threshold; 4.7's native-res pass through surfaces
them reliably.

- **Font anti-aliasing artifacts** — fringe color around glyph edges,
  subpixel rendering artifacts at small font sizes, inconsistent
  hinting between DynamicFont sizes, theme font override producing
  rasterization mismatch with HUD font
- **Sub-pixel UI misalignment** — 1-pixel grid drift between Control
  node children, half-pixel offsets from fractional anchor values,
  Container children that look aligned at 1080p but reveal 1px jitter
  at 1440p, Button themes with inconsistent border thickness
- **Particle edge bleed** — GPUParticles3D with no alpha-to-coverage
  producing harsh cutoff at particle boundaries, billboarded
  particles that tear along intersecting geometry, premultiplied-alpha
  composition errors that manifest as dark fringing
- **Shader banding** — 8-bit color precision artifacts in gradients
  (sky, fog, bloom glow), LUT-based color grading producing stepped
  transitions, baked lightmap banding at low lightmap resolution,
  tonemapping curve discontinuities
- **Texture filtering edge cases** — nearest-neighbor bleeding from
  atlases (pixel-art mis-configured), anisotropic filter off on
  textures that need it, mipmap selection artifacts on moving
  cameras (LOD popping, shimmer), sRGB-vs-linear space mismatches
  producing over-saturated or washed textures
- **Physics-interpolation stutter visible frame-to-frame** — objects
  that should interpolate between physics ticks but don't (missing
  `Node3D.get_global_transform_interpolated()`), interpolation
  snapping at physics tick boundaries, rendered-vs-physics position
  drift visible at high frame rates, camera follow using raw physics
  pos instead of interpolated

**How /godot-qa surfaces these:** screenshot capture at `--resolution=1440`
(v1.2 godot-run flag) preserves native detail through to Claude
vision. Without that, the capture is downscaled to viewport-default
and these artifacts disappear into compression noise.

**Severity calibration:** all of the above default to **medium**
severity (visible polish gaps, not functional bugs). Escalate to
**high** if the artifact is prominent in the main gameplay camera
view (e.g., crosshair font-aa fringing visible during every fire).

### Build and export (horde shooter — out of scope for v1)

- Export presets wrong
- Platform-specific shader compilation failures
- Android permissions missing
- `.gdextension` not bundled with export

Tracked for v2; not yet categorized by `/godot-qa`.
