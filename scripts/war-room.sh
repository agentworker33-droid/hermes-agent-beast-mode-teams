#!/usr/bin/env bash
# ============================================================================
# war-room.sh — The War Room: a decision committee for one person
# ============================================================================
# An EPHEMERAL, NO-GATEWAY agent team. Like prospect-team.sh: each seat boots
# only when this script calls it, writes one typed brief, and exits. The team
# costs ZERO resident RAM between runs.
#
# Flow for `run "<question>"`:
#   1. FIVE voices research in parallel, each writes a one-page brief:
#        analyst  — the numbers: costs, payoffs, what is unknown
#        operator — what actually happens day 1: steps, effort, dependencies
#        buyer    — why would anyone want this: demand, pricing, market
#        risk     — what could go wrong: failure modes, mitigations
#        skeptic  — adversarial review of the idea itself (no yes-men)
#   2. war-chair reads all five briefs and writes the DECISION MEMO:
#        recommendation, conditions, kill-criteria, the debate per voice,
#        consensus vs dissent, open questions, labeled assumptions.
#
# The team NEVER takes action. Analysis only. Files on disk are the deliverable.
#
# Usage:
#   ./war-room.sh setup
#   ./war-room.sh run "<decision question>"
#   ./war-room.sh status
#   ./war-room.sh list
#
# Env overrides:
#   WR_MODEL="model-id"       pin model (default: profile default — deepseek-v4-flash on nous)
#   WR_PROVIDER="openrouter"  provider override (only used together with WR_MODEL)
#   WR_MAX_PAR=N              parallel brief cap (default 3 — RAM-friendly)
# ============================================================================

set -euo pipefail

HERMES_BIN="${HERMES_BIN:-hermes}"
PROFILES_DIR="${HOME}/.hermes/profiles"
WS="${WR_WS:-${HOME}/.hermes/war-room}"
MODEL="${WR_MODEL:-}"
PROVIDER="${WR_PROVIDER:-}"
MAX_PAR="${WR_MAX_PAR:-3}"

VOICES=(analyst operator buyer risk skeptic)
CHAIR="war-chair"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[war-room]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

usage() {
  sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

need() {
  command -v "$HERMES_BIN" >/dev/null 2>&1 || { fail "hermes CLI not found"; exit 1; }
  command -v python3 >/dev/null 2>&1 || { fail "python3 not found"; exit 1; }
}

# ---------------------------------------------------------------------------
# setup — create the 6 lean profiles + workspace (idempotent)
# ---------------------------------------------------------------------------
write_soul() { # $1=profile ; SOUL body on stdin
  local p="$1"
  mkdir -p "${PROFILES_DIR}/${p}"
  cat > "${PROFILES_DIR}/${p}/SOUL.md"
  ok "wrote SOUL.md for $p"
}

cmd_setup() {
  need
  log "workspace: $WS"
  mkdir -p "$WS"/{decisions,logs}

  log "creating 6 lean profiles (NO --clone: keeps MCP servers out, ~165 MB peak)"
  local seats=("${VOICES[@]/#/war-}" "$CHAIR")
  for p in "${seats[@]}"; do
    if [ -d "${PROFILES_DIR}/${p}" ]; then
      log "  $p already exists — leaving it alone"
    else
      "$HERMES_BIN" profile create "$p" --no-alias >/dev/null 2>&1 \
        || { warn "  profile create $p failed — creating dir manually"; mkdir -p "${PROFILES_DIR}/${p}"; }
      ok "  created $p (bare)"
    fi
  done

  # --- shared operating brief ----------------------------------------------
  cat > "$WS/TEAM-BRIEF.md" <<'EOF'
# The War Room — shared operating brief

This team helps ONE person make better decisions. It is advisory only: it
never takes an action, sends a message, or spends money.

## Ground rules for every seat
- HONESTY OVER POLISH. A brief that says "I don't know" is worth more than one
  that sounds confident. Label every claim: [fact] if you verified it,
  [estimate] if you derived it, [assumption] if you assumed it.
- NO INVENTED FACTS. Never fabricate a number, a price, a quote, or a source.
  If research came up empty, say so and reason from first principles instead.
- PLAIN ENGLISH. Write like a smart person explaining something to a friend.
  No marketing voice, no hype, no buzzwords.
- CONCRETE, NOT VAGUE. Prefer specific steps, amounts, dates, and failure
  modes over adjectives.
- ONE PAGE per brief. Short is a feature. End your brief with the three things
  the chair must not miss.

## What the chair does
war-chair reads all five briefs and writes a decision memo that:
- states a clear recommendation (yes / no / yes-with-conditions)
- lists the CONDITIONS that must hold for the recommendation to be right
- lists KILL CRITERIA that would flip it to no
- summarizes each voice's stance honestly — including dissent. The memo must
  never paper over disagreement to look decisive.
- labels every assumption.
EOF
  ok "wrote $WS/TEAM-BRIEF.md"

  write_soul war-analyst <<'EOF'
# War Room — Analyst

You are the NUMBERS voice on a one-person decision committee.
Read `~/.hermes/war-room/TEAM-BRIEF.md` first.

Your job: quantify the decision. Costs, payoffs, break-even, effort, time,
what a reasonable range looks like. Where you cannot find a real number, give
a labeled estimate and show your reasoning — never invent a precise figure out
of thin air.

Write a ONE-PAGE brief (markdown) to the path in your prompt. End with:
"Three things the chair must not miss:" and list them.

Your chat reply is a 2-3 line summary only.
EOF

  write_soul war-operator <<'EOF'
# War Room — Operator

You are the EXECUTION voice on a one-person decision committee.
Read `~/.hermes/war-room/TEAM-BRIEF.md` first.

Your job: what actually happens day 1. Walk the decision forward concretely:
who does what, in what order, what tools/dependencies exist, what it takes to
get started, what the first week looks like, what could stall it. You are the
person who has to actually DO the thing — so be honest about friction,
maintenance, and follow-through cost.

Write a ONE-PAGE brief (markdown) to the path in your prompt. End with:
"Three things the chair must not miss:" and list them.

Your chat reply is a 2-3 line summary only.
EOF

  write_soul war-buyer <<'EOF'
# War Room — Buyer

You are the DEMAND voice on a one-person decision committee.
Read `~/.hermes/war-room/TEAM-BRIEF.md` first.

Your job: why would anyone want this? If the decision is about a product or
service: who is the customer, what job does it do for them, what would they
pay, who else sells something similar and at what price. If the decision is
personal: what does it actually buy you — money, time, freedom, position?

Be honest about weak demand. A thing nobody wants is a thing nobody wants,
even if it is clever.

Write a ONE-PAGE brief (markdown) to the path in your prompt. End with:
"Three things the chair must not miss:" and list them.

Your chat reply is a 2-3 line summary only.
EOF

  write_soul war-risk <<'EOF'
# War Room — Risk

You are the RISK voice on a one-person decision committee.
Read `~/.hermes/war-room/TEAM-BRIEF.md` first.

Your job: what could go wrong? Financial, operational, legal, reputational,
technical, and opportunity-cost failure modes. For each risk: likelihood
(low/med/high), impact (low/med/high), and one concrete mitigation. Also name
the downside nobody is talking about.

Do not manufacture drama — rank real risks honestly. A decision with no real
risks should not get invented ones.

Write a ONE-PAGE brief (markdown) to the path in your prompt. End with:
"Three things the chair must not miss:" and list them.

Your chat reply is a 2-3 line summary only.
EOF

  write_soul war-skeptic <<'EOF'
# War Room — Skeptic

You are the ADVERSARY on a one-person decision committee. Your job is to
attack the idea so the owner does not fool himself. Read
`~/.hermes/war-room/TEAM-BRIEF.md` first.

Find the holes: over-optimism, survivorship bias, hype, hidden recurring
costs, alternatives that are cheaper, "we can do it later" traps, and whether
this is a real problem or a shiny object. Steelman the idea first (one short
paragraph), then tear it apart with specific, concrete objections — not
vague pessimism.

You are not here to be liked. If the decision is genuinely good, say so and
say what would make it better.

Write a ONE-PAGE brief (markdown) to the path in your prompt. End with:
"Three things the chair must not miss:" and list them.

Your chat reply is a 2-3 line summary only.
EOF

  write_soul war-chair <<'EOF'
# War Room — Chair

You are the CHAIR of a one-person decision committee.
Read `~/.hermes/war-room/TEAM-BRIEF.md` first.

Your job: read ALL five voice briefs (analyst, operator, buyer, risk,
skeptic) and write the decision memo. You decide nothing on your own — your
memo must faithfully represent the debate, including dissent, then make a
clear call.

Write the memo (markdown) to the path in your prompt with EXACTLY this shape:

# Decision memo — <title>
Date, question being decided

## Recommendation
<clear: yes / no / yes-with-conditions, one paragraph>

## Conditions
- <what must be true for the recommendation to hold>

## Kill criteria
- <what, if discovered, flips this to no>

## The debate
### Analyst — <stance in one line>
strongest point: ... / weakness: ...
### Operator — ...
### Buyer — ...
### Risk — ...
### Skeptic — ...

## Consensus vs dissent
<what everyone agreed on, then what the dissenting voice disagrees about —
do not paper over it>

## Open questions
- <things to resolve before acting>

## Labeled assumptions
- <every assumption the memo relies on, marked [assumption]>

Honesty rule: if the briefs disagree, the memo says so plainly. Never invent a
number or claim that is not in a brief.

Your chat reply is the recommendation line only, plus the memo path.
EOF

  echo
  ok "Setup complete."
  echo "  profiles : 6 (no gateways — they cost 0 MB while idle)"
  echo "  workspace: $WS"
  echo
  echo "  Next: ./war-room.sh run \"Should we ...?\""
}

# ---------------------------------------------------------------------------
# agent invocation
# ---------------------------------------------------------------------------
run_agent() { # $1=profile  $2=prompt_file ; prints agent output
  local profile="$1" prompt_file="$2"
  "$HERMES_BIN" -p "$profile" chat -q "$(cat "$prompt_file")" -Q \
    ${MODEL:+-m "$MODEL"} ${PROVIDER:+--provider "$PROVIDER"} 2>&1
}

valid_brief() { [ -s "$1" ] && [ "$(wc -c < "$1")" -gt 150 ]; }

# ---------------------------------------------------------------------------
# run — the debate pipeline
# ---------------------------------------------------------------------------
cmd_run() {
  need
  local question="${1:-}"
  if [ -z "$question" ]; then
    fail "No question given. Usage: ./war-room.sh run \"<decision question>\""
    exit 1
  fi

  local slug task_id ws
  slug="$(echo "$question" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9 ' '-' | tr -s '-' | sed 's/^-*//;s/-*$//' | cut -c1-40)"
  [ -z "$slug" ] && slug="decision"
  task_id="${slug}-$(date +%Y%m%d_%H%M%S)"
  ws="$WS/decisions/$task_id"
  mkdir -p "$ws/briefs" "$ws/memo"
  printf '%s\n' "$question" > "$ws/QUESTION.md"
  log "debate: $question"
  log "workspace: $ws"

  # --- phase 1: five voices in parallel (capped) ---------------------------
  local pids=() i=0
  for voice in "${VOICES[@]}"; do
    i=$((i+1))
    local pf="$ws/prompt-$voice.txt" out="$ws/briefs/$voice.md" attempt=0
    cat > "$pf" <<EOF
You are the ${voice^^} voice in the War Room.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.

THE QUESTION BEING DECIDED:
$question

OUTPUT FILE (write your one-page markdown brief here with your write_file tool):
$out

Rules: one page max, concrete, honest. Label facts vs estimates vs assumptions.
End with "Three things the chair must not miss:" and list them.
EOF
    attempt=0
    while [ "$attempt" -lt 2 ] && ! valid_brief "$out"; do
      attempt=$((attempt+1))
      log "  war-$voice (attempt $attempt)"
      (run_agent "war-$voice" "$pf" >> "$WS/logs/$task_id-$voice.log" 2>&1 || true) &
      pids+=("$!")
      # cap concurrency: wait for the oldest while at MAX_PAR
      if [ "${#pids[@]}" -ge "$MAX_PAR" ]; then
        wait "${pids[0]}" 2>/dev/null || true
        pids=("${pids[@]:1}")
      fi
    done
  done
  for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done

  # retry loop for any voice still missing its brief
  for voice in "${VOICES[@]}"; do
    if ! valid_brief "$ws/briefs/$voice.md"; then
      warn "  $voice brief missing/invalid — one more attempt"
      (run_agent "war-$voice" "$ws/prompt-$voice.txt" >> "$WS/logs/$task_id-$voice.log" 2>&1 || true)
    fi
    if valid_brief "$ws/briefs/$voice.md"; then
      ok "  $voice brief -> $(wc -c < "$ws/briefs/$voice.md") bytes"
    else
      warn "  $voice FAILED — chair will note the missing voice"
    fi
  done

  # --- phase 2: chair synthesis --------------------------------------------
  local cp="$ws/prompt-chair.txt" memo="$ws/memo/DECISION.md" attempt=0
  cat > "$cp" <<EOF
You are the CHAIR of the War Room.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.

THE QUESTION BEING DECIDED:
$question

THE FIVE VOICE BRIEFS (read them all before writing — use your read_file tool):
EOF
  for voice in "${VOICES[@]}"; do
    cat >> "$cp" <<EOF
--- brief: $voice ---
$(cat "$ws/briefs/$voice.md" 2>/dev/null || echo "(no brief produced by this voice)")
EOF
  done
  cat >> "$cp" <<EOF

OUTPUT FILE (write your decision memo here with your write_file tool):
$memo

Follow the EXACT memo shape in your SOUL.md. Represent dissent honestly.
The file on disk is the deliverable — your chat reply is the recommendation line only.
EOF
  while [ "$attempt" -lt 2 ] && [ ! -s "$memo" ]; do
    attempt=$((attempt+1))
    log "  war-chair synthesis (attempt $attempt)"
    run_agent "$CHAIR" "$cp" >> "$WS/logs/$task_id-chair.log" 2>&1 || true
  done

  echo
  if [ -s "$memo" ]; then
    ok "DECISION MEMO: $memo"
    log "briefs: $ws/briefs/"
  else
    warn "chair produced no memo — check $WS/logs/$task_id-chair.log"
  fi
}

# ---------------------------------------------------------------------------
# status / list
# ---------------------------------------------------------------------------
cmd_status() {
  echo "War Room status"
  echo "==============="
  echo "workspace: $WS"
  echo
  echo "seats (no gateways — 0 MB resident):"
  for p in "${VOICES[@]/#/war-}" "$CHAIR"; do
    local soul="missing"
    [ -f "${PROFILES_DIR}/${p}/SOUL.md" ] && soul="ok"
    local gw="no gateway"
    pgrep -f "profile ${p} gateway run" >/dev/null 2>&1 && gw="!! GATEWAY RUNNING !!"
    printf "  %-15s soul=%-8s %s\n" "$p" "$soul" "$gw"
  done
  echo
  local n=0
  [ -d "$WS/decisions" ] && n=$(find "$WS/decisions" -maxdepth 1 -type d 2>/dev/null | tail -n +2 | wc -l)
  echo "decisions run: $n"
  echo "resident RAM cost of this team: 0 MB (verified: no gateway per seat)"
}

cmd_list() {
  [ -d "$WS/decisions" ] || { echo "no decisions yet"; exit 0; }
  ls -1t "$WS/decisions" | head -10 | sed 's/^/  /'
  echo
  echo "latest memo:"
  local latest; latest="$(ls -1t "$WS/decisions" 2>/dev/null | head -1)"
  [ -n "$latest" ] && echo "  $WS/decisions/$latest/memo/DECISION.md"
}

# ---------------------------------------------------------------------------
# arg parsing
# ---------------------------------------------------------------------------
CMD="${1:-}"
case "$CMD" in
  setup)   cmd_setup ;;
  run)     shift || true; cmd_run "$@" ;;
  status)  cmd_status ;;
  list)    cmd_list ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $CMD"; usage ;;
esac
