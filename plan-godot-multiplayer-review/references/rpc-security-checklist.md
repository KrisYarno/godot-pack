# RPC security checklist (Godot 4.6.x)

Quick-reference for `/plan-godot-multiplayer-review`. Load this whenever
`@rpc` appears in a plan or codebase. Each check is failable — raise it
as an issue if it fails.

---

## 1. @rpc annotation completeness

Every `@rpc` must declare all four positional args, or have a documented
reason for each default left in place.

- **mode** — `authority` (default) / `any_peer` / `disabled`
- **sync** — `call_remote` (default) / `call_local`
- **transfer_mode** — `unreliable` / `unreliable_ordered` / `reliable` (default)
- **channel** — integer; 0 is the implicit default

**Checks:**

- Bare `@rpc` with no args → smell: author hasn't committed to mode; demand explicit args
- `@rpc("any_peer")` with only one arg → smell: sync, transfer, channel undeclared
- Args must be identifiers, not strings or booleans — `any_peer` not `"any_peer"` is
  canonical (strings technically work in some builds; identifiers are authoritative)
- Four-arg form: `@rpc(any_peer, call_remote, unreliable, 2)` — valid example
- `@rpc("disabled")` on inherited RPCs you want to block — intentional and valid; document it

---

## 2. Sender validation (any_peer RPCs only)

Every `@rpc("any_peer", ...)` method is callable by any connected peer.
Without sender validation it is a trust boundary violation by definition.

**Checks:**

- `multiplayer.get_remote_sender_id()` is the FIRST statement in the function body
- Sender ID is validated against an allow-list or authority check before any state mutation
- Validation happens BEFORE any `await` — sender ID is only valid in the original stack frame; it returns 0 after an await
- Validation happens BEFORE any state write, node mutation, or signal emission
- Rejected calls produce a `push_error` or `push_warning` — they may be attack signals
- Pattern to verify:

```gdscript
@rpc(any_peer, call_remote, reliable)
func request_fire(ray_origin: Vector3, ray_dir: Vector3, ts: int) -> void:
    var sender := multiplayer.get_remote_sender_id()   # FIRST
    if sender != get_multiplayer_authority():           # BEFORE state
        push_error("authority violation from %d" % sender)
        return
    # state mutation here
```

---

## 3. Input validation (all RPCs accepting client data)

Every parameter a client can influence is an attack surface.

**Checks:**

- Type check every param — GDScript erases `Array[T]` element types at runtime; validate element types manually
- Range check numeric params — reject `NaN`, `Inf`, and values outside the legal domain
- Enum params: client can send any int; validate against the known enum values explicitly
- String params: cap length before any further processing
- Vector params: reject `NaN`, `Inf`, zero-vector where inappropriate (e.g. zero direction vector for a raycast)
- Node-path or node-reference params: call `is_instance_valid()` before use
- Timestamp / sequence params: validate are within a plausible range (not in the past beyond N ticks, not in the future)

---

## 4. Rate limiting

Godot does not rate-limit RPCs. The server must enforce limits.

**Checks:**

- Every RPC that triggers a reward (damage, pickup claim, score event, ability activation) has a per-peer rate limit
- High-frequency RPCs (input, movement) use token-bucket pattern to absorb burst without dropping every packet
- Rate-limited RPCs log the rejection — throttle events are attack signals
- Rate limit window and ceiling are explicit constants, not magic numbers

**RPCs that must have rate limits in a horde shooter:**

- Fire / shoot requests
- Damage application requests
- Pickup / loot claims
- Trade initiations
- Chat messages
- Ability activation requests

---

## 5. Anti-replay

A recorded valid packet replayed later is a valid-looking cheat.

**Checks:**

- High-value RPCs (pickups, trades, ability use) carry a monotonically increasing sequence number per-peer per-action-class
- Server rejects any sequence ID that is `<= last_seen[sender][action_class]`
- Server rejects actions older than N physics ticks (a concrete cap, not "old")
- Nonce cache for the highest-value actions (loot pickup, trade confirmation, death events)
- Nonce cache is bounded and evicts stale entries to avoid unbounded memory growth

---

## 6. Transfer mode discipline

Wrong transfer mode is a correctness bug and a bandwidth bug simultaneously.

**Correct assignment:**

| Use case | Transfer mode |
|---|---|
| State transitions, commands, damage confirm, inventory | `reliable` |
| Ability activations, kill events, score changes | `reliable` |
| Position updates, movement input, animation blends | `unreliable` |
| Frequent telemetry where order matters but loss is OK | `unreliable_ordered` |
| Animation trigger events (order matters, loss tolerable) | `unreliable_ordered` |

**Smells:**

- `reliable` on tick-rate movement RPCs → bandwidth crisis; use `MultiplayerSynchronizer` instead
- `unreliable` on damage application → packet loss causes desynced health; use `reliable`
- `unreliable` on ability activation → "ability didn't fire" bugs; use `reliable`
- No comment explaining the choice on any non-default transfer mode

---

## 7. Channel separation

ENet channels are independent queues. A stalled reliable packet on channel 0
blocks other reliable traffic on that channel (head-of-line blocking).

**Checks:**

- Channel 0 is the default; intentional use of channel 0 is fine for low-frequency traffic
- High-frequency streams (movement, position) are on a separate channel from low-frequency (state transitions, commands)
- Independent domains (combat, chat, system/admin) are on separate channels
- Channel assignments are constants, not inline integers
- `channel_count` argument to `create_client` / `create_server` matches the number of channels actually used (or exceeds it)

---

## 8. Common RPC pitfalls

Each entry is a concrete failure mode, not a style note.

- **`await` before sender validation** — `multiplayer.get_remote_sender_id()` returns 0 after any `await`; the call looks valid but the sender check is meaningless
- **`@rpc` on a method that also mutates state replicated by `MultiplayerSynchronizer`** — double-write; one path wins non-deterministically
- **Calling `.rpc()` on a node whose `multiplayer_authority` is not the local peer** — silently drops, no error on the caller
- **`rpc_id(0, ...)` treated as a no-op or "send to nobody"** — peer ID 0 means broadcast to all peers; this is almost never the intent
- **`call_local` omitted when the caller expects its own action to fire locally** — the local peer's function never runs; behaviour differs between local and remote players
- **`set_multiplayer_authority()` on a node followed by immediate synchronizer reads** — the synchronizer may take one frame to update; stale authority assumptions cause single-frame permission errors
- **RPC called on a freed node** — `is_instance_valid(node)` before relying on the call landing; freed nodes silently swallow RPC calls
- **Broadcasting with `.rpc()` when the target is a single peer** — use `rpc_id(target, ...)` to avoid N× unnecessary bandwidth

---

## 9. Godot 3 hallucinations to reject

Flag any of the following as wrong API — they will not compile or will not behave as intended in Godot 4.6.x.

**Authority / ownership:**

- `set_network_master(peer_id)` → use `set_multiplayer_authority(peer_id)`
- `get_network_master()` → use `get_multiplayer_authority()`
- `is_network_master()` → use `is_multiplayer_authority()`
- `get_tree().is_network_server()` → use `multiplayer.is_server()`
- `MultiplayerAPI.set_network_peer(peer)` → use `multiplayer.multiplayer_peer = peer`

**RPC keyword syntax:**

- `@rpc("server")` / `@rpc("client")` — not valid 4.x modes; use `authority` / `any_peer`
- `@rpc("sync")` / `@rpc("master")` / `@rpc("puppet")` — Godot 3 keywords; not valid in 4.x
- `@rpc(true)` / `@rpc("authority", false)` — booleans are not valid RPC args
- `master func foo():` / `puppet func foo():` / `remote func foo():` / `remotesync func foo():` — Godot 3 function prefixes; removed entirely

**Replication syntax:**

- `sync var health` / `master var ammo` / `puppet var pos` — Godot 3 variable modifiers; replaced by `MultiplayerSynchronizer`

**Direct-call API:**

- `rpc_unreliable("method", ...)` → use `@rpc(..., unreliable)` annotation + `.rpc()`
- `rpc_master("method", ...)` / `rpc_puppet("method", ...)` → removed; use authority model
- `rpc_id_unreliable(id, "method", ...)` → use `method.rpc_id(id, ...)`

---

## 10. Critical-severity triggers

These are always **CRITICAL** in a review — not high, not medium.

| Finding | Why critical |
|---|---|
| `@rpc(any_peer, ...)` with no `multiplayer.get_remote_sender_id()` check | Any peer impersonates any other; full trust bypass |
| State mutation before sender validation | Attack window even if validation exists later |
| Client-authoritative damage or score | Core loop is cheatable on day one |
| Client-authoritative ability cooldowns | Cooldown skip is trivial to exploit |
| Unbounded lag-compensation rewind | Time-travel exploit; client picks its own favorable timestamp |
| No rate limit on reward-bearing RPC | Rapid-fire exploit; infinite loot / infinite score |
| `rpc_id(0, ...)` used thinking it is a no-op | Broadcasts to every peer; data leak or unintended state change |
