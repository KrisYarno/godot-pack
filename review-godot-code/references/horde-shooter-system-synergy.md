# Horde shooter system synergy catalog

When Claude generates Godot code for a horde shooter it typically produces a **system in isolation** — a weapon that hits but has no tracer, recoil, muzzle flash, HUD update, audio, or authority check; a player controller that moves but has no camera shake, footstep audio, animation parameter flow, input-buffering, or state-machine feedback; an enemy that takes damage but never notifies spawner, wave manager, loot system, audio, or XP. The code compiles. It doesn't feel like a game.

This catalog is the **"what else must this wire to"** axis. For every system the reviewer detects in a diff, walk the "Must wire to" table and flag anything that is neither present in the diff nor grep-findable elsewhere in the codebase.

This is not the same axis as `horde-shooter-patterns.md` (five patterns — spawning, projectile pooling, hit detection, replication, authority). Reference that for genre-patterns; use this file for cross-system wiring completeness.

## Core principle

A system in isolation feels **incomplete**. The canonical example: a hitscan weapon that calculates damage correctly but emits no `weapon_fired` signal, plays no audio, instantiates no muzzle flash, triggers no recoil, updates no HUD ammo counter, draws no tracer, and skips server validation. Every one of those missing connections is a **polish gap** — often invisible to a unit test, instantly obvious to a human playing the game.

A pro horde shooter wires **every combat action to 6-10 downstream systems**. Claude defaults to 1-2. The reviewer's job is to close the gap.

## How to use this catalog

1. Identify which systems the diff touches (weapon, player, enemy, UI, etc.).
2. For each touched system, open its entry below.
3. Walk the "Must wire to" table. For each row with severity **MUST**, confirm the connection exists **either in this diff or grep-findable in the codebase**.
4. Flag gaps with the row's "Review check" phrasing.
5. Check "Common traps" against the diff's implementation choices.
6. Run the "Grep patterns for verification" to confirm wiring at the codebase level.
7. If any "Critical-by-default trigger" fires, escalate severity one level.

Severity legend (reserved meanings — standardized across v1.1 + v1.2 catalogs):

- **CRITICAL** — always critical; exploitable, will break the game, or compromises authority. Blocks ship. (Examples: `@rpc("any_peer")` without sender validation; shared Resource mutation; client-authoritative damage.)
- **MUST** — ship blocker; system is functionally broken or systemically incoherent without it. Not necessarily exploitable but always required. Reserved for:
  - (a) Correctness (weapon → damage wire)
  - (b) Safety (fire rate gate, rate limit)
  - (c) Authority (MP validation)
  - (d) System integrity (ammo decrement emits signal — otherwise HUD stale if any HUD exists)
- **SHOULD** — professional-polish gap. Noticeable to any player but not functionally blocking. Most "feel" items live here (recoil, muzzle flash, camera shake, animation coupling).
- **OPTIONAL** — genre-dependent or stretch polish. Omit freely; noting for completeness.

**Do not inflate SHOULD to MUST just because pro games have the feature.** If a game-design choice (a pea-shooter enemy weapon with no recoil, a silenced pistol with no muzzle flash, a thrown consumable with no firing animation, infinite-ammo melee with no HUD counter) reasonably omits an item, that item is SHOULD at most. Reserve MUST for items whose absence produces a correctness bug, safety gap, authority hole, or system-integrity failure — not a feel gap.

---

## System: Weapon / Firing

A weapon has the highest synergy density of any system. A single trigger-pull must fan out to damage, recoil, aim, audio, VFX, HUD, animation, authority validation, ammo, and (multiplayer) a cosmetic fire RPC. Missing any one of these is the difference between "works" and "feels like a game."

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Damage / Health | Hitscan or projectile resolves → target's `Health.apply_damage(amount, source, hit_point)` on server | `server_apply_damage(target, amount)` via `@rpc("authority")` or server-side call after raycast | Does the fire path end in a damage application? | **MUST** (correctness) |
| Recoil (camera + weapon) | Firing shakes camera + kicks weapon mesh transform | `Events.weapon_fired.emit(self, data)` → camera listens, pushes rotation.x, decays over N frames | Is there camera kick on fire? | **SHOULD** (feel — omit for pea-shooter enemy weapons, thrown consumables, turrets) |
| Muzzle flash VFX | Particle emitter at barrel tip fires on each shot | `$MuzzlePoint/MuzzleFlash.restart()` or `GPUParticles3D.emitting = true` + reset | Is muzzle flash triggered in fire path? | **SHOULD** (firearms; optional for silenced, thrown, or beam weapons) |
| Tracer / bullet trail | Single-frame line/beam from barrel to hit point (hitscan) or pooled projectile | `TracerPool.spawn(origin, hit_point)` or `LineRenderer.draw_once(a, b)` | Does hitscan have a visible tracer? | **SHOULD** |
| Audio (fire sound) | 3D positional gunshot at barrel | `$FireAudio.play()` with `AudioStreamPlayer3D` and randomized `pitch_scale` | Does fire play audio? Is it 3D positional? | **MUST** (system integrity — silent weapon breaks audio-reactive systems like AI perception and positional awareness) |
| Audio (impact sound) | Hit surface plays material-specific impact audio | `AudioPool.play_at(hit_point, _sfx_for_material(hit.collider))` | Is there an impact sound separate from fire? | **SHOULD** |
| HUD (ammo counter) | Ammo decrements → HUD updates via signal | `ammo_changed.emit(new_ammo, max_ammo)` → HUD listens | Does HUD reflect the shot? | **MUST** if weapon has finite ammo; **N/A** for infinite-ammo melee / regenerating energy |
| HUD (hit marker) | Crosshair flash on confirmed hit | `Events.hit_confirmed.emit(target, is_kill)` → HUD pulses crosshair | Is there hit feedback? | **SHOULD** |
| Animation (fire) | AnimationTree parameter flip on fire | `anim_tree.set("parameters/fire_oneshot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)` | Does the weapon animate firing? | **SHOULD** (MUST for animated first-person viewmodels; **N/A** for static placements, area effects, event-triggered weapons) |
| Ammo / Reload system | `ammo -= 1`; at 0, force reload | Check `if ammo <= 0: reload()` in fire gate | Is there an ammo-exhausted path? | **MUST** if weapon has finite ammo; **N/A** for infinite-ammo weapons |
| Aim / ADS modifier | ADS reduces spread, modifies FOV, adjusts fire audio | `var spread := default_spread * (0.3 if is_ads else 1.0)` | Does aim state alter fire behavior? | **SHOULD** (if ADS gameplay exists) |
| Fire rate gate | `last_fire_time` check; can't fire faster than weapon's RPM | `if Time.get_ticks_msec() - last_fire_ms < fire_interval_ms: return` | Is fire rate bounded? | **MUST** (safety — prevents input-flood exploits even in single-player) |
| Camera shake | Camera jitter on fire | `Events.camera_shake_requested.emit(intensity, duration)` | Is screen shake triggered? | **SHOULD** |
| Multiplayer — fire RPC | Client request → server validates + applies damage | `@rpc("any_peer", "call_remote", "reliable", 2) func submit_fire(origin, dir, ts)` with sender validation | Is fire server-validated in multiplayer? | **MUST** (authority) |
| Multiplayer — cosmetic broadcast | Server broadcasts "shot happened" for other clients to play VFX/audio | `@rpc("authority", "call_local", "unreliable_ordered", 3) func play_fire_effects_at(origin, dir)` | Does the cosmetic event broadcast to all peers? | **SHOULD** (MUST for competitive PvP / public deployment; synchronizer-based replication of a `fire_event` flag suffices for private co-op) |
| Weapon state machine | `Idle → Firing → Recoiling → Idle` states | `state_machine.transition_to("Firing")` | Is there a weapon FSM (or is fire logic inline in `_process`)? | **SHOULD** |
| Event bus — `weapon_fired` | Broadcasts for any listener (analytics, achievements, tutorials, audio director) | `Events.weapon_fired.emit(shooter, weapon_data, origin)` | Is there a project-wide fire event? | **SHOULD** |
| Progression / XP | On kill, XP awarded via damage system | (see Health/Damage entry) | Covered in damage system | **SHOULD** |

### Common traps

- **Damage calculation on client that server trusts** — the #1 horde-shooter vulnerability. Client does hit detection, sends `apply_damage(target, 9999)`. Always server-side.
- **Muzzle flash is a scene instantiated per shot** — allocates. Use a pooled or always-present `GPUParticles3D` with `restart()`.
- **Tracer is a new mesh per shot** — pool tracers or use a single shared `LineRenderer` / `ImmediateMesh`.
- **Fire audio via `AudioStreamPlayer` (2D)** — no spatial falloff. Multiplayer peers need 3D positional audio.
- **Ammo mutated without emitting signal** — HUD goes stale. Every ammo write must emit.
- **Recoil applied to camera directly** — fights the camera controller. Use a signal, let the camera apply the delta with decay.
- **Fire rate tracked in `_process`** — use timestamps (`Time.get_ticks_msec()`), not delta accumulation (drifts across frame drops).
- **Hitscan ignores friendly fire layer** — shots hit allies. Configure collision masks per weapon.
- **No weapon authority check** — in multiplayer, any peer can call `fire()` on any player's weapon. Validate `multiplayer.get_remote_sender_id()`.
- **Weapon holds its own audio/particle children** — prefer shared pools; scene-per-weapon-per-spawn explodes the node count.

### Grep patterns for verification

```
# Is fire wired to damage?
grep -rn "apply_damage\|take_damage" [diff paths] [project]/systems/weapon

# Is there a weapon_fired event?
grep -rn "weapon_fired\|weapon_shot\|on_fire" [project]/autoloads

# Is muzzle flash triggered on fire?
grep -rn "muzzle\|MuzzleFlash\|flash.restart" [diff paths]

# Is HUD listening to ammo changes?
grep -rn "ammo_changed\|ammo.connect\|on_ammo" [project]/ui [project]/hud

# Is there a server-side fire RPC?
grep -rn "@rpc.*any_peer.*fire\|submit_fire\|request_fire" [project]

# Is recoil wired?
grep -rn "recoil\|camera_kick\|push_rotation" [project]
```

### Critical-by-default triggers

- Diff contains `raycast`, `intersect_ray`, or `shoot` with no `apply_damage` call → **MUST** escalate
- Diff mutates `ammo` without emitting a signal → **MUST** escalate
- Multiplayer project, diff adds `fire()` function, no `@rpc` annotation anywhere in file → **MUST** escalate
- Diff contains `MuzzleFlash.instantiate()` or `load("muzzle_flash.tscn").instantiate()` — allocation per shot → **MUST** escalate

---

## System: Player / Character Controller

The player controller is the player's physical and emotional surface. Every missing wire shows up as "feels bad." A controller that moves but has no footstep audio, no camera bob, no animation flow, no speed-varying FOV, no landing impact, no jump squash, and no state feedback is prototype-quality — the movement works but the player doesn't feel present.

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Camera controller | Rotation input applies to camera pitch; yaw to body | `camera.rotation.x = clamp(pitch, -PI/2, PI/2)` ; `rotation.y = yaw` | Is camera decoupled from body rotation? | **MUST** (correctness — coupled rotation causes nausea-level visual bugs) |
| Camera bob | Walking/running cycles camera Y position | `camera.position.y = base_y + sin(move_phase) * bob_amplitude` | Does movement bob the camera? | **SHOULD** |
| Camera FOV modulation | Sprint / ADS changes FOV | `camera.fov = lerp(camera.fov, target_fov, 10 * delta)` | Does sprint widen FOV? | **SHOULD** |
| Animation state | Velocity drives AnimationTree blend params | `anim_tree.set("parameters/move_bs/blend_position", Vector2(velocity.x, velocity.z).length())` | Are blendspace parameters fed from velocity? | **SHOULD** (feel — MUST for third-person / animated first-person viewmodels; N/A for disembodied FPS where player has no visible body) |
| Footstep audio | Timed impulses based on cycle position + surface material | On `_on_step()` emit → `AudioPool.play_at(feet, material_sfx)` | Are there footsteps? Are they surface-aware? | **SHOULD** |
| Jump audio | On jump start + land | `Events.player_jumped.emit(); Events.player_landed.emit(fall_velocity)` | Is there jump/land audio? | **SHOULD** (feel; N/A for games without jump mechanic) |
| Landing impact | Camera dips on hard landing | `Events.player_landed.emit(fall_height)` → camera dips proportional to height | Is there a landing effect? | **SHOULD** |
| Input / input buffer | Queue jump/dash inputs ~100 ms before they're usable (coyote time, buffered jump) | `jump_buffer_until = Time.get_ticks_msec() + 100` | Is there input buffering? | **SHOULD** |
| Health / Damage | Player has `Health` child component; damage routed via it | `$Health.apply_damage(amt, source)` | Is health a component (not an int on the player)? | **MUST** (system integrity — core combat loop needs a damage receiver) |
| Event bus — `player_spawned` | On spawn emit; HUD, camera, audio manager listen | `Events.player_spawned.emit(self)` in `_ready` after setup | Is there a spawned event? | **MUST** (system integrity — HUD/camera must wire to the player; direct lookups break respawn and MP) |
| Event bus — `player_died` | On health 0 emit; HUD shows death screen, audio plays sting, spawner pauses | `$Health.died.connect(func(): Events.player_died.emit(self, killed_by))` | Is death broadcast? | **MUST** (system integrity — respawn, death UI, and wave pause all depend on this) |
| HUD (health, stamina, ammo) | Each stat change emits to HUD | `health_changed`, `stamina_changed`, `ammo_changed` signals | Do all player stats push to HUD? | **MUST** for health (if HUD exists); **SHOULD** for stamina/ammo (N/A for games without those stats) |
| Weapon holder / slot | `%WeaponSlot` holds current weapon; `equip(PackedScene)` swaps | `current_weapon.queue_free(); current_weapon = scene.instantiate(); weapon_slot.add_child(current_weapon)` | Is weapon held in a slot (not hardcoded)? | **SHOULD** (architecture; MUST for games with weapon swapping; N/A for single-weapon characters) |
| Multiplayer authority | `set_multiplayer_authority(name.to_int())` in `_enter_tree`; input only runs if `is_multiplayer_authority()` | `func _physics_process(d): if not is_multiplayer_authority(): return` | Is input gated by authority? | **MUST** (if MP) |
| Multiplayer — remote interpolation | Remote peer's player interpolates between snapshots, does not run input | Interpolation buffer on `MultiplayerSynchronizer` update signal | Do remote players interpolate? | **MUST** (if MP) |
| Multiplayer — client prediction + reconciliation | Local player predicts; server sends corrections | Input history, `reconcile` RPC (see mp-patterns §6) | Is there a reconciliation RPC? | **SHOULD** (if MP) |
| Respawn system | On death, timer → respawn at spawn point | `Events.player_died.connect(func(p, by): spawn_timer.start())` | Is there a respawn path? | **MUST** (system integrity — permadeath is the only alternative and it's a design choice, not a default) |
| State machine | `Idle/Moving/Sprinting/Jumping/Falling/Dead` | Per-state scripts with `state_entered/exited` signals | Is there a player FSM? | **SHOULD** |
| VFX — movement dust | Poof on land, dust trail on sprint | `$DustEmitter.emitting = is_sprinting` | Are there movement VFX? | **OPTIONAL** |
| Progression / XP | Player holds `XpComponent`; listens to `Events.enemy_killed` filtered to self | `Events.enemy_killed.connect(func(e, by): if by == self: xp.add(e.xp_value))` | Does the player accumulate XP? | **MUST** (if progression exists) |

### Common traps

- **`_input` and `_physics_process` doing the same thing** — movement inputs belong in `_physics_process` with `Input.get_vector()`, not `_input` with `InputEventAction`. Use `_input` only for buttons with discrete semantics (pause, menu).
- **No `is_multiplayer_authority()` gate** — every peer's player runs input locally. They all move when one player presses W.
- **Rotation applied to both body and camera** — camera rolls with body, feels nauseating.
- **Velocity calculated without `move_and_slide()`** — lose collision.
- **Health as an int on the Player node** — not reusable. Extract `Health.tscn` component.
- **Landing signal fires every `_physics_process` frame while on floor** — emit only on `is_on_floor()` transition (was-in-air → now-on-floor).
- **Footstep timing in `_process`** — couple to animation event or phase-based timer, not naive frame delta.
- **Ammo/health on autoload** — player-specific state belongs on the player. Autoloads are for session/project state.
- **Spawn position hardcoded** — use `SpawnPoint` nodes in scene, pick via group query.

### Grep patterns for verification

```
# Is the player decoupled from input in MP?
grep -rn "is_multiplayer_authority\|multiplayer.get_unique_id" [project]/player

# Is there a health component?
grep -rn "class_name Health\b\|extends Health\b" [project]

# Does the player emit on death?
grep -rn "player_died\|on_death\|Events\.player" [project]/autoloads [project]/player

# Is there camera bob?
grep -rn "bob\|head_bob\|camera_bob" [project]/player [project]/camera

# Is there input buffering?
grep -rn "jump_buffer\|coyote\|input_buffer" [project]/player
```

### Critical-by-default triggers

- Diff adds movement code with no authority check in a multiplayer project → **MUST** escalate
- Diff mutates `health` int directly on player without a `Health` component or signal emission → **MUST** escalate
- Diff adds `_input` handler that applies direct movement (instead of `_physics_process` with `Input.get_vector`) → **SHOULD** escalate

---

## System: Enemy

Enemies are the density hero of a horde shooter. One enemy generates 20+ events over its lifetime: spawn, waves, AI state changes, pathfinding events, perception (player seen/lost), attack, damaged, killed, loot drop, XP grant, corpse cleanup, pool return. Missing wires here show up as silent deaths, stuck AI, no loot, no XP, broken waves.

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Health / Damage | Enemy has `Health` component; `damaged` / `died` signals | `$Health.died.connect(_on_died)` | Is damage routed through Health component? | **MUST** (correctness — enemy that can't die breaks the core loop) |
| Event bus — `enemy_spawned` | Spawner emits; wave manager, audio, HUD count listen | `Events.enemy_spawned.emit(self)` in `_ready` | Is spawn broadcast? | **SHOULD** (wave manager usually tracks via its own spawn path; event bus is nice-to-have for audio/analytics) |
| Event bus — `enemy_damaged` | Damage component emits; hit marker, audio, analytics listen | `Events.enemy_damaged.emit(self, amount, source)` | Is damage broadcast globally? | **SHOULD** |
| Event bus — `enemy_killed` | On health 0 emit; spawner decrements count, XP grant, loot spawn | `Events.enemy_killed.emit(self, killed_by)` | Is kill broadcast? | **MUST** (system integrity — wave completion, XP grant, and loot drop all hang off this) |
| EnemySpawner / pool | On death, return to pool, NOT `queue_free` | `EnemyPool.return_to_pool(self)` | Does death return to pool (not queue_free)? | **MUST** (system integrity — a horde shooter without pooling GCs into a stutter-fest at wave 3) |
| Wave manager | Kill count feeds wave completion | Listens to `Events.enemy_killed` | Does the kill update wave state? | **MUST** (correctness — without this, waves never complete) |
| Loot / pickup system | On kill, roll loot table, drop pickup | `LootSystem.try_drop(stats.loot_table, global_position)` | Is there a loot drop path? | **SHOULD** |
| Progression / XP | On kill, grant XP to killer | Player's XP component listens to `enemy_killed` filtered by `killed_by == self` | Is XP granted on kill? | **MUST** (if progression exists) |
| NavigationAgent3D | Movement uses `NavigationAgent3D.get_next_path_position()` | `var next := nav_agent.get_next_path_position(); velocity = (next - global_position).normalized() * speed` | Is navigation used (not direct move-toward-player)? | **SHOULD** (feel/correctness — MUST for any map with obstacles; SHOULD for arena maps; N/A for flying enemies with direct-path AI) |
| Animation state | `Idle/Walk/Run/Attack/Hit/Die` fed by FSM state + velocity | `anim_tree.set("parameters/state/transition_request", "Attack")` | Is animation tree wired to AI state? | **SHOULD** (feel — N/A for static turret/orb-type enemies, projectile-only enemies, or prototyping with placeholder meshes) |
| Audio (attack, damage, death) | 3D positional on each event | `$AttackAudio.play()` | Is there death/attack audio? | **SHOULD** |
| VFX (hit, death) | Blood particle on damage, death effect on kill | `BloodPool.emit_at(hit_point, normal)` | Are there hit particles? | **SHOULD** |
| State machine | Idle / Chase / Attack / Stunned / Dead | Per-state scripts | Is AI in a FSM (not match-in-process)? | **SHOULD** (architecture; simple enemies can live with inline `match state:` — MUST only if 4+ states or complex transitions) |
| Perception system | Sees player via `RayCast3D` or dot-product to direction | `perception.target_visible` signal or query | Does the enemy detect player properly (not omniscient)? | **SHOULD** |
| Reset logic | `reset()` method called by pool before re-issue | `func reset(): current_health = stats.max_health; state.transition_to("Idle"); modulate = Color.WHITE` | Is there a `reset()` method for pooled enemies? | **MUST** (correctness — pooled enemies without reset come back half-dead, red-tinted, or mid-attack) |
| Multiplayer authority | Server (peer 1) always authoritative | `set_multiplayer_authority(1)` on spawn | Is server authority set? | **MUST** (if MP) |
| Multiplayer — replicated state | `MultiplayerSynchronizer` replicates position (ALWAYS), health (ON_CHANGE), alive flag | Replication config per enemy scene | Is replication configured? | **MUST** (if MP) |
| Multiplayer — lag compensation group | Add to `lag_compensated` group | `add_to_group("lag_compensated")` in `_ready` | Is enemy in lag-comp group? | **MUST** (if MP PvP/hit-comp) |
| Stats Resource | All tuning values (health, speed, damage) in `.tres` | `@export var stats: EnemyStats` + null-guard, and `stats = stats.duplicate()` if mutated per-instance | Is tuning data in a Resource, duplicated on spawn if mutated? | **MUST** (correctness — shared Resource mutation causes global buff/debuff leaks across all enemies) |
| Group membership | `add_to_group("enemy")`, `add_to_group("damageable")` | In `_ready` | Is the enemy queryable? | **MUST** (system integrity — weapons, perception, and AoE queries rely on groups; direct node lookups break in MP/pooling) |

### Common traps

- **`queue_free()` on pooled enemy** — pool member gone forever. Use return-to-pool state flag.
- **Enemy stores own stats without `duplicate()`** — shared Resource mutated; all enemies buff together. Duplicate in `_ready`.
- **AI uses `get_node("/root/Main/World/Player")`** — breaks when player moved. Query by group.
- **Enemy instantiates its own attack projectile without pool** — allocation spike in boss fights.
- **No `reset()` method** — pooled enemies come back with leftover health, fire effects, modulate tint.
- **`match current_state` in `_process`** — scales poorly. Extract state machine.
- **`_physics_process` re-acquires the nav target every frame** — cache the target; recompute path on a timer, not every tick.
- **Pathfinding runs client-side in MP** — desyncs. Run AI on server only; replicate position.
- **`enemy_killed` emitted before `queue_free`/return-to-pool** — listeners holding a reference see an invalid node. Emit, then tree-exit.
- **No collision layer separation** — shots intended for enemies hit destructibles and vice versa.

### Grep patterns for verification

```
# Is enemy using a pool?
grep -rn "return_to_pool\|pool\.get\|EnemyPool" [project]

# Is there a Health component on the enemy scene?
grep -rn "class_name Health\b" [project] && glob "**/enemy*.tscn"

# Is enemy_killed broadcast?
grep -rn "enemy_killed\|on_enemy_killed" [project]/autoloads

# Is stats a Resource?
grep -rn "@export var stats" [project]/enemies

# Is nav agent used?
grep -rn "NavigationAgent3D\|nav_agent\.get_next" [project]/enemies
```

### Critical-by-default triggers

- Diff adds enemy death path with `queue_free()` call (and project has a pool system) → **MUST** escalate
- Diff mutates `stats.max_health` directly (shared Resource write) → **MUST** escalate
- Multiplayer project, diff adds enemy AI logic with no `multiplayer.is_server()` gate → **MUST** escalate

---

## System: Multiplayer Session

Session code threads through every other system. A session that starts but has no auth callback, no clock sync, no join-snapshot handshake, no disconnect cleanup, and no rate limiters will drift, desync, and leak state across reconnects.

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Transport creation | ENet (native), WebSocket (web), or WebRTC (browser P2P) | `peer.create_server(PORT, MAX); multiplayer.multiplayer_peer = peer` | Is transport created + assigned to `multiplayer`? | **MUST** (correctness — no transport, no multiplayer) |
| `peer_connected` handler | Server-side: build join snapshot, `ready_for_snapshot` handshake | `multiplayer.peer_connected.connect(_on_peer_connected)` | Is connect handled? | **MUST** (correctness — without this, joiners connect but never receive state) |
| `peer_disconnected` handler | Server-side: cleanup all peer-keyed state | Per-peer cleanup — player node, inventory, rate limiters, owned pickups | Is disconnect fully cleaned up? | **MUST** (system integrity — leaks memory and desyncs state across reconnects) |
| `connection_failed` / `server_disconnected` | Client-side: return to menu with error | `multiplayer.server_disconnected.connect(_on_server_disconnect)` | Are client-side failure paths handled? | **MUST** (correctness — unhandled disconnect leaves client in broken zombie state) |
| Auth callback | Public servers validate JWT/session before accept | `multiplayer.auth_callback = _auth_incoming` | Is there an auth callback (public) or a reason not to have one (LAN)? | **SHOULD** (MUST for public internet servers; N/A for LAN/private-code multiplayer) |
| Clock sync | `_sync_ping` / `_sync_pong` at connect + every 10s | `func server_time() -> int: return Time.get_ticks_msec() + _clock_offset_ms` | Is clock sync implemented? | **MUST** if lag compensation, client prediction, or timestamp-validated RPCs exist; **N/A** for simple RPC-ping-pong games |
| Join-in-progress snapshot | `ready_for_snapshot` RPC client→server; server sends full snapshot | `_receive_join_snapshot.rpc_id(id, _build_join_snapshot())` | Is there a join handshake? | **MUST** if mid-game joining is allowed (horde waves in-progress); **SHOULD** for lobby-only games where everyone joins pre-game |
| MultiplayerSpawner | Dynamic nodes (enemies, pickups) under stable `spawn_path` | `$Enemies/MultiplayerSpawner` with auto-spawn list | Is there a spawner for dynamic nodes? | **MUST** (correctness — required for enemies/pickups to exist on clients in MP) |
| MultiplayerSynchronizer (per entity) | Replicated entities have child synchronizer | See `horde-shooter-patterns.md` §4 | Are replicated entities wired? | **MUST** (correctness — without this, clients see static/frozen entities) |
| Rate limiters | Per-peer token buckets for hot RPCs (fire, ability) | `RpcRateLimiter.new(20.0, 30.0)` + drop on disconnect | Are hot RPCs rate-limited? | **MUST** if public internet server (safety — input-flood DoS); **SHOULD** for LAN/friends-only |
| Host migration policy | Explicit: dedicated server, listen-server-ends-on-host-drop, or hand-rolled migration | Documented in session controller | Is policy explicit? | **SHOULD** |
| UI — connection state | HUD/menu shows connected/disconnected/reconnecting | `Events.connection_state_changed.emit(state)` | Is connection state surfaced to UI? | **SHOULD** (feel — silent disconnects confuse players but don't break correctness; MUST for games with competitive lobbies) |
| Event bus — `peer_joined` / `peer_left` | Session broadcasts; UI, chat, audio listen | `Events.peer_joined.emit(peer_id); Events.peer_left.emit(peer_id)` | Are peer events broadcast? | **SHOULD** |
| Lag compensation buffer | Server-side `_physics_process` snapshot of all `lag_compensated` nodes | See `horde-shooter-patterns.md` §7 | Is there a position history buffer? | **MUST** if server-side hit validation on moving targets (authority/correctness); **N/A** for static/stationary targets or client-auth hit-detection (itself a separate correctness issue) |
| Wave manager | Server owns wave state; replicates via synchronizer or reliable RPC | Server emits `wave_started`; client listens | Is wave state replicated to new peers? | **MUST** (authority — clients must not run their own wave timer; causes desync) |
| Save / session stats | On disconnect, persist per-peer stats | `_persist_session_stats(id)` in disconnect handler | Are stats persisted? | **OPTIONAL** |

### Common traps

- **Client runs server logic because `multiplayer.is_server()` check missing** — enemies AI on every client, 4x CPU, desync.
- **`@rpc` with no explicit mode/sync/transfer/channel** — default is `authority, call_remote, unreliable, 0`. Surprise drops.
- **`peer_disconnected` cleanup missing rate-limiter drops** — dropped peers leak memory.
- **No `ready_for_snapshot` handshake** — server RPCs fire before scene loads; silently drop.
- **MultiplayerSpawner with unstable `spawn_path`** — server `/root/Main/World/Enemies`, client `/root/Main/WorldB/Enemies`. Silent fail.
- **All tick-rate state uses `REPLICATION_MODE_ALWAYS`** — bandwidth crisis. Only position/velocity need it.
- **`public_visibility = true` defeats AoI** — the default is visible-to-all. Set to `false` if using visibility filters.
- **Clock sync not run periodically** — drift accumulates; lag comp becomes wrong.
- **No `auth_callback` on public server** — anyone can join with any peer_id claim.
- **Player node spawned before `set_multiplayer_authority`** — peer owns a node they shouldn't.

### Grep patterns for verification

```
# Is there a peer lifecycle wire?
grep -rn "peer_connected\|peer_disconnected" [project]

# Is there auth?
grep -rn "auth_callback\|complete_auth" [project]

# Any bare @rpc?
grep -rn "^@rpc$\|@rpc()\s*$" [project]

# Clock sync?
grep -rn "clock_offset\|sync_ping\|server_time()" [project]

# Rate limiters?
grep -rn "RpcRateLimiter\|rate_limit\|token_bucket" [project]
```

### Critical-by-default triggers

- Diff adds `@rpc("any_peer")` with no `get_remote_sender_id()` check → **MUST** escalate (chains to `/plan-godot-multiplayer-review`)
- Diff creates `ENetMultiplayerPeer` with no `peer_disconnected` handler visible in file → **MUST** escalate
- Diff configures `MultiplayerSynchronizer` with `REPLICATION_MODE_ALWAYS` on a non-position/velocity property → **SHOULD** escalate

---

## System: EnemySpawner / Wave System

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Enemy pool | Spawner requests from pool, doesn't instantiate at runtime | `var enemy := EnemyPool.acquire(enemy_type)` | Is pool used? | **MUST** (system integrity — horde spawns without pooling stutter and GC-spike) |
| Spawn markers | `Marker3D` nodes in scene, grouped, filtered by LOS + distance | `get_tree().get_nodes_in_group("enemy_spawner")` | Are spawns location-aware (not random)? | **SHOULD** (feel — random-in-radius spawns work but clump and spawn in player's face; N/A for procgen maps with their own spawn logic) |
| Wave config Resource | Wave definitions in `.tres` (enemy counts, types, pacing) | `@export var waves: Array[WaveConfig]` | Is wave data in Resources? | **SHOULD** (architecture; hardcoded arrays work for prototypes — MUST once wave count grows past ~5 or designer-tunable) |
| Event bus — `wave_started` | Emit on wave begin; HUD, audio director, analytics listen | `Events.wave_started.emit(wave_index, total_enemies)` | Is wave start broadcast? | **MUST** (system integrity — HUD/audio/director all hang off this) |
| Event bus — `wave_completed` | Emit on last enemy of wave killed | `Events.wave_completed.emit(wave_index, time)` | Is wave complete broadcast? | **MUST** (correctness — needed to advance to next wave / trigger between-wave logic) |
| Kill tracking | Listens to `Events.enemy_killed`; decrements counter | `Events.enemy_killed.connect(_on_enemy_killed)` | Is kill count wired to wave logic? | **MUST** (correctness — wave progression depends on it) |
| HUD | Wave number + remaining count | `wave_state_changed.emit(wave, remaining)` | Is HUD updated? | **SHOULD** (feel — players need to know how many are left, but it doesn't block ship; MUST if game has wave-timed tension mechanics) |
| Audio director | Wave transitions play cue | On `wave_started` → `AudioManager.play_wave_cue(index)` | Does audio shift with waves? | **SHOULD** |
| Pickup / loot | Between-wave loot drops at shop / drop points | `LootSystem.spawn_wave_drops()` on `wave_completed` | Are between-wave rewards wired? | **OPTIONAL** |
| Multiplayer — server-only | Server spawns; clients receive via `MultiplayerSpawner` | `if not multiplayer.is_server(): return` at top of `_spawn()` | Is spawn server-gated? | **MUST** (if MP) |
| Difficulty scaling | Wave index modulates enemy stats (via Resource duplicate + override) | `stats.damage = base_damage * (1.0 + 0.1 * wave_index)` | Is there wave difficulty scaling? | **SHOULD** |
| Game state / scene manager | On last wave completed, transition to victory scene | `Events.game_won.emit()` or `SceneRouter.change_to("victory")` | What happens after final wave? | **MUST** if game has a defined "end" (correctness); **N/A** for endless/roguelike horde loops where final wave never fires |

### Common traps

- **Spawning in `_process` every frame** — use timers or on-demand calls.
- **Spawn positions via `randf_range()` around player** — clumps, enemies in player's face.
- **Wave counter on an autoload that doesn't reset** — previous run's wave carries into new game.
- **No LOS check** — enemies appear in front of player.
- **Client spawns independently in MP** — duplicates on server; desync.
- **`wave_started` emitted before enemies actually ready** — HUD shows "Wave 5" before any enemy exists.

### Grep patterns for verification

```
grep -rn "wave_started\|wave_completed\|wave_index" [project]/autoloads
grep -rn "class_name WaveConfig\b" [project]
grep -rn "get_nodes_in_group.*spawner" [project]
```

### Critical-by-default triggers

- Diff uses `instantiate()` in spawn path when project has a pool → **MUST** escalate
- Diff adds wave logic in an autoload without `reset()` method → **MUST** escalate

---

## System: Health / Damage

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Event bus — `damaged` / `died` (local) | Node-level signals, NOT project-wide | `signal damaged(amount: int, source: Node)` on component | Are signals typed? | **MUST** (system integrity — Health without signals silently updates and HUD/VFX/audio never fire) |
| Event bus — `enemy_damaged` / `player_damaged` (project) | Component emits local; owner re-emits global | `damaged.connect(func(amt, src): Events.enemy_damaged.emit(owner, amt, src))` | Is damage visible globally? | **SHOULD** |
| HUD | Player health bar listens to player's Health signals | `Events.player_damaged.connect(_on_player_damaged)` | Is HUD wired? | **MUST** if HUD exists (system integrity — stale health bar = incoherent); **N/A** if HUD hasn't been built yet |
| VFX (hit feedback, blood) | On damage, emit particle at hit point with normal | `BloodPool.emit_at(hit_point, normal)` | Is there a damage VFX? | **SHOULD** |
| Audio (hit, death) | 3D positional on damage + death | `$HitAudio.play_random()` | Is there hit/death audio? | **SHOULD** |
| Hit marker (shooter HUD) | On damage, source's HUD pulses crosshair | `Events.hit_confirmed.emit(source, target, is_kill)` | Is there hit confirmation feedback? | **SHOULD** |
| Modulation / hit flash | Mesh briefly modulated red | `tween.tween_property(mesh, "modulate", Color.RED, 0.05).then(Color.WHITE, 0.15)` | Is there hit flash? | **SHOULD** |
| Death handler | Subscribe to `died`; run death animation, emit `enemy_killed`, return to pool | `died.connect(_on_died)` | Is there a death path? | **MUST** (correctness — without this, dead enemies linger or never trigger XP/loot/wave progression) |
| Progression / XP | On `enemy_killed`, grant XP to `killed_by` | `Events.enemy_killed.connect(_on_enemy_killed)` on XP component | Does kill grant XP? | **MUST** (if progression) |
| Multiplayer authority | Only server writes health; clients read replicated value | `if not multiplayer.is_server(): return` in `apply_damage` | Is damage server-authoritative? | **MUST** (if MP) |
| MultiplayerSynchronizer | `current_health` replicated `REPLICATION_MODE_ON_CHANGE` | Replication config | Is health replicated? | **MUST** (if MP) |
| Invulnerability timer | Post-hit invuln window prevents damage spam | `if Time.get_ticks_msec() < invuln_until: return` | Is there I-frames? | **SHOULD** |
| Damage types / resistances | `apply_damage(amount, type)` routes through resistance table | `final := amount * resistances.get(type, 1.0)` | Are damage types modeled? | **OPTIONAL** |

### Common traps

- **Damage as delta (`apply_damage(5)`) in MP without state reconciliation** — packet loss drifts. Prefer state set (`set_health(95)`) via server.
- **Health mutated without emitting signal** — HUD/VFX never update.
- **Death emitted after `queue_free`** — listeners see invalid node. Emit, then free.
- **No "killed_by" tracking** — can't attribute kills for XP, achievements, leaderboards.
- **`took_damage` is untyped** — listeners can't destructure safely.

### Grep patterns for verification

```
grep -rn "class_name Health\b" [project]
grep -rn "signal died\|signal damaged" [project]
grep -rn "apply_damage\|take_damage" [project]
```

### Critical-by-default triggers

- Diff writes `health = X` without emitting → **MUST** escalate
- Multiplayer project, diff has `apply_damage` without `is_server()` gate → **MUST** escalate

---

## System: Pickup / Loot

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Loot table Resource | Drop chances, item types, tier | `@export var loot_table: LootTable` | Is loot data in Resource? | **SHOULD** (architecture; hardcoded table arrays work for early prototyping — MUST if designer-tunable or more than ~3 item types) |
| Player detection | `Area3D` body_entered → `_on_body_entered(Node)` | `$PickupArea.body_entered.connect(_on_body_entered)` | Is there a trigger area? | **MUST** (correctness — the pickup needs a detection mechanism; alternative "E to interact" raycast also counts) |
| Group-check (`player`) | Only players pick up (not enemies, corpses) | `if not body.is_in_group("player"): return` | Is body filtered? | **MUST** (correctness — unfiltered pickups get eaten by enemies/ragdolls/projectiles that touch the area) |
| Player inventory / stat | Pickup grants resource to player | `body.ammo_component.add(amount)` or `Events.pickup_collected.emit(body, self)` | Does pickup do anything? | **MUST** (correctness — a pickup that grants nothing is a bug) |
| Event bus — `pickup_collected` | Emit for HUD, audio, analytics, tutorial | `Events.pickup_collected.emit(player, pickup_type, amount)` | Is collection broadcast? | **SHOULD** (feel — direct method calls on player work; event bus is cleaner but not a blocker) |
| Audio | Positional pickup jingle | `AudioPool.play_at(global_position, pickup_sfx)` | Is there audio? | **SHOULD** |
| VFX | Sparkle / glow / collect particle | `$CollectFX.emitting = true` before `queue_free` | Is there a collect VFX? | **SHOULD** |
| HUD popup | Floating text "+5 ammo", resource icon blink | `HUD.show_pickup_toast(pickup_type, amount)` | Is there visual feedback? | **SHOULD** |
| Multiplayer authority | Server-authoritative; client requests pickup | `@rpc("any_peer") func request_pickup()` with sender == toucher | Is pickup server-refereed? | **MUST** (if MP) |
| Despawn policy | After pickup or TTL, return to pool (not `queue_free` in pool contexts) | Pool-managed | Is there a despawn path? | **MUST** (system integrity — uncollected pickups accumulating in the map breaks pool discipline and leaks memory) |
| Magnet / attraction (if genre has it) | When player within range, pickup homes toward player | `global_position = global_position.move_toward(player.global_position, speed * delta)` | Is magnet wired? | **OPTIONAL** |

### Common traps

- **Body filter missing** — enemies trigger pickups.
- **Pickup `queue_free` raced by multiple clients in MP** — dupe or lost pickups. Server refs.
- **Pickup modifies shared Resource** — buffs persist across runs.
- **No event broadcast** — UI/audio silent on pickup.

### Grep patterns for verification

```
grep -rn "pickup_collected\|on_pickup" [project]
grep -rn "is_in_group(\"player\")" [project]/pickups
```

### Critical-by-default triggers

- Multiplayer project, pickup `queue_free`s without server authority check → **MUST** escalate

---

## System: Camera

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Player rotation | Pitch on camera, yaw on body | See Player entry | Is rotation split? | **MUST** (correctness — coupled rotation rolls the camera with body motion, causes nausea) |
| Recoil (from weapon) | Listens to `Events.weapon_fired`; pushes rotation.x | `rotation.x += recoil_amount; then tween.back_to(base_rotation)` | Is recoil received? | **SHOULD** (feel — omit for pea-shooter/beam/thrown weapons; MUST for kinetic firearms where absence is jarring) |
| Camera shake | Listens to `Events.camera_shake_requested`; shakes intensity-based | Additive noise offset that decays | Is shake wired? | **SHOULD** |
| FOV modulation | Speed/ADS change FOV | Lerp `fov` per frame toward target | Is FOV dynamic? | **SHOULD** |
| Bob | Walking/running cycle | Sinusoidal Y offset | Is bob wired? | **SHOULD** |
| Landing dip | Listens to `Events.player_landed`; dips Y briefly | `tween.tween_property(self, "position:y", dip_y, 0.1)` | Is landing felt? | **SHOULD** |
| Aim down sights | ADS lerps to weapon's ADS anchor | Lerp transform toward `%ADSAnchor` | Is ADS wired? | **SHOULD** (if ADS gameplay exists) |
| Death camera | On `Events.player_died`, detach, orbit body or switch to ragdoll | `reparent(get_tree().root); rotate_around(player.global_position, ...)` | Is death camera handled? | **SHOULD** |
| Multiplayer | Camera local-only; never replicated | No `MultiplayerSynchronizer` on camera | Is camera strictly local? | **MUST** (if MP) |
| Render layers | Viewmodel on separate layer from world | `cull_mask` configured | Is viewmodel isolated? | **OPTIONAL** |

### Common traps

- **Camera replicated across network** — bandwidth waste, jitter for remote player.
- **Recoil fights controller** — recoil writes `rotation.x`, controller writes `rotation.x`, they overwrite. Use additive layer or apply to parent pivot.
- **Bob drifts over time** — reset phase on stop.
- **Shake never decays** — permanent jitter.

### Grep patterns for verification

```
grep -rn "Camera3D\|fov\|camera_shake\|recoil" [project]
grep -rn "MultiplayerSynchronizer" [project] | glob "*camera*"  # should be empty
```

### Critical-by-default triggers

- Diff adds `MultiplayerSynchronizer` under a Camera3D → **MUST** escalate (delete)

---

## System: Input

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Input map actions | All actions defined in Project Settings → Input Map | `Input.is_action_pressed("move_forward")` | Are actions defined (not hardcoded key codes)? | **MUST** (system integrity — hardcoded keys break remapping, controller support, and accessibility) |
| Player movement | `_physics_process` reads `Input.get_vector()` | `var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")` | Is input via action names? | **MUST** (correctness — hardcoded KEY_W loses controller/rebind/deadzone handling that `Input.get_vector` gives for free) |
| UI actions (pause, menu) | `_input` with `InputEventAction` for discrete buttons | `if event.is_action_pressed("pause"): pause_menu.show()` | Is UI input via `_input`? | **SHOULD** |
| Input buffer | Jump/dash buffer ~100 ms before use | `jump_buffer_until = Time.get_ticks_msec() + 100` | Is buffering implemented? | **SHOULD** |
| Input remapping (InputRemapper autoload) | UI binds → updates `InputMap` at runtime + saves to `user://settings.cfg` | `InputMap.action_add_event(action, event); InputRemapper.save()` | Is remapping supported? | **OPTIONAL** |
| Multiplayer — input capture | Only authority captures input; replay via reconciliation RPCs | `if not is_multiplayer_authority(): return` before `Input` reads | Is input authority-gated? | **MUST** (if MP) |
| Event bus — `pause_toggled` | Pause emits; audio lowers, game pauses, UI shows | `Events.pause_toggled.emit(is_paused)` | Is pause wired? | **SHOULD** (feel — MUST if game has pause menu; N/A for online-only multiplayer where pause is meaningless) |
| Accessibility (controller, mouse sensitivity) | Sensitivity in UserSettings, applied to input | `camera.rotation.y -= event.relative.x * settings.sensitivity` | Is sensitivity configurable? | **SHOULD** |

### Common traps

- **Hardcoded key codes** (`KEY_W` instead of `"move_forward"`) — breaks rebinding.
- **`_input` handling movement** — use `_physics_process` with `Input.get_vector()`.
- **No pause pipeline** — `get_tree().paused = true` without disabling mouse capture, audio, input.
- **Multiplayer authority not checked on input** — every client's input drives the local player.

### Grep patterns for verification

```
grep -rn "KEY_\|KEY_W\|KEY_SPACE" [project]  # should mostly be in menu code
grep -rn "Input.get_vector\|is_action_pressed" [project]/player
```

### Critical-by-default triggers

- Multiplayer project, `_physics_process` reads `Input.*` without `is_multiplayer_authority()` → **MUST** escalate

---

## System: Progression / XP

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Event bus — `enemy_killed` | XP component listens; grants XP if `killed_by == owner` | `Events.enemy_killed.connect(_on_enemy_killed)` | Is XP listening to kills? | **MUST** (correctness — XP system that doesn't see kills is non-functional) |
| XP curve Resource | Level thresholds, XP per level in `.tres` | `@export var xp_curve: XpCurve` | Is data in Resource? | **SHOULD** (architecture; hardcoded `[100, 250, 500, ...]` array works for prototypes — MUST once designer-tunable or more than a few levels) |
| Level-up signal | On threshold cross, emit | `signal level_up(new_level: int)` | Is level-up signaled? | **MUST** (system integrity — stat buffs, UI, audio, VFX all hang off this signal) |
| HUD — XP bar | Listens to `xp_changed`, `level_up` | `xp_changed.connect(hud.on_xp_changed)` | Is HUD wired? | **SHOULD** (feel — stale XP HUD is polish gap, not blocker; MUST if level-up drives key pacing decisions visible to player) |
| Player stats | Level increases stats (HP, speed, damage) | On `level_up` → `player.stats.max_health += 10` (via duplicate) | Does level-up buff? | **SHOULD** |
| Audio (level-up sting) | On `level_up`, play fanfare | `AudioManager.play_level_up_sting()` | Is level-up audio played? | **SHOULD** |
| VFX (level-up aura) | Brief aura burst | `$LevelUpAura.emitting = true` | Is there level-up VFX? | **SHOULD** |
| Save system | Persist XP + level across sessions (if game has runs/meta) | `SaveManager.write_player_progress(level, xp)` | Is progression saved? | **OPTIONAL** |
| Skill / unlock trees | Level unlocks skills | `UnlockManager.check_level_unlocks(new_level)` | Are unlocks wired? | **OPTIONAL** |
| Multiplayer | Per-player; server-authoritative | XP granted server-side, replicated via `REPLICATION_MODE_ON_CHANGE` | Is XP server-auth? | **MUST** (if MP) |

### Common traps

- **XP on an autoload with no reset** — previous run's XP carries. Use scene-local or explicit reset.
- **Client grants XP** — trivially cheatable. Server-only.
- **Level-up does nothing to stats** — the player gets a number with no gameplay effect.

### Grep patterns for verification

```
grep -rn "enemy_killed\|level_up\|class_name XpCurve" [project]
```

### Critical-by-default triggers

- MP project, XP granted client-side → **MUST** escalate

---

## System: HUD / UI

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| All player stat signals | Listen to `health_changed`, `ammo_changed`, `xp_changed`, `stamina_changed` | `Events.player_spawned.connect(_wire_to_player)` | Are all stats listened to? | **MUST** for health (correctness — stale health reads make the HUD lie); **SHOULD** for ammo/stamina/xp (polish, not blocker) |
| Wave state | `wave_started`, `wave_completed`, `enemies_remaining_changed` | `Events.wave_started.connect(_on_wave_started)` | Is wave state shown? | **SHOULD** (feel — horde games without wave visibility feel disorienting; not a correctness blocker) |
| Hit marker | `hit_confirmed` event | Crosshair pulses | Is there hit feedback? | **SHOULD** |
| Pickup toast | `pickup_collected` event | Floating text | Is pickup shown? | **SHOULD** |
| Damage vignette | `player_damaged` — red screen edges | `TextureRect.modulate.a = lerp(...)` | Is damage shown? | **SHOULD** |
| Pause | `pause_toggled` toggles visibility | `Events.pause_toggled.connect(visible = _)` | Is HUD pause-aware? | **SHOULD** (feel — HUD staying up during pause is minor; MUST if HUD contains pause menu itself) |
| Death screen | `player_died` shows death UI | Fade in + "Respawn in 3..." | Is death UI shown? | **MUST** (system integrity — death without visible feedback leaves player confused about state) |
| Minimap / compass | Enemy positions, objectives (if present) | Listens to enemy spawn/death events | Is minimap wired (if present)? | **OPTIONAL** |
| Peer list (multiplayer) | `peer_joined` / `peer_left` update list | `Events.peer_joined.connect(_on_peer_joined)` | Is peer list wired (MP)? | **SHOULD** (if MP) |
| CanvasLayer parent | HUD in `CanvasLayer`, NOT inside world | Scene-structure check | Is HUD in CanvasLayer? | **MUST** (correctness — HUD inside world gets culled, rotated, and rendered via world camera) |
| Unique-node access (`%HUD`) | Scene-unique name for script access | `@onready var hud: HUD = %HUD` | Is `%HUD` used (not absolute path)? | **SHOULD** |

### Common traps

- **HUD as child of Player** — moves with camera, gets culled, rotates. Use CanvasLayer.
- **HUD polls state in `_process`** — use signals.
- **Death screen already visible on scene load** — forgot `visible = false`.
- **No `CanvasLayer`** — HUD renders at world camera.

### Grep patterns for verification

```
grep -rn "CanvasLayer" [project]/ui [project]/scenes
grep -rn "%HUD\|@onready var hud" [project]
```

### Critical-by-default triggers

- HUD scene tree shows HUD as child of Player (not CanvasLayer) → **MUST** escalate

---

## System: Audio

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Event bus subscription | AudioManager autoload listens to combat, movement, UI events | `Events.weapon_fired.connect(_on_weapon_fired)` | Is AudioManager wired to events? | **MUST** (system integrity — if an AudioManager exists, it must hear the events; otherwise it's dead code) |
| 3D positional audio (world sounds) | Fire, impact, footsteps, enemy growls use `AudioStreamPlayer3D` | Attach player to emitter or play_at position | Are world sounds 3D? | **MUST** (system integrity — 2D world audio breaks spatial awareness and ruins MP positional awareness) |
| 2D audio (UI, music) | Menu clicks, music in `AudioStreamPlayer` (non-positional) | `AudioStreamPlayer.stream = ui_click` | Is UI audio non-positional? | **SHOULD** |
| Audio pool | Short SFX pooled to avoid allocation | `AudioPool.play_at(pos, stream, volume, pitch)` | Is there a pool? | **SHOULD** |
| Bus routing | Master → Music / SFX / Voice / UI buses | Project Settings → Audio Buses | Are buses defined? | **SHOULD** |
| User settings (volume per bus) | Saved in `user://settings.cfg` | `AudioServer.set_bus_volume_db(bus_idx, db)` | Is volume configurable + saved? | **SHOULD** (accessibility; MUST for any shipped game; N/A for early prototype/demo) |
| Duck on pause | Lower master bus on pause | Listens to `pause_toggled` | Is pause ducking wired? | **OPTIONAL** |
| Music director | Wave-based music state (calm, intense, boss) | On `wave_started` → crossfade track | Is dynamic music wired? | **OPTIONAL** |
| Multiplayer — cosmetic RPC trigger | Server broadcasts `play_audio_at(pos, sfx_id)`; clients play locally | `@rpc("authority", "call_local", "unreliable", 3)` | Is MP audio cosmetic-RPC-triggered? | **MUST** if MP (correctness — synchronizer-replicated AudioStreamPlayer state wastes bandwidth and jitters; RPC-trigger-play-locally is the only sane pattern) |

### Common traps

- **Every sound loads a new `AudioStream` from disk** — pool streams, load once.
- **Using `AudioStreamPlayer` for gunshots** — no spatial falloff, no stereo panning.
- **Audio volumes in scripts not bus volumes** — rebinds spread across files; use bus.
- **Replicating `AudioStreamPlayer` state across network** — waste; trigger via RPC, play locally.

### Grep patterns for verification

```
grep -rn "AudioStreamPlayer3D\|play_at\|AudioPool" [project]
grep -rn "AudioServer.set_bus_volume" [project]
```

### Critical-by-default triggers

- Diff adds `load("res://sfx/gun.ogg")` inside `_process` or `fire()` → **MUST** escalate (allocation)

---

## System: VFX / Particles

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| Event bus subscription | VFX manager listens to combat, death, level-up, pickup | `Events.enemy_damaged.connect(_on_enemy_damaged)` | Is VFX wired to events? | **MUST** (system integrity — if a VfxManager autoload exists, it must hear events or it's dead code) |
| Pools (particle emitters) | Blood, impact, explosion emitters pooled | `VfxPool.emit_at(pos, normal, kind)` | Are VFX pooled? | **MUST** (system integrity — per-hit `instantiate()` in a horde shooter allocates at hit-rate, causing stutter) |
| One-shot emitters | `GPUParticles3D` with `one_shot = true`, `emitting = true` to trigger | `emitter.restart()` | Is one-shot pattern used? | **SHOULD** |
| Surface-material aware | Impact VFX differs per material (metal, flesh, wood) | `VfxPool.emit_impact(pos, normal, collider.material_type)` | Are impacts material-aware? | **SHOULD** |
| Multiplayer — local only | VFX NOT replicated; triggered via cosmetic RPC | `@rpc("authority", "call_local", "unreliable", 3) func play_blood_at(pos, normal)` | Is VFX cosmetic-RPC? | **MUST** if MP (correctness — replicating particle state wastes bandwidth and jitters; trigger-play-locally is the only sane pattern) |
| LOD / distance culling | Far VFX reduce particle count or skip | `if distance > 50: return` in emit path | Is there distance culling? | **OPTIONAL** |
| Framerate budget | VFX capped per frame to prevent spikes | `max_vfx_per_frame = 20` in pool | Is there a budget? | **OPTIONAL** |

### Common traps

- **`GPUParticles3D` instantiated per shot** — pool it, call `restart()`.
- **VFX replicated via synchronizer** — bandwidth waste, jitter. Trigger via RPC.
- **No `one_shot = true`** — emitter keeps emitting after scene change.
- **`CPUParticles3D` used for high-density effects** — prefer GPU for horde scale.

### Grep patterns for verification

```
grep -rn "GPUParticles3D\|VfxPool\|BloodPool" [project]
grep -rn "emit_at\|restart()\s*$" [project]
```

### Critical-by-default triggers

- Diff adds `preload("res://vfx/blood.tscn").instantiate()` in hit-resolution path → **MUST** escalate

---

## System: Animation

### Must wire to

| Target system | Expected connection | How it's done (GDScript) | Review check | Severity |
|---|---|---|---|---|
| AnimationTree parameters | Game FSM / velocity / actions write to `parameters/...` | `anim_tree.set("parameters/move_bs/blend_position", Vector2(v.x, v.z))` | Are parameters driven by code? | **MUST** if AnimationTree exists (correctness — unwired tree is decorative, can't respond to game state); **N/A** if no AnimationTree used |
| BlendSpace2D (locomotion) | Velocity X/Y feed 2D blend space | Input vector → blend position | Is there a locomotion blend space? | **SHOULD** (feel — MUST for animated third-person/enemy characters with visible bodies; N/A for disembodied FPS cameras, turrets, flying enemies with no walk cycle) |
| StateMachine in AnimationTree | Fire, reload, jump, attack transitions via `travel()` | `anim_tree.get("parameters/playback").travel("Attack")` | Is there an anim FSM? | **SHOULD** |
| OneShot nodes (fire, hit reaction) | One-off animations layered on top | `anim_tree.set("parameters/fire_oneshot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)` | Is OneShot used for events? | **SHOULD** |
| Event bus subscription | Animation listens to fire, damaged, died | `Events.weapon_fired.connect(_play_fire)` | Is animation event-driven? | **SHOULD** (architecture — polling animation state from inside `_process` works but couples badly; MUST for clean event-driven designs) |
| Animation events (method calls) | Animation track calls `_on_step()`, `_on_attack_hit_frame()` | Method track in `.anim` | Are animation events wired? | **SHOULD** |
| Footstep callback | Animation event triggers footstep audio/VFX | `_on_step(foot: String)` → emit footstep | Are footsteps event-driven? | **SHOULD** |
| Attack hit-frame | Animation event on hit frame triggers damage / VFX | `_on_attack_hit_frame()` opens hurtbox | Is attack timing anim-driven? | **SHOULD** (feel — MUST for melee combat where windup/hit-frame correctness is gameplay-critical; N/A for hitscan/projectile weapons where damage is instant on trigger) |
| IK (look-at, aim) | `SkeletonIK3D` or `LookAtModifier3D` drives upper body toward target | Bone modifier enabled, target set | Is IK used (if visible)? | **OPTIONAL** |
| Multiplayer — local-only derivation | Each peer derives animation from replicated state (velocity, state); do not replicate anim frames | Script reads `velocity` from sync, drives AnimationTree | Is animation derived, not replicated? | **MUST** if MP and animated characters exist (correctness — replicating per-frame anim state is a bandwidth disaster) |
| Death animation / ragdoll | On `died`, play death anim or transition to `PhysicalBoneSimulator3D` | `anim_tree.get("parameters/playback").travel("Die")` | Is death animated? | **SHOULD** |

### Common traps

- **Calling `AnimationPlayer.play("walk")` directly from code** — AnimationTree exists; use its parameters. Mixing the two fights.
- **Replicating `AnimationTree` state across network** — replicate the inputs (velocity, state), let each peer's tree compute.
- **Animation events calling `get_parent().something()`** — coupling. Emit a signal on the component instead.
- **Death animation plays after `queue_free`** — free after animation finishes (`anim_finished` signal).
- **Animation drives game logic** (e.g., attack damage reads `anim.current_frame`) — brittle, re-time-locks logic to animation rate. Invert: game logic drives animation.

### Grep patterns for verification

```
grep -rn "AnimationTree\|anim_tree.set\|anim_tree.get" [project]
grep -rn "travel(\|playback" [project]
grep -rn "one_shot_request" [project]  # typical OneShot usage
```

### Critical-by-default triggers

- Diff calls `AnimationPlayer.play()` directly when an AnimationTree exists on the same node → **SHOULD** escalate
- Diff reads `animation.current_frame` for game logic → **SHOULD** escalate

---

## Cross-reference

This catalog is the **"what must wire to what"** axis. For complementary axes:

- `horde-shooter-patterns.md` (5-pattern genre catalog): enemy spawning, projectile pooling, hit detection + lag comp, replication strategies, authority boundaries.
- `godot-architecture-patterns.md` (9-pattern architecture catalog): Custom Resources, signal/event bus, autoload-as-manager, scene composition, state machines, decoupling, configuration, scene organization, pooling.
- `godot-multiplayer-patterns.md` (deep MP reference): transport, authority, replication, spawning, RPC correctness, reconciliation, lag comp, peer lifecycle, interest management, 27-question review checklist.
- `rpc-security-checklist.md`: per-RPC audit for sender validation, input validation, rate limiting, anti-replay.

When a diff touches multiple systems, walk this catalog first (wiring completeness), then chain to the genre and architecture catalogs (pattern correctness), then — if multiplayer code is in the diff — chain to `/plan-godot-multiplayer-review` for the deep distributed-systems pass.
