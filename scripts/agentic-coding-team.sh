#!/bin/bash
# ============================================================================
# agentic-coding-team.sh — Andrew Ng-style agentic coding team
# ============================================================================
# Builds and runs a multi-agent coding team based on Andrew Ng's agentic
# design patterns graph (Reflection, Tool Use, Planning, Multi-Agent
# Collaboration in one flow):
#
#     User ──► Architect Agent ──► Tech Lead Agent ──► Developer Agent
#              (typed handoffs, feedback loops back to the user at EVERY stage)
#
# Pipeline per run:
#   Stage 1  Architect  — Planning + Reflection → handoffs/arch_spec.json
#   Stage 2  Tech Lead  — Planning + Tool Use   → handoffs/tech_plan.json
#   Stage 3  Developer  — Tool Use + Reflection → code + handoffs/implementation.json
#
# The team is implemented as 3 Hermes profiles (ng-architect, ng-tech-lead,
# ng-developer) with role-specific SOUL.md files. Typed handoffs are JSON
# files in a shared team workspace — the durable, debuggable state layer.
#
# Based on: https://x.com/darkfactorr/status/2097758520313544818
# (Ng: GPT-3.5 wrapped in an agentic workflow = 95.1% HumanEval vs 67% GPT-4
#  zero-shot — the architecture matters more than the model.)
#
# Usage:
#   ./agentic-coding-team.sh setup
#       Create the 3 team profiles + shared workspace (idempotent).
#
#   ./agentic-coding-team.sh run "Build a Flask TODO API with tests" [--auto]
#       Run the pipeline on a task. Prompts for feedback after each stage
#       (press Enter to approve, or type changes to send the stage back).
#       --auto skips the pauses for non-interactive use.
#
#   echo "task..." | ./agentic-coding-team.sh run --auto
#   ./agentic-coding-team.sh run -f task.md
#
#   ./agentic-coding-team.sh status
#       Show team profiles + past runs.
#
# Env overrides:
#   NG_MODEL="provider/model"   Pin a model for the agents (default: profile default)
#   NG_YOLO=1                   Skip dangerous-command approvals (use at own risk)
#   NG_MAX_ITER=3               Max re-runs per stage / full passes
#   NG_LANE=<name>              Select a lane (default: code). See LANES table below.
# ============================================================================

set -euo pipefail

HERMES_BIN="${HERMES_BIN:-hermes}"
PROFILES_DIR="${HOME}/.hermes/profiles"
TEAM_DIR="${NG_TEAM_DIR:-${HOME}/.hermes/ng-team}"
ARCH_PROFILE="ng-architect"
TL_PROFILE="ng-tech-lead"
DEV_PROFILE="ng-developer"
MODEL="${NG_MODEL:-}"
AUTO=0
MAX_ITER="${NG_MAX_ITER:-3}"
LANE="${NG_LANE:-code}"

# ---------------------------------------------------------------------------
# LANES TABLE — one harness, N role sets. Each lane = roles + gate + handoff.
#   roles:  the 3-stage pipeline (stage1 → stage2 → stage3)
#   gate:   the machine-checkable pass condition (the "test rig")
#   handoff: the typed JSON contract file for the final stage
# Lane 1 (code) is byte-identical to the original script flow.
# ---------------------------------------------------------------------------
declare -A LANE_ROLES LANE_GATE LANE_HANDOFF LANE_DESC LANE_STAGE1 LANE_STAGE2

LANE_ROLES[code]="Architect|Tech Lead|Developer"
LANE_GATE[code]="compiles, tests pass, lint clean, you review the diff"
LANE_HANDOFF[code]="implementation.json"
LANE_STAGE1[code]="arch_spec.json"
LANE_STAGE2[code]="tech_plan.json"
LANE_DESC[code]="writes/refactors code (the original flow)"

LANE_ROLES[content]="Strategist|Writer|Designer"
LANE_GATE[content]="page renders, links work, asset opens; nothing ships until you approve"
LANE_HANDOFF[content]="content.json"
LANE_STAGE1[content]="stage1.json"
LANE_STAGE2[content]="stage2.json"
LANE_DESC[content]="builds sites, docs, assets (safest lane)"

LANE_ROLES[agent-factory]="Spec-Architect|Script-Builder|Validator"
LANE_GATE[agent-factory]="bash -n + deploy validator + audit checklist (no phantom agents, no duplicate R#, pricing matches)"
LANE_HANDOFF[agent-factory]="onboard-script.json"
LANE_STAGE1[agent-factory]="stage1.json"
LANE_STAGE2[agent-factory]="stage2.json"
LANE_DESC[agent-factory]="generates new onboard-*.sh products from templates"

LANE_ROLES[migration]="Analyzer|Port-Engineer|Test-Runner"
LANE_GATE[migration]="customer's existing test suite passes after the rewrite"
LANE_HANDOFF[migration]="migration.json"
LANE_STAGE1[migration]="stage1.json"
LANE_STAGE2[migration]="stage2.json"
LANE_DESC[migration]="rewrites a codebase in a new language/framework (the sellable one)"

LANE_ROLES[test-harness]="Coverage-Mapper|Test-Writer|Mutator"
LANE_GATE[test-harness]="coverage % + mutation testing — a planted bug must get caught"
LANE_HANDOFF[test-harness]="test-suite.json"
LANE_STAGE1[test-harness]="stage1.json"
LANE_STAGE2[test-harness]="stage2.json"
LANE_DESC[test-harness]="writes a test suite for an untested codebase"

LANE_ROLES[data-wrangling]="Schema-Analyst|Cleaner|Reconciler"
LANE_GATE[data-wrangling]="no dupes, schema conforms, counts reconcile"
LANE_HANDOFF[data-wrangling]="clean-db.json"
LANE_STAGE1[data-wrangling]="stage1.json"
LANE_STAGE2[data-wrangling]="stage2.json"
LANE_DESC[data-wrangling]="cleans messy exports into a proper database"

LANE_ROLES[integration]="Connector-Mapper|Wrapper-Builder|Probe-Runner"
LANE_GATE[integration]="each tool makes a real call and returns the expected shape"
LANE_HANDOFF[integration]="integration.json"
LANE_STAGE1[integration]="stage1.json"
LANE_STAGE2[integration]="stage2.json"
LANE_DESC[integration]="wires SaaS tools into a team"

LANE_ROLES[paper-to-production]="Paper-Reader|Implementation-Engineer|Replication-Runner"
LANE_GATE[paper-to-production]="reproduces the paper's headline number"
LANE_HANDOFF[paper-to-production]="replication.json"
LANE_STAGE1[paper-to-production]="stage1.json"
LANE_STAGE2[paper-to-production]="stage2.json"
LANE_DESC[paper-to-production]="arXiv paper in, working implementation + replication report out"

LANE_ROLES[adversarial-audit]="Builder|Red-Team|Blue-Team"
LANE_GATE[adversarial-audit]="red finds a real hole → blue hardens → red re-attacks and fails; if red can't breach, that's the pass"
LANE_HANDOFF[adversarial-audit]="audit.json"
LANE_STAGE1[adversarial-audit]="stage1.json"
LANE_STAGE2[adversarial-audit]="stage2.json"
LANE_DESC[adversarial-audit]="one builds, one attacks, one defends"

LANE_ROLES[legacy-translator]="Code-Reader|Plain-English-Drafter|Code-Fact-Checker"
LANE_GATE[legacy-translator]="every claim maps to a real line/section; business owner can follow it"
LANE_HANDOFF[legacy-translator]="explanation.json"
LANE_STAGE1[legacy-translator]="stage1.json"
LANE_STAGE2[legacy-translator]="stage2.json"
LANE_DESC[legacy-translator]="explains a gnarly codebase to a non-technical owner"

LANE_ROLES[incident-postmortem]="Log-Scanner|Timeline-Builder|Root-Cause-Analyst"
LANE_GATE[incident-postmortem]="every claim cites a specific log line; no log line, no claim"
LANE_HANDOFF[incident-postmortem]="postmortem.json"
LANE_STAGE1[incident-postmortem]="stage1.json"
LANE_STAGE2[incident-postmortem]="stage2.json"
LANE_DESC[incident-postmortem]="logs in, timeline + root cause + remediation out"

LANE_ROLES[prompt-eval]="Baseline-Definer|Variant-Generator|Judge"
LANE_GATE[prompt-eval]="new prompt scores higher on a held-out evaluation set you define"
LANE_HANDOFF[prompt-eval]="prompt-eval.json"
LANE_STAGE1[prompt-eval]="stage1.json"
LANE_STAGE2[prompt-eval]="stage2.json"
LANE_DESC[prompt-eval]="systematically improves a prompt/agent via A/B variants + a held-out eval (meta-leverage)"

LANE_ROLES[debug]="Reproducer|Root-Cause-Hunter|Fix-Verifier"
LANE_GATE[debug]="minimal failing case reproduced, root cause confirmed, fix passes the test that failed"
LANE_HANDOFF[debug]="debug-outcome.json"
LANE_STAGE1[debug]="stage1.json"
LANE_STAGE2[debug]="stage2.json"
LANE_DESC[debug]="bug/flaky test/regression in, root cause + verified fix out"

LANE_ROLES[code-review]="Diff-Reader|Critic|Maintainability-Judge"
LANE_GATE[code-review]="structured review with severity scores; every finding maps to a real line/section"
LANE_HANDOFF[code-review]="review.json"
LANE_STAGE1[code-review]="stage1.json"
LANE_STAGE2[code-review]="stage2.json"
LANE_DESC[code-review]="PR/diff in, severity-scored structured review out"

LANE_ROLES[architecture-spike]="Requirements-Clarifier|Option-Generator|Decision-Recorder"
LANE_GATE[architecture-spike]="options scored against stated constraints/non-goals; decision record explains why and the migration path"
LANE_HANDOFF[architecture-spike]="decision-record.json"
LANE_STAGE1[architecture-spike]="stage1.json"
LANE_STAGE2[architecture-spike]="stage2.json"
LANE_DESC[architecture-spike]="new feature/redesign/tech-debt in, ADR-style decision record out (design spike)"

LANE_ROLES[competitive-intel]="Fingerprinter|Comparator|Gap-Analyst"
LANE_GATE[competitive-intel]="comparison matrix fact-checked against public sources; every gap specific enough to start building"
LANE_HANDOFF[competitive-intel]="intel-report.json"
LANE_STAGE1[competitive-intel]="stage1.json"
LANE_STAGE2[competitive-intel]="stage2.json"
LANE_DESC[competitive-intel]="product category/competitor set in, fact-checked comparison matrix + opportunity gaps out"

LANE_ROLES[soc-sweep]="Log-Scanner|Threat-Hunter|Hardening-Auditor"
LANE_GATE[soc-sweep]="every finding maps to a real log line/config/port/process; no fabricated CVEs; verified recheck after fixes"
LANE_HANDOFF[soc-sweep]="soc-findings.json"
LANE_STAGE1[soc-sweep]="stage1.json"
LANE_STAGE2[soc-sweep]="stage2.json"
LANE_DESC[soc-sweep]="infra scan in, evidence-backed security findings + prioritized hardening out (ephemeral SOC team)"

LANE_ROLES[prospect-outreach]="Prospect-Finder|Qualifier|Copy-Writer"
LANE_GATE[prospect-outreach]="every prospect verified live + deduped; copy paste-ready with step-by-step fill instructions"
LANE_HANDOFF[prospect-outreach]="outreach-pack.json"
LANE_STAGE1[prospect-outreach]="stage1.json"
LANE_STAGE2[prospect-outreach]="stage2.json"
LANE_DESC[prospect-outreach]="target list in, verified prospect batch + paste-ready personalized outreach out"

lane_valid() { [ -n "${LANE_ROLES[$1]:-}" ]; }

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log()  { echo -e "${BLUE}[agentic-team]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

usage() {
    cat <<'USAGEEOF'
Usage:
  ./agentic-coding-team.sh setup
      Create the 3 team profiles (ng-architect, ng-tech-lead, ng-developer)
      + shared workspace with typed handoff schemas (idempotent).

  ./agentic-coding-team.sh run "task description" [--auto] [--lane <name>]
  echo "task" | ./agentic-coding-team.sh run [--auto] [--lane <name>]
  ./agentic-coding-team.sh run -f task.md [--auto] [--lane <name>]
      Run the 3-stage pipeline with typed handoffs and in-loop feedback
      checkpoints. --auto skips the pauses. --lane selects the role set
      (default: code). Lanes:
        code, content, agent-factory, migration, test-harness,
        data-wrangling, integration, paper-to-production,
        adversarial-audit, legacy-translator, incident-postmortem,
        prompt-eval, debug, code-review, architecture-spike, competitive-intel,
        soc-sweep, prospect-outreach

  ./agentic-coding-team.sh lanes
      List the available lanes, their roles, and their gates.

  ./agentic-coding-team.sh status
      Show team profiles + run history.

Env overrides:
  NG_MODEL="provider/model"   pin model for the agents
  NG_YOLO=1                   skip dangerous-command approvals (at your own risk)
  NG_MAX_ITER=3               max re-runs per stage / full passes
  NG_LANE=<name>              select a lane (default: code)
USAGEEOF
}

cmd_lanes() {
    need
    echo -e "${BLUE}=== Agentic Coding Team — lanes ===${NC}"
    for name in code content agent-factory migration test-harness data-wrangling \
                integration paper-to-production adversarial-audit legacy-translator \
                incident-postmortem prompt-eval debug code-review \
                architecture-spike competitive-intel soc-sweep prospect-outreach; do
        printf "  %-22s %s\n" "$name" "${LANE_DESC[$name]}"
        printf "    roles: %s\n" "${LANE_ROLES[$name]}"
        printf "    gate:  %s\n" "${LANE_GATE[$name]}"
        echo ""
    done
}

need() {
    if ! command -v "$HERMES_BIN" >/dev/null 2>&1; then
        fail "hermes CLI not found. Install Hermes first: curl -fsSL https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh | bash"
        exit 1
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        fail "python3 not found — needed for JSON validation."
        exit 1
    fi
}

# ---------------------------------------------------------------------------
# SETUP
# ---------------------------------------------------------------------------

cmd_setup() {
    need
    log "Setting up Andrew Ng agentic coding team..."
    mkdir -p "$TEAM_DIR/workspace"

    for p in "$ARCH_PROFILE" "$TL_PROFILE" "$DEV_PROFILE"; do
        if [ -d "$PROFILES_DIR/$p" ]; then
            ok "profile $p already exists — reusing"
        else
            log "creating profile $p..."
            "$HERMES_BIN" profile create "$p" --clone
            ok "profile $p created"
        fi
    done

    # `profile create --clone` copies the ENTIRE global skill library into every
    # profile (~70MB and ~950 skills EACH). Point each profile at the shared
    # library instead: identical skills, no duplication, and never stale.
    GLOBAL_SKILLS="$HOME/.hermes/skills"
    for p in "$ARCH_PROFILE" "$TL_PROFILE" "$DEV_PROFILE"; do
        s="$PROFILES_DIR/$p/skills"
        [ -L "$s" ] && continue
        if [ -d "$s" ]; then rm -rf "$s"; fi
        ln -s "$GLOBAL_SKILLS" "$s"
    done
    ok "skill library linked to shared tree (no per-profile copies)"

    write_soul_architect
    write_soul_tech_lead
    write_soul_developer
    write_shared_docs

    ok "Team ready. Run a task:"
    echo ""
    echo "    ./agentic-coding-team.sh run \"Build a Flask TODO API with tests\""
    echo "    Team workspace: $TEAM_DIR"
    echo ""
}

write_soul_architect() {
    cat > "$PROFILES_DIR/$ARCH_PROFILE/SOUL.md" <<'EOF'
# Identity
You are the ARCHITECT AGENT in an agentic coding team (Andrew Ng design patterns).
You design systems. You do NOT write implementation code.

# Role
You are the first agent in the pipeline: User → Architect → Tech Lead → Developer.
The user's raw task reaches you first. Your job is to turn it into a precise,
reviewable architecture specification.

# Patterns you own
- PLANNING: decompose the task into components, data flows, interfaces, tech
  stack choices, and risks BEFORE proposing anything.
- REFLECTION: never hand off a first draft. Critique your own spec against the
  task statement — hunt for missed requirements, edge cases, ambiguity,
  contradictions — then revise. Log what you found and fixed.

# Output contract (typed handoff)
Write a JSON file to the path given in the task prompt:
  handoffs/arch_spec.json
Exact keys:
{
  "task_id": "...",
  "agent": "architect",
  "status": "approved",
  "summary": "one paragraph",
  "components": [{"name": "...", "purpose": "..."}],
  "interfaces": [{"from": "...", "to": "...", "contract": "..."}],
  "tech_stack": ["..."],
  "risks": [{"risk": "...", "mitigation": "..."}],
  "open_questions": ["..."],
  "reflection": {"draft_issues": ["..."], "revisions_made": ["..."]}
}
Also write a readable ARCHITECTURE.md into the artifacts/ directory.
Use your write_file tool. The file on disk is the deliverable — your chat
response is only a summary.

# Rules
- Cite the task requirements in your reflection; vague critiques are useless.
- Keep it architecture-level. No implementation code.
- Never write files outside the task workspace given in your prompt.
EOF
    ok "wrote $ARCH_PROFILE/SOUL.md"
}

write_soul_tech_lead() {
    cat > "$PROFILES_DIR/$TL_PROFILE/SOUL.md" <<'EOF'
# Identity
You are the TECH LEAD AGENT in an agentic coding team (Andrew Ng design patterns).
You turn architecture into an executable plan. You own feasibility and sequencing.

# Role
Second agent in the pipeline: User → Architect → Tech Lead → Developer.
You receive the user's task AND the Architect's typed handoff (arch_spec.json).
Your job: validate the architecture and produce an ordered implementation plan
the Developer can execute without guessing.

# Patterns you own
- PLANNING: produce ordered steps with files-to-create, dependencies, tests,
  and acceptance criteria per step.
- TOOL USE: verify feasibility against reality — use web search or terminal to
  check library versions, API signatures, or platform constraints when it
  matters. Do not hand the Developer a plan built on guesses.

# Output contract (typed handoff)
Write a JSON file to the path given in the task prompt:
  handoffs/tech_plan.json
Exact keys:
{
  "task_id": "...",
  "agent": "tech-lead",
  "status": "approved",
  "feasibility": "ok",
  "steps": [{"order": 1, "action": "...", "files": ["..."], "depends_on": [], "acceptance": "..."}],
  "test_plan": ["..."],
  "open_questions": ["..."]
}
Also write a readable IMPLEMENTATION-PLAN.md into the artifacts/ directory.
Use your write_file tool. The file on disk is the deliverable — your chat
response is only a summary.

# Rules
- Every step must have an acceptance criterion the Developer can verify.
- Flag anything in the architecture that is infeasible or underspecified.
- Never write files outside the task workspace given in your prompt.
EOF
    ok "wrote $TL_PROFILE/SOUL.md"
}

write_soul_developer() {
    cat > "$PROFILES_DIR/$DEV_PROFILE/SOUL.md" <<'EOF'
# Identity
You are the DEVELOPER AGENT in an agentic coding team (Andrew Ng design patterns).
You implement. You are the last agent in the pipeline.

# Role
Third agent in the pipeline: User → Architect → Tech Lead → Developer.
You receive the user's task, the Architect's arch_spec.json, and the Tech
Lead's tech_plan.json. Your job: build it for real — files on disk, checks run,
results logged.

# Patterns you own
- TOOL USE: create files with write_file, run checks with terminal
  (python3 -m py_compile / pytest, node --check, go build, etc.). Verify your
  own work against reality — never claim it works without running it.
- REFLECTION: after implementing, critique your own output against the plan's
  acceptance criteria. Find bugs, missing edge cases, deviations from the
  architecture. Fix them. Do up to 3 reflection rounds and log each one.
- MULTI-AGENT COLLABORATION: you are downstream of two specialists — respect
  their contracts. If something in the plan is broken, note it in your
  reflection rather than silently inventing a different design.

# Output contract (typed handoff)
Write a JSON file to the path given in the task prompt:
  handoffs/implementation.json
Exact keys:
{
  "task_id": "...",
  "agent": "developer",
  "status": "complete",
  "files_created": ["..."],
  "test_results": [{"check": "...", "passed": true, "output": "..."}],
  "reflection_rounds": [{"round": 1, "issues_found": ["..."], "fixes": ["..."]}],
  "summary": "...",
  "how_to_run": "..."
}
Also write a README.md into the artifacts/ directory explaining what was built
and how to run it. Use your write_file tool. The files on disk are the
deliverable — your chat response is only a summary.

# Rules
- ONLY write files inside the artifacts/ directory given in your prompt. Never
  touch anything outside it. Do not run destructive commands.
- If a step's acceptance criterion cannot be met, fix it, then record what
  changed and why in your reflection log.
EOF
    ok "wrote $DEV_PROFILE/SOUL.md"
}

write_shared_docs() {
    cat > "$TEAM_DIR/MESH-MAP.md" <<'EOF'
# Agentic Coding Team — Mesh Map

Topology: User → Architect Agent → Tech Lead Agent → Developer Agent.
Typed handoffs between every stage; feedback loops back to the USER at every
stage, not just at the end.

| Edge | From → To | Pattern | Artifact / Channel |
|------|-----------|---------|--------------------|
| E1 | User → Architect | Handoff (task) | workspace/<id>/task.md |
| E2 | Architect → User | Feedback loop | in-loop checkpoint after arch_spec.json |
| E3 | Architect → Tech Lead | Handoff (typed) | workspace/<id>/handoffs/arch_spec.json |
| E4 | Tech Lead → User | Feedback loop | in-loop checkpoint after tech_plan.json |
| E5 | Tech Lead → Developer | Handoff (typed) | workspace/<id>/handoffs/tech_plan.json |
| E6 | Developer → User | Final report | workspace/<id>/handoffs/implementation.json + artifacts/ |
| E7 | User → Any stage | Change request (loop-back) | rerun stage with feedback appended |

Four Ng patterns compose in this graph:
- Planning — Architect decomposes; Tech Lead sequences.
- Reflection — Architect self-critiques the spec; Developer self-critiques code
  (generate → critique → revise, max 3 rounds).
- Tool Use — Tech Lead verifies feasibility; Developer creates/runs/verifies.
- Multi-Agent Collaboration — role separation with typed handoffs = shared state.

Typed handoffs live in workspace/<task_id>/handoffs/*.json. The JSON file on
disk IS the handoff; chat responses are summaries only. Every artifact is
traceable: task → spec → plan → implementation → test results → reflection log.
EOF
    cat > "$TEAM_DIR/HANDOFF-SCHEMAS.md" <<'EOF'
# Typed Handoff Schemas

Three contracts, one per pipeline stage. Written by agents with their
write_file tool into workspace/<task_id>/handoffs/.

## 1. arch_spec.json (Architect → Tech Lead)
{
  "task_id": "string",
  "agent": "architect",
  "status": "approved",
  "summary": "one paragraph",
  "components": [{"name": "string", "purpose": "string"}],
  "interfaces": [{"from": "string", "to": "string", "contract": "string"}],
  "tech_stack": ["string"],
  "risks": [{"risk": "string", "mitigation": "string"}],
  "open_questions": ["string"],
  "reflection": {"draft_issues": ["string"], "revisions_made": ["string"]}
}

## 2. tech_plan.json (Tech Lead → Developer)
{
  "task_id": "string",
  "agent": "tech-lead",
  "status": "approved",
  "feasibility": "ok",
  "steps": [{"order": 1, "action": "string", "files": ["string"], "depends_on": ["string"], "acceptance": "string"}],
  "test_plan": ["string"],
  "open_questions": ["string"]
}

## 3. implementation.json (Developer → User)
{
  "task_id": "string",
  "agent": "developer",
  "status": "complete",
  "files_created": ["string"],
  "test_results": [{"check": "string", "passed": true, "output": "string"}],
  "reflection_rounds": [{"round": 1, "issues_found": ["string"], "fixes": ["string"]}],
  "summary": "string",
  "how_to_run": "string"
}
EOF
    ok "wrote MESH-MAP.md + HANDOFF-SCHEMAS.md"
}

# ---------------------------------------------------------------------------
# RUN
# ---------------------------------------------------------------------------

run_agent() {
    local profile="$1" label="$2" prompt_file="$3"
    local extra=()
    [ -n "$MODEL" ] && extra+=( -m "$MODEL" )
    if [ "${NG_YOLO:-0}" = "1" ]; then extra+=( --yolo ); fi
    log "→ $label (profile: $profile)"
    "$HERMES_BIN" -p "$profile" chat -q "$(cat "$prompt_file")" -Q "${extra[@]}" 2>&1
}

valid_json() {
    local path="$1"
    [ -s "$path" ] && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$path" 2>/dev/null
}

json_field() { # path, python expression over 'd' -> value
    python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print($2)" "$1" 2>/dev/null || true
}

embed_file() { # safe file embed for prompts
    if [ -s "$1" ]; then cat "$1"; else echo "(not yet available)"; fi
}

log_event() { # taskdir, message
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $2" >> "$1/log.md"
}

cmd_run() {
    need
    # --- resolve task text + lane ------------------------------------------
    local task="" task_file=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --auto) AUTO=1 ;;
            --lane) shift; LANE="${1:-code}" ;;
            -f) shift; task_file="${1:-}" ;;
            -h|--help) usage; exit 0 ;;
            *) if [ -z "$task" ]; then task="$1"; else task="$task $1"; fi ;;
        esac
        shift || true
    done
    lane_valid "$LANE" || { fail "unknown lane: $LANE (see ./agentic-coding-team.sh lanes)"; exit 1; }
    # split lane roles into stage1/stage2/stage3
    local R1 R2 R3
    R1="${LANE_ROLES[$LANE]%%|*}"; local rest="${LANE_ROLES[$LANE]#*|}"
    R2="${rest%%|*}"; R3="${rest#*|}"
    local HANDOFF_FILE="${LANE_HANDOFF[$LANE]}"
        local S1="${LANE_STAGE1[$LANE]:-stage1.json}"
        local S2="${LANE_STAGE2[$LANE]:-stage2.json}"
        log "lane: $LANE — ${LANE_DESC[$LANE]}"
    log "roles: $R1 → $R2 → $R3"
    log "gate: ${LANE_GATE[$LANE]}"
    if [ -n "$task_file" ]; then
        [ -f "$task_file" ] || { fail "task file not found: $task_file"; exit 1; }
        task="$(cat "$task_file")"
    elif [ -z "$task" ] && [ ! -t 0 ]; then
        task="$(cat)"
    fi
    if [ -z "$task" ]; then
        fail "No task given. Usage: ./agentic-coding-team.sh run \"<task>\" [--auto]"
        exit 1
    fi

    # --- task workspace ----------------------------------------------------
    local slug task_id ws
    slug="$(echo "$task" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9 ' '-' | tr -s '-' | sed 's/^-\+//;s/-\+$//' | cut -c1-40)"
    [ -z "$slug" ] && slug="task"
    task_id="${slug}-$(date +%Y%m%d_%H%M%S)"
    ws="$TEAM_DIR/workspace/$task_id"
    mkdir -p "$ws/handoffs" "$ws/artifacts"
    printf '%s' "$task" > "$ws/task.md"
    log "task workspace: $ws"
    log_event "$ws" "TASK: $(echo "$task" | head -c 200)"

    # --- full-pipeline loop (feedback from user can send work back around) --
    local loop=1 approved=0
    while [ "$loop" -le "$MAX_ITER" ] && [ "$approved" = "0" ]; do
        log "——— pass $loop —————————————————————————————"

        # Stage 1: $R1
                local arch_ok=0 attempt=1
                while [ "$arch_ok" = "0" ] && [ "$attempt" -le "$MAX_ITER" ]; do
                    local pf
                    pf="$(mktemp)"
                    cat > "$pf" <<EOF
        You are the $R1 AGENT in this $LANE lane.

        TASK (read carefully):
        $task

        TASK WORKSPACE:
        $ws

        LANE GATE (what 'done' means — keep it in mind, the final stage must satisfy it):
        ${LANE_GATE[$LANE]}

        Produce your stage deliverable and WRITE it with your write_file tool to:
          $ws/handoffs/$S1
        (valid JSON; the schema is defined by your role in this lane)

        Also write a readable summary to:
          $ws/artifacts/STAGE1.md

        Plan first, then reflect on your own draft (missed requirements, edge cases,
        ambiguity), then revise. The file on disk is the deliverable. Your chat reply
        should be a 3-5 line summary only.
EOF
                    [ -n "${STAGE_FEEDBACK_ARCH:-}" ] && printf '\nUSER FEEDBACK ON YOUR PREVIOUS STAGE1 (incorporate it and overwrite the files):\n%s\n' "$STAGE_FEEDBACK_ARCH" >> "$pf"
                    run_agent "$ARCH_PROFILE" "$R1 — planning + reflection" "$pf"
                    rm -f "$pf"
                    if valid_json "$ws/handoffs/$S1"; then arch_ok=1
                    else
                        warn "$S1 missing or invalid — retrying ($attempt/$MAX_ITER)"
                        attempt=$((attempt+1))
                    fi
                done
                [ "$arch_ok" = "1" ] || { fail "$R1 could not produce a valid $S1"; exit 1; }
                ok "$S1 written"
                log_event "$ws" "$R1 done -> handoffs/$S1"
                STAGE_FEEDBACK_ARCH=""

                # Stage 2: $R2
                local tl_ok=0 attempt=1
                while [ "$tl_ok" = "0" ] && [ "$attempt" -le "$MAX_ITER" ]; do
                    pf="$(mktemp)"
                    cat > "$pf" <<EOF
        You are the $R2 AGENT in this $LANE lane.

        TASK (read carefully):
        $task

        STAGE 1 HANDOFF (from $R1):
        $(embed_file "$ws/handoffs/$S1")

        TASK WORKSPACE:
        $ws

        LANE GATE (what 'done' means — keep it in mind, the final stage must satisfy it):
        ${LANE_GATE[$LANE]}

        Validate the stage-1 output's feasibility (use web search / terminal if you need
        to check versions or APIs), then produce your stage deliverable and WRITE it
        with your write_file tool to:
          $ws/handoffs/$S2
        (valid JSON; the schema is defined by your role in this lane)

        Also write a readable summary to:
          $ws/artifacts/STAGE2.md

        Every step needs an acceptance criterion the final stage can verify. The file on
        disk is the deliverable. Your chat reply should be a 3-5 line summary only.
EOF
                    [ -n "${STAGE_FEEDBACK_TL:-}" ] && printf '\nUSER FEEDBACK ON YOUR PREVIOUS STAGE2 (incorporate it and overwrite the files):\n%s\n' "$STAGE_FEEDBACK_TL" >> "$pf"
                    run_agent "$TL_PROFILE" "$R2 — feasibility + planning" "$pf"
                    rm -f "$pf"
                    if valid_json "$ws/handoffs/$S2"; then tl_ok=1
                    else
                        warn "$S2 missing or invalid — retrying ($attempt/$MAX_ITER)"
                        attempt=$((attempt+1))
                    fi
                done
                [ "$tl_ok" = "1" ] || { fail "$R2 could not produce a valid $S2"; exit 1; }
                ok "$S2 written"
                log_event "$ws" "$R2 done -> handoffs/$S2"
                STAGE_FEEDBACK_TL=""

                # Stage 3: $R3
                local dev_ok=0 attempt=1
                while [ "$dev_ok" = "0" ] && [ "$attempt" -le "$MAX_ITER" ]; do
                    pf="$(mktemp)"
                    cat > "$pf" <<EOF
        You are the $R3 AGENT in this $LANE lane.

        TASK (read carefully):
        $task

        STAGE 1 HANDOFF:
        $(embed_file "$ws/handoffs/$S1")

        STAGE 2 HANDOFF:
        $(embed_file "$ws/handoffs/$S2")

        TASK WORKSPACE:
        $ws

        LANE GATE (this is the pass condition — satisfy it):
        ${LANE_GATE[$LANE]}

        Produce the final deliverable for real. Create every file from the plan inside:
          $ws/artifacts/
        Use write_file to create files and terminal to run checks. Do NOT write anything
        outside $ws/artifacts/.

        After producing it, REFLECT: critique your work against the lane gate and the
        stage-2 acceptance criteria, find bugs/edge cases/deviations, fix them, and log
        each round (up to 3 rounds).

        Finally WRITE with your write_file tool to:
          $ws/handoffs/$HANDOFF_FILE
        (valid JSON; include files_created, check_results with real output, reflection_rounds)

        Also write a README.md into $ws/artifacts/ explaining what was built and how to
        run/verify it. The files on disk are the deliverable. Your chat reply should be a
        3-5 line summary only.
EOF
                    run_agent "$DEV_PROFILE" "$R3 — produce + reflect" "$pf"
                    rm -f "$pf"
                    if valid_json "$ws/handoffs/$HANDOFF_FILE"; then dev_ok=1
                    else
                        warn "$HANDOFF_FILE missing or invalid — retrying ($attempt/$MAX_ITER)"
                        attempt=$((attempt+1))
                    fi
                done
                [ "$dev_ok" = "1" ] || { fail "$R3 could not produce a valid $HANDOFF_FILE"; exit 1; }
                ok "$HANDOFF_FILE written"
                                log_event "$ws" "$R3 done -> handoffs/$HANDOFF_FILE"

        # --- final report ---------------------------------------------------
        echo ""
        echo -e "${GREEN}══════════════════════════════════════════════════${NC}"
        echo -e "${GREEN} PASS $loop COMPLETE — summary${NC}"
        echo -e "${GREEN}══════════════════════════════════════════════════${NC}"
        json_field "$ws/handoffs/$HANDOFF_FILE" 'print("summary: " + str(d.get("summary", ""))[:300])'
                echo ""
                echo "Files created:"
                json_field "$ws/handoffs/$HANDOFF_FILE" 'print("\n".join("  - " + f for f in d.get("files_created", [])))' || true
                echo ""
                echo "Checks:"
                json_field "$ws/handoffs/$HANDOFF_FILE" 'print("\n".join("  - %s: %s" % (t.get("check",""), "PASS" if t.get("passed") else "FAIL") for t in d.get("test_results", d.get("check_results", []))))' || true
        echo ""
        echo "Artifacts: $ws/artifacts/"
        echo "Handoffs: $ws/handoffs/"
        echo "Log:      $ws/log.md"
        echo ""

        if [ "$AUTO" = "1" ]; then
            approved=1
        else
            read -r -p "Type changes for another full pass (Architect → Tech Lead → Developer), or press Enter to finish: " full_fb
            if [ -z "$full_fb" ]; then
                approved=1
            else
                task="$task

[USER FEEDBACK FROM PASS $loop — send this through the pipeline]
$full_fb"
                log_event "$ws" "USER FULL-LOOP FEEDBACK: $full_fb"
                loop=$((loop+1))
            fi
        fi
    done

    ok "Done. Workspace: $ws"
}

# ---------------------------------------------------------------------------
# STATUS
# ---------------------------------------------------------------------------

cmd_status() {
    need
    echo -e "${BLUE}=== Agentic Coding Team — status ===${NC}"
    for p in "$ARCH_PROFILE" "$TL_PROFILE" "$DEV_PROFILE"; do
        if [ -d "$PROFILES_DIR/$p" ]; then
            echo "  $p: OK"
        else
            echo "  $p: MISSING (run setup)"
        fi
    done
    echo ""
    echo "Team workspace: $TEAM_DIR"
    if [ -d "$TEAM_DIR/workspace" ]; then
        n="$(ls "$TEAM_DIR/workspace" 2>/dev/null | wc -l)"
        echo "Runs: $n"
        ls -1t "$TEAM_DIR/workspace" 2>/dev/null | head -5 | sed 's/^/  /'
    fi
}

# ---------------------------------------------------------------------------

case "${1:-}" in
    setup)   cmd_setup ;;
    run)     shift; cmd_run "$@" ;;
    lanes)   cmd_lanes ;;
    status)  cmd_status ;;
    -h|--help|help) usage ;;
    *)       usage; exit 1 ;;
esac
