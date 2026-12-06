---
name: agent-factory-proving-ground
category: deployment
description: |
  Class-level skill for implementing the Agent Factory Proving Ground certification pipeline.
  Ensures every deployed agent team passes mandatory test suites (visible + sealed cases)
  before systemd units are created. Implements "The Law": no evals → no production.
  
  Covers: Job Card schema, Proving Ground test suites, Gate script, Broker runtime enforcement,
  SageRoute monitoring, and integration into onboard-*.sh scripts.

trigger:
  - Deploying new agent teams via onboard-*.sh scripts
  - Adding certification gates to existing deployment pipelines
  - Designing Job Cards and test suites for new agent types
  - Implementing runtime tool grant enforcement and autonomy tiers

prerequisites:
  - Hermes Agent with Mnemosyne memory
  - Mesh Orchestrator for inter-agent communication
  - OMH governance layer (optional but recommended)

---

## Agent Factory Proving Ground — Complete Implementation Pattern

### Overview

The Agent Factory pattern (from @Av1dlive) replaces ad-hoc agent deployment with a 5-station production line:
1. **Job Card** — Structured bill of materials per agent (identity, grants, test requirements)
2. **Assembly** — Stamp master → variants with cert revocation on template change
3. **Proving Ground** — Mandatory test suites with sealed/hidden cases, rubric scoring
4. **The Law** — Hard gate in code: no evals → no production
5. **The Broker** — Runtime grant enforcement, output gating, autonomy tier progression (observe→draft→stage→act)

Plus **SageRoute** — Real-time conversation monitor with local detectors (loops, oscillations, stalls) → Sage decisions.

---

## Implementation Checklist

### 1. Job Card Schema (`job-cards/schema.json`)

Define per-agent YAML with:
- `agent_id`, `identity` (role, description, primary_skills, omh_roles)
- `grants` (allowed_tools, denied_tools, tool_params) — enforced OUTSIDE the model
- `test_requirements` (suite_path, min_pass_rate, sealed_cases_min, rubric_thresholds, latency/cost budgets)
- `autonomy_tier` (observe/draft/stage/act) — earned at runtime via Broker
- `cert_requirements` (eval_pass, sealed_cases_present, rubric_pass, latency_budget_met, cost_budget_met, evidence_bundle_required)
- `metadata` (capital_tier, plan_tier, created_at, version)

### 2. Proving Ground Test Suite Structure

Per agent directory:
```
proving-ground/agents/<agent_id>/
├── <agent_id>.jobcard.yaml          # Job Card (copied from template)
└── test_<agent_id>.py               # pytest suite with:
   ├── Visible test classes (core behavior)
   └── Sealed test classes (hidden, marked @pytest.mark.sealed)
```

**Sealed cases** test edge cases the agent might overfit to miss:
- Zero/negative inputs
- Missing fields
- NaN handling
- Boundary conditions

### 3. Gate Script (`proving-ground-gate.sh`)

Runs before systemd unit generation:
```bash
# In onboard-*.sh, after Composio MCP injection:
PROVING_GROUND_GATE="~/.hermes/templates/<industry>/proving-ground-gate.sh"
if [[ -f "$PROVING_GROUND_GATE" ]]; then
    bash "$PROVING_GROUND_GATE" "$CUSTOMER_DIR" "$PLAN" "$CAPITAL_USD" "${AGENTS[*]}"
    # → Runs pytest, enforces Job Card requirements, issues certs
    # → If ANY agent fails → DEPLOYMENT BLOCKED
else
    # DEV MODE: skip
fi
```

**Gate enforces:**
- `passed/total ≥ min_pass_rate` (tier-adjusted: micro=85%, others=95%)
- `sealed_cases_passed ≥ sealed_cases_min`
- Rubric thresholds met
- Latency/cost budgets met

**Output:** `workspace/certs/<agent>.cert.json` + `workspace/certs/index.json`

### 4. Capital-Tier Test Strictness

```bash
determine_tier() {
    if (( cap >= 1000000 )); then enterprise
    elif (( cap >= 500000 )); then scale
    elif (( cap >= 100000 )); then growth
    else micro
}

# Tier adjustments in gate:
micro:      min_pass_rate = max(0.85, base - 0.1), sealed_min = min(3, base)
growth+:    min_pass_rate = base (0.95), sealed_min = base
```

### 5. Broker Runtime Enforcement (`broker.py`)

Wraps Hermes invocations:
- **Tool grants** — checked OUTSIDE model against Job Card allow/deny lists
- **Autonomy tiers** — observe/draft/stage/act gate actions by type
- **Output gating** — Sage/local judge scores output (0-4 rubric) before release
- **Evidence-based promotion** — tier upgrades when evidence_score crosses thresholds

### 6. SageRoute Monitor (`sageroute.py`)

Real-time conversation watcher on Mnemosyne namespaces:
- **Local detectors** (run every turn, no external calls):
  - Repeating same failing action ≥3x
  - Oscillating between two bad fixes (A-B-A-B)
  - No substantive progress in 10 turns
  - Cost spike (>$0.50/turn avg)
  - Error cascade (≥3 consecutive tool errors)
- **Sage query** → decision: continue / switch_model / restart / escalate
- **Callbacks** execute model switches, context restarts, human escalation

---

## Integration Into Onboard Scripts

Add gate at the right step (after Composio MCP, before systemd):

| Script | Gate Step | Location |
|--------|-----------|----------|
| `onboard-trading.sh` | 6.5/11 | After Step 6b (Composio), before Step 7 (systemd) |
| `onboard-property-management.sh` | 8.5/14 | After Step 8b (Composio), before Step 9 (Mesh Map) |
| `onboard-insurance-claims.sh` | 8.5/16 | After Step 8b (Composio), before Step 9 (Mesh Map) |
| `onboard-real-estate.sh` | 6c/11 | After Step 6b (Composio), before Step 5 (cron) |

```bash
# Template for gate insertion:
PROVING_GROUND_GATE="~/.hermes/templates/<industry>/proving-ground-gate.sh"
if [[ -f "$PROVING_GROUND_GATE" ]]; then
    log "Running Proving Ground gate for all agents..."
    bash "$PROVING_GROUND_GATE" "$CUSTOMER_DIR" "$PLAN" "$CAPITAL_USD" "${AGENTS[*]}" 2>&1 | while read -r line; do log "  $line"; done
    log "  ✅ All agents certified — certificates in $CUSTOMER_DIR/workspace/certs/"
else
    log "  ⚠️  Proving Ground gate not found — skipping (DEV MODE)"
fi
```

### Wiring a New Feature Into an Onboard Script — 4 Surfaces

A protocol is NOT "wired" when its prose/rubrics/tests exist in templates — it must be reachable at runtime. Verify all four surfaces in the onboard script:

1. **SOUL copy** — Step 4: `cp templates/<industry>/<agent>.md profiles/<agent>/SOUL.md` (protocol prose must be in the template `.md`)
2. **Job card copy** — Step 8.6: `cp job-cards/<agent>.jobcard.yaml workspace/certs/<agent>.jobcard.yaml` (rubric thresholds must be in the card)
3. **Proving-ground gate** — Step 8.5: gate runs tests from the template dir (suite must exist + pass)
4. **Cron triggers** — `_cron_create <agent> <schedule> "${COMPANY}-<name>" "<prompt invoking the protocol>" <min_tier>` (the thing that makes it RUN)

Worked example (Tier 3 PM: predictive maintenance + energy scheduling): surfaces 1–3 were already live from a prior session; only the crons were missing. Added `maint-predictive-risk` (weekly), `maint-energy-setpoints` (daily), `owner-energy-roi` (monthly). See `references/onboard-wiring-four-surfaces.md`.

Cross-industry grep false-positive: `grep -i predictive onboard-real-estate.sh` hits are ALL `predictive_propensity` (buyer/seller lead scoring) — NOT predictive maintenance. Same keyword names different features across industries; read matching lines or grep the full feature phrase.

---

## Pitfalls & Gotchas

| Pitfall | Prevention |
|---------|------------|
| Gate script path hardcoded to trading | Use dynamic path per industry template |
| Sealed cases not actually hidden | Mark with `@pytest.mark.sealed`; agent never sees test file during dev |
| Certificates not checked at runtime | Broker loads cert on every invocation; rejects if missing/invalid |
| Tier thresholds not adjusted | Gate auto-adjusts: micro gets 85% pass rate, 3 sealed min |
| Mesh Map generation truncated | Ensure heredoc delimiter (`MESHEOF`) not in content; verify file complete |
| Job Card grants too permissive | Default deny-all; explicit allowlist per agent |
| Autonomy tier not persisted | Broker saves state to `broker_state.json` per agent |
| **Claiming "integration complete" without on-disk verification** | Never say "all scripts have X" — grep first. Use: `grep -c -i -E 'broker\|proving.ground\|job.card\|jobcard' onboard-*.sh`. Zero-count scripts are NOT wired no matter what a previous summary claimed |
| **Reporting "likely" / "presumably" wired because of high hit counts** | High grep count ≠ wiring. Confirm with: (a) `cp` of broker.py + chmod in script, (b) invocation of `proving-ground-gate.sh` between Composio MCP step and systemd step, (c) `bash -n` clean. All three before marking ✅ |
| **Assuming local `lib/broker_lite.py` + `lib/jobcards/` equals customer-side coverage** | Local team jobcards (boss, sales-dev, etc.) are a separate stack from per-customer `.hermes/templates/<industry>/job-cards/`. Both must be tracked independently |
| **Broker fork keeps the source team's job-card path** | When copying `broker.py` per team, `_load_job_card` fallback must match the DESTINATION layout. Trading/RE/IC used `agents/<id>/<id>.jobcard.yaml` (subdir) while cards are FLAT `agents/<id>.jobcard.yaml` — wrong path silently returns empty grants and the broker drops to observe-tier WITHOUT erroring. PM layout is `job-cards/<id>.jobcard.yaml`. Verify by loading a real agent and checking `allowed_tools` is non-empty (see `references/broker-adaptation-and-approval-audit.md`) |
| **Grepping for the literal step label to confirm broker wiring** | The broker install block is named differently per script: `Step 8.6` (PM, IC), `Step 6c.5` (RE), `Step 6.5b` (trading). `grep "Step 8.6: Install Broker Engine"` returns 0 for RE/trading and falsely looks unwired. Grep for `Install Broker Engine` or `BROKER_TEMPLATE=` instead |
| **Approval policy hidden in expected_behaviors text or mock/test code** | An approval audit must check THREE surfaces, not just `require_approval:` YAML: (a) deny lists (`GMAIL_SEND*` denied = support can't email without a human), (b) `expected_behaviors` prose ("NEVER auto-replies — drafts for review"), (c) mock/test suites that hard-code the old policy (`needs_review: True` always). Customer broker.py has NO require_approval mechanism at all — money gates (capex over cap, invoice creation, refunds) are the only customer approvals by design |
| **Feature exists in templates but never runs (missing cron triggers)** | SOUL docs + job cards + tests can ALL contain a protocol while the deployed team never executes it. Wiring a feature into onboard-*.sh = 4 surfaces: (1) SOUL copy — Step 4 copies `templates/<industry>/<agent>.md` → `profiles/<agent>/SOUL.md`; (2) job card copy — Step 8.6 copies `job-cards/<agent>.jobcard.yaml` → `workspace/certs/`; (3) gate — Step 8.5 runs tests from the template proving-ground dir; (4) **cron triggers — `_cron_create` blocks that actually invoke the protocol at runtime**. Surface 4 is the one that gets forgotten: Tier 3 PM protocols (predictive maintenance, energy scheduling) existed in SOULs/rubrics/tests but ZERO crons ran them — nothing fired at runtime. Grep for the feature keyword is NOT sufficient — cron prompts can omit the keyword (e.g. `maint-predictive-risk` prompt says 'risk scan', not 'predictive maintenance'). Verify crons explicitly: `grep -n -E 'maint-predictive-risk|energy-setpoints|energy-roi' onboard-property-management.sh`; match `_cron_create` min_tier (`starter`/`pro`/`industry`) to intended plan coverage |
| **Assuming deploy when the industry doesn't exist yet** | "Build a team for <industry>" where there is NO `onboard-<industry>.sh` and NO `~/.hermes/templates/<industry>/` is a NEW-INDUSTRY BUILD, not a deploy. Check `ls ~/onboard-*.sh` + `ls ~/.hermes/templates/` FIRST. A missing industry = product/architecture work on the factory → plan first (analysis + recommendation, explicit go-ahead before edits), not goal mode. Goal mode needs a concrete end state; a new industry build has unstated scope (roster, tiers, boundary agents, deploy path). See `references/new-industry-build.md` |
| **Trusting subagent "files written" reports without on-disk verification** | A subagent's `write_file` (and sometimes its `terminal` heredoc) can land in a filesystem view the parent's terminal cannot see — the file is absent to `ls` yet the subagent's own pytest passed against it. After any parallel-subagent fan-out, count the artifacts on disk yourself (`ls -1 proving-ground/agents/*/test_*.py` vs the roster) and rewrite any missing file from the parent (parent's own `write_file` lands correctly). See `references/new-industry-build.md` §Authoring agent content via parallel subagents |
| **Gate expects FLAT `proving-ground/<agent>/` + underscore test filenames — author to match, or the gate "fails: test suite not found"** | `proving-ground-gate.sh` builds `AGENT_DIR="${PROVING_GROUND_ROOT}/${agent}"` (flat, no `agents/` subdir) and `TEST_BASENAME="test_$(echo "${agent}" | tr '-' '_').py"` (hyphens→underscores). If the suites live in a nested `proving-ground/agents/<agent>/` with hyphen filenames (`test_front-desk.py`), the gate reports "Test suite not found" for every agent even though pytest passes. Before authoring, read the gate's `AGENT_DIR`/`TEST_BASENAME` lines and place/name files to match — or fix the gate to point at the real location. Rename hyphen test files to underscore (`test_front-desk.py` → `test_front_desk.py`) to match the gate convention |
| **Job-card `capital_tier` must be a valid enum value, not a `__CAPITAL_TIER__` placeholder** | The schema (`job-cards/schema.json`) requires `metadata.capital_tier` ∈ {micro, growth, scale, enterprise}. A `__CAPITAL_TIER__` placeholder fails `jsonschema.validate` ("not one of..."). If a reference card uses the placeholder, that is a latent bug in the reference, not a convention to copy. Use a real enum value (e.g. `growth`) so every card validates; the deploy-time tier is set in `tier-config.yaml`, not the job card |

See `references/onboard-broker-coverage.md` for the current wiring matrix across all `onboard-*.sh` scripts.

---

## Verification Commands

```bash
# Syntax check all onboard scripts
bash -n onboard-trading.sh
bash -n onboard-property-management.sh
bash -n onboard-insurance-claims.sh
bash -n onboard-real-estate.sh

# Run proving ground tests locally
cd .hermes/templates/trading/proving-ground
python -m pytest agents/ -v --tb=short

# Test gate script
bash .hermes/templates/trading/proving-ground-gate.sh /tmp/test-customer pro 100000 "boss analyst"
cat /tmp/test-customer/workspace/certs/index.json
```

---

## References

- `references/job-card-schema.json` — Universal Job Card JSON Schema
- `references/capital-tier-thresholds.md` — Tier mapping and test strictness
- `references/broker-adaptation-and-approval-audit.md` — Per-team broker fork checklist (fallback path, output judge, audit hardening) + approval-gate audit methodology (three surfaces) + verification recipes
- `references/onboard-wiring-four-surfaces.md` — Four-surface wiring checklist + Tier 3 PM worked example (predictive maintenance / energy scheduling crons) with verification recipe
- `references/new-industry-build.md` — Building a brand-new industry template from scratch: routing decision (build vs deploy), real-customer grounding, closest-DNA selection, build order, healthcare/HIPAA domain notes, and making the new industry SELLABLE on the website (deploy-onboard.sh SCRIPTS list + app.py ONBOARD_SCRIPTS mapping)
- `templates/jobcard.yaml` — Job Card starter template
- `templates/test_agent.py` — Test suite starter with sealed case examples
- `scripts/proving-ground-gate.sh` — Deploy gate script (copy per industry)
- `scripts/broker.py` — Runtime enforcement wrapper
- `scripts/sageroute.py` — Conversation monitor

---

## Related Skills

- `onboard-trading` — Trading team deployment with gate integrated
- `onboard-property-management` — Property management deployment
- `onboard-insurance-claims` — Insurance claims deployment
- `onboard-real-estate` — Real estate brokerage deployment
- `mesh-orchestration` — Inter-agent communication fabric
- `omh-governance` — Governance layer (Guide/Operator/Handoff Guide roles)