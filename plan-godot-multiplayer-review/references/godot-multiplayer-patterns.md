# Godot 4 multiplayer patterns (distilled)

Systems-level multiplayer reference for Godot 4.6.x — authority design,
replication, RPC correctness, state reconciliation, lag compensation, peer
lifecycle, and debugging. Primary audience: the `/plan-godot-multiplayer-review`
skill reviewer auditing a multiplayer plan for distributed-systems correctness.

**The key default to remember:** `@rpc` with no annotation is authority-only
(safe). The moment you write `@rpc("any_peer")` the default is "any peer, any
arguments, no validation, no rate limit, no sender check." Every pattern in
this document closes one of those gaps.

---

## Philosophy: three mental models

Every multiplayer architecture picks one of three authority philosophies.
Choosing up front saves 80% of correctness headaches.

### Server-authoritative

One machine (the server) owns ground truth. Clients send **inputs**, the server
simulates, the server replicates **results** back. Cheating is structurally
prevented — the client can't write state the server didn't sanction.

Good fit: competitive PvP shooters, horde PvE where kills and loot matter,
anything with monetization. Trade-off: requires dedicated-server infrastructure
(or a peer elected as host) and adds one-way latency — mitigated by client-side
prediction.

**This is the right default for a 3D horde shooter.**

### Peer-authoritative

Every peer owns a subset of state. Player A sends their position to everyone
else who displays it. No central truth.

Good fit: cooperative sandbox games where cheat resistance isn't a priority.
Trade-off: cheating is trivial and one buggy peer can corrupt the shared world.

Godot's default for nodes spawned by `MultiplayerSpawner` is peer-authoritative
(the spawning peer owns its node). To get server authority you must explicitly
call `set_multiplayer_authority(1)`.

### Hybrid

Some state is server-authoritative (damage, loot, kills); some is
peer-authoritative (player input, camera, cosmetics). The pragmatic real-world
choice.

**The rule: anything that affects another player's gameplay is
server-authoritative. Anything purely local is peer-authoritative.**

---

## 1. Transport layer

Godot 4.6 ships three production peer implementations. They are swappable —
`MultiplayerAPI` doesn't care which peer you plug in.

| Transport | Protocol | Best for | Avoid when |
|---|---|---|---|
| `ENetMultiplayerPeer` | UDP | LAN, native WAN, competitive shooters | Web export |
| `WebSocketMultiplayerPeer` | TCP | Web export, corporate firewalls | Fast-paced gameplay (head-of-line blocking kills latency) |
| `WebRTCMultiplayerPeer` | UDP (DTLS+SCTP) | Browser-to-browser P2P | Simple native games (overkill; needs signalling server) |

**Transport-agnostic pattern:** swap the peer type in one place; RPCs,
spawners, and synchronizers are unchanged.

```gdscript
func start_server() -> void:
    var peer := ENetMultiplayerPeer.new()
    var err := peer.create_server(PORT, MAX_PLAYERS)
    if err != OK:
        push_error("server bind failed: %s" % err)
        return
    multiplayer.multiplayer_peer = peer

func connect_to(address: String, port: int) -> void:
    var peer := ENetMultiplayerPeer.new()
    var err := peer.create_client(address, port)
    if err != OK:
        push_error("client create failed: %s" % err)
        return
    multiplayer.multiplayer_peer = peer
```

**ENet channel discipline:** use separate channels for independent data streams
(chat on channel 1, combat on channel 2) so a reliable chat message doesn't
block an unreliable position update. WebSocket: treat all packets as
reliable-ordered — TCP under the hood means position updates can't leapfrog
delayed packets.

---

## 2. Authority model design

### `set_multiplayer_authority()` mechanics

`Node.set_multiplayer_authority(peer_id: int, recursive: bool = true)` pins
authority to a specific peer. The authority is the only peer allowed to:

- Mutate properties tracked by a `MultiplayerSynchronizer` on that node.
- Be accepted as the caller of `@rpc("authority")` methods.
- Trigger `MultiplayerSpawner` child additions under its `spawn_path`.

Default is `peer_id = 1` (the server) for every node. Override when a client
should control their own player:

```gdscript
func _enter_tree() -> void:
    var owner_id := name.to_int()   # id encoded in node name by spawn function
    set_multiplayer_authority(owner_id)
```

### When to use each model

| Node type | Authority | Rationale |
|---|---|---|
| Local player controller | Owning client | Input feel demands zero latency |
| Player hitbox / health | Server | Cheat prevention |
| Enemy AI | Server | Deterministic simulation; no client trust |
| World physics / props | Server | Single source of truth |
| Pickups / loot | Server | Dupe exploit prevention |
| Cosmetics / emotes | Client | No gameplay impact |

### Authority transitions (item pickup)

When a player picks up a pistol, three options:

- **Option A**: pistol stays server-authoritative; visual attachment is
  client-side. No handoff, no prediction of "I grabbed it."
- **Option B**: authority transfers to the client (`set_multiplayer_authority(client_id)`).
  Allows prediction but creates a race window.
- **Option C**: pistol is server-authoritative; client sends a "try to pick
  this up" request; server accepts or rejects.

**Option C is the pragmatic default for horde shooters.** Pickups are rare
(seconds apart), so a round-trip is acceptable; the server referees the race.

Never let two peers hold authority for the same node simultaneously. Godot
doesn't enforce this.

### The "any peer can write anything" anti-pattern

```gdscript
# naive, broken
@rpc("any_peer")
func set_health(new_health: int) -> void:
    health = new_health
```

Any peer can call `set_health.rpc_id(target_peer, 9999)` on any other peer's
health. Fix: use `@rpc("authority")` for server-only writes, or `@rpc("any_peer")`
with explicit sender validation (section 5).

```gdscript
# correct: server-authoritative health; clients can request damage on themselves
@rpc("any_peer", "call_remote", "reliable", 1)
func request_damage(amount: int) -> void:
    var sender_id := multiplayer.get_remote_sender_id()
    if sender_id != get_multiplayer_authority():
        push_error("authority violation: %d tried to damage %d" % [sender_id, get_multiplayer_authority()])
        return
    if amount <= 0 or amount > 1000:
        push_error("out-of-range damage: %d" % amount)
        return
    apply_damage_server_side(amount)
```

### Review questions

- Is there an authority table for every shared state category?
- Does every `@rpc("any_peer")` read and validate the sender?
- Are authority assignments set explicitly, not relied on from defaults?

---

## 3. Replication via MultiplayerSynchronizer

### Property modes

Add a `MultiplayerSynchronizer` as a child of the node to replicate. Each
property gets one of three flags in the Replication dock:

- **Spawn**: send once when the node enters each peer's scene (use for
  initialization data: peer id, character class).
- **Sync** (`REPLICATION_MODE_ALWAYS`): replicate every `replication_interval`.
  Unreliable transfer. Use for position, velocity — every-frame data.
- **Watch** (`REPLICATION_MODE_ON_CHANGE`): replicate only when value changes,
  via reliable transfer at `delta_interval`. Use for health, weapon, alive flag.

### Replication interval tuning

Rule of thumb for a 20-player horde shooter at 60 Hz physics / 20 Hz network:

- Player position/rotation/velocity: `REPLICATION_MODE_ALWAYS`, `replication_interval = 0`.
- Player health/ammo/alive: `REPLICATION_MODE_ON_CHANGE`, `delta_interval = 0.1`.
- Enemy position: `REPLICATION_MODE_ALWAYS`, `replication_interval = 0.05` (20 Hz)
  with interest management so you're not sending every enemy to every peer.

### What to replicate

Only replicate what the remote peer cannot derive locally:

- **Replicate**: position, rotation, health, ammo, weapon equipped, alive flag,
  current animation state.
- **Compute locally**: camera shake, particles, footstep timing, UI animations,
  muzzle-flash position.
- **Replicate once on spawn**: team colour, name, cosmetic slot.

### Visibility filtering

`MultiplayerSynchronizer` supports per-peer visibility:

- `set_visibility_for(peer_id, visible)` — explicit per-peer toggle.
- `add_visibility_filter(callable)` — function returning bool, evaluated per
  peer on `update_visibility()`.

Area-of-interest pattern — attach an `Area3D` to each player:

```gdscript
@onready var aoi: Area3D = $AreaOfInterest

func _ready() -> void:
    if not multiplayer.is_server():
        return
    aoi.body_entered.connect(_on_aoi_entered)
    aoi.body_exited.connect(_on_aoi_exited)

func _on_aoi_entered(body: Node3D) -> void:
    var sync := body.get_node_or_null("MultiplayerSynchronizer") as MultiplayerSynchronizer
    if sync == null:
        return
    sync.set_visibility_for(name.to_int(), true)

func _on_aoi_exited(body: Node3D) -> void:
    var sync := body.get_node_or_null("MultiplayerSynchronizer") as MultiplayerSynchronizer
    if sync == null:
        return
    sync.set_visibility_for(name.to_int(), false)
```

Set `public_visibility = false` on the synchronizer so the default is "nobody
sees you unless a filter opens it."

### Common mistakes

- Replicating camera shake (~300 floats/sec of wasted bandwidth; each client
  computes locally from a shared "trigger" RPC).
- Replicating particle positions (replicate the trigger, not the particles).
- Replicating computed values (replicate the source, not the derivation).
- Path mistakes in property paths — `speed` on a child needs `ChildNode:speed`,
  not `speed`. Fails silently.
- Forgetting `public_visibility = false` — turns your AoI system into a no-op.
- Replicating `Resource` properties or `RID`s — unsupported, silently breaks.
  Use plain values instead.

---

## 4. Dynamic spawning via MultiplayerSpawner

`MultiplayerSpawner` replicates node additions under `spawn_path` from the
authority to all other peers.

### Auto-spawn list (declarative)

Set `spawn_path` to the parent node for dynamic children and add scene paths
to the Auto Spawn List. When the authority instantiates one of those scenes
as a child of `spawn_path`, all connected peers receive the spawn automatically.

```gdscript
# server only — clients receive via spawner
var enemy := preload("res://enemies/zombie.tscn").instantiate()
enemy.name = "zombie_%d" % enemy_id
$Enemies.add_child(enemy, true)  # force_readable_name = true
```

Join-in-progress is automatic with this pattern — the spawner sends spawn
events for every currently-live node under `spawn_path`.

### Custom spawn function (parameterised spawns)

```gdscript
func _ready() -> void:
    $Spawner.spawn_function = _spawn_enemy

func _spawn_enemy(data: Dictionary) -> Node:
    var scene := load(data["scene_path"]) as PackedScene
    var enemy := scene.instantiate()
    enemy.name = data["name"]
    enemy.variant = data["variant"]
    return enemy   # do NOT add_child — the spawner does that

func spawn_zombie_at(pos: Vector3, variant: int) -> void:
    $Spawner.spawn({
        "scene_path": "res://enemies/zombie.tscn",
        "name": "zombie_%d" % _next_id(),
        "variant": variant,
    })
    # set position after spawn — MultiplayerSynchronizer replicates it
```

### Spawn authority

Only the spawner's authority (default: server) can replicate child additions.
If a client needs to spawn something, it sends an RPC to the server requesting
the spawn — never delegates spawn authority to a client in a competitive game.

### Despawn semantics

`queue_free()` or `remove_child()` on the authority triggers a replicated
despawn. Signal `despawned(node)` fires on remote peers just before the engine
removes the node.

For per-peer cleanup (disconnect a signal, remove from a kill-tracking dict),
connect to `tree_exiting` on the spawned node in `_ready()` — the `despawned`
signal target may already be gone when it fires.

### Pool + spawner integration trap

Pooling is a server-side performance optimisation. The trap: if you `add_child`
a pooled enemy, the spawner replicates a spawn event — clients instantiate
normally. When the server "returns" the enemy to the pool (e.g. moves it below
the map), the spawner may replicate a spurious despawn to clients.

Pragmatic choices:
- **Pool server-only**: avoids allocation spikes on the server; clients
  instantiate per spawn (acceptable for 20-player counts).
- **Custom "spawn-slot-N" RPC**: skip `MultiplayerSpawner` entirely; broadcast
  a slot-index RPC; both sides pick the pre-allocated pooled node at that slot.
  Requires hand-rolling spawn/despawn semantics.
- Never `queue_free` a pool member — use a state flag and return-to-pool.

---

## 5. RPC correctness beyond sender validation

### Full `@rpc` signature

```gdscript
@rpc(mode, sync_mode, transfer_mode, channel)
func some_method():
    pass
```

**Specify all four arguments explicitly.** The defaults hide intent.

| Argument | Options | Notes |
|---|---|---|
| `mode` | `"authority"` (default), `"any_peer"` | `any_peer` requires sender validation |
| `sync_mode` | `"call_remote"` (default), `"call_local"` | `call_local` when server must also execute (listen-server) |
| `transfer_mode` | `"unreliable"` (default), `"unreliable_ordered"`, `"reliable"` | Match durability needs |
| `channel` | Integer 0–255 | Separate independent streams |

Transfer mode guidance: `unreliable` for tick-rate updates (next packet corrects
in 33 ms anyway); `unreliable_ordered` for position (stale packet worse than
missing); `reliable` for critical one-shots (fire, ability activation, score).

```gdscript
# server broadcast: explosion — reliable, non-critical channel
@rpc("authority", "call_local", "reliable", 1)
func play_explosion_at(pos: Vector3) -> void:
    $Effects.spawn_explosion(pos)

# client → server: input frame — high frequency, drop-tolerant
@rpc("any_peer", "call_remote", "unreliable", 2)
func send_input(input_frame: Dictionary) -> void:
    if multiplayer.get_remote_sender_id() != get_multiplayer_authority():
        return
    _queue_input(input_frame)

# server → client: ammo update — reliable, must arrive
@rpc("authority", "call_remote", "reliable", 1)
func update_ammo(new_count: int) -> void:
    ammo = new_count
```

### Sender validation (the `any_peer` before-`await` rule)

Every `@rpc("any_peer")` must read and validate the sender **before any state
change and before any `await`**. After `await`, `get_remote_sender_id()`
returns 0.

```gdscript
@rpc("any_peer", "call_remote", "reliable", 2)
func submit_fire(origin: Vector3, direction: Vector3, client_ts_ms: int) -> void:
    var sender_id := multiplayer.get_remote_sender_id()   # read FIRST
    if sender_id != get_multiplayer_authority():
        push_error("sender mismatch: %d" % sender_id)
        return
    if not _is_finite_vec(origin) or not _is_finite_vec(direction):
        push_error("non-finite vector from peer %d" % sender_id)
        return
    if direction.length_squared() < 0.01:
        push_error("zero direction from peer %d" % sender_id)
        return
    if absi(client_ts_ms - Time.get_ticks_msec()) > 500:
        push_error("timestamp out of window from peer %d" % sender_id)
        return
    _process_fire(origin, direction.normalized(), client_ts_ms)

func _is_finite_vec(v: Vector3) -> bool:
    return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)
```

### Input validation

Every `@rpc("any_peer")` method needs:

1. **Sender check** — `get_remote_sender_id()` matches expected caller.
2. **Range/domain check** — numeric params within sane bounds; enum values in
   the enum; arrays not too long.
3. **NaN/Inf guards** for floats — `NaN` position corrupts state.
4. **Type assertion** for containers — `data is Dictionary`, `data.has("key")`,
   `data["key"] is Vector3`.

### Rate limiting

Godot does not rate-limit RPCs. A malicious peer can flood `submit_fire` until
the server OOMs. Use a per-peer token bucket:

```gdscript
class_name RpcRateLimiter
extends RefCounted

var _buckets: Dictionary = {}
var _last_refill_ms: Dictionary = {}
var _rate_per_sec: float
var _burst: float

func _init(rate_per_sec: float, burst: float) -> void:
    _rate_per_sec = rate_per_sec
    _burst = burst

func allow(peer_id: int) -> bool:
    var now := Time.get_ticks_msec()
    var last := _last_refill_ms.get(peer_id, now) as int
    var dt_s := (now - last) / 1000.0
    _last_refill_ms[peer_id] = now
    var tokens := minf(_burst, _buckets.get(peer_id, _burst) as float + dt_s * _rate_per_sec)
    if tokens >= 1.0:
        _buckets[peer_id] = tokens - 1.0
        return true
    _buckets[peer_id] = tokens
    return false

func drop_peer(peer_id: int) -> void:
    _buckets.erase(peer_id)
    _last_refill_ms.erase(peer_id)
```

Hook `multiplayer.peer_disconnected` to call `drop_peer()`. Usage:

```gdscript
var _fire_limiter := RpcRateLimiter.new(20.0, 30.0)  # 20 shots/sec, burst 30

@rpc("any_peer", "call_remote", "reliable", 2)
func submit_fire(origin: Vector3, direction: Vector3, client_ts: int) -> void:
    var sender := multiplayer.get_remote_sender_id()
    if not _fire_limiter.allow(sender):
        push_warning("rate-limited fire from peer %d" % sender)
        return
    # ... validation + processing
```

### Anti-replay

A malicious peer can record and replay a valid `submit_fire` packet. Defences:

- **Monotonically increasing sequence number** per sender per method. Reject
  any packet with `seq <= last_seen[sender]`.
- **Timestamp staleness** combined with sequence numbers: reject packets with
  `client_ts` more than N ms older than server time.

Most horde shooters don't need per-RPC replay protection — the state machine
(weapon in cooldown) makes replays ineffective. Exception: any "reward claim"
RPC (loot, score) must have it, or a client claims the same reward 100 times.

### RPC error handling

An RPC's target can disconnect mid-call. Godot silently drops it — no error,
no callback. Plan for:

- **Reconciliation policy**: "server sent 10 gold, client disconnected" — does
  the server roll back or persist? Make the policy explicit.
- **Partial update batching**: if you send three related `update_stat` RPCs and
  the peer disconnects mid-sequence, the peer has inconsistent state. Batch
  related updates into one RPC.

---

## 6. State reconciliation

### Snapshot interpolation (remote entities)

The client renders remote entities 100–200 ms in the past, interpolating
between two received snapshots. `MultiplayerSynchronizer` does not ship with
built-in interpolation — the replicated position is a raw value. Interpolate
in your own `_physics_process`:

```gdscript
var _snap_buffer: Array[Dictionary] = []
const INTERP_DELAY_MS := 100

func _on_synchronized() -> void:
    _snap_buffer.append({"ts": Time.get_ticks_msec(), "pos": position, "rot": rotation})
    if _snap_buffer.size() > 20:
        _snap_buffer.pop_front()

func _physics_process(_delta: float) -> void:
    if _snap_buffer.size() < 2:
        return
    var render_ts := Time.get_ticks_msec() - INTERP_DELAY_MS
    var before: Dictionary = {}
    var after: Dictionary = {}
    for i in range(_snap_buffer.size() - 1):
        if _snap_buffer[i]["ts"] <= render_ts and _snap_buffer[i + 1]["ts"] >= render_ts:
            before = _snap_buffer[i]
            after = _snap_buffer[i + 1]
            break
    if before.is_empty() or after.is_empty():
        return
    var span := float(after["ts"]) - float(before["ts"])
    if span <= 0.0:
        return
    var t := (render_ts - before["ts"]) / span
    position = (before["pos"] as Vector3).lerp(after["pos"] as Vector3, t)
    rotation = (before["rot"] as Vector3).lerp(after["rot"] as Vector3, t)
```

Buffer sizing: at 20 Hz (50 ms per packet), a 100 ms buffer tolerates one lost
packet; 150 ms tolerates two. Extrapolate up to one snapshot interval on buffer
dry; never extrapolate beyond 250 ms (error grows quadratically).

### Client prediction + server correction (local player)

The local player can't tolerate a 100 ms interpolation delay. Fix: predict
locally, correct with server authority.

```gdscript
var _input_seq: int = 0
var _input_history: Array[Dictionary] = []

func _physics_process(dt: float) -> void:
    if not is_multiplayer_authority():
        return
    _input_seq += 1
    var input := _sample_input(dt)
    input["seq"] = _input_seq
    _input_history.append(input)
    _apply_input_locally(input)
    _send_input_rpc.rpc_id(1, input)

@rpc("authority", "call_remote", "reliable", 1)
func reconcile(server_pos: Vector3, server_vel: Vector3, last_processed_seq: int) -> void:
    while not _input_history.is_empty() and _input_history[0]["seq"] <= last_processed_seq:
        _input_history.pop_front()
    position = server_pos
    velocity = server_vel
    for i in _input_history:
        _apply_input_locally(i)
```

### Rollback netcode

For fighting games: every peer simulates every peer's inputs; mispredictions
trigger a full rollback and re-simulation. Requires a deterministic simulation.
**Not recommended for horde shooters** unless you have a specific reason.
Community addon: Snopek Games' Godot Rollback Netcode (Godot 4 port).

### Full state vs deltas

Godot's `REPLICATION_MODE_ON_CHANGE` handles property deltas automatically
(caches last-sent value; sends only when the current differs). For a 20-player
horde shooter: positions/velocities use `REPLICATION_MODE_ALWAYS`; health/ammo/
weapon/alive flag use `REPLICATION_MODE_ON_CHANGE`. Hand-roll a full-snapshot
pipeline only if chasing sub-16 ms latency at 20+ players.

---

## 7. Lag compensation (server-side rewind)

### Server-side position history buffer

```gdscript
# LagCompensation autoload
const HISTORY_TICKS := 30  # 0.5 s at 60 Hz

var _history: Array[Dictionary] = []

func _physics_process(_dt: float) -> void:
    if not multiplayer.is_server():
        return
    var snapshot := {
        "tick": Engine.get_physics_frames(),
        "time_ms": Time.get_ticks_msec(),
        "entities": {},
    }
    for e in get_tree().get_nodes_in_group("lag_compensated"):
        snapshot["entities"][e.get_instance_id()] = {
            "pos": e.global_position,
            "rot": e.global_rotation,
        }
    _history.append(snapshot)
    if _history.size() > HISTORY_TICKS:
        _history.pop_front()

func rewind_to(client_ts_ms: int) -> Dictionary:
    for i in range(_history.size() - 1, -1, -1):
        if _history[i]["time_ms"] <= client_ts_ms:
            return _history[i]
    return _history[0] if not _history.is_empty() else {}
```

### Bounding the rewind window

The client can lie about `client_ts` to gain unfair advantage. Cap rewind to a
realistic max ping — 150 ms is Valve's Source Engine default (covers 98% of
real players).

```gdscript
const MAX_REWIND_MS := 150

func clamp_rewind(client_ts: int) -> int:
    var now := Time.get_ticks_msec()
    return maxi(client_ts, now - MAX_REWIND_MS)
```

Validate: `client_ts <= server_time()` before rewinding (prevents future-shot
exploits where the client timestamps shots slightly ahead of server time).

### Clock synchronisation

Client `Time.get_ticks_msec()` has no inherent relationship to the server's.
Handshake offset (simpler, sufficient for horde shooters):

```gdscript
var _clock_offset_ms: int = 0

func sync_clock() -> void:
    _sync_ping.rpc_id(1, Time.get_ticks_msec())

@rpc("authority", "call_remote", "reliable", 1)
func _sync_pong(client_t0: int, server_t: int) -> void:
    var rtt := Time.get_ticks_msec() - client_t0
    _clock_offset_ms = server_t - (client_t0 + rtt / 2)

@rpc("any_peer", "call_remote", "reliable", 1)
func _sync_ping(client_t0: int) -> void:
    var sender := multiplayer.get_remote_sender_id()
    _sync_pong.rpc_id(sender, client_t0, Time.get_ticks_msec())

func server_time() -> int:
    return Time.get_ticks_msec() + _clock_offset_ms
```

Run at connect and every 10 seconds thereafter.

### Anti-cheat concerns for the rewind window

- **Time-travel**: without `MAX_REWIND_MS`, a cheater rewinds 5 s and kills
  enemies that arrived 4 s ago. Cap aggressively.
- **Future shots**: validate `client_ts <= server_time()` before rewinding.
- **NPC rewind**: Valve's engine only rewinds players by default. For a horde
  shooter, enemies are the targets — **include enemies in the rewind buffer**.
- Rewind position AND rotation; hit detection on non-spherical hitboxes depends
  on both.

---

## 8. Peer lifecycle

### Join-in-progress

A new peer connects to a 10-minute-deep session. Pattern:

1. Server detects `peer_connected(id)`.
2. Server tells new peer "load map X."
3. Peer loads scene (may take 5 s).
4. Peer RPCs `ready_for_snapshot.rpc_id(1)` to server.
5. Server sends full snapshot; spawner starts replicating dynamic nodes.

Skipping step 4 means sending RPCs to a peer whose scene tree doesn't have the
destination node yet — silently drops.

If dynamic nodes were spawned via `MultiplayerSpawner` auto-spawn list, they're
already replicated as part of the join handshake. No manual enemy list needed
in the snapshot.

```gdscript
multiplayer.peer_connected.connect(_on_peer_connected)

func _on_peer_connected(id: int) -> void:
    if not multiplayer.is_server():
        return
    _receive_join_snapshot.rpc_id(id, _build_join_snapshot())

func _build_join_snapshot() -> Dictionary:
    return {
        "wave": game_state.wave,
        "wave_time_left": game_state.wave_time_left,
        "players": get_tree().get_nodes_in_group("players").map(
            func(p): return {"peer_id": p.name.to_int(), "pos": p.global_position, "health": p.health}
        ),
    }
```

### Authentication

Gate peers via `SceneMultiplayer.auth_callback` before anything else:

```gdscript
multiplayer.auth_callback = _auth_incoming
multiplayer.peer_authenticating.connect(_on_authenticating)

func _auth_incoming(id: int, data: PackedByteArray) -> void:
    var token := data.get_string_from_utf8()
    if _verify_token(token):
        multiplayer.complete_auth(id)
    else:
        multiplayer.disconnect_peer(id)
```

If `auth_callback` is unset, the peer auto-accepts. For public servers this is
where you check JWT / Steam ticket / Epic session.

### Disconnect cleanup

`peer_disconnected(id)` fires on every remaining peer when a peer drops —
gracefully (quit) or ungracefully (crash). Ungraceful: ENet keepalive timeout
can be 5+ seconds; don't rely on instant cleanup.

```gdscript
multiplayer.peer_disconnected.connect(_on_peer_disconnected)

func _on_peer_disconnected(id: int) -> void:
    if not multiplayer.is_server():
        return
    _remove_player_state(id)
    _release_rate_limit_buckets(id)
    _release_owned_pickups(id)
    _persist_session_stats(id)
```

Every piece of state keyed by peer id needs a cleanup hook:

- **Player node**: `$Players/%d.queue_free()` on the server; spawner replicates
  despawn.
- **Inventory / held items**: drop on map or delete.
- **Held items with client authority**: reassign to server
  (`item.set_multiplayer_authority(1)`).
- **Rate-limit buckets**: `_fire_limiter.drop_peer(id)`.

### MultiplayerSpawner disconnect trap

`MultiplayerSpawner` automatically despawns nodes whose authority peer
disconnects. If a dropped item has player authority, it vanishes on disconnect.
Set dropped-item authority to the server (`set_multiplayer_authority(1)`) so
items persist.

### Host migration

Godot has no automatic host migration. Options:

- **Dedicated server** (recommended for competitive): host is never a player;
  no player drop kills the session.
- **Listen-server minimum**: when the client gets `server_disconnected`, return
  to menu with "host left" message.
- **Hand-rolled migration**: experimental; elect a new host, re-create the
  network peer, have clients reconnect. Fragile — generally not recommended for
  anything competitive.

---

## 9. Interest management

In a 20-player horde shooter, sending every enemy's position to every player
is wasteful if most players share no visible enemies.

### Area of interest (AoI)

As shown in section 3: attach an `Area3D` to each player, toggle synchronizer
visibility on body enter/exit. Bandwidth drops proportionally to
"visible entities / total entities" per peer.

For enemies (not a player), do it the other way: the enemy's synchronizer has
a visibility filter asking "is any player's AoI touching me?" Implement as a
counter maintained by server-side AoI `Area3D`s, or by a spatial query every N ms.

### Visibility layers

Beyond distance:
- **Teams**: allies see more than enemies.
- **Stealth/cloak**: only visible within X metres.
- **Fog of war**: enemies in unscouted areas invisible.

Filters compose — all must return `true` for a peer to receive state.

### Bandwidth budgets per peer

The synchronizer doesn't auto-throttle on bandwidth pressure. A custom layer
can watch `multiplayer.multiplayer_peer` stats (`get_packet_loss`, transmitted
bytes) and dynamically adjust `replication_interval` for distant enemies or
drop low-priority cosmetic updates. Justified at 30+ players or constrained
networks.

---

## 10. Common RPC pitfalls catalog

| # | Pitfall | Symptom | Fix |
|---|---|---|---|
| 1 | RPC on a node that doesn't exist on all peers | Silently drops | Spawn via `MultiplayerSpawner` first; or gate with a "ready" RPC |
| 2 | Wrong authority pin | `@rpc("authority")` fails; sender isn't the authority | `print(get_multiplayer_authority())` on both peers; reassign |
| 3 | Reliable RPC for every-tick updates | Bandwidth exhaustion, latency spikes | Switch to `unreliable` or `unreliable_ordered` |
| 4 | Unreliable RPC for critical one-shots | Occasional "ability didn't fire" | Switch to `reliable` |
| 5 | RPC mutates state the synchronizer also manages | State oscillates; last writer wins | One mechanism per property: synchronizer OR RPC, never both |
| 6 | `@rpc("any_peer")` without sender validation | Peers impersonate each other | Always validate with `get_remote_sender_id()` |
| 7 | `await` inside RPC before reading sender id | `get_remote_sender_id()` returns 0 | Read sender before any `await` |
| 8 | Broadcast when `rpc_id` would do | N× unnecessary bandwidth | Unicast when target is known |
| 9 | Large arguments (big arrays, images) in RPCs | Exceeds `max_sync_packet_size`; connection drops | Chunk, or use `send_bytes` on a separate channel |
| 10 | `allow_object_decoding = true` on untrusted peers | Remote code execution | Keep `false` (default); send Dictionaries/primitives only |
| 11 | `call_local` missing when server must also execute | Server runs logic but UI updates client-only | Add `"call_local"` |
| 12 | Channel collision (reliable + unreliable on same channel) | Reliable blocks unreliable | Use different channels per domain |
| 13 | Missing `force_readable_name = true` on replicated `add_child` | Node name differs per peer; path-based RPCs silently fail | Always `add_child(node, true)` for replicated nodes |
| 14 | RPC on a freed node | Engine crash | Check `is_instance_valid(node)` before calling |

---

## 11. Cross-peer debugging

Distributed bugs are harder than local bugs — the state is spread across
machines. Make the invisible visible.

### Logging strategies

- **Peer id in every log line**: `print("[peer %d tick %d] %s" % [multiplayer.get_unique_id(), Engine.get_physics_frames(), msg])`.
- **One log file per peer**: launch each peer with `--log-file peer1.log`.
  Grep across them to align chronologically.
- **Separate channels for event types**: network events, RPC calls, authority
  transitions, visibility changes. Enables fast filtering.

### Remote debugger

Godot 4 supports attaching the editor debugger to a running instance. For local
multiplayer test: launch the server with `--remote-debug 127.0.0.1:6007`. For
remote servers: log to stdout, aggregate via `journalctl`, grep. Don't drive
the editor debugger at a production server.

### Server-side state dump on desync

```gdscript
@rpc("authority", "call_remote", "reliable", 1)
func dump_state(reason: String) -> void:
    var path := "user://desync_%d_%s.json" % [Time.get_ticks_msec(), reason]
    var f := FileAccess.open(path, FileAccess.WRITE)
    f.store_string(JSON.stringify(_capture_state()))
    f.close()
```

When a client detects "my local state disagrees with a replicated value beyond
a threshold," it calls this on the server. Diff both dumps to find the offending
property.

### Bandwidth profiling

The Godot remote profiler shows CPU, not network bandwidth. For bandwidth:
- Wireshark on the test machine during a match reveals exact packet sizes and
  frequencies.
- `multiplayer.multiplayer_peer.get_packet_count()` polled every second gives a
  rough rate.

Budget: 50 KB/s inbound and outbound per peer as a starting target; measure;
adjust.

---

## 12. 27-question review checklist

Use this when reviewing a multiplayer plan or multiplayer-adjacent PR.

### Authority and RPC correctness

1. Is the authority model for every state category documented (authority table
   with a named authority per category)?
2. Does every `@rpc("any_peer")` method validate
   `multiplayer.get_remote_sender_id()` before any state change?
3. Does every `@rpc` have explicit mode, sync, transfer, and channel arguments
   (no bare `@rpc`)?
4. Does the mode match the access pattern (`"authority"` for server-triggered;
   `"any_peer"` only where clients must request)?
5. Does the transfer mode match the data's durability needs (`"reliable"` for
   one-shots; `"unreliable"` for tick-rate updates)?
6. Are channels used to separate independent streams?
7. Is every RPC's input validated for type, range, NaN/Inf, and length?
8. Are expensive or reward-bearing RPCs rate-limited and protected against
   replay?

### Replication

9. Are replicated properties explicitly listed in a `SceneReplicationConfig`?
   No "replicate everything"?
10. Is `REPLICATION_MODE_ALWAYS` used only for tick-rate-changing properties?
    Is `REPLICATION_MODE_ON_CHANGE` used for event-like properties?
11. Are derived / local-only values (camera shake, particles) excluded from
    replication?
12. Is `public_visibility` set to `false` where AoI filtering is required?
13. Do remote entities interpolate rather than snap to replicated values?

### Spawning

14. Is `MultiplayerSpawner` used for any dynamically-spawned node that should
    appear on all peers?
15. Are custom spawn functions consistent across peers (return a
    not-yet-in-tree node; do NOT call `add_child`)?
16. Does the pool + spawner integration avoid `queue_free` on pool members?
17. Is `spawn_limit` set defensively if client-spawning is allowed?

### Lag compensation

18. Is there a server-side position history buffer for all lag-compensated
    entities (including enemies in a PvE shooter)?
19. Is the rewind window capped to prevent time-travel exploits (150 ms is a
    sensible default)?
20. Is clock sync happening at connect and periodically thereafter?

### Lifecycle

21. Is there a join-in-progress snapshot path for new peers (including the
    "ready for snapshot" handshake before sending state)?
22. Does `peer_disconnected` trigger cleanup of all peer-keyed state (node,
    inventory, authority, rate-limit buckets)?
23. Is host-migration policy explicit (dedicated server OR "session ends on
    host drop")?
24. Is there an `auth_callback` for public-facing servers?

### Debugging

25. Does every log line include the peer id and physics tick?
26. Is there a state-dump RPC for desync investigations?
27. Is bandwidth measured in test runs, with a per-peer budget target?

Raise one issue per line that returns "no" or "unclear."

---

## Horde shooter reference configuration

Apply the above to a 20-player PvE horde shooter, server-authoritative, 60 Hz
physics on server, 20 Hz network send rate, ENet transport.

**Authority assignments.** Dedicated server (peer 1) owns: every enemy, every
pickup, every projectile (damage side), every player's health/ammo/alive state.
Each client owns their own player's input, camera, and purely visual child nodes.
Damage RPCs are `@rpc("any_peer", "call_remote", "reliable", 2)` with sender
validation plus rate limits. Player movement uses client prediction with server
reconciliation via `reconcile` RPC (section 6).

**Enemy replication with interest management.** Server runs
`MultiplayerSynchronizer` on each enemy with `REPLICATION_MODE_ALWAYS` for
position (20 Hz) and `REPLICATION_MODE_ON_CHANGE` for health.
`public_visibility = false`; AoI `Area3D` on each player drives
`set_visibility_for`. Distant enemies don't cost bandwidth. Enemy spawning uses
`spawn_function` on `MultiplayerSpawner` with variant in the data dict; pool is
server-only, clients instantiate per spawn. Projectiles are not replicated —
each client plays a cosmetic bullet from a "fire happened here" RPC; the hit is
server-authoritative via lag compensation.

**Lag-compensated hit detection.** Server keeps a 30-tick (0.5 s at 60 Hz)
position history for players and enemies. Client sends
`submit_fire(origin, direction, client_ts)`; server validates, clamps
`client_ts` to `[now - 150 ms, now]`, rewinds enemies to that tick, runs
raycast, applies damage as an authoritative state write — replicates to all
peers via synchronizer.

**Join-in-progress.** New peer hits `auth_callback` with token; server
validates; peer loads map; peer RPCs `ready_for_snapshot` to server; server
sends full snapshot (wave state, player list — enemies already replicated via
`MultiplayerSpawner` auto-spawn). New peer active in under 3 s from connection.

**Disconnect.** Ungraceful disconnect detected via ENet timeout (~5 s). Server
frees player node (spawner replicates despawn), drops pickups on the map,
flushes rate-limit buckets, persists session stats. Dedicated server keeps the
session running; other players receive `peer_disconnected` and a UI
notification.
