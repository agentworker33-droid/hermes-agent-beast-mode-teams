---
name: mesh-map-wiring
description: When the user wants to wire agent-to-agent interconnect (Mesh Map) into an onboard-*.sh deployment script — i.e. add Collaboration blocks to SOUL.md files, a MESH-MAP.md manifest, INBOX-* drop-zone files, and a zombie-gate guard. Triggers on "mesh map", "wire the agents", "interconnect", "agent edges", "E1/E2/... edges", "who-feeds-whom", or any request to make a sold/team of agents talk to each other per the Mesh Map framework.
---

# Mesh Map Wiring (for onboard-*.sh deployment scripts)

## What this skill produces
Given an `onboard-<team>.sh` that creates N agent profiles (each with a `SOUL.md`), this skill adds the **interconnect layer** so agents actually signal each other in real time, not just run isolated crons. Three deliverables:

1. **Collaboration blocks** injected into each agent's `SOUL.md` (who reads/writes what, Pattern #2 event-triggered signals).
2. **`workspace/MESH-MAP.md`** — the canonical edge table (Edge ID | From→To | Pattern | Drop file | Trigger).
3. **`workspace/INBOX-*.md`** drop-zone files — one per signal consumer, appended to by producers.
4. **Zombie-gate guard** — fails fast if any declared agent lacks a `SOUL.md` (the recurring bug class).

## Framework (5-pattern taxonomy)
- **#1 Handoff** — producer writes artifact, consumer reads at its next cron (time-decoupled).
- **#2 Signal** — producer drops a one-line alert into consumer's `INBOX-<consumer>.md` IMMEDIATELY on event (severity-gated; do NOT wait for next cron). The default for risk/execution seams.
- **#5 Loopback** — agent feeds another agent's output back (deferred to Phase-2 unless cheap).

Patterns reference `MESH-MAP-SPEC.md` (the spec doc). If it doesn't exist yet, inline the pattern meaning in the SOUL block comment.

## Step-by-step

### 0. Pre-flight: verify no zombies BEFORE wiring
The #1 recurring failure: the script's `AGENTS=(...)` array creates dirs in a loop, but `SOUL.md` is written only for a subset (satellites get dirs, no SOUL). Grep the script:
```
grep -oE 'profiles/[a-z-]+/SOUL\.md' onboard-X.sh | sort -u   # written
grep -E '^\s+"(boss|...)"' onboard-X.sh | ...                  # declared
```
If declared > written → those agents are zombies. **Build their SOUL.md first** (see Step 1.5) — you cannot wire an edge to a non-existent SOUL. (This hit trading's launch-sniper/polymarket and electrician's satellites.)

### 1. Add missing satellite SOUL.md blocks (if any zombies)
Insert `cat > "$CUSTOMER_DIR/profiles/<agent>/SOUL.md" << '<HEREDOC>'` blocks right after the last existing SOUL block (before Step 4). Keep them consistent with the boss SOUL's described role for that agent. Minimum sections: `# Identity`, `## Business Context` (satellite → reports to Boss, capital from Portfolio-Manager, risk from Risk-Manager), `## Core Responsibilities`, `## Collaboration` (Reads from / Writes to / Signals / Escalates), `## Cron Jobs`, the standard `## Memory Rules` + `## Selective Shared Memory` + `## 🔄 Team Coordination (CRITICAL)` + `## Avoid (Anti-Patterns)` + `## Escalation SLA` boilerplate (copy from an existing agent in the same script so author metadata convention matches).

### 1.5 Insert the zombie-gate guard (after Step 3, before Step 4)
```bash
# -- Step 3b: Zombie-gate — assert every declared agent has a SOUL.md --
echo "[3b/11] Verifying every declared agent has a SOUL.md..."
_agents_missing=""
for agent in "${AGENTS[@]}"; do
    [ ! -f "$CUSTOMER_DIR/profiles/$agent/SOUL.md" ] && _agents_missing="$_agents_missing $agent"
done
if [ -n "$_agents_missing" ]; then
    echo "❌ ZOMBIE-GATE FAILED: missing SOUL.md:$_agents_missing"
    echo "   Fix: add a cat > .../profiles/<agent>/SOUL.md block in Step 3."; exit 1
fi
echo "  ✅ All ${#AGENTS[@]} declared agents have SOUL.md (no zombies)."
```
Note: this checks the filesystem after Step 3 runs (not the script text), so it catches real gaps at deploy time. Keep the Step 0 grep as a pre-edit check too.

### 2. Inject Collaboration blocks into each agent's SOUL.md
The `# Identity` line + first `# You are **<Agent>**...` paragraph is unique per agent. Patch by replacing:
```
cat > "$CUSTOMER_DIR/profiles/<agent>/SOUL.md" << '<TAG>'
# Identity

You are **<Agent>** ...
```
with the same opening + an inserted `## Collaboration` block between `# Identity` and `You are`. Block shape:
```
## Collaboration
- **Reads from:** <agent> (`namespace/*`), ...
- **Writes to:** Mnemosyne `<ns>/*`, `INBOX-<consumer>.md` (<what> → Pattern #2)
- **Signals (Pattern #2, event-triggered):** On <event>, drop to `INBOX-<consumer>.md` immediately — do NOT wait for next cron. Severity threshold: only on <cond>.
- **Escalates to <agent> / Boss:** <cases>
```
Wire only edges whose BOTH endpoints have a SOUL. If an edge target is a zombie, either (a) build the SOUL first, or (b) declare the edge in MESH-MAP.md as "REQUIRES <agent> SOUL" and defer.

### 3. Add Step 6c: Mesh Map + INBOX bus files
Insert before Step 6b (Composio MCP injection). Mirror this shape (adapt edge table):
```bash
# -- Step 6c: Create Mesh Map + Inter-Agent Bus Files --
echo "[6c/11] Generating Mesh Map + inter-agent bus files..."
cat > "$CUSTOMER_DIR/workspace/MESH-MAP.md" << MESHEOF
# Mesh Map — __CUSTOMER_NAME__ <Team> Team
> Declared agent-to-agent interconnect. Bus = Mnemosyne shared memory
> (metadata author=<profile>) + these drop files. Patterns per MESH-MAP-SPEC.md.
## Phase-1 Edges (wired)
| Edge | From → To | Pattern | Drop file | Trigger |
|------|-----------|---------|-----------|---------|
| E1 | executor → risk-manager | #2 Signal | INBOX-risk-manager.md | event (reject/partial/slippage) |
... (one row per wired edge) ...
## Deferred (loopbacks, #5 — per throttle rule)
- <edges deferred to Phase-2>
## How agents use these
- Producers drop a line into target INBOX- file with metadata author=<profile>.
  Severity threshold: only drop on <list of real conditions>.
- Consumers read their INBOX- file at Session Start. Append-only; rotate weekly.
MESHEOF
for inbox in INBOX-boss INBOX-risk-manager INBOX-executor INBOX-yield-farmer; do
  cat > "$CUSTOMER_DIR/workspace/$inbox.md" << INBOXEOF
# $inbox — Real-Time Signal Drop Zone
Append-only. Producers drop a one-line signal here with metadata author=<profile>.
Consumer reads this at Session Start. Rotate weekly (archive + truncate).
Format: [SIGNAL <datetime>] from <profile>: <what> → <action requested>
INBOXEOF
done
echo "  Mesh Map + bus files created under $CUSTOMER_DIR/workspace/"
```
The `for inbox in ...` list must include EVERY `INBOX-*.md` referenced by any SOUL Collaboration block (otherwise a producer writes to a file that doesn't exist).

### 4. Verify (mandatory — do not skip)
```bash
bash -n onboard-X.sh && echo "SYNTAX OK"
# declared vs written SOUL count
grep -oE 'profiles/[a-z-]+/SOUL\.md' onboard-X.sh | sort -u | wc -l   # should == ${#AGENTS[@]}
# every INBOX referenced in a SOUL exists in the 6c for-loop
grep -oE 'INBOX-[a-z-]+' onboard-X.sh | sort -u
```
Confirm: SOUL count == declared agent count, AND every `INBOX-*` named in a Collaboration block appears in the Step 6c `for inbox in` list.

## Applying mesh-fold review picks (monthly maintenance pass)

When the user asks to apply the monthly mesh-fold / arXiv-fold backlog to shipped `onboard-*.sh` scripts (this is the standing "apply the improvements" request — a recurring batch, not ad-hoc wiring):

1. **Pull each pick list from the cron output file, not the chat paste.** Outputs live at `~/.hermes/cron/output/<jobid>_<YYYYMMDD_HHMMSS>.txt`; chat pastes are truncated. Gather the month's review + the other crons that fired that day (job-hunt, arxiv, health-check all write there) before building the worklist.
2. **Re-verify every pick against the live script before editing.** Reviews cite line numbers that drift after prior edits — grep/sed for the actual anchor text (heredoc row, function name) and confirm the claimed gap is still real (e.g. `grep -c 'customer-comms' onboard-plumbing.sh` before patching).
3. **Patch by unique heredoc row text, never line numbers.** Sibling teams (hvac/plumbing/electrician) repeat near-identical rows; include enough of the row to be unique within that file.
4. **Verify after each wave, not at the end:**
   ```bash
   bash -n onboard-<team>.sh                 # must pass
   grep -c 'OLD_PHANTOM' onboard-<team>.sh   # expect 0
   grep -c 'NEW_EDGE' onboard-<team>.sh      # expect the exact row count you added
   ```
5. **Honor each pick's own gate.** Reviews may mark picks "candidate only — no edit until <sim/approval>" (e.g. bull friction-sizing needs a paper-shadow sim first) or "no silent bull change". Do not force-apply those; report them as NOT applied with the gate's reason.
6. **Local != shipped.** Edits to `onboard-*.sh` reach customers only after `deploy-onboard.sh` runs. Say that when handing a batch "for review".
7. **Close out with a counts report**: picks applied+verified, queued, deferred-by-gate, file-by-file — so the user can review a diff list and gate the next deploy.

## Pitfalls
- **Zombie endpoints:** never wire an edge to an agent without a SOUL.md. The guard in Step 1.5 catches this at deploy; the Step 0 grep catches it at edit time.
- **INBOX file drift:** if you add `INBOX-foo.md` to a SOUL but forget it in the 6c `for` loop, producers write to a nonexistent file → silent failure. Verify with the Step 4 grep cross-check.
- **Severity thresholds:** every #2 Signal must name explicit trigger conditions. Without them, agents spam INBOX files and the bus becomes noise.
- **Loopback greed:** don't wire all #5 loopbacks in Phase-1 — defer per the throttle rule (elevator pitch: "wire the risk/execution seams first, loopbacks later").
- **`__CUSTOMER_NAME__` placeholder:** Step 6c's MESH-MAP.md uses it; ensure the personalization step (usually near end of script) substitutes it, or hardcode the display name.
- **Phantom-agent payloads read fine in code:** a routing string naming a non-existent consumer (e.g. `customer-comms`) passes grep and looks plausible — reroute it to the agent that actually owns the action (call-line owns Twilio SMS). The gate for a reroute is: grep the whole script for the phantom name and expect 0 hits.

## Verification checklist (copy into your close-out)
- [ ] `bash -n` passes
- [ ] declared agents == SOUL.md blocks (zombie-gate would pass)
- [ ] zombie-gate guard present in script
- [ ] every INBOX referenced in a SOUL is created in Step 6c
- [ ] MESH-MAP.md edge table matches actual Collaboration blocks (no phantom edges)
- [ ] loopbacks explicitly deferred, not silently dropped
