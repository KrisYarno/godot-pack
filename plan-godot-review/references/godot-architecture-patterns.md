# Godot architecture patterns (distilled)

Systems-level architecture reference for `/plan-godot-review`. Scope: the
"CTO role for a Godot game" — how scenes, autoloads, Resources, and signal
flows compose into a maintainable whole. Companion to
`godot-review-criteria.md` (per-feature plan review) and
`horde-shooter-patterns.md` (genre-specific patterns).

---

## Core philosophy

**The scene tree is the architecture.** There is no MVC layer above it, no
ECS layer beside it. A Godot project *is* its tree of scenes, wired by
signals, configured by Resources, held together by a small set of scoped
autoloads. Conway's Law bites hard: a messy scene tree produces a messy
codebase, because they are the same thing.

Three habits that determine whether a project scales:

- **Composition over inheritance.** Build a 30-node enemy from 5 small
  reusable components, not a 500-line Enemy.gd that extends a 400-line
  Actor.gd.
- **Signals over polling.** If a node reads state from another node in
  `_process`, it is missing a signal.
- **Data over code.** Stats, configs, and tuning values live in `.tres`
  Resources the designer can edit, not in constants embedded in scripts.
  A Godot engineer asked to add a new enemy type should be able to do it
  by duplicating a `.tres` and tweaking values, not by opening a script.

---

## Pattern 1: Custom Resources as data containers

### When to use

Reach for a Custom Resource when a designer or balancer would want to
change the value without a programmer's help:

- Stats blocks (enemy health, damage, speed, loot tables)
- Weapon configs (fire rate, damage curve, projectile scene, audio cues)
- Level / wave data (spawn schedules, boss variants)
- Item databases (one `.tres` per item, directory-globbed at load)
- Player progression tables (XP curves, skill unlocks)
- Game-side settings that designers own (not user preferences)

### How to structure

```gdscript
# res://data/enemies/enemy_stats.gd
class_name EnemyStats
extends Resource

@export var display_name: String = "New Enemy"
@export_range(1, 10000) var max_health: int = 100
@export_range(0.0, 1000.0) var move_speed: float = 4.0
@export var damage: int = 10
@export var loot_table: LootTable          # nested resource
@export_file("*.tscn") var scene_path: String
```

```gdscript
# res://actors/enemy.gd
class_name Enemy
extends CharacterBody3D

@export var stats: EnemyStats    # drag grunt.tres into the Inspector slot

var current_health: int          # MUTABLE STATE ON THE NODE, not the Resource

func _ready() -> void:
    assert(stats != null, "Enemy: stats resource not assigned")
    current_health = stats.max_health
```

Every `@export` property must have a default value. Unassigned slots
crash at first property access; put the `assert` in `_ready`.

### Common traps

- **Shared Resource mutation.** Godot caches resources by path — two
  enemies that both `load("grunt.tres")` get the *same* instance.
  Mutations from enemy A bleed into enemy B. Fix: `stats.duplicate()` on
  spawn if per-instance state is needed, or keep all mutable state on the
  Node and leave the Resource read-only.
- **Runtime state on a Resource.** `current_health` on the Resource is the
  most common Resource bug. Current HP goes on the Node; max HP goes on
  the Resource.
- **User-writable `.tres` as save format.** Resources execute code at load
  time. A malicious `.tres` is an arbitrary-code-execution vector. Use
  JSON or `ConfigFile` for player saves; Resources only for internal data
  authored by the team.
- **Autoload for pure data.** If the data has no game-thread
  responsibilities, it is a Resource, not an autoload.
- **Allocating Resources in `_process`.** Load once, reuse.

### Review questions

- Does the plan put mutable runtime state (HP, ammo, cooldowns) on the
  Node, not the Resource?
- Does any Resource serve as a save file or hold user-writable data?
- Is per-instance `duplicate()` called wherever needed?
- Does every `@export var` slot have a null-guard in `_ready`?

---

## Pattern 2: Signal bus / event bus

### When to use

An event bus — an autoload whose sole job is hosting project-wide signals
— is the right tool when a direct signal connection is awkward or
impossible:

- **Distant nodes** (HUD in CanvasLayer/UI; enemy in World/Enemies).
  No common parent owns both.
- **Dynamically instantiated nodes.** A runtime-spawned projectile needs
  to notify the HUD; the HUD cannot pre-connect to a node that does not
  exist yet.
- **Fan-out to many listeners.** Player death triggers UI, audio,
  analytics, checkpoint save, ally AI — five direct connections vs one
  `Events.player_died`.
- **Late-added systems.** Audio wiring against `Events.enemy_damaged`
  without touching gameplay code.

Do not use it when a direct signal connection works: parent-to-child,
sibling-via-parent, or `@export` reference are all simpler to trace.

### How to structure

```gdscript
# res://autoloads/events.gd — registered as "Events" autoload
extends Node

# Player lifecycle
signal player_spawned(player: Player)
signal player_died(killed_by: Node)

# Combat
signal enemy_damaged(enemy: Enemy, amount: int, source: Node)
signal enemy_killed(enemy: Enemy, killed_by: Node)
signal weapon_fired(shooter: Node, weapon: WeaponData, origin: Vector3)

# Waves
signal wave_started(wave_index: int, enemy_count: int)
signal wave_completed(wave_index: int, time_taken: float)
```

Typed signal arguments are non-negotiable. An untyped `signal player_died`
that sometimes emits with an arg and sometimes without will rot into a
debugging nightmare. Name every arg, type every arg.

```gdscript
# emitter — enemy.gd
func take_damage(amount: int, source: Node) -> void:
    current_health -= amount
    Events.enemy_damaged.emit(self, amount, source)
    if current_health <= 0:
        Events.enemy_killed.emit(self, source)
        queue_free()

# listener — hud.gd
func _ready() -> void:
    Events.enemy_killed.connect(_on_enemy_killed)

func _exit_tree() -> void:
    if Events.enemy_killed.is_connected(_on_enemy_killed):
        Events.enemy_killed.disconnect(_on_enemy_killed)
```

### Signal cleanup hygiene

Godot 4 auto-disconnects signals when the receiver is freed — but only
when the connection is stored correctly. For long-lived listeners that
outlive emitters, explicit `_exit_tree` disconnect is safer. The
`is_connected` guard prevents "attempt to disconnect a nonexistent
connection" errors.

**Freed-node gotcha.** The bus is an autoload; it never frees. Emitters
can be freed mid-frame. A signal emitted after a scene change may reach a
listener that has also been freed. Prefer emitting from `_physics_process`
or `_process`, not from `_exit_tree` or deferred callbacks. Use
`CONNECT_ONE_SHOT` when exactly one firing is needed.

### Direct-reference vs signal vs event-bus decision tree

```
NODES ARE RELATED?
    yes                         no
    │                           │
parent/child   sibling    dynamically instantiated
(known tree)   (shared     or distant
    │           parent)         │
direct call    direct signal  event bus
(method on     (emit upward,  (Events.*)
child)          parent wires)
```

Never reach into another scene via `/root/Main/Player/Health` — that path
breaks the first time someone moves a node.

### Common traps

- **Bus for everything.** Every interaction through the bus reduces it to
  a worse version of direct signals with no type safety at the call site.
  Use the bus for broadcasts, not 1:1 wiring.
- **Bus as data store.** `Events.current_score` is wrong. The bus is
  signals only; state belongs on an autoload manager.
- **Editor-connected signals without grep trail.** Code-connect everything
  in `_ready`; `grep connect` should find the whole signal graph.
- **Emitting from `_init`.** The node is not in the tree; listeners cannot
  be connected. Move to `_ready`.
- **Bus signals without a naming convention.** Pick snake_case past-tense
  verb, subject-first and enforce it.

### Review questions

- Does every cross-system event go through the bus rather than direct
  `get_node` calls to distant nodes?
- Are all signal arguments typed?
- Do long-lived listeners disconnect in `_exit_tree`?
- Is the bus carrying state (wrong) or events (right)?

---

## Pattern 3: Autoload-as-manager

### When an autoload IS appropriate

Use an autoload for:

- **Project-scoped services**: `SaveManager`, `AudioManager`,
  `SceneRouter`, `InputRemapper`.
- **Long-lived state that survives scene changes**: player progression,
  settings, session stats.
- **Cross-scene event bus** (Pattern 2).
- **True singletons**: a scene-transition overlay that must outlive both
  the old and new scene.

### When it is NOT appropriate

- Per-scene state (current wave, enemies alive, level time) — dies with
  the scene; use a scene-local manager node.
- Per-player state in local multiplayer — use a `PlayerState` node per
  player.
- Transient UI state — modal open/closed, scroll position.
- Per-entity state — health, ammo, cooldowns — on the node.
- Pure data — enemy stats, weapon configs — Resources, not autoloads.

Rule: "NEVER store highly localized, scene-specific data in autoloads —
this creates unpredictable global side effects."

### Reset hygiene on scene change / game restart

Every mutable autoload needs a `reset()` method and a documented caller:

```gdscript
# BAD: wave state bleeds across restarts
extends Node
var current_wave: int = 0
var enemies_killed: int = 0
# player restarts → change_scene_to_file → wave 7 carries into new run
```

```gdscript
# GOOD: explicit reset
extends Node
var current_wave: int = 0
var enemies_killed: int = 0

func reset_for_new_game() -> void:
    current_wave = 0
    enemies_killed = 0
    Events.game_state_reset.emit()

# main_menu.gd
func _on_start_pressed() -> void:
    GameState.reset_for_new_game()
    get_tree().change_scene_to_file("res://scenes/world.tscn")
```

### Initialization order

Autoloads initialize top-to-bottom per Project Settings → Autoload.
Rules:

- **Never access autoloads in `_init`** — they may not exist yet.
- **Order foundational autoloads first**: `Events`, `Config`, `Save`,
  then managers that depend on them.
- **Never create circular dependencies** — startup hang, no error.
- **Keep autoload `_ready` light** — no I/O or heavy computation; it
  blocks the first scene from rendering.

### Scene-local manager alternative

A `WaveManager` node under `World/Managers` lives and dies with the
world scene. No `reset()` needed; lifecycle is automatic. Prefer this
over an autoload for any state whose lifetime matches a single scene.

### Common traps

- **God autoload** (600 lines, 40 variables). Split by responsibility.
- **Autoload mutating scene node state directly.** Autoload emits an
  event; the scene handles it.
- **More than 6–7 autoloads without explicit structure.** Consolidate.
- **Autoload freed manually.** Never do this; breaks dependent autoloads.
- **Autoload that is really a Resource** (no signals, no `_process`,
  just `@export` values). Convert to a Resource.
- **Static Unity singleton pattern in GDScript.** Autoloads already
  handle this; do not reinvent.

### Review questions

- Does every autoload have a one-sentence responsibility?
- Does every mutable autoload have a documented `reset()` path?
- Is any per-scene or per-entity state incorrectly on an autoload?
- Is the autoload list ordered to avoid init-order dependencies?

---

## Pattern 4: Scene composition over deep inheritance

### The scene-as-class model

A `.tscn` is a class. Instantiating it is like calling `.new()`. Nesting
scenes inside scenes is like nesting object fields. The idiomatic pattern:
build small scenes (`Hurtbox.tscn`, `Health.tscn`, `StateMachine.tscn`,
`Inventory.tscn`) and compose them as children of a larger scene
(`Enemy.tscn`). The parent scene wires its children via signals in
`_ready`.

```
Enemy.tscn
├── CharacterBody3D   (root: physics + movement)
├── MeshInstance3D
├── CollisionShape3D
├── Hurtbox.tscn      (instanced) — emits hit(amount, source)
├── Health.tscn       (instanced) — emits died/damaged
├── StateMachine.tscn (instanced) — idle/chase/attack states
└── NavigationAgent3D

Wiring in enemy.gd _ready:
    $Hurtbox.hit.connect($Health.apply_damage)
    $Health.died.connect($StateMachine.transition_to.bind("Dead"))
    $Health.died.connect(queue_free)
```

`Hurtbox.tscn` reuses on Player, Enemy, DestructibleBarrel. `Health.tscn`
reuses on anything that can take damage. Each sub-scene has one
responsibility.

### Slot-based composition

A scene exposes a slot — typically a `Marker3D` or `Node` named
`%WeaponSlot` — where another scene is instantiated at runtime or in the
editor:

```gdscript
func equip(weapon_scene: PackedScene) -> void:
    if current_weapon:
        current_weapon.queue_free()
    current_weapon = weapon_scene.instantiate()
    weapon_slot.add_child(current_weapon)
```

Swapping weapons is two lines. Player.tscn has zero knowledge of any
specific weapon.

### Inheritance vs composition rule

Use script/scene inheritance for strict "is-a" relationships and
polymorphic dispatch (`Enemy.take_damage()` works for Goblin, Orc, Troll).
Use composition for behavior that varies independently of type: ranged vs
melee is a Weapon sub-scene, not a class fork.

**Rule of thumb:** inheritance for the *noun* (Enemy, Weapon, Ability),
composition for the *adjectives* (hurtable, healable, pathable, shootable).
When the adjective list grows past ~3, composition always wins.

Inheritance depth > 3 is a smell. At > 5 levels, the chain is almost
certainly modeling "part of" as "is-a."

### Common traps

- **Copy-paste instead of sub-scene.** Two scenes with identical Hurtbox
  children: extract `Hurtbox.tscn`.
- **Component scenes reaching into the parent.** A `Health.tscn` that
  calls `get_parent().velocity.x = 0` is not reusable. Use a signal.
- **Mixing behavior and visual in the same scene.** AI state and sprite
  animations must be separate scenes; do not call `sprite.play("die")`
  from inside an AI state script.
- **`class_name` inheritance where scene inheritance fits.** If variants
  only differ in exported values, scene inheritance is easier for
  non-programmers.

### Review questions

- Does every major game entity compose sub-scenes rather than extend a
  deep class hierarchy?
- Are reusable behaviors (health, hurtbox, state machine) extracted as
  sub-scenes rather than copy-pasted?
- Do component scenes communicate upward via signals, not by reaching
  into the parent?

---

## Pattern 5: State machine design (summary)

State machine design is covered in depth in `horde-shooter-patterns.md`.
Architecture-level concerns:

- **Two state machines, not one.** `AnimationNodeStateMachine` (visual,
  in AnimationTree) and a code-level FSM (game logic, GDScript nodes)
  must not be conflated. Communication is one-way: game FSM → animation
  parameters.
- **State machine emits signals on enter/exit** so other systems react
  without polling: `state_entered(state_name)`, `state_exited(state_name)`.
- **Resource-driven state data.** Each state's tuning values live in a
  Resource; the state script reads from it. Designers tune without code.
- **Signal-driven transitions.** States emit `finished(next_state_name)`;
  the state machine listens and transitions. States do not know about each
  other.
- **Smell:** `match current_state` chains in `_process`. Replace with
  per-state scripts.

---

## Pattern 6: Decoupling techniques

### `%Name` unique-node syntax

Mark a node "Access as Unique Name" in the editor; reference via
`%NodeName`. Path-independent within the scene. The Godot docs confirm:
*"Using get_node() to reference nodes from a script can be fragile because
if you move a node in a UI scene from one location to another, the node's
path changes."*

Prefer `%Name` over fragile path strings for any in-scene reference.

### `@export` node references

A node declares what it needs as `@export var`, and the parent scene wires
the reference in the Inspector or in its own `_ready`. No hardcoded paths,
no brittle tree assumptions.

```gdscript
class_name EnemyAI
extends Node

@export var target: Node3D
@export var nav_agent: NavigationAgent3D
@export var health_component: Health

func _ready() -> void:
    assert(target and nav_agent and health_component)
```

### Groups as informal interfaces

From the Godot docs: *"Use a group as if it were an 'interface', i.e.
assume it implements certain methods. Requires good documentation."*

```gdscript
# every hittable node: add_to_group("damageable")
func on_projectile_hit(body: Node) -> void:
    if body.is_in_group("damageable"):
        body.take_damage(damage)
```

Groups are fine for cross-cutting queries; brittle for ordering or
ownership. Flag group-as-poor-person's-ECS.

### Absolute `/root/…` paths are a smell

`get_node("/root/Main/World/Player")` depends on the scene tree having
exactly this shape. Moving `Player` under a new `World` parent breaks
every caller.

Alternatives in order of preference:

1. `%Name` (scene-unique node within the same scene)
2. `@export` reference
3. `get_tree().get_first_node_in_group("player")`
4. Event bus — emit an event and let any listener handle it
5. Service locator autoload (for long-lived services only)

Absolute-path `get_node` is acceptable only for autoloads (`/root/Events`)
— and even then, prefer `Events.signal_name` directly.

### Common traps

- **`get_parent().get_parent()` chains.** Signals upward or reparent the
  child.
- **`is_instance_valid` everywhere instead of fixing the lifecycle.**
  Per Godot forum: slow anti-pattern. Prefer clear ownership and cleanup.
- **No abstraction boundary between systems.** Enemy imports Player
  directly. Fix: Enemy fires at `target: Node3D`; Player is injected at
  scene setup.

### Review questions

- Are any absolute `/root/…` paths used outside autoload references?
- Do components receive dependencies via `@export` or injection rather
  than `get_node` paths?
- Are groups documented as informal interfaces and used only for queries,
  not ownership?

---

## Pattern 7: Configuration + tuning systems

### Config placement decision table

| Kind | Use case | Mutable at runtime? |
|---|---|---|
| `ProjectSettings` | Engine/renderer config (physics tick, MSAA, window size) | Partially |
| Resource `.tres` | Game design tuning, balance, content | No (read-only) |
| Autoload variables | Runtime session state (score, config overrides) | Yes |

**ProjectSettings** is for engine/renderer settings, not game balance.
**Resource `.tres`** is for content and balance — enemy stats, wave
definitions, weapon configs. Read-only at runtime.
**Autoload variables** are for live session state. Mutable, not persisted
unless routed through a Save system.

### Design-time vs runtime config

```gdscript
# Config autoload — layered resolution
extends Node

var balance: GameBalance = preload("res://data/game_balance.tres") # read-only
var user: UserSettings = UserSettings.new()                        # mutable

func _ready() -> void:
    user.load_from_disk()

func player_speed() -> float:
    return balance.player_walk_speed * user.difficulty_modifier
```

User settings (graphics, audio volume, keybindings, saves) are stored in
`user://` via `ConfigFile` or JSON:

```gdscript
func save_to_disk() -> void:
    var cfg := ConfigFile.new()
    cfg.set_value("audio", "master", master_volume)
    cfg.set_value("video", "fullscreen", fullscreen)
    cfg.save("user://settings.cfg")
```

**Why `ConfigFile`, not a Resource?** Resources execute code at load time.
A user-writable `.tres` is an arbitrary-code-execution vector if the user
downloads a malicious one. `ConfigFile` and JSON are safe serialization
formats. Resources are for *your* data; `ConfigFile`/JSON is for *the
user's* data.

For save files with complex data, `FileAccess.store_var()` with an
explicit dictionary is the community-recommended safe path.

**`res://` vs `user://`:** writing to `res://` at runtime works in the
editor and silently fails in exported builds. Always `user://` for runtime
writes.

### Common traps

- **Constants in scripts for tunable values.** Every
  `const PLAYER_SPEED = 5.0` is a Resource that was not made.
- **User settings as a Resource in `user://`.** Security risk; use
  `ConfigFile`.
- **ProjectSettings used for game balance.** Wrong tool.
- **No schema for save files.** Refactoring the player class breaks every
  save. Version the save format.

### Review questions

- Are designer-tunable values in Resources, not script constants?
- Is user-writable data stored via `ConfigFile` or JSON, not `.tres`?
- Are runtime writes going to `user://`, not `res://`?
- Does the save format have a version field?

---

## Pattern 8: Scene-tree organization conventions

### Top-level layout

```
Main.tscn
├── World (Node3D)
│   ├── Level
│   │   ├── Terrain
│   │   ├── Props
│   │   ├── Spawners
│   │   └── Lighting
│   ├── Entities
│   │   ├── Player
│   │   └── Enemies
│   └── Managers           (scene-local, die with the level)
│       ├── WaveManager
│       ├── EnemyPool
│       └── ProjectilePool
├── CanvasLayer (UI, layer 10)
│   ├── HUD
│   ├── PauseMenu (hidden)
│   └── DeathScreen (hidden)
└── CanvasLayer (Transitions, layer 100)
    └── FadeOverlay
```

Autoloads at `/root` (not in the scene tree): `Events`, `Config`,
`SaveManager`, `AudioManager`, `SceneRouter`, `InputRemapper`.

Principles: UI in CanvasLayer (not mixed into the world); managers close
to what they manage; pools under `World/Managers` so they die with the
level.

### Multiplayer peer layouts

**Layout A (co-op horde — preferred):** shared world, peer-owned player
nodes. Server (peer 1) spawns enemies with authority; each peer owns
their player node for input and movement; damage is server-authoritative.

```
World
├── Players
│   ├── Player_1   (authority = peer 1)
│   ├── Player_2   (authority = peer 2)
└── Enemies
    └── MultiplayerSpawner (authority = server)
```

**Layout B (competitive):** fully server-authoritative. Clients send
input RPCs; server simulates and replicates.

**MultiplayerSpawner path stability:** the spawn path must match on server
and client. Put it at a stable path early in the tree. The docs confirm:
*"MultiplayerSpawner only replicates nodes from its multiplayer authority
client's scene tree, under spawn_path."*

**Input isolation:** use a dedicated child node for player inputs, and
leave the multiplayer authority of character nodes to the server. Keeps
control and game logic cleanly separated.

### Authority boundary + event bus (load-bearing for horde shooter)

`Events.damage_dealt` emitted on the client is **cosmetic** (local hit
indicators). The actual `apply_damage` is server-authoritative and emits
`Events.enemy_damaged_confirmed` after server RPC processing. Two events,
two purposes. The cosmetic event may diverge from the authoritative one
(lag, missed shots). Never use the cosmetic event to update game state.

### Common traps

- **UI inside World.** HUD as a child of Player: moves with camera, gets
  culled offscreen. Use CanvasLayer.
- **No CanvasLayer for HUD.** HUD renders at world camera transform; pan
  the camera and HUD jitters.
- **Spawners at unstable paths in multiplayer.** Server at
  `/root/Main/World/Spawner`, client at `/root/Main/WorldA/Spawner`:
  paths mismatch; MultiplayerSpawner silently drops.
- **Single-file scene with 200+ nodes.** Split into sub-scenes.
- **Autoload owning scene-level state** (see Pattern 3).

### Review questions

- Is HUD in a CanvasLayer rather than mixed into the world?
- Are scene-local managers (WaveManager, pools) under the world scene
  rather than in autoloads?
- For multiplayer: are MultiplayerSpawner paths stable across peers?
- Is cosmetic damage event clearly separated from authoritative damage
  event?

---

## Pattern 9: Pooling

Pooling is covered in depth in `horde-shooter-patterns.md` (Patterns 1
and 2). Architecture-level questions only:

- **Who owns the pool?** Scene-local manager under `World/Managers` (dies
  with the level, correct for most cases) or autoload (persists across
  levels, needed only if enemies carry over).
- **Who instantiates vs who spawns?** Instantiation (`.instantiate()`,
  expensive) happens once in the pool at `_ready`. Spawning
  (`pool.get_and_activate(position)`) happens per wave and must be cheap.
- **Does every pooled scene have a `reset()` method?** The pool calls
  `reset()` before re-issuing. Missing reset = pooled zombies with
  leftover fire effects, stale `stats` references, dangling signals.
- **MultiplayerSpawner + pool interaction.** The Spawner must be aware of
  pooled vs freshly instantiated nodes. Confirm the pool architecture
  does not bypass MultiplayerSpawner's authority tracking.

See `horde-shooter-patterns.md` for code examples.

---

## Anti-pattern catalog

Fifteen concrete smells with before/after for quick review reference.

### 1. God autoload

**Before:** `GameManager` autoload — 600 lines, 40 variables (save path,
wave state, audio volumes, input remaps, enemy kills, all mixed).

**After:** split by responsibility:
- `GameSession` — runtime session state (wave, gold, kills)
- `SaveManager` — persistence
- `AudioManager` — audio buses and settings
- `InputRemapper` — key bindings
- `WaveManager` — scene-local node, not an autoload

### 2. Polling when a signal exists

**Before:**
```gdscript
func _process(_delta: float) -> void:
    if player.current_health != _last_health:
        health_bar.value = player.current_health
        _last_health = player.current_health
```

**After:**
```gdscript
func _ready() -> void:
    player.health_changed.connect(_on_player_health_changed)

func _on_player_health_changed(new_hp: int) -> void:
    health_bar.value = new_hp
```

### 3. Direct cross-scene node references

**Before:** `@onready var player := get_node("/root/Main/World/Player")`

**After:**
```gdscript
# Preferred: event bus
Events.player_spawned.connect(_on_player_spawned)
# Alternative: group lookup
player = get_tree().get_first_node_in_group("player")
# In-scene: scene-unique node
@onready var player: Player = %Player
```

### 4. Deep inheritance chain for game objects

**Before:**
```
Node3D → CharacterBody3D → Actor → Enemy → FlyingEnemy → RangedFlyingEnemy
(5+ levels; each override fights the previous)
```

**After:**
```
Enemy.tscn composes:
- CharacterBody3D (physics)
- Health (component)
- StateMachine (AI)
- WeaponHolder (optional)
- FlightController (optional, present for flying)
Behavior = which components are present, not which class is extended.
```

### 5. Stateful Resources mutated across scenes

**Before:**
```gdscript
# enemy_stats.gd
@export var current_health: int = 100   # mutable on shared resource
# enemy.gd
func take_damage(amt): stats.current_health -= amt  # mutates shared instance
```

**After:**
```gdscript
# enemy_stats.gd — data only
@export var max_health: int = 100
# enemy.gd — state on node
var current_health: int
func _ready(): current_health = stats.max_health
```

### 6. Autoload state leaking across game sessions

**Before:** `GameSession` autoload with `current_wave` and `kills` — no
reset. Player restarts → wave 7, 243 kills carry into the new run.

**After:** explicit `reset_for_new_game()` called from the Main Menu
"Start New Game" handler before `change_scene_to_file`.

### 7. Scene-tree `get_node` paths in production code

**Before:** `var hud = get_node("../../CanvasLayer/HUD")`

**After:**
```gdscript
@onready var hud: HUD = %HUD          # scene-unique name
# or: Events.player_action.emit(...)  # let HUD listen
```

### 8. Editor-only signal connections with no grep trail

**Before:** Node → Signals → `pressed` → Connect (editor only; invisible
to code search).

**After:**
```gdscript
func _ready() -> void:
    button.pressed.connect(_on_pressed)
# grep connect finds the whole signal graph
```

### 9. Resource shared by reference, mutated by each user

**Before:**
```gdscript
@export var stats: EnemyStats
func apply_buff() -> void:
    stats.damage += 5   # all enemies sharing grunt.tres are buffed!
```

**After:**
```gdscript
@export var stats_template: EnemyStats
var stats: EnemyStats
func _ready() -> void:
    stats = stats_template.duplicate()   # per-instance copy
```

### 10. `is_instance_valid` everywhere

**Before:** 10 `is_instance_valid` guards before every access in signal
callbacks.

**After:** fix the lifecycle. Disconnect signals in `_exit_tree`. Use
`is_instance_valid` only at genuine async boundaries (cross-frame awaits
where the emitter may have been freed).

### 11. God scene

**Before:** `MainLevel.tscn` with 50+ nodes under one root, 20+ scripts,
one 800-line `level_script.gd`.

**After:**
```
MainLevel.tscn
├── Terrain.tscn
├── Spawners.tscn
├── Lighting.tscn
├── Encounters/EncounterA.tscn
└── level_controller.gd (~100 lines, coordination only)
```

### 12. Untyped signals

**Before:** `signal player_hit` — emitters pass varying args; listeners
guess.

**After:**
```gdscript
signal player_hit(amount: int, source: Node, damage_type: StringName)
```

### 13. Circular autoload dependency

**Before:** Autoload A `_ready` needs B; Autoload B `_ready` needs A →
startup hang, no error message.

**After:** Refactor so one depends on the other unidirectionally, or route
both through the `Events` autoload that neither needs to import.

### 14. `_init` touching the tree

**Before:**
```gdscript
func _init() -> void:
    add_child(some_child)   # crash: not in tree yet
    var x = get_tree()      # crash: no tree yet
```

**After:** move everything tree-touching to `_ready`.

### 15. ProjectSettings used for game balance

**Before:** `ProjectSettings.set_setting("game/player_speed", 5.0)`

**After:**
```gdscript
# game_balance.tres holds player_speed; loaded by Config autoload
@export var game_balance: GameBalance = preload("res://data/game_balance.tres")
```

---

## Systems-level review checklist

Questions an architecture reviewer asks when evaluating a Godot codebase
or plan. Ordered by impact. Maps 1:1 to the rubric items the skill
enforces.

### State owner and lifetime (Rubric 1)

1. For every piece of state (player HP, wave number, input state, current
   weapon): which node owns it, and does that node's lifecycle match the
   state's lifetime?
2. Can the player start a new game without residual state from the previous
   run? If not, identify the leak.

### Autoload responsibility (Rubric 2)

3. For each autoload: what is its one-sentence responsibility? If you
   cannot write it, the autoload is too large.
4. Does every mutable autoload have a documented `reset()` path?
5. Is there a "god" autoload, god scene, or god script?

### System-manager integration (Rubric 3)

6. Does the plan connect to existing managers and event-bus signals rather
   than bypassing them with direct references?
7. Can a new system (analytics, audio, achievement) be added without
   touching existing gameplay code? If yes, the event bus is working.

### Resource vs runtime state (Rubric 4)

8. Are stats, configs, and tuning values in `.tres` Resources, or
   hardcoded as script constants?
9. Are Resources used read-only? Where mutated, is `duplicate()` called?
10. Is user-writable data stored in `ConfigFile` or JSON, not `.tres`?

### Signal-flow clarity (Rubric 5)

11. Does cross-system communication use typed signals or event-bus
    contracts?
12. Are all signal arguments typed?

### Event-bus restraint (Rubric 6)

13. Is the bus used for broadcasts, not 1:1 wiring and not state storage?
14. How does state change propagate between managers — signals (good),
    polling (bad), shared mutable Resources (very bad)?

### Composition boundary (Rubric 7)

15. Are custom game-entity classes composed of sub-scenes rather than deep
    inheritance chains? Inheritance depth > 3 is a smell.
16. Are reusable behaviors extracted as sub-scenes rather than
    copy-pasted?

### Lifecycle-safe wiring (Rubric 8)

17. Does every `_ready` match Godot's bottom-up order? No parent-touches-
    child in child's `_ready`. No autoload-touches-autoload in `_init`.
18. Do cross-scene signal connections disconnect in `_exit_tree`?

### Config/save boundary (Rubric 9)

19. Are design-time tuning values in Resources checked into the repo?
20. Is user-writable data in `user://` via `ConfigFile`/JSON (not `.tres`)?

### Update-loop discipline (Rubric 10)

21. For every `_process` or `_physics_process` introduced: what is the
    work per frame? Is any loop scanning the full scene tree every tick?

### Scene isolation (Rubric 11)

22. Can a major scene (Player.tscn, Enemy.tscn) be extracted and run in
    isolation? If the Player scene cannot run without its parent, it is
    too coupled.

### Multiplayer authority (when applicable)

23. Who is authoritative for each piece of shared state? Explicit answer
    per state or the game will diverge on network contact.

For deeper multiplayer review, chain to `/plan-godot-multiplayer-review`.

---

Further reading: full source links in
`research/godot-architecture-patterns.md` (archival, read-only).
