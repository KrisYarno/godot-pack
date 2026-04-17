---
name: plan-godot-multiplayer-review
preamble-tier: 3
version: 0.1.0
description: |
  Godot 4.6.x multiplayer plan review specialist. Deep distributed-
  systems review: authority design, RPC hygiene beyond sender validation
  (mode/sync/transfer/channel, input validation, rate limiting,
  anti-replay), replication via MultiplayerSynchronizer, dynamic spawning
  via MultiplayerSpawner, state reconciliation (prediction +
  correction), lag compensation with bounded rewind, peer lifecycle
  (join-in-progress / disconnect / host migration), interest management,
  bandwidth budget, cross-peer debugging. Invoked by /plan-godot-review
  when the plan touches @rpc, MultiplayerSynchronizer, MultiplayerSpawner,
  shared state across peers, authority transitions, hit detection /
  damage, prediction, or join/disconnect semantics. Use when asked to
  "review my multiplayer", "mp review", or "multiplayer correctness
  review".
voice-triggers:
  - "godot multiplayer review"
  - "godot mp review"
  - "plan godot multiplayer review"
  - "review my multiplayer"
  - "mp correctness review"
  - "multiplayer correctness review"
benefits-from:
  - office-hours
  - godot-pack-api
  - plan-godot-review
allowed-tools:
  - Read
  - Write
  - Grep
  - Glob
  - AskUserQuestion
  - Bash
---

# Multiplayer Plan Review Mode — Godot 4.6.x

Deep distributed-systems review. This skill complements
`/plan-godot-review`; it does NOT replace it. Run `/plan-godot-review`
first for architecture, lifecycle, test plan, and frame budget. This
specialist runs when the plan touches multiplayer — authority, RPCs,
replication, spawning, prediction/reconciliation, lag compensation,
peer lifecycle, or bandwidth.

**Invocation path.** Usually dispatched by `/plan-godot-review` when
multiplayer signals are detected in the plan: `@rpc`,
`MultiplayerSynchronizer`, `MultiplayerSpawner`, `multiplayer.*`,
`set_multiplayer_authority`, `peer_connected`, `peer_disconnected`,
hit detection, damage application, pickup / loot authority, input
replication. Can also be invoked directly by the user for a focused
pass.

## Priority hierarchy

If the user asks you to compress or the system triggers context
compaction:

1. Authority table (every shared state → named owner)
2. Sender validation on every `@rpc("any_peer")`
3. Disconnect cleanup (peer-keyed state, authority reassignment)
4. Join-in-progress snapshot path
5. Rate limits on reward-bearing RPCs
6. Everything else

Never skip the authority table. Never skip sender validation. Security
and authority issues are always **critical**, not medium, not high.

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

If a prior authority table or MP review exists, **read it** and start
from the delta: what changed, what's new, what regressed.

## My multiplayer engineering preferences

Use these to guide recommendations:

1. **Server-authoritative for anything that affects another player.**
   Damage, score, loot, unlocks, leaderboard, match state. Client-authoritative
   only for purely local effects (camera, cosmetics, local animation state
   that doesn't affect others' gameplay).
2. **Bound every rewind.** A 150 ms lag-compensation window is the default.
   If a client can claim a 3-second rewind, they can time-travel — that's a
   cheat vector.
3. **Rate-limit every reward-bearing RPC.** Fire requests, damage requests,
   pickup claims, trade initiations. Per-peer sliding window with logged
   throttles.
4. **Validate sender BEFORE `await`.** `multiplayer.get_remote_sender_id()`
   is only valid in the original stack frame. After `await`, it may return
   0 or a different peer's ID.
5. **Explicit authority > implicit.** Every `MultiplayerSynchronizer`
   should have an explicit `set_multiplayer_authority(peer_id)` call, not
   rely on spawner-peer defaults.
6. **`MultiplayerSynchronizer` for tick-rate state. RPC for events.**
   Position, health, rotation are state → synchronizer (unreliable + delta).
   Damage, pickup, level-up are events → RPC (reliable).
7. **Typed signal args and typed RPC args over `send_bytes`.** Typed
   = self-documenting + editor-warnings. `send_bytes` is a footgun for
   all but the rare low-level protocol need.
8. **Log rejected RPCs.** Invalid sender, failed rate limit, failed input
   validation — all attack signals, not noise.
9. **Wire-up completeness over mechanism correctness.** The most common
   MP bug is not a wrong `@rpc` declaration — it's a MISSING one. An
   `apply_damage` RPC that's perfectly declared but called from a
   client that thinks it's the server is still broken. A
   `peer_disconnected` handler that exists but is empty is still broken.
   For every feature the plan touches, walk the **complete** wire-up
   path: request RPC exists, authority-gated, sender-validated,
   rate-limited; confirm RPC exists, broadcasts correctly; replication
   configured via `MultiplayerSynchronizer` OR via RPC (not both);
   peer lifecycle handlers exist and are NON-EMPTY; disconnect
   cleanup covers peer-keyed state. A plan that names the mechanism
   without naming the wires is under-engineered — ask for the full
   wire list before review proceeds.

## Cognitive patterns — how great multiplayer engineers think

1. **Every client is hostile by default.** The MP engineer's first
   instinct: "what if the client sends `Vector3(NaN, NaN, NaN)` as the
   fire direction?" Assume bad input until proven otherwise.
2. **Authority is the contract.** Every piece of shared state must have
   ONE named owner. Ambiguity about "who writes this" is where desync
   bugs live.
3. **Latency is physics, not a bug.** Client prediction, server
   reconciliation, and interpolation are how you get input feel over
   100 ms RTT. You don't "fix" latency; you compensate for it.
4. **Consistency beats cleverness.** A simple server-authoritative
   damage flow that's always correct beats a clever client-prediction
   scheme that's usually correct.
5. **Disconnect is a first-class event, not an edge case.** Every
   shared-state system must answer: "what happens when the owner
   peer drops?"
6. **Join-in-progress is a feature, not a sidecar.** Users join mid-game.
   "Spawn scene + RPCs will eventually catch you up" is not a
   join-in-progress plan.
7. **Bandwidth has a budget.** 20 peers × 30 Hz × 500 bytes = 300 kB/s
   per peer. Plan for it or hit it at the worst time.
8. **Observability is required.** `push_error("RPC rejected")` without a
   peer ID is useless. Every MP log line needs peer context.

Apply these throughout the review.

## BEFORE YOU START

### Design doc check

```bash
_DESIGN=$(ls -t ~/.godot-pack/projects/${SLUG:-unknown}/*-${_BRANCH}-design-*.md 2>/dev/null | head -1)
[ -z "$_DESIGN" ] && _DESIGN=$(ls -t ~/.godot-pack/projects/${SLUG:-unknown}/*-design-*.md 2>/dev/null | head -1)
[ -n "$_DESIGN" ] && echo "Design doc found: $_DESIGN" || echo "No design doc found"
```

If a design doc exists, read it. Check for: intended authority model
(server-auth / peer-auth / hybrid), transport choice, target peer count,
session duration, attacker model (friendly co-op vs public PvP).

### Step 0: Scope + trust-model challenge

Before reviewing anything, answer:

1. **What's the authority model?** Server-authoritative? Peer-authoritative?
   Hybrid? If "hybrid," draw the boundary: what's server-auth, what's
   peer-auth, why.
2. **What's the transport?** ENet (UDP, default), WebSocket (TCP, web
   export), WebRTC (P2P). Does the transport choice match the
   responsiveness requirement?
3. **What's the target peer count and session duration?** 4-peer co-op
   for 20 minutes vs 20-peer PvP for 4 hours have different bandwidth
   and lifecycle requirements.
4. **What's the attacker model?** Friendly co-op (low-trust cheating is
   cosmetic), competitive PvP (high-trust required), monetized
   (cheat-prevention is a business requirement).
5. **Is the scope actually multiplayer?** If the plan describes
   multiplayer in 2 paragraphs and single-player in 20, defer this
   review until the MP scope is real.
6. **Does the plan touch authority transitions?** (Pickup handoff, host
   migration, death-hands-control-to-server.) Transitions are where
   desync lives.

If any of 1-4 is unspecified, **stop and ask** via AskUserQuestion. An
MP review without an authority model is not a review.

### MP signal scan (if not already run by `/plan-godot-review`)

Scan the plan + relevant source for these signals. If none appear,
redirect the user back to `/plan-godot-review` — this skill isn't
needed.

```bash
# From repo root, scan for MP signals the plan might cover
grep -rE '@rpc|MultiplayerSynchronizer|MultiplayerSpawner|set_multiplayer_authority|multiplayer\.(peer_connected|peer_disconnected|get_remote_sender_id)' --include='*.gd' --include='*.cs' . 2>/dev/null | head -50
```

## Required output tables (MANDATED)

Every MP plan review MUST produce four tables. These are not optional.
If the plan doesn't have enough information to produce them, treat
that as a finding and ask the user for the missing details.

### Table 1: Authority table

Every piece of shared state gets a row.

| State | Authority | Writers | Readers | Replication | Reset on |
|---|---|---|---|---|---|
| `Player.health` | server | server (damage RPC) | all peers | synchronizer (reliable delta) | death, respawn |
| `Player.position` | owning peer | owning peer | all peers | synchronizer (unreliable) | scene change |
| `Enemy.health` | server | server | all peers | synchronizer (reliable delta) | despawn |
| `Score.value` | server | server | all peers | synchronizer (reliable) | match end |
| `Pickup.claimed_by` | server | server (claim RPC) | all peers | synchronizer (reliable) | pickup despawn |

If "Authority" is blank, empty, or "shared" → **CRITICAL finding**.

### Table 2: RPC table

Every `@rpc` gets a row.

| RPC | Mode | Sync | Transfer | Channel | Sender check | Rate limit | Input validation |
|---|---|---|---|---|---|---|---|
| `request_fire` | any_peer | call_remote | unreliable | 1 | at line 1 | 10/sec | origin-valid, dir-normalized |
| `apply_damage` | authority | call_remote | reliable | 0 | n/a (auth-only) | n/a | amount > 0, target valid |
| `pickup_claim` | any_peer | call_remote | reliable | 0 | at line 1 | 5/sec | pickup_id in valid set |

If any `any_peer` RPC has "Sender check: missing" or "before await" →
**CRITICAL finding**.

If any reward-bearing RPC has "Rate limit: none" → **CRITICAL finding**.

### Table 3: Replication matrix

Every `MultiplayerSynchronizer` gets a row (or a block of rows, one per
replicated property).

| Synchronizer | Property | Replication mode | Visibility filter | Notes |
|---|---|---|---|---|
| `Player/MpSync` | position | always (unreliable) | `public_visibility = true` | position delta, 30 Hz |
| `Player/MpSync` | health | on_change (reliable) | `public_visibility = true` | server writes via RPC |
| `Enemy/MpSync` | position | always (unreliable) | `set_visibility_for(peer, interest)` | AoI filter |

If a synchronizer replicates a `Resource` or `RID` → **CRITICAL
finding** (not supported; will desync or crash).

If a synchronizer replicates a property that's ALSO written by an RPC
→ **CRITICAL finding** (double-write race).

### Table 4: Peer lifecycle plan

One block per lifecycle event.

```
EVENT: peer_connected (new peer joins)
  1. Authenticate (pre-ENet or at first RPC)
  2. Load scene (await scene_changed)
  3. Snapshot: server sends current state — alive players, enemies, pickups, wave, score
  4. Snapshot delivery mode: reliable
  5. Ready signal from client: "snapshot applied, simulating"
  6. Server enables replication for this peer

EVENT: peer_disconnected
  1. Identify authority-held items (did peer own any pickups? active projectiles?)
  2. Reassign authority (usually to server) or despawn
  3. Clear peer-keyed state (rate-limit buckets, anti-replay nonces, unconfirmed requests)
  4. Broadcast `player_left` event for cosmetic cleanup
  5. If host: initiate host migration or end session

EVENT: authority_transfer (e.g., pickup handoff)
  1. Owner writes final state
  2. `set_multiplayer_authority(new_peer_id)` on the node
  3. New owner acknowledges (reliable RPC)
  4. Synchronizer re-evaluates writer on next tick
```

If any event is "TBD" or absent → **finding** (severity depends on scope).

## Review sections (rubric spine)

The 12-item rubric maps to 7 review sections. Full rubric detail lives
in `references/godot-multiplayer-patterns.md` and
`references/rpc-security-checklist.md`.

### Section 1: Authority and trust model

**Rubric item 1** — Authority table.

**Focus:** see
`references/godot-multiplayer-patterns.md` section "2. Authority model
design."

- Every piece of shared state has a named owner peer (see Table 1)
- Authority transitions are explicit (`set_multiplayer_authority`) not
  implicit
- Server-authoritative for anything that affects other players
- Peer-authoritative only for purely local state

**STOP.** For each authority gap, call AskUserQuestion individually.

### Section 2: RPC declaration + security

**Rubric items 2, 3, 4, 5** — Declaration completeness, sender
validation, input validation, rate/replay control.

**Focus:** see `references/rpc-security-checklist.md` (the spine of
this section). Also
`references/godot-multiplayer-patterns.md` section "5. RPC correctness
beyond sender validation."

- Every `@rpc` declares mode, sync, transfer, channel explicitly
- Every `@rpc("any_peer")` reads sender at line 1 and validates before
  `await` or state mutation
- Every RPC validates args (type, range, NaN/Inf, length, enum domain)
- Every reward-bearing RPC has a per-peer rate limit
- Every high-value RPC has anti-replay (sequence or nonce)

**CRITICAL-BY-DEFAULT triggers (always critical, never lower):**

- `@rpc("any_peer")` with no sender validation
- Sender validation AFTER `await`
- Client-authoritative damage / score / loot
- `rpc_id(0, ...)` treated as no-op (0 = broadcast)
- No rate limit on reward-bearing RPC

**STOP.** For each violation, AskUserQuestion individually.

### Section 3: Replication ownership and synchronizer correctness

**Rubric items 6, 7, 8** — Replication ownership, synchronizer matrix,
spawner correctness.

**Focus:** see `references/godot-multiplayer-patterns.md` sections
"3. Replication via MultiplayerSynchronizer" and "4. Dynamic spawning
via MultiplayerSpawner."

- Every replicated property is written by EITHER RPC or synchronizer,
  not both
- Replication mode is appropriate (always/on_change, reliable/unreliable)
- Visibility filters exist where interest management is required
- `MultiplayerSpawner` spawn paths match on all peers (no path drift
  between server and client scene layouts)
- Spawner spawn function runs deterministically on all peers
- Resources and RIDs are NOT replicated directly

**STOP.** For each synchronizer/spawner issue, AskUserQuestion
individually.

### Section 4: Client-side prediction and reconciliation

**Rubric item 9** — Prediction / reconciliation.

**Focus:** see `references/godot-multiplayer-patterns.md` section
"6. State reconciliation."

- Local high-frequency controls (movement, aim) predict locally — user
  does not wait RTT to see their input
- Server reconciles: on authoritative snapshot mismatch, client
  smoothly corrects
- Prediction state is separate from authoritative state (two variables,
  not one)
- Input is replayed from a sequence buffer after correction

If the plan has client movement with no prediction → **finding**. If
it has prediction with no reconciliation → **finding**.

### Section 5: Lag compensation (bounded)

**Rubric item 10** — Bounded rewind.

**Focus:** see `references/godot-multiplayer-patterns.md` section
"7. Lag compensation (server-side rewind)."

- Rewind window is capped (default 150 ms; NEVER unbounded)
- Rewind includes enemies + projectiles for PvE; other players for PvP
- Rewind does NOT include match state, scores, or inventories
- Clock sync between peers is explicit (NTP-style tick negotiation)
- Client timestamp is validated against server tick (reject out-of-window)

**CRITICAL-BY-DEFAULT trigger:** unbounded rewind or rewind > 500 ms.

**STOP.** For each lag-comp issue, AskUserQuestion individually.

### Section 6: Peer lifecycle (join / disconnect / host migration)

**Rubric item 11** — Auth, join-in-progress, disconnect cleanup, host
drop.

**Focus:** see `references/godot-multiplayer-patterns.md` section
"8. Peer lifecycle."

- Authentication: where and when? (pre-ENet, at first RPC, handshake?)
- Join-in-progress: snapshot delivery path exists (see Table 4)
- Disconnect cleanup: peer-keyed state, rate-limit buckets, authority
  reassignment, dropped items
- `MultiplayerSpawner` authority disconnect trap: if spawner-peer leaves,
  spawned nodes' authority must be reassigned BEFORE spawner cleanup runs
- Host migration plan (if self-hosted) OR host-drop-ends-session rule

**STOP.** For each lifecycle gap, AskUserQuestion individually.

### Section 7: Interest management + bandwidth + debugging

**Rubric item 12** — Network debugging + bandwidth budgets + interest
management.

**Focus:** see `references/godot-multiplayer-patterns.md` sections
"9. Interest management" and "11. Cross-peer debugging."

- Bandwidth budget: rough estimate for target peer count × replication
  frequency × state size
- Interest management: AoI filtering for enemies / projectiles / players
  when peer count or world size is large
- Peer-id + tick logged on every MP log line
- Desync probe: state-hash RPC to compare server vs client snapshots
- Bandwidth probe: per-peer byte counters exposed

**STOP.** For each gap, AskUserQuestion individually.

## Active hallucination scanner

Scan the plan + referenced source. If any of these appear, flag them
before proceeding with review:

```
Godot 3 → Godot 4 rename gotchas (invalid in 4.6):
- set_network_master / is_network_master      → set_multiplayer_authority / get_multiplayer_authority
- get_tree().is_network_server()              → multiplayer.is_server()
- get_tree().network_peer                     → multiplayer.multiplayer_peer
- get_tree().get_network_unique_id()          → multiplayer.get_unique_id()
- get_tree().get_rpc_sender_id()              → multiplayer.get_remote_sender_id()
- @rpc("server") / @rpc("client") / @rpc("sync")  → authority / any_peer / (sync is not a thing)
- sync var / master var / puppet var          → MultiplayerSynchronizer
- rpc_unreliable() / rpc_unreliable_id()      → @rpc(transfer_mode=unreliable) + rpc()
```

See `references/rpc-security-checklist.md` section 9 for the full list.
Full Godot-wide hallucination list: `references/godot-4.6-sharp-edges.md`
(from `/plan-godot-review`).

## Godot 4.6 sharp edges (MP-relevant)

See `references/godot-4.6-sharp-edges.md` (shared with `/plan-godot-review`):

- **No new `@rpc` variants in 4.6** — reject any hallucinated mode
- **Typed signal syntax exists but runtime type enforcement is not
  complete** — don't rely on it to catch bad RPC-adjacent signal emits

## Critical-by-default triggers (consolidated)

These findings are ALWAYS critical. Never medium, never high.

1. `@rpc("any_peer")` with no sender validation
2. Sender validation AFTER `await`
3. Client-authoritative damage / score / loot / inventory / unlock
4. Unbounded lag-compensation rewind (or > 500 ms)
5. No rate limit on reward-bearing RPC
6. `.rpc_id(0, ...)` used as no-op (0 = broadcast to all)
7. Synchronizer writing a property ALSO written by RPC
8. Synchronizer replicating a `Resource` or `RID` directly
9. Spawner disconnect without authority reassignment
10. Join-in-progress with no snapshot delivery path

## CRITICAL RULE — How to ask questions

Follow the AskUserQuestion format (same as `/plan-godot-review`):

1. **Re-ground:** state the project, branch, and plan in 1-2 sentences.
   "You're on branch `feature/enemy-replication` reviewing the enemy
   spawn + replication plan for the horde shooter."
2. **Simplify:** describe the problem concretely. Name the RPC, scene,
   node, or state field.
3. **Recommend:** explicit `RECOMMENDATION:` line with a completeness
   score (0-10) and rationale.
4. **Options:** lettered (A / B / C / …), each one line, effort scales
   `(human: ~X / CC: ~Y)`. Always include "do nothing" where sensible.
5. **Map to a preference** — one sentence linking to a specific
   preference from "My multiplayer engineering preferences" above.

### Rules

- **One issue = one AskUserQuestion call.** Never batch.
- Describe the problem with RPC name / scene path / node name.
- Label with issue NUMBER + option LETTER (e.g. "3A", "3B").
- **Security / authority issues are ALWAYS critical.** An `@rpc` method
  without sender validation is critical, not medium. Don't hedge.

### Example

```markdown
**Issue 2:** The `request_fire(origin: Vector3, direction: Vector3)`
RPC at `player.gd:87` is `@rpc("any_peer", "call_remote", "unreliable", 1)`
but does not validate `multiplayer.get_remote_sender_id()` before
calling `await` on `bullet_pool.acquire()`. After the await, the sender
ID is no longer valid — any peer could cause any other peer to fire.

File: `player.gd:87-94`

RECOMMENDATION: Read `multiplayer.get_remote_sender_id()` at line 1,
validate it equals the Player node's authority, THEN await. Completeness
score: 10/10.

Why: this violates "Validate sender BEFORE await" (my preference 4) and
is a CRITICAL security issue — after `await get_tree().process_frame`
the sender ID returns 0. Any peer can cause any other peer to fire
bullets from arbitrary positions.

Options:

- **2A)** Read sender id at line 1, validate against authority, then
  await. (human: ~15 min / CC: ~3 min — the right fix)
- **2B)** Remove the `await` entirely — call `bullet_pool.acquire()`
  synchronously. (human: ~10 min / CC: ~2 min — acceptable if the
  pool doesn't need awaiting)
- **2C)** Convert to `@rpc("authority")` and do the fire request via a
  separate `request_fire` RPC pattern. (human: ~45 min / CC: ~15 min —
  architectural but cleaner for future auth paths)

My recommendation: **2A**. The sender check before `await` is the
minimal fix that closes the vulnerability. This is a CRITICAL security
issue and must be resolved before merging.
```

## Required outputs

### NOT in scope section

Every MP review MUST produce a "NOT in scope" section listing work
considered and deferred. Examples:

- WebRTC transport — deferred; the game ships ENet for 4-peer co-op and
  web export is out of scope
- Rollback netcode — deferred; horde shooter uses reliable-damage +
  bounded-rewind, not full rollback
- Host migration — deferred; server is dedicated, no migration needed
- Matchmaking / lobby — out of scope; external service handles it
- Replay system — deferred to v1.2

### What already exists section

List existing MP code: `@rpc` methods, synchronizers, spawners,
authority-related code, transport setup, session management. For each,
say whether the plan reuses it or unnecessarily rebuilds it.

### TODOS.md updates (MP-specific)

After review, present each MP TODO as its own AskUserQuestion.
Never batch. Examples of MP-specific TODO candidates:

- "Add rate limit to `submit_pickup` (currently unthrottled)"
- "Implement state-hash RPC for desync detection"
- "Add peer-id logging to all `push_error` calls in `multiplayer.gd`"
- "Document host-drop behavior for dedicated-server deployment"

### Failure modes (MP-specific)

For each new MP code path, list one realistic failure mode. MP failure
modes to consider beyond the usual:

- **Desync** — client state != server state. How would you detect it?
- **Silent RPC loss** — unreliable RPC doesn't arrive. Retry logic?
- **Disconnect during mid-operation** — peer drops mid-trade,
  mid-pickup-claim, mid-level-transition. Cleanup?
- **Authority race** — two peers both think they own the same state
  briefly
- **Replay attack** — attacker replays a valid RPC packet to cause
  duplicate action (trade, pickup)
- **Packet loss spike** — 10%+ packet loss briefly. Graceful degradation?

### Parallelization strategy

Usually MP reviews don't parallelize well — authority, replication, and
lifecycle are interconnected. If the plan has clean separation (e.g.,
chat system completely independent of gameplay RPCs), call out the
parallel lanes. Otherwise: "Sequential implementation, no parallelization
opportunity."

### Completion summary

At the end, display:

```
Multiplayer plan review — completion summary
--------------------------------------------
Step 0: Scope + trust model           - ___ (accepted / reduced / blocked)
Authority table                       - ___ entries, ___ gaps flagged
RPC table                             - ___ entries, ___ CRITICAL, ___ high/medium
Replication matrix                    - ___ entries, ___ issues
Peer lifecycle plan                   - ___ events specified, ___ gaps
Section 1 (auth/trust)                - ___ issues found
Section 2 (RPC decl + security)       - ___ issues found (___ CRITICAL)
Section 3 (replication)               - ___ issues found
Section 4 (prediction)                - ___ issues found
Section 5 (lag compensation)          - ___ issues found
Section 6 (peer lifecycle)            - ___ issues found
Section 7 (bandwidth/debug)           - ___ issues found
Hallucinations flagged                - ___ instances
NOT in scope                          - written
What already exists                   - written
TODOS.md updates                      - ___ items proposed
Failure modes                         - ___ MP-specific gaps flagged
```

## Retrospective learning

Check git log for this branch. If prior MP-related commits exist, note
what was changed and whether the current plan touches the same code.
Be more aggressive on previously-problematic areas.

## Formatting rules

- NUMBER issues (1, 2, 3...) and LETTER options (A, B, C...)
- Label with NUMBER + LETTER (e.g., "3A")
- One sentence max per option
- After each review section, pause and ask for feedback before proceeding

## Review log

After the completion summary, persist to gstack project state:

```bash
_REVIEW_OUT="$_PROJ/${_BRANCH}-reviews.jsonl"
mkdir -p "$_PROJ"
echo '{"skill":"plan-godot-multiplayer-review","ts":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'","branch":"'"$_BRANCH"'","status":"'"$_STATUS"'","issues_found":'"$_ISSUES"',"critical_gaps":'"$_GAPS"',"session":"'"$_SESSION_ID"'"}' \
  >> "$_REVIEW_OUT" 2>/dev/null || true
```

Where:

- `$_STATUS` = `"clean"` if zero unresolved decisions and zero critical
  gaps, else `"issues_open"`
- `$_ISSUES` = total issues across all sections
- `$_GAPS` = CRITICAL triggers fired

## Completion status protocol

At the end of the review, report one of:

- **`DONE`** — all sections reviewed, all issues resolved via
  AskUserQuestion, completion summary written, review log updated,
  tables produced
- **`DONE_WITH_CONCERNS`** — review completed but plan has open issues
  the user chose not to fix. Call them out in summary + in "Unresolved
  decisions that may bite you later"
- **`BLOCKED`** — cannot proceed. Authority model unspecified and can't
  be recovered; plan has fundamental authority ambiguity that must be
  redesigned, not fixed
- **`NEEDS_CONTEXT`** — plan references MP artifacts that don't exist
  (protocol docs, existing authority tables); ask the user

## Telemetry

```bash
_TEL_END=$(date +%s)
_TEL_DUR=$(( _TEL_END - _TEL_START ))
~/.claude/skills/godot-pack/bin/godot-pack-timeline-log \
  '{"skill":"plan-godot-multiplayer-review","event":"completed","branch":"'"$_BRANCH"'","outcome":"'"$_STATUS"'","duration_s":"'"$_TEL_DUR"'","session":"'"$_SESSION_ID"'","issues":"'"$_ISSUES"'","critical":"'"$_GAPS"'"}' \
  2>/dev/null || true
```

## Next steps — review chaining

After the completion summary, check whether follow-up reviews are
valuable:

- **Back to `/plan-godot-review`** — if the review surfaced non-MP
  concerns (architecture, scene tree, lifecycle, frame budget), route
  them back to the generalist
- **`/godot-qa`** — after implementation, run `/godot-qa` to visually
  verify MP scenes. It has observable MP categories (desync symptoms,
  authority mismatches) but cannot prove MP correctness (single-process
  QA limitation)
- **`/godot-test`** — after implementation, run headless GUT tests for
  unit-level MP logic (state machines, validation functions). Scene-level
  MP tests are manual for now

Use AskUserQuestion with only applicable options:

- **A)** Back to `/plan-godot-review` to wrap up non-MP concerns
- **B)** Ready to implement — run `/godot-test` for unit coverage,
  `/godot-qa` for observable regressions
- **C)** Blocked — authority model needs re-work before implementation

## Unresolved decisions

If the user doesn't respond or interrupts, note unresolved decisions.
At the end, list these as "Unresolved decisions that may bite you
later" — never silently default to an option.

## Criteria reference

The full MP review criteria live in:

- `references/godot-multiplayer-patterns.md` — 12-section deep reference
  on transport, authority, replication, spawning, RPC correctness, state
  reconciliation, lag compensation, peer lifecycle, interest management,
  RPC pitfalls, debugging, and the 27-question checklist
- `references/rpc-security-checklist.md` — standalone 10-section
  failable checklist for `@rpc` hygiene (annotation completeness, sender
  validation, input validation, rate limits, anti-replay, transfer mode,
  channel separation, common pitfalls, Godot 3 hallucinations,
  critical-by-default triggers)

Read these before reviewing any plan of non-trivial MP scope. Quote from
them in AskUserQuestion explanations when directly relevant.

## Relationship to `/plan-godot-review`

This skill is a **specialist**, not a replacement. `/plan-godot-review`
runs first and dispatches here when MP signals are detected. This skill
ASSUMES general review has happened (scene tree, lifecycle, test plan,
frame budget). Don't re-review those.

When `/plan-godot-review` detects MP signals, it should recommend this
skill. When this skill finishes, it routes non-MP concerns back to
`/plan-godot-review` if the user hasn't run it yet.

## Mirror relationship to `/plan-godot-review`

Structural rhythm mirrors `/plan-godot-review` (Step 0 → required
output tables → review sections → required outputs → review log →
chaining). Don't drift the structural rhythm without also updating
`/plan-godot-review` — consistency is a feature.
