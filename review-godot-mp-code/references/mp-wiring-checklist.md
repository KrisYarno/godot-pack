# Multiplayer wiring completeness checklist

Used by `/review-godot-mp-code`. Feature-indexed view of MP wire-up — catches
missed RPC signals, missing authority, absent replication, peer-lifecycle gaps.

**Sibling:** generic `@rpc` hygiene (annotation completeness, sender/input
validation, rate limit, anti-replay, transfer mode, channels, pitfalls, Godot 3
renames, CRITICAL triggers) lives in `rpc-security-checklist.md`. This file
defers to it for generics and keeps only feature-specific wiring.

## How to use

For each feature the diff touches: walk its block → check the sibling §refs →
walk the feature-specific checkboxes → grep to verify. Also walk Global
MP wire-up and Grep patterns once per review.

Severity: CRITICAL (exploitable) / high (correctness) / medium (quality) / low (polish).

---

## Per-feature RPC completeness

### Feature: weapon firing

Hygiene: `rpc-security-checklist.md` §1, §2, §3 (`is_finite`, non-zero dir, ts window), §4 (reward-path rate limit).

- [ ] Rate-limiter bucket cleared on `peer_disconnected` (high — memory leak)
- [ ] Server-authoritative raycast via `PhysicsDirectSpaceState3D.intersect_ray` (CRITICAL — never trust client hit)
- [ ] Lag-compensation rewind clamped to `MAX_REWIND_MS` (150 ms default) (CRITICAL — time-travel exploit)
- [ ] `apply_damage` to target uses `@rpc("authority", ...)` (high — only server writes health)
- [ ] Cosmetic "fire happened" broadcast for muzzle/tracer VFX (medium)
- [ ] Ammo replicated via `MultiplayerSynchronizer` `REPLICATION_MODE_ON_CHANGE` OR server→client RPC, not both (high — no double-write)
- [ ] Fire RPC on combat channel, not channel 0 (medium — see §7)

Grep: `@rpc.*request_fire|@rpc.*fire|@rpc.*shoot`, `get_remote_sender_id`, `intersect_ray` (server side).

### Feature: enemy spawn

Hygiene: §2 applies only to any explicit `@rpc` that triggers a spawn; `MultiplayerSpawner` handles the replication itself.

- [ ] Spawning uses `MultiplayerSpawner` (high — manual spawn won't reach new peers)
- [ ] `spawn_path` set; enemy scene in Auto Spawn List OR `spawn_function` assigned (high)
- [ ] `add_child(enemy, true)` — `force_readable_name = true` (high — RPC paths depend on stable names)
- [ ] Only server executes spawn (`if not multiplayer.is_server(): return`) (CRITICAL)
- [ ] Custom `spawn_function` returns node but does NOT call `add_child` (high — spawner adds; double-parent crash otherwise)
- [ ] Enemy has `MultiplayerSynchronizer` child with position property (high — otherwise clients see static enemies)
- [ ] Enemy synchronizer authority explicitly set to 1 / server (high — default varies)
- [ ] `spawn_limit` set defensively (medium — DoS defense)
- [ ] Pool members never `queue_free`d — state flag + return-to-pool (high)
- [ ] `tree_exiting` connected for per-peer cleanup, NOT `despawned` (fires too late) (medium)

Grep: `MultiplayerSpawner|spawn_function|spawn_path`, `add_child.*true|force_readable_name`.

### Feature: pickup / loot claim

Hygiene: §1, §2, §4 (reward-path), §5 (CRITICAL — nonce / monotonic sequence).

- [ ] Server checks pickup still exists + unclaimed (`is_instance_valid()`) (high)
- [ ] Server-authoritative proximity check — don't trust client distance (high)
- [ ] Pickup authority is server, not client (high — dupe exploit prevention)
- [ ] Dropped items (player disconnect) reassigned to server authority `set_multiplayer_authority(1)` (high — spawner auto-despawns peer-authority nodes, items vanish otherwise)
- [ ] Inventory update replicated via `REPLICATION_MODE_ON_CHANGE` OR RPC, not both (high — no double-write)

### Feature: player movement replication

Hygiene: §1, §2 (input RPC), §6 (input = `unreliable`, reconcile = `reliable`).

- [ ] Local player: client-authoritative input + server reconciliation (high — no feel without prediction)
- [ ] `reconcile` RPC from server: `@rpc("authority", "call_remote", "reliable", N)` with last-processed seq (high)
- [ ] Remote players: `MultiplayerSynchronizer` `REPLICATION_MODE_ALWAYS`, `replication_interval = 0.05` (20 Hz) (high)
- [ ] Local player's synchronizer does NOT fight client prediction — disable sync writes on local peer (high)
- [ ] Snapshot interpolation buffer (100-200 ms) on remote entities (medium — or they teleport)
- [ ] Input sequence numbers monotonic per-peer (high — reconciliation correctness; anti-replay §5)
- [ ] `set_multiplayer_authority(owner_id)` called in `_enter_tree` based on name (high)
- [ ] Movement input never bypasses prediction to directly write replicated position (high — single-writer invariant)

### Feature: damage application

Hygiene: §1, §3 (damage finite, non-negative, in range), §6 (`reliable`).

- [ ] `apply_damage` uses `@rpc("authority", "call_local", "reliable", N)` — `call_local` if listen-server (high)
- [ ] Target is `is_instance_valid()` before mutation (high)
- [ ] Authoritative state write `set_health(value)`, NOT delta `apply(-5)` (high — packet loss desyncs deltas)
- [ ] Health replication via `REPLICATION_MODE_ON_CHANGE`, NOT separate `set_health` RPC (high — no double-write)
- [ ] Death transition (`health <= 0`) handled exactly once server-side (high — race on simultaneous hits)
- [ ] Damage source recorded for score/kill attribution (medium)

### Feature: health/state replication

Hygiene: synchronizer-driven; §8 pitfall "`@rpc` that also mutates synchronizer state" — never double-write.

- [ ] Health property listed in `SceneReplicationConfig` (high)
- [ ] Mode is `REPLICATION_MODE_ON_CHANGE` with `delta_interval ≈ 0.1` (high)
- [ ] No `@rpc` method also writes health (high — no double-write)
- [ ] Not a `Resource` or `RID` property (high — unsupported, silent fail)
- [ ] Synchronizer property path correct (`Child:health`, not `health`, when on child node) (high — paths fail silently)
- [ ] `public_visibility = false` if AoI filtering expected (high)
- [ ] Alive flag (`is_alive: bool`) replicated on change (medium)

### Feature: score / progression

Hygiene: §1, §2, §4 (rate limit), §5 (anti-replay on kill-attribution).

- [ ] Score RPC is `@rpc("authority", ...)` — server writes, clients read (CRITICAL — client-authoritative score = instant exploit)
- [ ] Progression persistence is server-side only (CRITICAL)
- [ ] Score replicated via `REPLICATION_MODE_ON_CHANGE`, not per-tick (medium)

### Feature: peer join / lobby

Hygiene: §2 (on join-side RPCs), §3 (validate snapshot-request payloads).

- [ ] `multiplayer.peer_connected.connect(_on_peer_connected)` wired in server-side autoload or main scene `_ready` (high)
- [ ] `_on_peer_connected` handler guards with `if not multiplayer.is_server(): return` (high)
- [ ] Join handshake: peer RPCs `ready_for_snapshot` AFTER loading map (high — otherwise snapshot arrives to empty tree)
- [ ] Server sends `receive_join_snapshot` RPC with wave state, player list (high)
- [ ] `MultiplayerSpawner` auto-replicates existing dynamic children to new peer (verify spawn list populated) (high)
- [ ] `auth_callback` set BEFORE `create_server` for public-facing servers (high — otherwise any peer auto-accepts)
- [ ] Join snapshot uses `rpc_id(new_peer_id, ...)`, NOT broadcast (medium — bandwidth)
- [ ] Snapshot is Dictionaries/primitives only — no Objects, Resources, RIDs (CRITICAL — `allow_object_decoding` stays false)

### Feature: peer disconnect

Hygiene: N/A (signal-driven, not RPC-driven).

- [ ] `multiplayer.peer_disconnected.connect(_on_peer_disconnected)` wired (high)
- [ ] Handler is server-only (high)
- [ ] Player node cleaned up: `$Players/%d.queue_free()` (high)
- [ ] Rate-limit buckets cleared: `_fire_limiter.drop_peer(id)` for EVERY limiter in the codebase (high — memory leak)
- [ ] Anti-replay nonce state cleared for dropped peer (high)
- [ ] Authority-held items (projectiles, pickups) freed OR reassigned to server (high — else `MultiplayerSpawner` auto-despawns and items vanish)
- [ ] Spawner authority reassigned if the dropping peer was a spawn authority (CRITICAL — spawning silently stops)
- [ ] Session stats persisted BEFORE node free (medium)
- [ ] Remaining peers receive disconnect notification (UI) (low)
- [ ] Host-migration policy explicit: dedicated-server OR "session ends on host drop" (high)

### Feature: wave state

Hygiene: §1, §6 (transitions `reliable`).

- [ ] Wave counter/timer replicated from server via synchronizer `REPLICATION_MODE_ON_CHANGE` (high)
- [ ] Wave-transition RPC: `@rpc("authority", "call_local", "reliable", N)` (high)
- [ ] `call_local` present if wave spawning logic runs on server too (high)
- [ ] Wave state included in join snapshot (high — joiner sees wave 1 otherwise)
- [ ] Wave-complete event is server-authoritative (high)

### Feature: authority transfer (e.g., pickup handoff)

Hygiene: §8 pitfall "`set_multiplayer_authority()` followed by immediate synchronizer reads" — stale authority one frame.

- [ ] `set_multiplayer_authority(peer_id, recursive)` called explicitly (high)
- [ ] Transfer happens on exactly one peer (server), never simultaneously on two (CRITICAL — Godot doesn't enforce exclusivity; dupe exploit)
- [ ] Recipient peer gets `authority_changed` notification via RPC or synchronizer spawn (high)
- [ ] Synchronizer reads deferred one frame after `set_multiplayer_authority` (medium — stale authority same frame)
- [ ] Handoff path has rollback if recipient disconnects mid-handoff (high)
- [ ] Horde-shooter pickups: prefer server-referees-request ("Option C") over client-authority handoff (medium)

### Feature: ability / cooldown

Hygiene: §1, §2, §4 (rate limit). Client-authoritative cooldown is CRITICAL per §10.

- [ ] Cooldown is server-authoritative (CRITICAL — client cooldown skip is trivial)
- [ ] Server checks `cooldown_remaining <= 0` before applying effect (CRITICAL)
- [ ] Ability VFX broadcast separately from effect application (medium)

### Feature: chat / text messages

Hygiene: §1, §2, §3 (string length cap), §4 (rate limit), §7 (dedicated channel).

- [ ] Server relays, never trusts client "from" field (CRITICAL — impersonation)
- [ ] Chat on dedicated reliable channel, NOT channel 0 (high — HoL blocking on combat traffic)

---

## Global MP wire-up requirements

Walk every review. Generic RPC rules (no-bare-`@rpc`, sender validation,
synchronizer-OR-RPC, no-`Resource`-replication, `rpc_id(0)`-is-broadcast)
cross-reference `rpc-security-checklist.md` §10.

**Peer lifecycle handlers:**

- [ ] `peer_connected` handler exists (high)
- [ ] `peer_connected` handler sends snapshot to joiner via `rpc_id(id, ...)` (high)
- [ ] `peer_disconnected` handler exists (high)
- [ ] `server_disconnected` handler on client side — return to menu (high)
- [ ] `connection_failed` handler on client side (high)
- [ ] `connected_to_server` handler wires client-side snapshot request (high)

**Peer-keyed state cleanup inventory (on every `peer_disconnected`):**

- [ ] Player node / inventory (high)
- [ ] Authority-held items (projectiles, pickups, spawned nodes) freed OR reassigned to server (high)
- [ ] Rate-limit buckets — every limiter in the codebase (high — memory leak)
- [ ] Anti-replay nonce/sequence state (high)
- [ ] Spawner authority reassignment if the dropping peer was a spawn authority (CRITICAL)
- [ ] Pending RPC continuations waiting on that peer (medium)

**Authority and replication wire-up:**

- [ ] Authority explicitly declared via `set_multiplayer_authority()` — never relying on defaults alone (high)
- [ ] `MultiplayerSpawner` nodes have authority pinned to server for non-player entities (high)
- [ ] Every `add_child` of a replicated node uses `force_readable_name = true` (high — RPC paths fail silently on auto-named nodes)

**Security-critical globals (kept here for visibility):**

- [ ] `allow_object_decoding` is false (default) — RPC args are Dictionaries/primitives (CRITICAL — RCE surface if flipped on)
- [ ] `auth_callback` set BEFORE `create_server` for public servers (high)

**Channels and clock:**

- [ ] Clock-sync RPC pair exists and runs at connect + every ~10 s (high — lag compensation depends on it)
- [ ] Channel constants declared (`const COMBAT_CHANNEL := 2`), not inline integers (medium)
- [ ] `channel_count` passed to `create_server`/`create_client` >= max channel used (high — mismatched channels silently drop)

**Caller-side invariants:**

- [ ] Every RPC caller-side checks `is_instance_valid(target_node)` before `.rpc()` (medium — freed nodes silently swallow RPCs)

---

## Hallucination scan

See `rpc-security-checklist.md` §9 for the full Godot 3→4 rename catalog
(authority ownership, RPC keyword syntax, replication syntax, direct-call API).
Grep during every review — any match indicates pre-Godot-4 training data.

---

## Grep patterns for verification

```bash
# RPC declarations exist
grep -rn '@rpc' --include='*.gd'

# Bare @rpc (missing args) — ALL should have 4 args
grep -rn '^@rpc *$\|^@rpc()' --include='*.gd'

# any_peer RPCs MUST pair with sender validation
grep -rn '@rpc.*any_peer' --include='*.gd' -A 5 | grep -B1 'func '
grep -rn 'get_remote_sender_id' --include='*.gd'

# Peer lifecycle wiring
grep -rn 'peer_connected\|peer_disconnected\|connected_to_server\|server_disconnected\|connection_failed' --include='*.gd'

# Authority declarations
grep -rn 'set_multiplayer_authority\|get_multiplayer_authority\|is_multiplayer_authority' --include='*.gd'

# Replication configuration
grep -rn 'MultiplayerSynchronizer\|MultiplayerSpawner\|SceneReplicationConfig' --include='*.gd' --include='*.tscn'
grep -rn 'REPLICATION_MODE_ALWAYS\|REPLICATION_MODE_ON_CHANGE' --include='*.gd'

# Authentication
grep -rn 'auth_callback\|peer_authenticating\|complete_auth' --include='*.gd'

# Rate limiter presence
grep -rn 'RpcRateLimiter\|rate_limit\|token.*bucket\|drop_peer' --include='*.gd'

# Dangerous: object decoding
grep -rn 'allow_object_decoding' --include='*.gd'

# Dangerous: rpc_id(0, ...) — broadcast, almost never intended
grep -rn 'rpc_id *(0' --include='*.gd'

# Godot 3 hallucinations (full catalog in rpc-security-checklist.md §9)
grep -rEn 'set_network_master|is_network_master|get_network_master|is_network_server|rpc_unreliable|rpc_master|rpc_puppet|rset_unreliable|master func|puppet func|remote func|remotesync func|sync var|master var|puppet var|@rpc\("(server|client|sync|master|puppet)"' --include='*.gd'

# force_readable_name on add_child for replicated nodes
grep -rn 'add_child' --include='*.gd' | grep -v 'true'  # review each result
```

Any unchecked box = finding. Aggregate output grouped by severity (CRITICAL → high → medium → low).
