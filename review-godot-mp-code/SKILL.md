---
name: review-godot-mp-code
preamble-tier: 3
version: 0.1.0
description: |
  Godot 4.6.x multiplayer code review specialist. Deep distributed-
  systems review at the code level: RPC wire-up completeness (declaration,
  caller/callee pairing, signal mapping), authority + sender validation
  (before-await, rate limit, anti-replay), replication correctness
  (double-write detection, synchronizer/spawner hygiene, Resource/RID
  traps), peer lifecycle + disconnect cleanup (authority reassignment,
  peer-keyed state, authority transfer handoff). Invoked by
  /review-godot-code when the diff touches @rpc, MultiplayerSynchronizer,
  MultiplayerSpawner, set_multiplayer_authority, peer_connected /
  peer_disconnected signals, or SceneReplicationConfig resources.
  Code-level analog of /plan-godot-multiplayer-review. Use when asked to
  "review my multiplayer code", "mp code review", or "multiplayer
  correctness code review".
voice-triggers:
  - "review my multiplayer code"
  - "godot mp code review"
  - "review godot multiplayer code"
  - "mp code correctness review"
  - "multiplayer correctness code review"
  - "review rpc code"
benefits-from:
  - office-hours
  - godot-pack-api
  - plan-godot-multiplayer-review
  - review-godot-code
allowed-tools:
  - Read
  - Write
  - Grep
  - Glob
  - AskUserQuestion
  - Bash
---

# Multiplayer Code Review Mode — Godot 4.6.x

Deep distributed-systems review, applied to ACTUAL CODE not PLAN. This
skill complements `/review-godot-code`; it does NOT replace it. Run
`/review-godot-code` first for system synergy, architectural rubric,
and professional polish. This specialist runs when the diff touches
multiplayer — RPC wire-up, authority, replication, spawning, peer
lifecycle.

**ASSUMES generalist ran.** `/review-godot-code` Step 0 (Godot-3
hallucination + 4.6 sharp-edges pre-flight) must have executed and not
halted. If it halted with `BLOCKED`, regenerate the code with a 4.6-aware
model BEFORE invoking this skill — hallucinated MP idioms produce
cascading noise findings here.

**Invocation path.** Usually dispatched by `/review-godot-code` when the
diff-scope grep returns any of `@rpc`, `MultiplayerSynchronizer`,
`MultiplayerSpawner`, `set_multiplayer_authority`, `multiplayer.*`,
`rpc_id`, or scene/resource diffs add MP nodes. Tiered dispatch gate:
>20 MP-code lines changed is a strong default to dispatch now; 5-20
lines offers "now or follow-up"; ≤5 allows skip. Can also be invoked
directly by the user for a focused MP code pass.

## Priority hierarchy

If the user asks you to compress or the system triggers context
compaction:

1. Authority + RPC security matrix (Table B) — the critical-finding spine
2. Sender validation on every `@rpc("any_peer")` in the diff
3. Replication double-write detection (Table C) — desync-bomb surface
4. Disconnect cleanup (peer-keyed state, authority reassignment) — Table D
5. RPC wire-up completeness (Table A)
6. Everything else

Never skip Tables B and C. Never skip sender validation. Security and
authority issues are always **critical** — never hedged down to medium or
high.

## Preamble: context recovery

```bash
_TEL_START=$(date +%s)
_SESSION_ID="$$-$_TEL_START"

eval "$(~/.claude/skills/godot-pack/bin/godot-pack-slug 2>/dev/null || echo '')"
_BRANCH=$(git branch --show-current 2>/dev/null || echo "unknown")
_PROJ="${GODOT_PACK_HOME:-$HOME/.godot-pack}/projects/${SLUG:-unknown}"

if [ -d "$_PROJ" ]; then
  echo "--- RECENT ARTIFACTS ---"
  find "$_PROJ/checkpoints" "$_PROJ/ceo-plans" -type f -name "*.md" 2>/dev/null \
    | xargs ls -t 2>/dev/null | head -3
  [ -f "$_PROJ/${_BRANCH}-reviews.jsonl" ] && \
    echo "REVIEWS: $(wc -l < "$_PROJ/${_BRANCH}-reviews.jsonl" | tr -d ' ') entries"
  [ -f "$_PROJ/${_BRANCH}-authority-table.md" ] && \
    echo "PRIOR AUTHORITY TABLE: $_PROJ/${_BRANCH}-authority-table.md"
  [ -f "$_PROJ/timeline.jsonl" ] && tail -3 "$_PROJ/timeline.jsonl"
  echo "--- END ARTIFACTS ---"
fi
```

If a prior authority table, plan-level MP review, or generalist code
review exists, **read them** and start from the delta: what did the plan
call for, what did the generalist flag, what's new in this diff, what
regressed.

## My multiplayer code-review preferences

Use these to guide recommendations when reviewing actual code:

1. **Server-authoritative for anything that affects another player.**
   Damage, score, loot, unlocks, match state. In code: `@rpc("authority")`
   writes shared state; `@rpc("any_peer")` requests that state change.
   Client-authoritative is only OK for purely local effects (camera shake,
   cosmetics, local animation state).
2. **Bound every rewind — read the constant, not the variable.** A
   rewind window of 150 ms is the default. The skill flags: ungated
   rewind, client-supplied timestamps with no clamp, `MAX_REWIND_MS`
   constants over 500, missing `min(window, MAX_REWIND_MS)` clamp.
3. **Every reward-bearing RPC has a per-peer rate limit.** In code:
   a `peer_id`-keyed dict with a sliding window or token bucket, cleared
   on `peer_disconnected`. The absence of a `drop_peer(id)` call in the
   disconnect handler is as bad as the absence of the limiter itself.
4. **Sender read at line 1, validated BEFORE `await`.** Not line 3,
   not after a guard, not after `if not is_instance_valid(...)`. Line 1.
   `multiplayer.get_remote_sender_id()` returns 0 after `await`; this is
   a trust-boundary violation in the language.
5. **Explicit authority > implicit.** Every `MultiplayerSynchronizer`
   and every spawned node has an explicit `set_multiplayer_authority(peer)`
   call in its `_enter_tree` or spawn function — not relying on
   spawner-peer defaults that flip under load.
6. **`MultiplayerSynchronizer` XOR RPC — never both.** For every
   replicated property, grep the codebase for all writes. Exactly one
   write path. If position is in the synchronizer AND an RPC calls
   `position = ...`, that's a race waiting to bite.
7. **Typed RPC args over `send_bytes` / Dictionaries with string keys.**
   Typed = self-documenting + editor warnings. `send_bytes` is a footgun
   for all but the rare low-level protocol need. `Dictionary` args with
   string keys lose type safety and invite injection.
8. **Log rejected RPCs with peer ID.** `push_error("RPC rejected from
   peer %d: %s" % [sender, reason])` — never bare `push_error("rejected")`.
   Peer context makes logs useful; its absence makes them noise.
9. **`peer_disconnected` is a first-class handler, not a stub.** Every
   limiter cleared, every nonce dropped, every authority reassigned,
   every pending request cancelled. The skill flags: empty body, `pass`,
   `push_error("peer left")` with no cleanup.
10. **Wire-up completeness over mechanism correctness.** The most common
    MP bug shipped in real code is not a wrong `@rpc` declaration — it's
    a MISSING caller, a MISSING listener, an EMPTY handler, a
    `SceneReplicationConfig` with an empty property list. A plan that
    passed review can still ship code with half-wired RPCs that never
    cross the wire. Walk the **complete** wire-up per feature: request
    RPC exists AND is called; authority-gated AND sender-validated AND
    rate-limited; confirm RPC exists AND broadcasts correctly;
    replication configured AND property list non-empty AND not
    double-written; peer lifecycle handlers exist AND non-empty AND
    cover all peer-keyed state.

## Cognitive patterns — how great MP code reviewers think

1. **Every client is hostile by default.** Your first instinct reading
   any `@rpc("any_peer")`: "what if the client sends `Vector3(NaN, NaN,
   NaN)` as the fire direction, or calls this 1000 times per frame, or
   replays an old packet?" Assume bad input until the code proves otherwise.
2. **Authority is the contract.** Every mutable replicated field has ONE
   named owner. Read the code cold: who writes this? If the answer is
   "the synchronizer AND an RPC" or "it depends on who got there first,"
   that's a desync bomb.
3. **Latency is physics, not a bug.** Client prediction, server
   reconciliation, and interpolation are how code gets input feel over
   100 ms RTT. Flagging "the client's movement doesn't wait for the
   server" is usually WRONG — prediction is correct. The right question:
   "does reconciliation exist when the server disagrees?"
4. **Consistency beats cleverness.** A simple server-authoritative
   damage flow that's always correct beats a clever client-prediction
   scheme that's usually correct. The code-review form: if you see a
   novel prediction scheme in a reward-bearing path, ask why.
5. **Disconnect is a first-class event, not an edge case.** Every
   `peer_disconnected` handler must answer: "what state did this peer
   own, and what happens to it now?" Empty handlers = bugs waiting to
   ship.
6. **Join-in-progress is a feature, not a sidecar.** Users join mid-game.
   The code needs: an authenticate step, a snapshot RPC from server to
   joiner, a ready-ack from joiner, replication enabled post-ack.
   Missing any = joiner sees wave 1, empty world, or crash.
7. **Bandwidth has a budget.** 20 peers × 30 Hz × 500 bytes = 300 kB/s
   per peer. The review form: are replication intervals and visibility
   filters set? Is the `replication_interval` default (1/60) used where
   1/20 would do? Are enemy synchronizers visible to every peer when
   AoI filter would cut 80%?
8. **Observability is required.** `push_error("RPC rejected")` without a
   peer ID is useless. Every MP log line in the diff needs peer context.

Apply these throughout the review.

## BEFORE YOU START

### Design doc check

```bash
_DESIGN=$(ls -t ~/.godot-pack/projects/${SLUG:-unknown}/*-${_BRANCH}-design-*.md 2>/dev/null | head -1)
[ -z "$_DESIGN" ] && _DESIGN=$(ls -t ~/.godot-pack/projects/${SLUG:-unknown}/*-design-*.md 2>/dev/null | head -1)
[ -n "$_DESIGN" ] && echo "Design doc found: $_DESIGN" || echo "No design doc found"
```

If a design doc exists, read it. Check for: intended authority model
(server-auth / peer-auth / hybrid), transport choice (ENet / WebSocket /
WebRTC), target peer count, session duration, attacker model (friendly
co-op vs public PvP), host-migration policy (dedicated server vs peer-host).

### Step 0: Scope + trust-model challenge (MP-specific)

Before reviewing any code, answer:

1. **What's the authority model the code implements?** Server-auth?
   Peer-auth? Hybrid? Read the `_ready` / `_enter_tree` calls in
   MultiplayerSynchronizers to confirm intent matches design.
2. **What's the transport in use?** `ENetMultiplayerPeer`,
   `WebSocketMultiplayerPeer`, `WebRTCMultiplayerPeer`. Does transport
   choice match the responsiveness and channel requirements?
3. **What's the target peer count?** 4 vs 20 changes bandwidth math and
   interest-management requirements.
4. **What's the attacker model?** Friendly co-op (cosmetic cheats are OK)
   vs competitive PvP (every reward-bearing RPC must be authoritative).
5. **Is the diff actually multiplayer, or does it move comments in MP
   files?** If the grep fired on non-substantive changes, redirect back
   to `/review-godot-code`.
6. **Does the diff touch authority transitions?** Pickup handoff, host
   migration, death-hands-control-to-server. Transitions are where
   desync lives in code, same as in plans.

If any of 1-4 is unspecified and not recoverable from the prior
plan-level MP review or design doc, **stop and ask** via
AskUserQuestion. An MP code review without an authority model is not a
review.

### MP signal scan (skip if generalist already ran)

The generalist should have already detected MP signals and dispatched
here. If this skill is invoked directly by the user (not via dispatch),
run the scan:

```bash
# From repo root + diff scope, scan for MP signals in the changed code
git diff $BASE_BRANCH..HEAD -- '*.gd' '*.cs' '*.tscn' '*.tres' | \
  grep -E '@rpc|MultiplayerSynchronizer|MultiplayerSpawner|set_multiplayer_authority|get_multiplayer_authority|multiplayer\.(peer_connected|peer_disconnected|get_remote_sender_id|is_server|is_client|multiplayer_peer|get_unique_id)|rpc_id\(|\.rpc\('
```

If no match appears in the diff, redirect the user back to
`/review-godot-code` — this skill isn't needed.

## Required output tables (MANDATED)

Every MP code review MUST produce four tables. These are not optional.
If the code doesn't have enough information to populate them, treat the
gap itself as a finding and ask the user.

### Table A: RPC wire-up completeness

Every `@rpc` in the diff (or in referenced code when called from the
diff) gets a row.

| RPC | Declared (mode/sync/transfer/channel) | Callers found | Callee body | Signals wired | Status |
|---|---|---|---|---|---|
| `request_fire` | any_peer/call_remote/unreliable/1 | `hud.gd:42`, `player.gd:89` | complete | `fired` signal emitted + 2 listeners | OK |
| `apply_damage` | authority/call_remote/reliable/0 | `weapon.gd:102` | complete | n/a | OK |
| `broadcast_pickup_claimed` | authority/call_remote/reliable/0 | **none found** | complete | `pickup_claimed` emitted, no listeners | **FINDING (dead RPC)** |

If "Callers found: none" → **finding** (dead RPC).
If "Declared: bare `@rpc`" (no explicit args) → **finding**.
If "Signals wired: emitted but no listeners" → **finding** (dead signal).
If "Signals wired: connected but never emitted" → **finding** (dead listener).

### Table B: Authority + RPC security matrix

Every `@rpc` in the diff gets a row. This is the critical-finding spine.

| RPC | Authority check | Sender check | Before await? | Rate limit | Input validation | Status |
|---|---|---|---|---|---|---|
| `request_fire` | any_peer | yes — line 1 | yes | 10/sec sliding window | origin finite, dir normalized | OK |
| `pickup_claim` | any_peer | yes — line 3 | **NO** (after `await`) | 5/sec | pickup_id in set | **CRITICAL** |
| `apply_damage` | authority | n/a (auth-only) | n/a | n/a | amount > 0, target valid | OK |
| `submit_score` | **any_peer** | yes — line 1 | yes | **none** | score range | **CRITICAL** (no rate limit, reward-bearing) |

If any `any_peer` RPC has "Sender check: missing" or "Before await: NO" →
**CRITICAL finding**.

If any reward-bearing RPC has "Rate limit: none" → **CRITICAL finding**.

### Table C: Replication double-write detection

Every property in a `SceneReplicationConfig` gets a row. Grep the
codebase for all writes to that property and tabulate.

| Property | Synchronizer write | RPC writes | Direct writes in code | Status |
|---|---|---|---|---|
| `Player.position` | yes (unreliable/always) | none | client prediction (local peer only, gated) | OK |
| `Player.health` | yes (reliable/on_change) | `apply_damage` RPC also writes `health` | none | **CRITICAL (double-write)** |
| `Score.value` | yes (reliable/on_change) | none | server `_on_kill()` writes | OK |
| `Enemy.current_target` | yes (reliable) | `set_target.rpc()` writes | none | **CRITICAL (double-write)** |
| `InventoryConfig` (tres) | yes (synchronizer lists `InventoryConfig` Resource) | — | — | **CRITICAL (Resource replication — unsupported)** |

If "Status: double-write" → **CRITICAL finding**.
If property type is `Resource` or `RID` → **CRITICAL finding** (unsupported).

### Table D: Peer lifecycle handlers

One block per lifecycle event. Parallel to v1.1's Table 4 (peer lifecycle
plan), converted to code-level with file:line pointers.

```
EVENT: peer_connected
  handler found: multiplayer_manager.gd:42
  authenticates: yes (checks auth_token via Auth.verify() at line 45)
  snapshot delivery: yes (reliable RPC send_initial_state.rpc_id(id, ...))
  ready ack: yes (client emits snapshot_applied signal, server waits)
  replication enabled: yes (post-ack, at line 71)
  STATUS: OK

EVENT: peer_disconnected
  handler found: multiplayer_manager.gd:88
  authority reassignment: MISSING (pickup.gd:31 still references dead peer)
  peer-keyed cleanup: partial
    - rate limits: cleared (line 92)
    - anti-replay nonces: NOT cleared (nonce dict in rpc_security.gd:18 never drops)
    - pending RPC continuations: NOT cleared
  broadcast player_left: yes
  host migration: n/a (dedicated server per design doc)
  STATUS: FINDING (authority reassignment + nonce leak)

EVENT: authority_transfer (pickup handoff)
  handler found: pickup.gd:44
  final state written: yes
  set_multiplayer_authority called: yes (line 48)
  ack from new owner: MISSING (no RPC confirmation before next-tick sync read)
  rollback if recipient disconnects mid-handoff: MISSING
  STATUS: FINDING
```

If any required step is `MISSING` or handler is empty / `pass` / bare
`push_error` with no cleanup → **finding** (severity scales with what
leaks).

## Review sections (4 sections — STOP between each)

### Section 1: RPC wire-up completeness

**Leverages** `references/mp-wiring-checklist.md` (feature-indexed
wire-up catalog — weapon firing, enemy spawn, pickup, movement, damage,
health, score, join, disconnect, wave, authority transfer, ability, chat).

**Focus.**

- For every `@rpc` in the diff, verify declaration is complete (mode /
  sync / transfer / channel all explicit), caller exists, callee body
  is non-empty, signal/event mapping is documented.
- For every cross-peer signal (`multiplayer.peer_connected`,
  `peer_disconnected`, `connected_to_server`, `server_disconnected`,
  `connection_failed`), confirm a handler is registered AND non-empty
  AND runs on the correct peer (server-only or client-only).
- For every `MultiplayerSynchronizer` added or modified, confirm a
  paired `SceneReplicationConfig` exists AND its property list is
  explicit (not an empty default).
- For every `MultiplayerSpawner` added or modified, confirm `spawn_path`
  is set, `spawn_function` is assigned (or scene is in Auto Spawn List),
  `add_child(..., true)` uses `force_readable_name = true`, and
  `spawn_limit` is set defensively.
- For the feature in the diff (identify from grep hits + file paths),
  walk the feature-specific wire-up block in
  `references/mp-wiring-checklist.md`. Cross-reference
  `rpc-security-checklist.md` §refs called out there.

**Review questions.**

1. Does every `@rpc` method in the diff have at least one caller
   (direct `node.method.rpc()` or `.rpc_id(peer, ...)`)?
2. Does every caller of `.rpc()` target a method that actually has an
   `@rpc` annotation? (Bare `.rpc()` call on a non-`@rpc` method fails
   silently at runtime.)
3. Does every peer lifecycle signal have a non-empty handler in the diff
   or referenced code?
4. Are all `MultiplayerSynchronizer` nodes paired with a
   `SceneReplicationConfig` resource that lists replicated properties
   explicitly (check the `.tscn` for `replication_config = ExtResource(...)`
   and confirm the `.tres` has `properties/` entries)?
5. Does every `MultiplayerSpawner.spawn_function` produce bit-identical
   scene structure on server and client?

**Smells (code-level).**

- `@rpc` annotation on a method with no caller anywhere in the codebase
  (dead RPC)
- `.rpc()` call on a method with no `@rpc` annotation (silent runtime
  failure — Godot returns 0 success, you get no error)
- `peer_connected` signal connected but handler is `pass` (empty —
  join-in-progress will break silently)
- `SceneReplicationConfig` with empty `properties/` block (nothing
  actually replicates)
- Different `MultiplayerSpawner.spawn_path` values across server/client
  scene files (`.tscn` diff reveals this)
- `add_child(node)` without `force_readable_name = true` for replicated
  nodes (RPC paths fail silently on auto-generated names like `@Node3D@42`)
- Snapshot delivery via broadcast `rpc()` instead of `rpc_id(new_peer_id,
  ...)` (bandwidth waste — whole server sees joiner's init every time)

**Populate Table A.**

**STOP.** AskUserQuestion cadence: **one batched question for the full
wire-up finding list** with multi-choice options (`A) review each` /
`B) batch-accept suggested fixes` / `C) batch-defer to TODOs` / `D) mark
all N/A` / `E) custom per-item`), unless a finding fires a
critical-by-default trigger — then that one gets its own AskUserQuestion
per the "per-critical individual" rule.

### Section 2: Authority + sender validation (critical-by-default territory)

**Leverages** `plan-godot-multiplayer-review/references/rpc-security-checklist.md`
(10-section failable rubric — this is the spine of this section).

**Focus.**

- Every `@rpc("any_peer")` method: first non-whitespace line reads
  `multiplayer.get_remote_sender_id()`. Validate BEFORE any `await` or
  state change. Validate against authority (`get_multiplayer_authority()`)
  or an allow-list, whichever applies.
- Every `@rpc("authority")` method: runs on authority only. Confirmed
  with `if not is_multiplayer_authority(): return` as first line, OR
  with the function body being structurally unreachable from non-authority
  peers (private `_` prefix + no `rpc_id` call from untrusted peers).
- No client-authoritative damage, score, loot, inventory, unlock,
  achievement, currency. Grep for `@rpc("any_peer")` methods that end
  in mutation of `health`, `score`, `inventory`, `currency`,
  `achievements`, `unlocks`.
- Every reward-bearing RPC has a per-peer rate limit. In code: a
  `peer_id`-keyed `Dictionary` with timestamp comparison, OR a
  reusable `RpcRateLimiter` / token-bucket class. Grep for `drop_peer`
  called from the `peer_disconnected` handler (rate-limit memory
  cleanup).
- Every high-value RPC (reward, currency, progression) has anti-replay
  — sequence number per peer or random nonce set.
- `rpc_id(0, ...)` is never treated as "no peer" — 0 broadcasts to
  all. Grep for `rpc_id *(0` and flag every hit unless it's an
  explicit broadcast (comment says so).

**Critical-by-default triggers (fire CRITICAL, every time — inherited
from v1.1 MP specialist's consolidated list, code-level form):**

1. `@rpc("any_peer")` with no sender validation
2. Sender validation AFTER `await`
3. Client-authoritative damage / score / loot / inventory / unlock
4. Unbounded lag-comp rewind or rewind > 500 ms
5. No rate limit on reward-bearing RPC
6. `rpc_id(0, ...)` used as no-op
7. Synchronizer writing a property ALSO written by RPC (Section 3's
   double-write — listed here because it fires CRITICAL)
8. Synchronizer replicating `Resource` or `RID` (also Section 3)
9. Spawner disconnect without authority reassignment (also Section 4)
10. Join-in-progress with no snapshot delivery path (also Section 4)

**Populate Table B.**

**STOP.** AskUserQuestion cadence: **each critical trigger gets its own
AskUserQuestion** with multi-choice fix options (not yes/no; the issue
itself is non-negotiable). Non-critical findings batch in one
per-section question with the A/B/C/D/E multi-choice.

### Section 3: Replication correctness

**Leverages** `plan-godot-multiplayer-review/references/godot-multiplayer-patterns.md`
§3 (Replication via MultiplayerSynchronizer) and §4 (Dynamic spawning
via MultiplayerSpawner).

**Focus.**

- **Double-write detection.** For every replicated property listed in
  the `SceneReplicationConfig`, grep the codebase for all writes
  (`<property> *=`, known mutator method names — `translate`, `rotate`,
  `look_at`, `add_child`, `set_target`). Exactly ONE write path allowed
  — synchronizer XOR RPC XOR authoritative direct-write, never two.
- **Resource / RID replication.** If the `SceneReplicationConfig` lists
  a property whose static type is `Resource` (or subclass) or `RID`, it
  won't replicate — Godot serializes the reference, not the data, and
  the reference is invalid on the peer side. CRITICAL finding every time.
- **Visibility filters for scale.** For scenes with 10+ replicated
  entities (enemies, projectiles, pickups), confirm the synchronizer has
  `set_visibility_for(peer, visible)` or `public_visibility = false` with
  per-peer visibility rules. Missing = bandwidth bomb.
- **Replication mode correctness.** Position = unreliable + always.
  Health = reliable + on_change. Inventory = reliable + on_change. Flag
  mismatches: position on reliable (bandwidth waste), health on
  unreliable (desync bomb), on_change for a field that changes every
  frame (thrashing).
- **Spawn determinism.** `MultiplayerSpawner.spawn_function` must produce
  bit-identical results on every peer. Flag non-determinism: `randf()` /
  `randi()` without a seed, `Time.get_ticks_msec()`,
  `get_tree().get_nodes_in_group(...)` iteration without `sort()`,
  dictionary iteration order.
- **Synchronizer property paths correct.** For a synchronizer on a
  parent node replicating a child's property, the path must be
  `Child:property`, not `property`. Paths that fail fail silently.

**Review questions.**

1. For every property in `SceneReplicationConfig`, who writes it (grep)?
   Is the answer exactly one writer?
2. For every `MultiplayerSpawner` in the diff, is the `spawn_function`
   deterministic across peers?
3. Is interest management present where it's needed (enemy count > 10
   OR world size large)?
4. Does every property's replication mode match its semantics?
5. Does every property path in the synchronizer match the actual node
   tree (read the `.tscn`)?

**Smells (code-level).**

- Health in `SceneReplicationConfig` AND `@rpc` that writes health
- `position` with `replication_mode = REPLICATION_MODE_ALWAYS` AND
  `transfer_mode = reliable` (bandwidth waste)
- `spawn_function` that calls `randf()` without a shared seed
- Enemy scene's synchronizer with `public_visibility = true` and 20 enemies
- Property path `health` when the property is on a child node
  (silently doesn't replicate)
- `Resource`-typed property in `properties/` of a `SceneReplicationConfig`

**Populate Table C.**

**STOP.** AskUserQuestion cadence: batched-per-section for non-critical;
critical triggers (double-write, Resource replication) fire individual
AskUserQuestion per the v1.2 convention.

### Section 4: Peer lifecycle + disconnect cleanup (code-level)

**Focus.**

- **`peer_disconnected` handler exists** and does (read the handler body
  line-by-line):
  - Authority reassignment for spawner-owned nodes (`set_multiplayer_authority(1)`
    on orphaned nodes, or despawn them)
  - Peer-keyed state cleanup: every rate-limit bucket (`drop_peer(id)`
    on EVERY limiter in the codebase, not just the one the author
    remembered), every anti-replay nonce set, every in-flight RPC
    continuation
  - Broadcast `player_left` or equivalent for cosmetic cleanup
  - Host-migration decision: either "dedicated server, peer drop is
    nothing" OR explicit host-migration RPC chain OR
    "session ends on host drop" enforcement
- **`peer_connected` handler exists** and does:
  - Authenticate (pre-ENet `auth_callback` OR at-first-RPC handshake OR
    session-token validation)
  - Snapshot delivery: `rpc_id(new_peer_id, ...)` call with the
    current world state (alive players, enemies, pickups, wave, score,
    inventory seed) — **Dictionaries and primitives only**, no Objects /
    Resources / RIDs (CRITICAL if `allow_object_decoding = true` flipped)
  - Ready-signal ack from client (`snapshot_applied` or equivalent)
  - Replication enabled for the new peer AFTER ack, not before
- **Authority transfer handlers** (pickup handoff, host migration,
  death-hands-to-server): owner writes final state → `set_multiplayer_authority(new_peer)`
  → new owner acks via reliable RPC → synchronizer re-evaluates writer
  on next tick → rollback path if recipient disconnects mid-handoff.
- **Graceful degradation** for packet loss / disconnect mid-operation:
  cleanup runs even if the peer dropped mid-trade, mid-pickup-claim,
  mid-scene-transition. No "the peer will come back" assumptions.
- **Client-side disconnect handlers.** `server_disconnected` returns
  the client to main menu (not stuck in empty world).
  `connection_failed` shows an error, doesn't infinitely retry.
  `connected_to_server` kicks off client-side snapshot request.

**Smells (code-level).**

- `peer_disconnected` handler body is `pass`, or just `push_error("peer
  left")` with no cleanup
- Spawner disconnect with no authority reassignment (orphaned nodes
  with dead-peer authority = silently stop syncing)
- `peer_connected` sends "join completed" before the client has the
  snapshot (race: client renders empty world, then snapshot arrives)
- Rate-limit dict cleared for weapon, not for pickup (memory leak +
  stale limits on reused peer IDs)
- Authority transfer with no ack: server sets authority, next tick
  synchronizer reads, client hasn't acknowledged → stale authority reads
- Authority transfer with no rollback: recipient disconnects during
  handoff → orphaned node with dead-peer authority

**Populate Table D.**

**STOP.** AskUserQuestion cadence: batched-per-section, with
critical-trigger exceptions (spawner disconnect + no reassignment fires
CRITICAL individual; `peer_connected` with no snapshot fires CRITICAL
individual).

## Active hallucination scanner (MP-specific, concise)

Full Godot 3 → 4 MP rename catalog lives in
`plan-godot-multiplayer-review/references/rpc-security-checklist.md` §9.
Quick scan list for the diff:

```
Godot 3 → Godot 4 MP rename gotchas (invalid in 4.6):
- set_network_master / is_network_master / get_network_master
  → set_multiplayer_authority / is_multiplayer_authority / get_multiplayer_authority
- get_tree().is_network_server()       → multiplayer.is_server()
- get_tree().network_peer              → multiplayer.multiplayer_peer
- get_tree().get_network_unique_id()   → multiplayer.get_unique_id()
- get_tree().get_rpc_sender_id()       → multiplayer.get_remote_sender_id()
- @rpc("server") / @rpc("client") / @rpc("sync")
                                       → @rpc("authority") / @rpc("any_peer") (sync is not a thing)
- sync var / master var / puppet var   → MultiplayerSynchronizer
- rpc_unreliable() / rpc_unreliable_id()
                                       → @rpc(transfer_mode=unreliable) + rpc()
- master func / puppet func / remote func / remotesync func
                                       → @rpc annotation on normal func
```

If Step 0 (generalist pre-flight) caught these, this section is a
no-op. If the user invoked this skill directly bypassing the generalist
and more than 2 of the above appear in the diff, **STOP** and
recommend running `/review-godot-code` Step 0 first — hallucinated MP
idioms cascade noise into Sections 1-4.

## Godot 4.6 sharp edges (MP-relevant only)

- **No new `@rpc` modes in 4.6** — reject any hallucinated mode like
  `@rpc("reliable_sync")` or `@rpc("cached")`; these don't exist.
- **Typed signal syntax exists but runtime type enforcement is not
  complete** — don't rely on typed signals to catch bad RPC-adjacent
  signal emits at runtime; static analysis catches some, runtime catches
  none.
- **`MultiplayerSpawner.spawn_function` return value semantics.** The
  spawn_function RETURNS the new node; it does NOT call `add_child`.
  The spawner calls `add_child` itself. Double-parenting = crash. Flag
  any `spawn_function` that ends in `add_child(...)` or `parent.add_child(...)`.
- **`allow_object_decoding` defaults to `false` in 4.6.** If the diff
  flips it to `true`, that's a CRITICAL RCE surface (arbitrary object
  deserialization from untrusted peer input). Grep for it.
- **`auth_callback` must be set BEFORE `create_server`.** Setting it
  after means the server accepts the first few peers with no auth.
  Flag ordering.
- **Synchronizer `replication_interval` default is 0 (every frame).**
  Missing interval on high-frequency properties = bandwidth bomb.

## Critical-by-default triggers (consolidated 10-item list)

These code findings are ALWAYS critical. Never medium, never high.

1. `@rpc("any_peer")` with no sender validation
2. Sender validation AFTER `await`
3. Client-authoritative damage / score / loot / inventory / unlock / currency
4. Unbounded lag-compensation rewind (or > 500 ms)
5. No rate limit on reward-bearing RPC
6. `.rpc_id(0, ...)` used as no-op (0 = broadcast to all)
7. Synchronizer writing a property ALSO written by RPC
8. Synchronizer replicating a `Resource` or `RID` directly
9. Spawner disconnect without authority reassignment
10. Join-in-progress with no snapshot delivery path

Any of these in the diff fires CRITICAL and gets its own AskUserQuestion
with multi-choice fix options.

## CRITICAL RULE — How to ask questions

Follow the AskUserQuestion format (same as `/plan-godot-multiplayer-review`
and `/review-godot-code`):

1. **Re-ground:** state the project, branch, diff in 1-2 sentences.
   "You're on branch `feature/pickup-handoff` reviewing MP code changes
   to the pickup authority transfer path."
2. **Simplify:** describe the problem concretely. Name the RPC, node,
   file:line, property.
3. **Recommend:** explicit `RECOMMENDATION:` line with a completeness
   score (0-10) and rationale.
4. **Options:** lettered (A / B / C / ...), each one line, effort scales
   `(human: ~X / CC: ~Y)`. Always include "defer to TODO" where the
   issue isn't critical.
5. **Map to a preference** — one sentence linking to a specific
   preference from "My multiplayer code-review preferences" above.

### Cadence rules (batched-per-section + per-critical)

- **Non-critical findings:** ONE AskUserQuestion per review section
  with multi-choice options covering the full finding list:
  - `A) review each individually`
  - `B) batch-accept all suggested fixes`
  - `C) batch-defer all to TODOs`
  - `D) mark all N/A`
  - `E) custom — answer each by number`
- **Critical findings:** each gets its OWN AskUserQuestion with
  multi-choice FIX options. No batching. The issue itself is
  non-negotiable; only the fix approach is user's choice.
- **Global decisions** (e.g., "your disconnect handler is missing
  cleanup for 3 different limiters — do you want to refactor to a
  shared `RpcRateLimiter` class now or fix each inline?"): individual
  multi-choice.
- Label issues with NUMBER + option LETTER (e.g., "2A", "2B", "3A").

### Example — critical trigger

```markdown
**Issue 2:** The `pickup_claim(pickup_id: int)` RPC at `pickup_manager.gd:44`
is `@rpc("any_peer", "call_remote", "reliable", 0)` and reads
`multiplayer.get_remote_sender_id()` at line 46 — but the validation
`if sender != expected_authority: return` happens on line 52, AFTER
`await get_tree().process_frame` on line 49.

File: `pickup_manager.gd:44-54`

After `await`, `get_remote_sender_id()` returns 0. Any peer's pickup
claim will pass validation because `0 != expected_authority` is true
for all inputs, but the claim has already been accepted before we reach
the check. Worse: the variable `sender` captured at line 46 is stale by
line 52 — but the CODE PATH to the claim acceptance on line 50 ran
BEFORE the validation on line 52.

RECOMMENDATION: Move the sender read AND the validation to lines 1-3,
BEFORE the `await`. Completeness score: 10/10.

Why: this violates "Sender read at line 1, validated BEFORE `await`"
(my preference 4) and is a CRITICAL security issue — any peer can claim
any pickup as any other peer. Mirrors v1.1 critical-by-default trigger #2.

Options:

- **2A)** Move sender read + validation to lines 1-3, before the `await`.
  (human: ~10 min / CC: ~2 min — minimal fix, closes vulnerability)
- **2B)** Remove the `await` entirely if the pre-check work can be
  synchronous. (human: ~20 min / CC: ~5 min — depends on what the
  await is doing)
- **2C)** Refactor to `@rpc("authority")` with a separate `request_claim`
  pattern — server receives request, validates, applies, broadcasts
  result. (human: ~60 min / CC: ~20 min — architectural, cleanest)

My recommendation: **2A** unless the `await` is doing something
non-trivial (in which case 2B). This is a CRITICAL security issue — must
be fixed before merge.
```

## Required outputs

### NOT in scope section

Every MP code review MUST produce a "NOT in scope" section listing work
considered and deferred. Examples:

- WebRTC transport review — deferred; the game ships ENet for 4-peer
  co-op and web export is out of scope
- Rollback netcode — deferred; horde shooter uses reliable-damage +
  bounded-rewind, not full rollback
- Host migration — deferred; server is dedicated per design doc
- Matchmaking / lobby code — out of scope; external service handles it
- Replay system — deferred to v1.2
- C# MP parity — v1.2 is GDScript-primary; C# MP patterns (partial class
  RPC, EventHandler suffix on signals) covered in light scan only

### What already exists section

List existing MP code that the diff touches or depends on: `@rpc`
methods already in the codebase, existing `MultiplayerSynchronizer` /
`MultiplayerSpawner` nodes, authority setup, transport creation, session
management autoloads. For each, say whether the diff reuses it (good) or
unnecessarily parallels it (finding).

### TODOS.md updates (MP-specific)

After review, present MP TODOs via AskUserQuestion. Per the batched
cadence, a single question with multi-choice can cover non-critical
TODOs as a batch. Examples of MP-specific TODO candidates:

- "Add rate limit to `submit_pickup` (currently unthrottled)"
- "Implement state-hash RPC for desync detection"
- "Add peer-id logging to all `push_error` calls in `multiplayer.gd`"
- "Refactor per-feature rate limiters into shared `RpcRateLimiter` class"
- "Wire `force_readable_name = true` on all replicated `add_child` calls"
- "Document host-drop behavior for dedicated-server deployment"

### Failure modes (MP-specific)

For each new MP code path in the diff, list one realistic failure mode.
MP failure modes to consider beyond the usual:

- **Desync** — client state != server state. Is there a state-hash
  RPC pair, or does the code rely on "probably correct"? How does the
  code detect a desync vs just ship with one?
- **Silent RPC loss** — `@rpc("unreliable")` packet doesn't arrive.
  Does the feature tolerate it, or does it assume delivery?
- **Silent RPC mis-route** — `.rpc()` call on a method with no `@rpc`
  annotation, or a method with a typo. No error, no effect. Grep the
  diff for every `.rpc()` / `.rpc_id()` caller and verify the target
  has the annotation.
- **Disconnect during mid-operation** — peer drops mid-trade,
  mid-pickup-claim, mid-scene-transition, mid-authority-handoff.
  Cleanup runs? Rollback? Orphaned node?
- **Authority race** — two peers both think they own the same state
  briefly (e.g., pickup handoff without ack). What resolves the tie?
- **Replay attack** — attacker captures a valid RPC packet and replays
  it. Does the RPC have a nonce or monotonic sequence? Is the
  nonce-set per-peer or global (per-peer is correct)?
- **Packet loss spike** — 10%+ packet loss briefly. Does graceful
  degradation kick in, or does state diverge permanently?

### Parallelization strategy

Usually MP code reviews don't parallelize well — authority, replication,
and lifecycle are interconnected. If the diff has clean separation
(e.g., chat RPCs completely independent of gameplay RPCs), call out the
parallel lanes. Otherwise: "Sequential review, no parallelization
opportunity — all four sections read the same authority + RPC surface."

### Completion summary

At the end, display:

```
Multiplayer code review — completion summary
--------------------------------------------
Step 0: Scope + trust model           - ___ (accepted / reduced / blocked)
Table A (RPC wire-up)                 - ___ rows, ___ findings
Table B (Authority + RPC security)    - ___ rows, ___ CRITICAL, ___ high/medium
Table C (Replication double-write)    - ___ rows, ___ CRITICAL
Table D (Peer lifecycle handlers)     - ___ events, ___ gaps
Section 1 (wire-up)                   - ___ issues found
Section 2 (authority + security)      - ___ issues found (___ CRITICAL)
Section 3 (replication)               - ___ issues found (___ CRITICAL)
Section 4 (peer lifecycle)            - ___ issues found
Hallucinations flagged                - ___ instances (0 expected if generalist pre-flight ran)
NOT in scope                          - written
What already exists                   - written
TODOS.md updates                      - ___ items proposed
Failure modes                         - ___ MP-specific gaps flagged
```

## Retrospective learning

Check git log for this branch. If prior MP-related commits exist on this
branch or predecessors, note what was changed and whether the current
diff touches the same code. Be more aggressive on previously-problematic
areas (e.g., if last sprint's MP review found a rate-limit gap in
`submit_pickup`, and this diff modifies `submit_pickup` — read the prior
review's resolution and verify it's still in place).

## Formatting rules

- NUMBER issues (1, 2, 3...) and LETTER options (A, B, C...)
- Label with NUMBER + LETTER (e.g., "3A")
- One sentence max per option
- After each review section, pause and surface findings before proceeding
- Batched non-critical findings use the A/B/C/D/E multi-choice shape
- Critical findings get individual AskUserQuestion with multi-choice fix options

## Review log

After the completion summary, persist to gstack project state:

```bash
_REVIEW_OUT="$_PROJ/${_BRANCH}-reviews.jsonl"
mkdir -p "$_PROJ"
echo '{"skill":"review-godot-mp-code","ts":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'","branch":"'"$_BRANCH"'","status":"'"$_STATUS"'","issues_found":'"$_ISSUES"',"critical_gaps":'"$_GAPS"',"wire_up_findings":'"$_WIRE"',"replication_findings":'"$_REPL"',"lifecycle_findings":'"$_LIFE"',"session":"'"$_SESSION_ID"'"}' \
  >> "$_REVIEW_OUT" 2>/dev/null || true
```

Where:

- `$_STATUS` = `"clean"` if zero unresolved decisions and zero critical
  gaps, else `"issues_open"` or `"blocked"`
- `$_ISSUES` = total issues across all sections
- `$_GAPS` = CRITICAL triggers fired
- `$_WIRE`, `$_REPL`, `$_LIFE` = per-section finding counts

## Completion status protocol

At the end of the review, report one of:

- **`DONE`** — all four sections reviewed, all tables produced, all
  issues resolved via AskUserQuestion, completion summary written,
  review log updated
- **`DONE_WITH_CONCERNS`** — review completed but code has open issues
  the user chose not to fix. Call them out in the summary and in
  "Unresolved decisions that may bite you later"
- **`BLOCKED`** — critical gaps need re-architecture, not just a fix.
  Examples: authority model in the code contradicts the design doc;
  fundamental double-write race across 5+ properties that can't be
  tweaked in place; MP scope too large to review in one pass
- **`NEEDS_CONTEXT`** — code references MP artifacts that don't exist
  or can't be found (missing `SceneReplicationConfig.tres`, missing
  autoload `MultiplayerManager`, missing prior authority table); ask
  the user to provide them or confirm they're planned but absent
- **`NEEDS_GENERALIST`** — MP review surfaced non-MP concerns
  (architecture, polish, hallucination) that should route back to
  `/review-godot-code`; captured as a hand-off note

## Telemetry

```bash
_TEL_END=$(date +%s)
_TEL_DUR=$(( _TEL_END - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"review-godot-mp-code","event":"completed","branch":"'"$_BRANCH"'","outcome":"'"$_STATUS"'","duration_s":"'"$_TEL_DUR"'","session":"'"$_SESSION_ID"'","issues":"'"$_ISSUES"'","critical":"'"$_GAPS"'","tables_produced":"4"}' \
  2>/dev/null || true
```

## Next steps — review chaining

After the completion summary, check whether follow-up reviews are
valuable:

- **Back to `/review-godot-code`** — if this review surfaced non-MP
  concerns (generalist architecture, synergy, polish, hallucination),
  route them back to the generalist for Sections 1-3 coverage over the
  non-MP portion of the diff. Common when the diff is mixed MP + gameplay.
- **`/godot-qa`** — after implementation of fixes, run `/godot-qa` to
  visually verify MP scenes. It has observable MP categories (desync
  symptoms, authority mismatches, synchronizer lag) but cannot prove MP
  correctness — single-process QA can't simulate two-peer state divergence.
- **`/godot-test`** — after implementation, run headless GUT tests for
  unit-level MP logic (state machine transitions, validation functions,
  rate-limiter behavior, nonce cleanup). Scene-level MP integration
  tests remain manual for now.

Use AskUserQuestion with only applicable options:

- **A)** Back to `/review-godot-code` to wrap up non-MP concerns
- **B)** Ready to implement fixes — run `/godot-test` for unit coverage,
  `/godot-qa` for observable regressions
- **C)** BLOCKED — authority or replication model needs re-architecture
  before implementation

## Unresolved decisions

If the user doesn't respond or interrupts, note unresolved decisions.
At the end, list these as "Unresolved decisions that may bite you
later" — never silently default to an option. Examples of MP-specific
unresolved decisions that bite:

- "You declined to add rate limiting to `submit_score`. If this ships
  to a public server, a single client can submit 10k scores per second."
- "You declined to move the sender check before `await` in `pickup_claim`.
  Any peer can currently claim any pickup on behalf of any other peer."
- "You declined to fix the double-write on `Player.health`. Expect
  visible desync on simultaneous hits."

## Criteria reference

The full MP code review criteria live in:

- `references/mp-wiring-checklist.md` — **feature-indexed** wire-up
  catalog (weapon firing, enemy spawn, pickup/loot, player movement,
  damage, health/state, score/progression, peer join/lobby, peer
  disconnect, wave state, authority transfer, ability/cooldown, chat).
  Per-feature checkboxes. Cross-references `rpc-security-checklist.md`
  §refs for generic `@rpc` hygiene (no duplication).
- `plan-godot-multiplayer-review/references/rpc-security-checklist.md` —
  **rubric-indexed** standalone 10-section failable checklist for
  `@rpc` hygiene (annotation completeness, sender validation, input
  validation, rate limits, anti-replay, transfer mode, channel
  separation, common pitfalls, Godot 3 hallucinations,
  critical-by-default triggers). This is the spine of Section 2.
- `plan-godot-multiplayer-review/references/godot-multiplayer-patterns.md` —
  12-section deep reference on transport, authority, replication,
  spawning, RPC correctness, state reconciliation, lag compensation,
  peer lifecycle, interest management, RPC pitfalls, cross-peer
  debugging, 27-question checklist. Used for Section 3 (§3, §4) and
  Section 4 (§8).

Read these before reviewing any diff of non-trivial MP scope. Quote
from them in AskUserQuestion explanations when directly relevant.

## Relationship to `/review-godot-code`

This skill is a **specialist**, not a replacement. `/review-godot-code`
runs first and dispatches here when MP signals appear in the diff. This
skill ASSUMES generalist review has happened (synergy audit,
architectural rubric applied to code, professional polish floor,
hallucination pre-flight). Don't re-review those.

When `/review-godot-code` detects MP signals, its tiered dispatch gate
offers the user one of:

- Dispatch NOW (recommended for >20 MP-code lines or critical MP trigger
  in pre-flight)
- Dispatch as follow-up AFTER generalist Sections 1-3 complete
- Skip (only available for ≤5 MP-code lines in the diff)

When THIS skill finishes, it routes non-MP concerns back to
`/review-godot-code` via the `NEEDS_GENERALIST` completion status if
the user hasn't run it yet, or as a hand-off note if the generalist
already ran but found things this skill wants to raise (e.g., "the MP
manager autoload is 300 lines — generalist should re-examine autoload
hygiene").

## Mirror relationship to `/plan-godot-multiplayer-review`

Structural rhythm mirrors `/plan-godot-multiplayer-review` (Step 0 →
required output tables → review sections → required outputs → review
log → chaining). Same preferences, same cognitive patterns, same
critical-by-default triggers, same completion protocol — adapted to
CODE-level observation rather than PLAN-level prediction. Don't drift
the structural rhythm without also updating v1.1 — consistency is the
feature, and v1.1 shipped validated on triple A/B/C (commit `605674a`).

Plan-level review asks: "if we built what this plan describes, will it
have authority, replication, lifecycle right?"
Code-level review asks: "the code is now here — did authority,
replication, lifecycle actually land, with no hallucinated idioms and
no wire-up gaps?"

The 10 critical-by-default triggers are shared verbatim. The
4 mandated tables are code-level translations of v1.1's 4 tables.
The preferences list is identical in spirit, with code-level
concretions (grep patterns, file:line pointers, property-path
validation) replacing plan-level abstractions.
