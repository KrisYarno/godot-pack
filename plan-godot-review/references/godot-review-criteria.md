# Godot review criteria

Six dimensions to review a Godot 4.6.x plan against. Mirrors the shape of
`plan-eng-review`'s Architecture / Code Quality / Tests / Performance /
Security / Observability split but substitutes Godot-native concerns.

Each section is structured as:
- **Review focus** — what the reviewer is looking at
- **Questions** — 5–10 specific, answerable questions
- **Smells** — patterns that indicate trouble
- **Sharp edges** — language-specific (GDScript or C#) gotchas to watch for

The reviewer should pick the sections that actually apply to the plan in
front of them. Not every Godot plan needs a multiplayer authority review.
Not every UI-only plan needs a physics-tick budget review. Use judgment.

---

## 1. Scene tree composition and signal flow

**Review focus.** How the plan structures the scene tree, where responsibility
lives, which nodes own which state, and how data flows between nodes via
signals. The single biggest source of "why doesn't this work" bugs in Godot
projects is wrong-place state or wrong-direction signals.

### Questions

1. **Does the plan draw the scene tree?** A Godot plan without an ASCII
   diagram of the target scene tree is a plan that will grow surprises.
   Nodes should have a parent, a name, and a one-line role description.
2. **Where does the state live?** For each piece of state the plan
   mentions (player health, current wave, bullet pool count, input state,
   camera target), which node owns it? If state lives on a node that isn't
   in the scene on scene change, you have a dangling reference waiting to
   happen.
3. **What owns what?** Composition rule: a parent node owns its children's
   lifecycle. If a plan has a HUD node that outlives its parent scene, that
   HUD needs to be an autoload or a child of `get_tree().root`. Flag "child
   outlives parent" as a smell.
4. **Signal direction.** Which nodes emit, which connect? In Godot 4, the
   rule is: signals flow from leaves to roots (child emits, parent listens)
   or between siblings via a shared parent. Signals flowing the other way
   (parent notifies child) are smell — prefer direct method calls.
5. **Where is the autoload hygiene?** Every autoload is global state. The
   plan should list every new autoload it introduces, what state it holds,
   and how that state is reset on scene change. Missing reset logic is a
   leak waiting to happen.
6. **Scene instantiation path.** Is the plan loading scenes via `preload`
   (compile-time) or `load` (runtime)? `preload` is faster but tighter
   coupling; `load` is more flexible but hides errors until runtime. The
   plan should justify its choice.
7. **Groups and node tags.** Does the plan introduce `add_to_group` calls?
   Groups are fine for cross-cutting queries but brittle for ordering or
   ownership. If the plan uses groups as a poor person's ECS, flag it.

### Smells

- **God scene**: a single scene with 50+ nodes under one root and logic
  spread across 20+ scripts. Break it up.
- **Signal soup**: more than ~8 signals connected to a single node. Consider
  a state machine instead.
- **Orphan autoloads**: an autoload that's never referenced by name. Dead
  code. Delete or justify.
- **Circular parent/child refs**: a child stores a strong ref to its parent,
  parent stores a strong ref to the child. Memory leak in GDScript (ref
  counting + cycle = leak). In C#, GC handles it but you still have a logic
  problem.
- **Signal connected inside `_process`**: connecting signals every frame
  balloons the subscriber list. Connect once in `_ready`.

### Sharp edges

- **GDScript:** `@onready` variables evaluate in node enter-tree order. A
  child referencing a sibling's `@onready` var in its own `@onready` may
  get null. Resolve in `_ready` with an `await get_tree().process_frame`
  if you must.
- **C#:** `partial class` is required on every `GodotObject` subclass.
  Forgetting it silently breaks signal connections because source
  generators don't run.
- **GDScript:** `func _init` runs before children exist. Use `_ready` for
  anything that touches `get_children`, `has_node`, or `$Path`.
- **C#:** `SetScript()` disposes the managed wrapper; use the "temp parent"
  pattern if you're swapping a script on an existing node.

---

## 2. Lifecycle correctness

**Review focus.** The subtle interactions between `_init`, `_ready`,
`_enter_tree`, `_exit_tree`, `_process`, `_physics_process`, `queue_free`,
and `free`. Getting these wrong produces bugs that manifest on scene change,
crash, or hot-reload — and they're hard to reproduce.

### Questions

1. **Which methods does each new node define?** `_init` runs before the
   node is in the tree. `_enter_tree` runs every time the node enters a
   tree (can run multiple times if reparented). `_ready` runs once after
   all children are ready. `_exit_tree` runs on removal or free. Every new
   node should have a sentence in the plan saying which of these it uses
   and why.
2. **Does any method touch children in `_init`?** That's a bug. `_init`
   runs before children exist. Use `_ready` or `_enter_tree`.
3. **Does any node call `queue_free` mid-signal?** `queue_free` is
   deferred — the node still exists until the end of the frame, and signals
   emitted on it in the same frame may fire on a corpse. For mid-signal
   death, use `free` (immediate) with care, or set a flag and free next
   frame.
4. **Are signal connections torn down on `_exit_tree`?** Godot 4 auto-
   disconnects signals on free, but only for signals the node is
   _receiving_. Signals the node _emits_ that other nodes subscribed to
   don't auto-disconnect. If the plan has cross-scene signal connections,
   it needs explicit disconnect logic.
5. **Where does `set_physics_process` get called?** If a node sets physics
   processing in `_ready`, runs the physics process once, then frees in
   the next frame, you may get one process tick on a partially initialized
   node. Rare, but worth checking on player bodies and enemy AI.
6. **Is the main scene swapped via `change_scene_to_packed` or
   `change_scene_to_file`?** Both are deferred. Any code after the call
   still runs on the old scene. Don't do post-swap work after the call —
   put it in the new scene's `_ready`.
7. **Are `await` points preserved across frame boundaries?** `await
   get_tree().process_frame` is safe, but `await <custom signal>` can
   hang if the signal never fires (e.g. the emitter was freed mid-wait).
   The plan should have a timeout or a fallback.

### Smells

- **`func _init(): add_child(...)`**: adding children in `_init` is a
  crash waiting to happen. Move to `_ready`.
- **`queue_free` followed by method calls on the same node**: the freed
  node still exists until next frame but should be treated as dead.
- **`_process` doing heavy work every frame**: if the per-frame work
  takes more than ~0.5 ms on a fast machine, it'll chew into the
  physics-tick budget on a slow one. Move to a timer or `_physics_process`
  at a lower rate.
- **`yield` (Godot 3) still in the plan**: Godot 4 uses `await`. If the
  plan still mentions `yield`, it's been ported wrong.
- **Nested `await` with no timeout**: any `await` that can hang forever
  is a deadlock waiting to happen.

### Sharp edges

- **GDScript:** `@onready` timing with `_init` — `@onready` resolves in
  `_ready`, so don't reference it in `_init`. `_init` is "constructor for
  the script," not "node is in tree."
- **GDScript:** `:=` type inference on `instantiate()` returns Variant,
  not the scene's root node type. Must explicitly cast: `var p := (scene.
  instantiate() as PlayerBody) as PlayerBody`.
- **C#:** signals must end in `EventHandler` — `Killed` is wrong, `KilledEventHandler` is right. Source generators
  enforce this.
- **C#:** `partial` class or no signal generator. Repeat: partial, always.
- **GDScript:** polymorphic built-ins (`clamp`, `abs`, `lerp`) can accept
  int, float, Vector2, Vector3 — and silently return the wrong type. Prefer
  typed variants (`clampf`, `absf`, `lerpf`) for numbers.

---

## 3. Test plan

**Review focus.** What tests the plan writes, what they cover, and what
they leave uncovered. Godot 4.6.x has three natural test layers: **unit
tests** (GUT), **integration / scene tests** (GUT scene runner or gdUnit4's
`scene_runner`), and **visual / behavioral tests** (godot-pack's `/godot-qa`
via screenshots and vision analysis).

### Questions

1. **Is GUT set up in the project?** If not, the plan should include the
   GUT install step (git submodule add `bitwes/Gut` at `v9.6.0`). Without
   it, the review has no runnable test framework to recommend.
2. **What layer of tests for each change?** For every new script/class:
   - Pure logic → unit test (GUT, fast, many)
   - Node lifecycle / signal flow → integration test (scene runner)
   - Visual appearance → /godot-qa screenshot test
   - Multiplayer sync → manual until we have a multi-peer runner
3. **Are tests deterministic?** Randomness, timers, and physics-tick timing
   all make tests flaky. The plan should show how it pins or mocks them.
   GUT's `stub` and `double_script` help here.
4. **What's the regression test for recently-fixed bugs?** If the plan
   fixes a bug, there should be a test that fails without the fix and
   passes with it. No regression test means the bug will come back.
5. **Are physics-dependent tests using `simulate_frames`?** Unit tests
   shouldn't run the physics engine. Integration tests should, but in
   controlled frame counts (not real-time).
6. **Does the plan cover error paths?** Happy-path tests are the easy
   ones. Error paths (signal never fires, node freed before use, autoload
   missing, RPC times out) are where bugs hide.
7. **Where does `/godot-qa` fit?** For any scene with visible rendering,
   `/godot-qa` should run a screenshot check. For UI scenes, this is often
   faster than a written test assertion.
8. **Coverage target?** Godot doesn't have native coverage tools, but the
   plan can still state an aspiration: "every public method on the new
   classes has at least one test" is a reasonable bar.

### Smells

- **"We'll add tests later"**: guarantees the tests never get written.
  Push back hard — completeness with CC+gstack is cheap.
- **Giant integration test instead of small unit tests**: if the only test
  is "run the whole scene and check X", the plan is skipping the hard part
  of isolating units. Break it up.
- **Tests that depend on frame timing**: `await get_tree().create_timer(
  0.5).timeout` in a test is a flaky test. Mock the timer or use
  `simulate_frames(N)`.
- **Commented-out tests**: always a lie. Either fix or delete.

### Sharp edges

- **GUT default prefix.** Test methods must start with `test_` and test
  files with `test_*.gd`. The plan should match this or override via
  `-gtest_prefix` / `-gfile_prefix`.
- **Pending tests.** `pending("reason")` is GUT's "skip this test" — the
  plan should use this instead of commenting out, so the reason is tracked.
- **Scene runner vs manual instantiation.** GUT's scene runner manages
  `_ready`, `_process`, and `_physics_process` automatically. Manual
  `add_child(scene.instantiate())` in a test forces the test author to
  understand the full lifecycle — error-prone for new contributors.

---

## 4. Frame and GPU budget

**Review focus.** Does the plan fit in the performance envelope? At 60 fps,
every frame has a **16.67 ms budget**, split across physics, input
handling, script `_process`, rendering, and GPU work. Going over the
budget drops frames.

### Questions

1. **What's the target framerate?** 60 fps desktop, 30 fps mobile, or
   something weird like 120 fps VR? The budget changes by ~2× per halving
   of framerate. State it in the plan.
2. **Physics tick budget.** Godot 4 runs physics at 60 Hz by default.
   That gives each `_physics_process` tick ~16 ms of total work across
   all active bodies. How many active physics bodies does the plan
   introduce? At what complexity per body?
3. **Draw call count.** For 3D scenes, draw call count is the single
   biggest rendering variable. The plan should estimate: how many
   MeshInstance3D nodes are in the scene, how many unique materials, can
   any be instanced? For >1000 draw calls at 60 fps you need instancing
   (`MultiMeshInstance3D`) or the GPU will stall.
4. **Transparency discipline.** Transparent materials break instancing
   and add full-screen overdraw. How many transparent surfaces does the
   plan introduce? Are they really necessary, or can they be dithered
   opaque?
5. **Particle budget.** `GPUParticles3D` vs `CPUParticles3D`: GPU is
   faster for large counts but needs a compatible renderer. The plan
   should specify which and the max count.
6. **Occlusion culling.** Does the plan enable `OccluderInstance3D` for
   static geometry? On Forward+, occlusion culling alone can halve draw
   calls in indoor scenes.
7. **Lighting budget.** How many dynamic lights, how many baked? Dynamic
   lights + shadows are expensive; most scenes should be mostly baked
   light with 1–3 dynamic highlights.
8. **Script tick budget.** For every `_process` or `_physics_process`
   method the plan introduces, estimate the work per frame. A loop over
   `get_children()` every frame is almost always wrong; cache the list.

### Smells

- **"I'll profile later"**: profiling in advance is the only way to catch
  performance issues that cost 10× more to fix after the feature lands.
- **`_process` doing `get_tree().get_nodes_in_group(...)` every frame**:
  that's a scan of every node in the scene, every frame. Use the
  `@onready` pattern to cache the list.
- **Shader per-instance uniforms**: forces a render batch break. Use
  shader globals or per-material uniforms where possible.
- **Baked lightmaps missing from the plan when the plan adds geometry**:
  new static geometry needs the lightmap baked or it renders unlit.
  Flag as a deferred cost.
- **Particle count proportional to input (e.g. "one particle per enemy
  bullet")**: unbounded particle counts on high input = dropped frames.
  Pool or cap.

### Sharp edges

- **GDScript:** `_physics_process` has a higher-priority clock than
  `_process`. Don't mix gameplay logic between them without understanding
  the difference. Physics runs at 60 Hz; process runs at draw rate (may
  be 144+).
- **C#:** managed GC can cause periodic frame hitches on long-running
  sessions. If the plan allocates heavily in `_process` (temporary Lists,
  strings), flag it.
- **Forward+ vs GL Compatibility**: Forward+ is the modern renderer;
  Compatibility is for older hardware. Shaders written for one may not
  work on the other. The plan should state which renderer it targets.

---

## 5. Authority and cheat resistance (multiplayer)

**Review focus.** For a 3D multiplayer horde shooter, the biggest security
concern is **client trust**. Anything the client can send, the server must
validate. Anything the client computes that affects another player's state
is a vulnerability.

Not every Godot plan has multiplayer. Skip this section if the plan is
single-player. For horde-shooter work, it's load-bearing.

### Questions

1. **Who's authoritative for each piece of state?** Player position: client
   predicts, server corrects? Or server-only? Enemy health: server? Weapon
   cooldowns: server? The plan needs a column in its architecture table
   for every piece of shared state: {authority: server | client | peer}.
2. **Does every RPC validate the sender?** An `@rpc("any_peer")` callback
   that doesn't check `multiplayer.get_remote_sender_id()` against the
   expected authority is **always a critical vulnerability**. The plan
   should show the validation explicitly.
3. **Is damage dealt by the client or the server?** If a player shoots an
   enemy, the damage calculation must run on the server, full stop.
   Client-side hit detection is fine for visual feedback; the actual
   damage apply happens server-side.
4. **Lag compensation for hit detection.** Fast-paced shooters need
   server-side lag compensation ("rewind the enemy's position to what the
   shooter saw"). If the plan doesn't mention it, the shooting will feel
   like it misses even when the crosshair is dead on. Flag as a gap.
5. **Are RPCs idempotent?** A repeated packet shouldn't break anything.
   `apply_damage(5)` is not idempotent; `set_health_to(95)` is. Prefer
   authoritative state over deltas for critical state.
6. **MultiplayerSynchronizer replication properties.** Is the set of
   replicated properties explicit? Is there anything replicated that
   shouldn't be? Is anything missing that should be replicated?
7. **What's the reconciliation strategy?** When client prediction and
   server correction diverge, what does the player see? Snap? Smooth
   over N frames? The plan should state this.
8. **Peer authority vs server authority.** Godot 4 supports both. Which
   does the plan use? For competitive games, server authority is the
   default; for co-op, peer authority can be fine.

### Smells

- **`@rpc("any_peer", "call_local")` without sender validation**: the
  single most common RPC vulnerability. Flag as critical.
- **Damage dealt in client `_process`**: the client decides when the
  enemy dies. Instant cheat target. Server must own it.
- **`get_unique_id()` used to match peers**: unique IDs are per-session.
  Use persistent player IDs for stable authority.
- **State replication before spawn**: a `MultiplayerSynchronizer` on a
  node that doesn't exist on all peers yet will silently drop replication
  until the node appears. Worth flagging as "easy to debug wrong."
- **"We'll add cheat protection later"**: cheat protection after launch is
  an emergency, not a feature. Build it in.

### Sharp edges

- **GDScript:** `@rpc` annotations on methods are checked at script load,
  but RPC routing happens at runtime. A typo in a method name doesn't
  error until the call happens.
- **C#:** RPC attributes live on methods but the generator needs the
  `partial` marker on the class for them to work.
- **Transport reliability.** Godot's `ENetMultiplayerPeer` has per-RPC
  reliability settings (`TRANSFER_MODE_UNRELIABLE`, `RELIABLE`,
  `UNRELIABLE_ORDERED`). Mismatch between expected and actual is a
  nightmare to debug. Document the choice per RPC.

---

## 6. Profiling and debugging

**Review focus.** How the plan surfaces information when things go wrong.
The sprint-loop workflow depends on fast feedback — a plan that buries
errors in silent failure modes will waste hours during build + QA.

### Questions

1. **Where does the plan log errors?** `push_error` → the editor's Debug
   panel and stdout. `print_debug` → editor only. `printerr` → stdout.
   The plan should pick one and be consistent. `push_error` is the right
   default for real errors.
2. **Is there a runtime debug overlay?** For gameplay-critical values
   (player health, enemy count, fps, physics tick ms), a visible overlay
   during development saves hours of "why is this broken" debugging.
3. **Are profiler markers added for heavy code paths?** Godot 4 has a
   built-in profiler. `Performance.add_custom_monitor` adds custom
   tracked values; scripts can call `Performance.get_monitor(...)` to
   read them back. Plans that add compute-heavy work should add markers.
4. **Assertions.** `assert(cond, "message")` in GDScript is stripped in
   release builds by default. Are there any assertions that will silently
   disappear in release and leave bugs live?
5. **Log levels.** The plan should distinguish "this should never happen"
   (error) from "this is happening, just noting" (info). Mixing them
   makes logs useless.
6. **Error paths that should be loud but aren't.** Any catch-all that
   swallows errors is a smell. Either crash loudly or log loudly.
7. **Remote debugging.** For multiplayer, the plan should mention how
   it'll debug a peer that's not the local one. Shared log files?
   Remote-inspect via Godot's debugger? Just-print-everything?

### Smells

- **`push_error` for things that shouldn't be errors**: noise makes the
  error log useless.
- **`print` statements left in committed code**: either make them a real
  log with a level, or delete.
- **`assert(false, "TODO")`**: a TODO disguised as a guard. The assert
  will fire on first run and look like a real crash.
- **Silent `Error` returns**: `var err := load("..."); # err not checked`.
  In GDScript, this is easy to miss — make the plan check return codes.
- **`print_debug` in release build**: it's a no-op. Don't rely on it for
  any log that should exist in production.

### Sharp edges

- **GDScript:** `assert` is compiled out in release mode. If you want
  the check to persist, use `if not cond: push_error(...)` instead.
- **C#:** unhandled exceptions in `_process` or signal handlers can
  crash the engine. Wrap signal callbacks in try/catch if the callback
  calls into uncertain code (network, file I/O, user scripts).
- **GDScript:** `push_error` with a `Node` arg prints the path; with a
  `String` it prints the message. `push_error(node)` looks like a crash
  but just prints the node path. Confusing.

---

## Not a separate section: Security beyond multiplayer

The plan-eng-review's "Security" section covers auth, data access, API
boundaries. For Godot single-player projects, most of that doesn't apply.
For Godot projects with:

- **Cloud save / user data**: treat like any web app — authenticate the
  user, validate the payload, scope access to the user's own data
- **Mod support**: any user-loaded script is a full shell. Don't ship
  mod support without a sandboxing strategy (and Godot doesn't have
  one built in).
- **External backend calls**: same as any app — TLS, auth, rate limiting

For the horde shooter, the load-bearing security concern is covered in
section 5 (Authority and cheat resistance). Other security concerns can
be handled case by case; they don't need a dedicated `/plan-godot-review`
section.

---

## Closing notes

These criteria are written for **reviewing a plan**, not for reviewing
shipped code. A reviewer reading a plan should apply these questions and
get back a set of structured concerns to raise via `AskUserQuestion`.
The review doesn't fix the problems — it surfaces them.

For reviews of shipped Godot code, use `/godot-qa` (visual + behavioral)
and `/godot-test` (unit + integration). `/plan-godot-review` is upstream
of both.
