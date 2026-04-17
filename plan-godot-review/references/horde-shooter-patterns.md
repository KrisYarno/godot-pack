# Horde shooter patterns (Godot 4.6.x)

A pattern catalog for the 3D multiplayer horde shooter genre, used by
`/plan-godot-review` when evaluating horde-shooter-specific plans. Each
pattern has a **problem**, an **idiomatic Godot 4.6.x solution**, and
**common traps** the reviewer should flag.

This is v1 — five patterns. Add more as real sprint-loop use surfaces
gaps.

---

## Pattern 1: Enemy spawning

### Problem

A horde shooter needs hundreds of enemies on screen at once, spawning at
a controlled rate, from plausible locations (off-screen, behind cover, at
spawners), scaling with wave difficulty. Naive solutions fall over in
three ways:

1. **Allocation churn**: `enemy_scene.instantiate()` hundreds of times per
   wave causes GC pressure (C#) or ref-count spikes (GDScript) and
   eventually frame hitches.
2. **Spatial clustering**: random `Vector3` spawns produce obvious
   clumping. Players notice instantly.
3. **Spawn-in-view**: enemies popping into existence in front of the
   player breaks immersion and often kills the player unfairly.

### Idiomatic Godot 4.6.x solution

**Use a spawner node pattern with a pool**:

- A top-level `EnemySpawner` node (or autoload) holds a **pool** of
  pre-instantiated enemy scenes, inactive by default, hidden below the
  map (y = -1000).
- Spawners are **spatial markers** placed in the scene by the level
  designer — `Marker3D` nodes tagged with an `EnemySpawner` group or a
  `spawn_radius` property. Each spawner knows its valid radius and line-
  of-sight constraints.
- Wave logic asks the spawner system for N enemies; the system picks
  spawners that are (a) far enough from the player, (b) not in LOS, (c)
  not clustered with recent spawns. It reanimates pooled enemies at the
  chosen spawner locations.
- When an enemy dies, it returns to the pool (reset to defaults, moved to
  y = -1000) instead of being freed.

**Why a pool**: instantiation in a hot loop is the slowest thing you can
do in Godot. Pooling trades memory (the pool size × enemy memory
footprint) for predictable per-spawn latency.

**Pool size**: max concurrent enemies across all waves, +20% headroom.
If you expect 200 enemies at peak, pool 240.

**Reset logic**: every enemy type needs a `reset()` method that restores
health, clears status effects, resets animation, and re-enables
collision. Missing reset logic = pooled zombies with leftover fire
effects.

### Common traps (flag these in reviews)

- **Instantiating in `_process`**: allocating per frame for any reason.
- **No line-of-sight check**: enemies spawning in front of the player.
- **Uniform random spawn**: use Poisson disk sampling or similar to
  avoid clumping.
- **Pool too small**: falling back to runtime instantiation under load
  defeats the whole point. The pool should be sized for peak.
- **Forgot to reset**: pooled enemies carrying state from their last
  death into their new life. Flag missing `reset()` method.
- **Freed a pooled enemy**: `queue_free` on a pool member removes it
  permanently. The pool needs a state flag and a return-to-pool method,
  not `queue_free`.

### Plan signals to watch for

> "On each frame, spawn an enemy at a random position around the player."

Flag instantly: no pool, no LOS check, no spacing logic. Recommend the
spawner-pool pattern.

> "We'll spawn 200 enemies for the boss wave."

Ask: pool size? Spawner node placement? What's the spawn rate (per frame
or staggered)?

---

## Pattern 2: Projectile pooling

### Problem

A horde shooter fires a lot of bullets. Each bullet is a short-lived
object (usually under 2 seconds of flight time) with physics, collision,
and visual components. Naive implementation spawns and frees thousands
per minute, which is performance suicide.

### Idiomatic Godot 4.6.x solution

**Same pattern as enemies, with two twists**:

1. **Projectiles use `Area3D` or a raycast, not `RigidBody3D`**. Full
   physics simulation per bullet is overkill and slow. For hitscan
   weapons use `PhysicsDirectSpaceState3D.intersect_ray` — a single
   raycast per shot, no per-tick physics. For slower projectiles
   (grenades, rockets) use `Area3D` with manual velocity updates in
   `_physics_process`.
2. **Bullets pool at the class level, not the scene level**. A
   `BulletPool` autoload holds pools of each projectile type. Shooters
   don't need their own pools.

**Visuals**: trails and muzzle flashes should NOT be per-bullet scenes.
Use a shared particle system with `emit_particle()` calls, or a single
`LineRenderer` updated from the pool.

**Network replication for projectiles** (multiplayer): usually not
replicated. The server is authoritative for damage (see pattern 5); the
client plays a visual-only bullet that's cosmetic. Bullets don't need
to be synchronized bit-for-bit because the hit is what matters, not the
visual.

### Common traps (flag these in reviews)

- **RigidBody3D for every bullet**: way too much physics. Use raycasts
  or manual velocity.
- **No pool**: runtime instantiation in `_process`. Same as enemies.
- **Per-bullet `queue_free`**: pool members shouldn't be freed. Use
  return-to-pool.
- **Network-replicating every bullet**: bandwidth waste. Replicate the
  hit, not the projectile.
- **Bullet scenes carrying their own audio/particles**: allocate once,
  reuse. Shared systems are cheaper.
- **Missing bullet TTL**: a projectile with no max lifetime can linger
  forever if it misses everything. Pool return after N seconds.

### Plan signals to watch for

> "Each bullet is a RigidBody3D with a CollisionShape3D."

Flag: physics overhead. Recommend raycast or Area3D.

> "On fire, instantiate bullet scene, set velocity, add to world."

Flag: no pool. Ask about expected fire rate.

---

## Pattern 3: Hit detection + lag compensation

### Problem

In a fast-paced shooter, the player sees enemies at where they _were_
(one network RTT ago), not where they _are_ on the server. Without lag
compensation, the player aims at a visible enemy, pulls the trigger, and
the server says "miss — the enemy wasn't there." Players hate this.

### Idiomatic Godot 4.6.x solution

**Server-side lag compensation** (aka "rewind hit detection"):

1. Client records: weapon fired, crosshair world-space ray, client
   timestamp, local enemy positions at the time of the shot.
2. Client sends the fire RPC to the server: ray origin, ray direction,
   client timestamp.
3. Server maintains a **rolling buffer** of all enemy positions at each
   physics tick for the last N ticks (e.g. 0.25 seconds = 15 ticks at
   60 Hz).
4. On receiving the fire RPC, the server:
   - Looks up the tick closest to the client's timestamp (minus ping /2)
   - Rewinds enemy positions to that tick
   - Runs the hit raycast against rewound positions
   - Applies damage if hit
5. Result: the player hits what they aimed at, even if the server and
   client disagreed about "now."

**Godot primitives**:

- `PhysicsDirectSpaceState3D.intersect_ray` for the raycast on the server
- A dict/array rolling buffer keyed by physics tick number
- `multiplayer.get_remote_sender_id()` to validate who's firing
- `Time.get_ticks_msec()` or physics tick counter for timestamps

**Trust boundary**: the client can lie about its timestamp to get favorable
compensation, but only within a bounded window. Cap rewind at ~150 ms
(about max acceptable ping) to prevent time-travel exploits.

### Common traps (flag these in reviews)

- **Client-side hit detection that the server trusts**: "client says hit,
  server applies damage." Instant cheat target.
- **No rewind buffer**: server uses current enemy position against a shot
  fired 80 ms ago. Players complain about "ghost" misses.
- **Unbounded rewind**: letting the client pick any timestamp lets a
  cheater rewind 5 seconds and hit enemies before they arrived. Cap at
  ~150 ms.
- **Rewinding only enemy position, not rotation**: a hit on an enemy's
  center-mass depends on rotation too, especially for non-spherical
  hitboxes.
- **Physics tick buffer missing during paused state**: if the game is
  paused server-side but the client is still sending shots, the rewind
  buffer has gaps.
- **Missing raycast collision layer**: the server raycast must hit the
  same collision layer the client sees. Layer mismatch = all shots miss.

### Plan signals to watch for

> "Client fires, raycasts locally, sends hit info to server."

Flag critical: client is authoritative for hits. Recommend server-side
rewind.

> "We'll use Godot's built-in networking for hit detection."

Ask: what's "built-in"? Godot doesn't have lag compensation in the box.
Recommend an explicit rolling buffer.

---

## Pattern 4: Replication strategies for fast gameplay

### Problem

Syncing state across peers in a 20-player horde shooter pushes a lot of
data through a small network pipe. Over-replicating causes lag; under-
replicating causes desync. Getting it right is one of the hardest
distributed-systems problems in game dev.

### Idiomatic Godot 4.6.x solution

**Tier the state**:

1. **Critical state** (replicate always, at physics tick rate): player
   position, enemy position, enemy health. Use `MultiplayerSynchronizer`
   with `replication_interval = 0` (every tick).
2. **Important state** (replicate on change only): weapon equipped, active
   abilities, player orientation for crosshair. Use a synchronizer with
   `public_visibility = true` and explicit `_set()` calls.
3. **Rare state** (replicate once per few seconds or on demand): player
   name, cosmetics, ping. Custom RPCs on join + on change.
4. **Local-only state** (never replicate): camera shake, particle
   positions, UI animation. Client picks its own.

**Interpolation** for position:

- Remote peers don't see the raw replicated position — they see a
  smoothed interpolation between the last two snapshots. Godot 4.6 has
  `interpolation_mode` on `MultiplayerSynchronizer` for this; use it.
- Without interpolation, remote players look jittery.

**Delta compression**:

- Godot doesn't do delta compression automatically, but you can manually
  replicate only changes (a weapon swap, not every tick the weapon
  didn't change).

**MultiplayerSpawner**:

- Use for enemies that spawn dynamically on the server and must appear
  on all clients. Pair with pooling — the spawner controls the node; the
  pool controls the instance.

### Common traps (flag these in reviews)

- **Replicating everything**: synchronizer replicates 50 properties per
  player per tick. Bandwidth crisis.
- **Replicating camera shake or particle count**: waste. Each client
  computes locally.
- **No interpolation on remote players**: they teleport.
- **Authoritative state held client-side**: see pattern 5.
- **Missing `MultiplayerSpawner` for dynamic enemies**: spawned on server,
  invisible on clients.
- **Replicating children of a synchronizer without path**: Godot's synchronizer
  needs the replication root + property paths. Path mistakes silently
  drop the property.

### Plan signals to watch for

> "We'll replicate the player node."

Ask: which properties specifically? `MultiplayerSynchronizer` requires
an explicit property list.

> "Enemies are synchronized with MultiplayerSynchronizer."

Ask: replication interval? What properties? Who's authoritative (server
or first-connecting peer)?

---

## Pattern 5: Authority boundaries for combat and abilities

### Problem

In a multiplayer game, every combat action has an authority question:
"who decides this happens?" Getting the boundary wrong is the difference
between a fun game and a cheat-ridden ghost town. The horde shooter genre
is especially sensitive because damage-per-second is the core gameplay
loop.

### Idiomatic Godot 4.6.x solution

**Authority table for common actions**:

| Action | Authority | Notes |
|---|---|---|
| Player movement | Client (predicts) + Server (corrects) | Classic client prediction |
| Player rotation | Client (for feel) | Server reads it but doesn't correct |
| Weapon fire input | Client | Player presses trigger |
| Damage calculation | **Server** | Server decides what was hit and how much damage |
| Apply damage to target | **Server** | Only the server writes health |
| Death + respawn | **Server** | Server declares the kill |
| Score / kill count | **Server** | Prevents client score manipulation |
| Ammo count | Server (authoritative) + Client (predicted) | Client predicts for UI, server corrects |
| Ability cooldowns | **Server** | Prevent client-side cooldown skip |
| Healing from items | **Server** | Apply, then replicate |
| Cosmetics / emotes | Client | No gameplay effect, no cheat potential |
| Camera + crosshair | Client | Purely visual |

**The rule**: anything that affects another player's visible gameplay
state is server-authoritative. Anything purely local (what the player
sees, their own UI, their own cosmetics) is client-authoritative.

**Implementation via `@rpc` annotations**:

```gdscript
# Server decides if this hits, applies damage
@rpc("any_peer", "call_remote", "reliable")
func request_fire(ray_origin: Vector3, ray_dir: Vector3, client_ts: int) -> void:
    var sender_id := multiplayer.get_remote_sender_id()
    # CRITICAL: validate sender is who they claim to be
    if sender_id != owner_peer_id:
        push_error("authority violation: %d tried to fire as %d" % [sender_id, owner_peer_id])
        return
    # ... do rewind + hit detection + apply damage
```

The `multiplayer.get_remote_sender_id()` check is **load-bearing**.
Without it, a malicious peer can call `request_fire` as if they were
another player and mess with someone else's ammo or hit anyone they
want. Every `@rpc("any_peer")` method needs the check.

### Common traps (flag these in reviews)

- **Client deals damage, server trusts**: most common vulnerability.
  Server must own damage calc.
- **`@rpc("any_peer")` without sender validation**: the RPC accepts
  calls from anyone. Without `get_remote_sender_id()` check, any peer
  can impersonate any other.
- **Client-decides ability cooldown**: cooldown skip exploits.
- **Kill count written by client**: "most kills" leaderboards become
  meaningless.
- **Server authoritative for movement, no client prediction**: feels
  laggy even on good connections.
- **Client prediction with no rollback**: when the server corrects, the
  player teleports. Need smooth reconciliation.
- **Damage as a delta (`apply_damage(5)`) instead of a state
  (`set_health(95)`)**: packet loss causes desyncs. Prefer authoritative
  state where possible.

### Plan signals to watch for

> "The player fires, calculates the hit, and sends the damage to the server."

Flag **critical**: client-authoritative damage. The player is the
server's source of truth for kills. Recommend server-side hit detection
+ rewind (pattern 3) and damage application server-side.

> "We'll trust players not to cheat."

Flag: this is the plan telling you it won't survive launch week. Every
competitive game needs basic cheat resistance from day one; retrofitting
is an emergency.

> "RPC: `apply_damage_to_enemy(enemy_id, damage_amount)`"

Ask: who calls this? If it's `any_peer`, is the sender validated?

---

## How to use this catalog

When reviewing a horde-shooter plan, match the plan's scope against
these five patterns:

1. Does the plan introduce new enemies / spawning? → pattern 1
2. Does the plan add new weapons or projectiles? → pattern 2
3. Does the plan change hit detection or damage? → patterns 3 + 5
4. Does the plan add replicated state? → pattern 4
5. Does the plan add RPCs? → pattern 5

For each match, walk through the "Common traps" list and the "Plan
signals" list. If the plan hits any trap or signal, raise it as an
issue via `AskUserQuestion` (one issue per question, per the
`/plan-godot-review` format rules).

If the plan doesn't match any of these five patterns, that's fine —
these are horde-shooter-specific. A UI-only plan, a menu redesign, a
save-file migration — none need this catalog.
