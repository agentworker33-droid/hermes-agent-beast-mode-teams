---
name: mesh-orchestrator-watcher
description: Add a synchronous-style orchestration watcher (Mesh Orchestrator) to a Hermes agent onboarding script (onboard-*.sh). The watcher polls the inter-agent bus (INBOX-*.md / FEEDBACK-*.md drop files + Mnemosyne [SIGNAL]/[BLOCKER]) and, on a severity-gated real-time edge, fires the CONSUMER agent's registered cron job via `hermes cron run <id>` so it reacts within minutes instead of at its next scheduled run. Turns a declared Mesh Map from a spec into a live runtime. Use when a user wants agent teams to react to each other in near-real-time, not just asynchronously via the next cron.
---

# Mesh Orchestrator Watcher

## Why it exists
The Mesh Map (MESH-MAP.md) declares agent-to-agent edges, and drop files (INBOX-*/FEEDBACK-*) are the async bus — but a producer writing a file is only *consumed at the consumer's next session start*. For high-stakes edges (kill-switch, P1 emergency, at-risk deal) that's too slow. The orchestrator watcher closes that gap: a lightweight cron polls the bus and triggers the consumer on-demand.

## Mechanism (verified working)
- `hermes cron run <job_id>` fires a registered job on the next scheduler tick — the supported synchronous-style trigger.
- The watcher resolves the consumer's job id at runtime via `hermes cron list` (prefix match), so no hardcoded job IDs.
- Severity-gating prevents firing on every routine signal (only kill-switch / reject / P1 / BLOCKER etc.).
- Last-seen tracking (`workspace/.mesh-orch-state`) prevents re-firing the same signal every tick.

## How to add to an onboard-*.sh (Step 8, after the last _cron_create / _cc call)
Two cron entries per team: industry every 2 min, pro every 10 min (the helper `_cron_create`/`_cc` gates by $PLAN; starter gets none).

```bash
# ─── Mesh Orchestrator (synchronous-style runtime for real-time edges) ───
# Runs as <CHEAP_PROFILE> (use monitor if present, else ops-manager/boss).
# Polls ALL bus files + Mnemosyne [SIGNAL]/[BLOCKER]; on a severity-gated edge,
# fires the CONSUMER agent's cron job via `hermes cron run <id>`.
read -r -d '' _mesh_orch_prompt <<'ORCHEOF'
Mesh Orchestrator (real-time edge dispatcher): (1) Scan ALL bus files: workspace/INBOX-*.md and workspace/FEEDBACK-*.md, plus Mnemosyne shared [SIGNAL]/[BLOCKER] entries, for unread lines since last dispatch (track last-seen in workspace/.mesh-orch-state). (2) Severity-gate: dispatch ONLY on lines containing <SEVERITY_KEYWORDS>, or BLOCKER. (3) For each qualifying signal, parse the target agent from the "-> <agent>" token in the signal line. Map the agent to its job-name abbreviation: <AGENT=ABBREV map> (use the full agent name if not listed). Then resolve that agents cron job id via "hermes cron list" (match prefix "<PREFIX>-<abbrev>-*"), and fire it with "hermes cron run <id>" so it reacts now. (4) Mark the signal consumed in workspace/.mesh-orch-state to prevent re-firing. (5) On any BLOCKER addressed to boss, page immediately via the gateway. Stay silent if no qualifying signal — do NOT send routine summaries. Log dispatches to Mnemosyne mesh_orch_log.
ORCHEOF
_cron_create <CHEAP_PROFILE> "*/2 * * * *" "${PREFIX}-mesh-orchestrator" "$_mesh_orch_prompt" "industry"
_cron_create <CHEAP_PROFILE> "*/10 * * * *" "${PREFIX}-mesh-orchestrator-pro" "$_mesh_orch_prompt" "pro"
```

## Critical pitfalls (all hit + fixed during the first build)
1. **Quote escaping in single-quoted bash strings.** Do NOT use `_mesh_orch_prompt='...'` with embedded single quotes (apostrophes in "agent's", or `\"'\"${VAR}` constructs). It breaks `bash -n`. **Use a heredoc** (`read -r -d '' _mesh_orch_prompt <<'ORCHEOF'`) — no escaping needed. ALWAYS run `bash -n` after editing.
2. **Abbreviated cron-name prefixes.** Some scripts name jobs with abbreviations (`${PREFIX}-fl-in` for fleet-inventory, `${PREFIX}-ops-eod-delta` for ops-manager), NOT the full agent name. A naive `-> <agent>` → `${PREFIX}-<agent>-*` match FAILS to resolve. Embed an explicit **agent→abbrev map** in the prompt for any script that abbreviates (hvac, real-estate, electrician do; trading + plumbing use full names).
3. **Runtime profile choice.** Only trading has a `monitor` agent. The other 5 don't — use `ops-manager` (hvac/plumbing/electrician/real-estate) or `boss` (customer). If strict cost parity is wanted, create a dedicated cheap `mesh-orchestrator` profile on the cheapest model instead of borrowing a domain agent's profile.
4. **Variable name differs per script.** trading uses `$FUND`; the other 5 use `$BUSINESS`. The cron helper is `_cron_create` in 5 scripts but `_cc` in hvac. Match the script's existing helper + var.
5. **Insertion point.** Place after the last cron call. hvac wraps Step 8 in a conditional — insert BEFORE its closing `fi`, not after.

## Verification checklist
- `bash -n onboard-<team>.sh` → SYNTAX_OK
- `grep -c mesh-orchestrator onboard-<team>.sh` → 2 (industry + pro entries)
- Confirm the agent→abbrev map covers every agent that appears as a `-> <agent>` target in that script's MESH-MAP edges.

## Scope / limits
- "Synchronous" here means sub-2-min reaction via a fresh consumer run — NOT true in-process agent→agent calls. For that, use `delegate_task` (depth-1 leaf subagents; raise max_spawn_depth for deeper chains).
- The watcher only triggers existing registered jobs; the consumer's own prompt must already say "read your INBOX/INBOX at session start" (the Mesh Map audit skill confirms this).
- Starter tier gets NO orchestrator (relies on next-day brief consumption) — by design, cost-gated.
