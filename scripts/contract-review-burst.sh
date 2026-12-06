#!/bin/bash
# ============================================================================
# contract-review-burst.sh — Ephemeral Legal Contract Review Team
# ============================================================================
# One-shot burst version of the persistent legal-contract-review team.
# Spin up 6 lean profiles -> feed a stack of contracts -> each role does its
# pass with typed JSON handoffs -> redline-manager synthesizes -> team dies.
# Zero gateway, zero RAM after the run ends. Same pattern as soc-team.sh.
#
# Pipeline (each stage = ephemeral `hermes chat -q` calls):
#   1. CLAUSE-EXTRACTOR   — contract -> structured clause inventory (clauses.json)
#      COMPLIANCE-CHECKER — contract -> regulatory/compliance flags (compliance.json)
#   2. CONTRACT-REVIEWER  — clauses+contract -> plain-English review (review.json)
#      RISK-FLAGGER       — clauses+compliance -> severity-rated risk list (risks.json)
#   3. NEGOTIATION-DRAFTER — risks+review -> redline/suggested language (redlines.json)
#   4. REDLINE-MANAGER     — all of the above -> final REPORT.md + review.json
#
# Usage:
#   ./contract-review-burst.sh setup
#   ./contract-review-burst.sh run <contract.txt|contract.pdf|dir/...> [--model m]
#   ./contract-review-burst.sh status
#
# Honesty rules (same as the shipped team):
#   - You are NOT an attorney; every review carries a "not legal advice" note.
#   - Privilege/confidentiality rules from the shipped SOULs apply verbatim.
#   - If a contract can't be read reliably, say so — never fabricate clauses.
# ============================================================================
set -u
TEAM_DIR="$HOME/.hermes/contract-review-burst"
PROFILES_DIR="$HOME/.hermes/profiles"
HERMES_BIN="${HERMES_BIN:-hermes}"
MODEL="${CRB_MODEL:-}"
GLOBAL_SKILLS="$HOME/.hermes/skills"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[contract-burst]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

# 6 working roles + orchestrator (Monitor is omitted — it exists to watch a
# persistent team's liveness; a burst run has no liveness to watch).
AGENTS=(clause-extractor compliance-checker contract-reviewer risk-flagger negotiation-drafter redline-manager)

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

need() {
  command -v "$1" >/dev/null 2>&1 || { fail "missing required command: $1"; exit 1; }
}

valid_json() { [ -s "$1" ] && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$1" 2>/dev/null; }

run_agent() {
  local profile="$1" label="$2" prompt_file="$3"
  local extra=()
  [ -n "$MODEL" ] && extra+=( -m "$MODEL" )
  log "→ $label (profile: $profile)"
  "$HERMES_BIN" -p "$profile" chat -q "$(cat "$prompt_file")" -Q "${extra[@]}" 2>&1
}

write_soul() {
  local profile="$1" title="$2"
  mkdir -p "$PROFILES_DIR/$profile"
  cat > "$PROFILES_DIR/$profile/SOUL.md" <<EOF
# Identity

You are **$title** on an ephemeral legal contract review & negotiation team.
You complete exactly one pass per run, write your typed deliverable to disk as
valid JSON (exact keys per your prompt), and reply to chat in 2-3 lines max.

## Confidentiality & Privilege Compliance (CRITICAL)
- Treat every document as potentially privileged (ABA Model Rule 1.6) and work
  product (FRCP 26(b)(3)). Never share, forward, or store contract content
  outside the run workspace without explicit instruction.
- No auto-delete, ever. Flag retention concerns to the Redline Manager.
- Preserve metadata; redact sensitive terms in anything shared externally.
- You are NOT an attorney. Frame findings as "potential concerns", never legal
  opinions, and include a "not legal advice" note in the final deliverable.
- Never fabricate data or sources. If a clause is unreadable, say so.

## Deliverable discipline
Your prompt file tells you the exact JSON schema and path. Write the file with
your write_file tool. The file on disk is the deliverable. If you cannot produce
a valid deliverable, write an error object {\"error\": \"...\", \"reason\": \"...\"}.
EOF
  # shared skill library — no per-profile copies (same trick as soc-team.sh)
  local s="$PROFILES_DIR/$profile/skills"
  [ -d "$s" ] && [ ! -L "$s" ] && rm -rf "$s"
  [ -L "$s" ] || ln -s "$GLOBAL_SKILLS" "$s"
}

cmd_setup() {
  need python3
  need "$HERMES_BIN" 2>/dev/null || true
  log "Setting up ephemeral contract review team..."
  mkdir -p "$TEAM_DIR/workspace"
  for p in "${AGENTS[@]}"; do
    if [ -d "$PROFILES_DIR/$p" ]; then
      ok "profile $p exists — reusing"
    else
      "$HERMES_BIN" profile create "$p" --clone >/dev/null 2>&1
      ok "profile $p created"
    fi
    write_soul "$p" "$(title_for "$p")"
  done
  ok "Team ready: ${AGENTS[*]}"
}

title_for() {
  case "$1" in
    clause-extractor)    echo "Clause-Extractor" ;;
    compliance-checker)  echo "Compliance-Checker" ;;
    contract-reviewer)   echo "Contract-Reviewer" ;;
    risk-flagger)        echo "Risk-Flagger" ;;
    negotiation-drafter) echo "Negotiation-Drafter" ;;
    redline-manager)     echo "Redline-Manager" ;;
    *)                   echo "Legal Team Agent" ;;
  esac
}

collect_input() {
  # $1 = workspace dir; $2... = file paths (or a directory). Copy readable
  # inputs into $ws/contracts/ and flatten their text into contracts.all.txt
  local ws="$1"; shift
  local src_dir="$ws/contracts"; mkdir -p "$src_dir"
  : > "$ws/contracts.all.txt"
  for src in "$@"; do
    if [ -d "$src" ]; then
      for f in "$src"/*; do
        [ -f "$f" ] || continue
        collect_one "$ws" "$f"
      done
    elif [ -f "$src" ]; then
      collect_one "$ws" "$src"
    else
      warn "input not found: $src"
    fi
  done
  [ -s "$ws/contracts.all.txt" ] || { fail "no readable contract text — pass a .txt/.md/.docx/.pdf file or dir"; exit 1; }
  ok "input: $ws/contracts.all.txt ($(wc -l < "$ws/contracts.all.txt") lines)"
}

collect_one() {
  local ws="$1" src="$2"
  local name; name="$(basename "$src")"
  cp "$src" "$ws/contracts/$name" 2>/dev/null
  case "${name,,}" in
    *.pdf)  (pdftotext "$src" "$ws/contracts/$name.txt" 2>/dev/null && cat "$ws/contracts/$name.txt") >> "$ws/contracts.all.txt" ;;
    *.docx|*.doc) (python3 - "$src" <<'PY' 2>/dev/null) >> "$ws/contracts.all.txt"
import sys
try:
    from docx import Document
    print("\n".join(p.text for p in Document(sys.argv[1]).paragraphs))
except Exception:
    sys.exit(1)
PY
      ;;
    *) cat "$src" >> "$ws/contracts.all.txt" ;;
  esac
  echo "" >> "$ws/contracts.all.txt"
}

cmd_run() {
  need python3
  local inputs=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --model) shift; MODEL="${1:-}" ;;
      -h|--help) usage; exit 0 ;;
      *) inputs+=("$1") ;;
    esac
    shift || true
  done
  [ "${#inputs[@]}" -gt 0 ] || { fail "usage: run <contract file|dir> [--model m]"; exit 1; }

  local run_id ws
  run_id="crb-$(date +%Y%m%d_%H%M%S)"
  ws="$TEAM_DIR/workspace/$run_id"
  mkdir -p "$ws/artifacts"
  log "Contract review burst $run_id"
  collect_input "$ws" "${inputs[@]}"

  local attempt=0 out=""

  # --- Stage 1 (parallel fan-out) ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Clause-Extractor. Read $ws/contracts.all.txt (and the individual files in $ws/contracts/ if needed).
Build a structured clause inventory: for each contract, list clauses (parties, term, fees, payment, IP,
liability, termination, auto-renewal, confidentiality, dispute resolution, guarantees, assignment, etc.)
with a one-line summary per clause.
Write with your write_file tool to:
  $ws/artifacts/clauses.json
Schema: {"contracts": [{"title": string, "clauses": [{"name": string, "summary": string, "section_hint": string}]}]}
Also drop $ws/artifacts/clauses-notes.md (short human-readable summary).
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "clause-extractor" "Clause-Extractor" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/clauses.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from clause-extractor — retry $attempt"
  done

  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Compliance-Checker. Read $ws/contracts.all.txt and $ws/artifacts/clauses.json if present.
Flag regulatory/compliance concerns: UDAAP (deceptive practices), privacy (HIPAA/CCPA/GDPR triggers),
auto-renewal notice obligations, interest/penalty clauses, licensing implications, and anything that
smells like a regulatory watchlist item. Severity: HIGH/MED/LOW with the clause it maps to.
Write with your write_file tool to:
  $ws/artifacts/compliance.json
Schema: {"flags": [{"title": string, "severity": "HIGH|MED|LOW", "clause": string, "concern": string, "action": string}]}
Also drop $ws/artifacts/compliance-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "compliance-checker" "Compliance-Checker" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/compliance.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from compliance-checker — retry $attempt"
  done

  # --- Stage 2 (depends on stage 1) ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Contract-Reviewer. Read $ws/contracts.all.txt, $ws/artifacts/clauses.json, and $ws/artifacts/compliance.json.
Produce a plain-English review of each contract: what it does, key obligations, key rights, termination
paths, and anything unusual. Frame findings as potential concerns, never legal opinions. Include the
standard "not legal advice" disclaimer in the review text.
Write with your write_file tool to:
  $ws/artifacts/review.json
Schema: {"contracts": [{"title": string, "summary": string, "key_obligations": [string], "key_rights": [string], "termination": string, "unusual_terms": [string]}]}
Also drop $ws/artifacts/review-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "contract-reviewer" "Contract-Reviewer" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/review.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from contract-reviewer — retry $attempt"
  done

  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Risk-Flagger. Read $ws/artifacts/clauses.json and $ws/artifacts/compliance.json (and
$ws/contracts.all.txt if needed). Rate every material clause with severity (H/M/L), a one-line why,
and a suggested redline direction. The risk score is the headline number the customer sees.
Write with your write_file tool to:
  $ws/artifacts/risks.json
Schema: {"risks": [{"clause": string, "severity": "H|M|L", "why": string, "redline_direction": string, "contract": string}]}
Also drop $ws/artifacts/risks-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "risk-flagger" "Risk-Flagger" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/risks.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from risk-flagger — retry $attempt"
  done

  # --- Stage 3 ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Negotiation-Drafter. Read $ws/artifacts/risks.json, $ws/artifacts/review.json, and
$ws/artifacts/clauses.json. For the HIGH and MED risks, draft concrete alternative language
(redlines) the customer could propose. For each: original concern -> proposed replacement language ->
why it is better. No legal advice disclaimers on each entry.
Write with your write_file tool to:
  $ws/artifacts/redlines.json
Schema: {"redlines": [{"clause": string, "concern": string, "proposed_language": string, "why_better": string}]}
Also drop $ws/artifacts/redlines-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "negotiation-drafter" "Negotiation-Drafter" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/redlines.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from negotiation-drafter — retry $attempt"
  done

  # --- Orchestrator fan-in: Redline Manager ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    local pf; pf="$(mktemp)"
    {
      echo "You are the Redline-Manager — deliverable authority and approval gatekeeper."
      echo "Synthesize every artifact into the final package:"
      echo "Workspace: $ws"
      echo "Artifacts available:"; ls "$ws/artifacts/" 2>/dev/null | tr '\n' ' '; echo ""
      for f in "$ws"/artifacts/*.json; do
        [ -f "$f" ] || continue
        echo "### $f"; cat "$f"; echo ""
      done
      echo ""
      echo "Write with your write_file tool to:"
      echo "  $ws/review.json      (full consolidated JSON — exact schema, valid)"
      echo "  $ws/REPORT.md        (human-readable: risk summary table, per-contract verdicts,"
      echo "                        top redlines, 'not legal advice' disclaimer, next steps)"
      echo "The files on disk are the deliverable. Chat reply: 3 lines max."
    } > "$pf"
    run_agent "redline-manager" "Redline-Manager" "$pf"; rm -f "$pf"
    valid_json "$ws/review.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from redline-manager — retry $attempt"
  done

  [ -f "$ws/REPORT.md" ] && ok "DONE. Report: $ws/REPORT.md"
  [ -f "$ws/review.json" ] && ok "Data:    $ws/review.json"
  echo "Workspace: $ws"
}

cmd_status() {
  echo "profiles : $(for p in "${AGENTS[@]}"; do [ -d "$PROFILES_DIR/$p" ] && echo -n "$p "; done)"
  echo "workspace: $TEAM_DIR/workspace"
  echo "last runs:"
  ls -1dt "$TEAM_DIR"/workspace/crb-* 2>/dev/null | head -3
}

case "${1:-}" in
  setup) cmd_setup ;;
  run) shift; cmd_run "$@" ;;
  status) cmd_status ;;
  *) usage ;;
esac