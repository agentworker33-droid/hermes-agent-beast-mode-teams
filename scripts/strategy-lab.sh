#!/bin/bash
# ============================================================================
# strategy-lab.sh — Ephemeral Trading Strategy Find + Backtest Team
# ============================================================================
# One-shot burst team that FINDS candidate trading strategies and BACKTESTS
# them against real historical data, with two hard, non-negotiable lenses:
#
#   1. RAINBOW CHART / CYCLES — where are we in the ~4-year BTC halving cycle?
#      A strategy is only as good as the cycle phase it fits. No "works
#      everywhere" claims without evidence.
#
#   2. MARKET MATURITY — edges decay. Strategies that printed money in
#      2017-2021 routinely die by 2024-2026. The backtest MUST measure edge
#      decay (first half vs second half) and label what actually still works
#      in the RECENT window, not just all-time.
#
# Pipeline (each stage = ephemeral `hermes chat -q` calls, typed JSON on disk):
#   1. CYCLE-LOCATOR   — data -> cycle position + regime backdrop (cycle.json)
#   2. STRATEGY-IDEATOR — cycle + brief -> N candidate strategies (candidates.json)
#   3. BACKTESTER      — candidates -> real Python backtests -> stats (backtests.json)
#   4. SKEPTIC         — every backtest attacked: lookahead, survivorship,
#                        overfitting, walk-forward, COSTS, edge decay (verdict.json)
#   5. REPORT-WRITER   — survivors -> ranked findings + honest label (REPORT.md)
#
# Usage:
#   ./strategy-lab.sh setup
#   ./strategy-lab.sh run [--data backtest_timeseries.csv] [--brief "long BTC 2017-2025"] [--model m]
#   ./strategy-lab.sh status
#
# Honesty rules:
#   - A backtest is NOT a prediction. Sharpe/CAGR from history get haircut
#     (past spec used ~0.65). Reported numbers are labeled as historical.
#   - No fabricated statistics: every number in the report must trace to the
#     backtest JSON output, which must trace to the actual price data.
#   - Skeptic has veto power. If the Skeptic flags an edge as decayed or a
#     backtest as dishonest, the report says so — no burying it.
# ============================================================================
set -u
TEAM_DIR="$HOME/.hermes/strategy-lab"
PROFILES_DIR="$HOME/.hermes/profiles"
HERMES_BIN="${HERMES_BIN:-hermes}"
MODEL="${SL_MODEL:-}"
GLOBAL_SKILLS="$HOME/.hermes/skills"
DEFAULT_DATA="$HOME/backtest_timeseries.csv"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[strategy-lab]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

AGENTS=(cycle-locator strategy-ideator strategy-backtester strategy-skeptic strategy-reporter)

usage() {
  sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'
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

You are **$title** on an ephemeral trading strategy research team.
You complete exactly one pass per run, write your typed deliverable to disk as
valid JSON (exact keys per your prompt), and reply to chat in 2-3 lines max.

## Core principles (non-negotiable)
- **A backtest is not a prediction.** Historical returns get a haircut when
  extrapolated. You report historical facts and label estimates as estimates.
- **Markets mature and edges decay.** A strategy that worked in the first half
  of the data may be dead in the second half. You always check the RECENT
  window separately. "It worked in 2017" is a historical fact, not an edge.
- **Cycles matter.** BTC runs on ~4-year halving cycles (rainbow chart). A
  strategy must state which cycle phase it fits (accumulation/markup/mania/mark
  down) and be honest when it fits none.
- **No fabricated statistics.** Every number you report must trace to the
  actual price data or to a computed backtest output on disk. If you cannot
  verify a number, say so.
- **Skeptic has veto power.** If the Skeptic flags an edge as decayed or a
  backtest as dishonest, it must appear in the final report — never buried.
- **No hype, no FUD.** Data-driven observations, clear reasoning, honest limits.

## Deliverable discipline
Your prompt file tells you the exact JSON schema and path. Write the file with
your write_file tool. The file on disk is the deliverable. If you cannot produce
a valid deliverable, write an error object {"error": "...", "reason": "..."}.
EOF
  local s="$PROFILES_DIR/$profile/skills"
  [ -d "$s" ] && [ ! -L "$s" ] && rm -rf "$s"
  [ -L "$s" ] || ln -s "$GLOBAL_SKILLS" "$s"
}

title_for() {
  case "$1" in
    cycle-locator)     echo "Cycle-Locator" ;;
    strategy-ideator)  echo "Strategy-Ideator" ;;
    strategy-backtester) echo "Strategy-Backtester" ;;
    strategy-skeptic)  echo "Strategy-Skeptic" ;;
    strategy-reporter) echo "Strategy-Report-Writer" ;;
    *)                 echo "Strategy Team Agent" ;;
  esac
}

cmd_setup() {
  need python3
  log "Setting up ephemeral strategy lab..."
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

cmd_run() {
  need python3
  local DATA="$DEFAULT_DATA" BRIEF="long BTC, 2017-2025 daily, find the best honest strategy" SEED=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --data) shift; DATA="${1:-$DEFAULT_DATA}" ;;
      --brief) shift; BRIEF="${1:-}" ;;
      --seed) shift; SEED="${1:-}" ;;
      --model) shift; MODEL="${1:-}" ;;
      -h|--help) usage; exit 0 ;;
      *) warn "ignoring unknown arg: $1" ;;
    esac
    shift || true
  done
  [ -f "$DATA" ] || { fail "data file not found: $DATA"; exit 1; }

  local run_id ws
  run_id="sl-$(date +%Y%m%d_%H%M%S)"
  ws="$TEAM_DIR/workspace/$run_id"
  mkdir -p "$ws/artifacts"
  cp "$DATA" "$ws/price_data.csv"
  if [ -n "$SEED" ]; then
    [ -f "$SEED" ] || { fail "seed file not found: $SEED"; exit 1; }
    valid_json "$SEED" || { fail "seed candidates file is not valid JSON: $SEED"; exit 1; }
    cp "$SEED" "$ws/artifacts/candidates.json"
    ok "seed loaded $SEED — skipping ideation, backtesting seeded candidates"
  fi
  log "Strategy lab run $run_id"
  log "data: $(basename "$DATA") ($(wc -l < "$ws/price_data.csv") rows) | brief: $BRIEF"

  local attempt=0 pf

  # --- Stage 1: Cycle-Locator ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Cycle-Locator. Read $ws/price_data.csv (columns: date,price,regime,position,equity,drawdown).
Determine WHERE we are in the ~4-year BTC halving cycle (the "rainbow chart" perspective):
- Estimate cycle phase from the price path and dates: accumulation / markup (bull) / mania / mark-down (bear).
- Note cycle milestones (halvings roughly every 4 years; data spans 2017-2025 = about two cycles).
- Assess maturity: compare volatility, drawdown depth, and regime behavior in the FIRST half vs the
  SECOND half of the data. Does the market look more mature (lower vol, shallower cycles) recently?
Write with your write_file tool to:
  $ws/artifacts/cycle.json
Schema: {"cycle_phase": string, "cycle_confidence": string, "halving_milestones": [string],
         "first_half_character": string, "second_half_character": string,
         "maturity_observations": [string], "as_of": "2026"}
Also drop $ws/artifacts/cycle-notes.md (short).
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "cycle-locator" "Cycle-Locator-Estimator" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/cycle.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from cycle-locator — retry $attempt"
  done

  # --- Stage 2: Strategy-Ideator (skipped when --seed given) ---
  if [ -z "$SEED" ]; then
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Strategy-Ideator. Research brief: "$BRIEF"
Read $ws/artifacts/cycle.json and $ws/price_data.csv (first 5 rows for format).
Propose 4-6 candidate strategies. For each, be concrete and parameterized enough
that a backtester could code it directly (indicators, thresholds, position sizing,
regime linkage, exit rules). Prefer strategies that FIT the located cycle phase and
survive maturity (state which phase each fits; flag if a strategy is historically
dead in the recent window). Sources welcome (papers/known families) but each
candidate must be fully specified by its parameters — no black boxes.
Write with your write_file tool to:
  $ws/artifacts/candidates.json
Schema: {"strategies": [{"id": "S1", "name": string, "family": string, "cycle_phase_fit": string,
         "entry_rule": string, "exit_rule": string, "position_sizing": string, "params": {"k": number},
         "why_candidate": string, "known_risk": string}]}
Also drop $ws/artifacts/candidates-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "strategy-ideator" "Strategy-Ideator" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/candidates.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from strategy-ideator — retry $attempt"
  done
  fi

  # --- Stage 3: Backtester (runs REAL Python against the price data) ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Strategy-Backtester. You CODE and RUN the candidates — no hand-waving.
Read $ws/artifacts/candidates.json and $ws/price_data.csv.
Write ONE Python script at $ws/backtest.py that:
  1. Loads $ws/price_data.csv (date,price,regime,position,equity,drawdown) with pandas or csv.
  2. Implements EVERY candidate strategy from candidates.json as a function
     returning a position series (long/short/cash fraction, 0..1) from price history.
  3. Runs each with a fee/cost model (e.g., 0.1% per side) — costs matter, a
     strategy that only works with zero costs is dishonest.
  3b. ALWAYS include a BUY-AND-HOLD benchmark as the FIRST strategy (id "BH",
     name "Buy & Hold"): position = 1.0 long the entire series, same fee model.
     Required in every backtest so reports can answer "beats buy & hold?".
  4. Computes per strategy AND per half (first 50% vs second 50% of dates) AND
     per calendar year: total return %, CAGR, Sharpe (annualized, rf=0), max drawdown %,
     win rate, and days in market.
  5. Writes results to $ws/artifacts/backtests.json with exact key names:
     {"strategies": [{"id","name","all_time":{"total_return_pct","cagr_pct","sharpe",
       "max_drawdown_pct","win_rate_pct","days_in_market"},
       "first_half": {same keys}, "second_half": {same keys},
       "by_year": [{"year":YYYY,"total_return_pct":n,"max_drawdown_pct":n}]}]}
  6. Prints nothing to stdout except the final JSON row count.
Execute it with python3 $ws/backtest.py. If a strategy cannot be coded from the
candidate spec, skip it and note why in $ws/artifacts/backtests-notes.md.
The file on disk ($ws/artifacts/backtests.json) is the deliverable AND must
exist with valid JSON. Chat reply: 2-3 lines max.
EOF
    run_agent "strategy-backtester" "Strategy-Backtester" "$pf"; rm -f "$pf"
    if valid_json "$ws/artifacts/backtests.json"; then
      # verify the numbers exist independently — require parseable output file
      python3 -c "
import json,sys
d=json.load(open('$ws/artifacts/backtests.json'))
assert 'strategies' in d and len(d['strategies'])>0, 'no strategies'
print(f\"parsed OK: {len(d['strategies'])} strategies\")
" && break
    fi
    attempt=$((attempt+1)); warn "invalid backtests.json — retry $attempt"
  done

  # --- Stage 4: Skeptic (adversarial, has veto) ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    pf="$(mktemp)"
    cat > "$pf" <<EOF
You are the Strategy-Skeptic — the adversarial reviewer. Your job is to KILL bad
strategies, not flatter them. Read $ws/artifacts/backtests.json, $ws/artifacts/candidates.json,
$ws/artifacts/cycle.json, and $ws/backtest.py (the actual code).
Attack every strategy on:
  - BUY-AND-HOLD BENCHMARK (REQUIRED): compare each strategy's all-time AND
    second-half CAGR / max DD against the BH benchmark strategy in backtests.json.
    Explicitly state whether the strategy beats buy & hold net of costs. With no
    BH benchmark present, flag the run as incomplete rather than passing strategies.
  - LOOKAHEAD: does the code use future information (e.g., full-sample means/vols calculated
    before decisions)? A strategy using the full-sample mean in entry rules is lookahead-busted.
  - SURVIVORSHIP: were candidates cherry-picked to fit this data?
  - OVERFITTING: are parameters so tuned to this sample they can't generalize? Flag parameter sensitivity.
  - COSTS: did fees/tax of implementation plausibly eat the edge? Did the backtest include costs?
  - EDGE DECAY (CRITICAL): compare first_half vs second_half and by_year. If the edge died in the
    recent window, the strategy is DECAYED — say so plainly. Only edges that survive into the
    second half / recent years count as live.
  - CYCLE FIT: does the edge depend on one lucky regime? A strategy that only wins in a single
    bull leg and loses everywhere else is a bet, not a system.
For each strategy emit a verdict: LIVE / DECAYED / BUSTED / SPECULATIVE with reasons.
Write with your write_file tool to:
  $ws/artifacts/verdict.json
Schema: {"strategies": [{"id","name","verdict":"LIVE|DECAYED|BUSTED|SPECULATIVE",
         "lookahead_risk":bool,"costs_modeled":bool,"edge_decay_note":string,
         "cycle_dependency":string,"reasons":[string]}]}
Also drop $ws/artifacts/verdict-notes.md (short, human).
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
    run_agent "strategy-skeptic" "Strategy-Skeptic" "$pf"; rm -f "$pf"
    valid_json "$ws/artifacts/verdict.json" && break
    attempt=$((attempt+1)); warn "invalid JSON from strategy-skeptic — retry $attempt"
  done

  # --- Stage 5: Report-Writer ---
  attempt=0
  while [ "$attempt" -lt 3 ]; do
    pf="$(mktemp)"
    {
      echo "You are the Strategy-Report-Writer."
      echo "Read ALL of:"
      echo "  $ws/artifacts/cycle.json $ws/artifacts/candidates.json"
      echo "  $ws/artifacts/backtests.json $ws/artifacts/verdict.json"
      echo "Write the final honest report to $ws/REPORT.md with:"
      echo "  1. Cycle context (where we are in the 4-year cycle + maturity read)"
      echo "  2. Ranked strategies: verdict first (LIVE > SPECULATIVE > DECAYED > BUSTED),"
      echo "     with all-time AND recent-window numbers per strategy."
      echo "  2b. For EVERY strategy, include a one-line BUY-AND-HOLD comparison using the"
      echo "     BH benchmark from backtests.json: 'beats B&H: all-time yes/no, recent-window"
      echo "     yes/no; BH recent CAGR = X%'. Never omit this comparison."
      echo "  3. Explicitly: any strategy the Skeptic flagged as decayed MUST appear flagged."
      echo "  4. Honest label: 'historical backtest — not a prediction; live edge typically"
      echo "     a fraction of backtest (haircut ~0.65); costs modeled; walk-forward recommended'"
      echo "  5. Recommendation: which (if any) merits a paper-to-production pass or paper review."
      echo "Also write $ws/findings.json (valid JSON):"
      echo "{\"run_id\":\"$run_id\",\"as_of\":\"2026\",\"cycle_phase\":\"...\","
      echo " \"strategies\":[{\"id\",\"name\",\"verdict\",\"all_time_cagr_pct\",\"recent_cagr_pct\","
      echo "   \"sharpe\",\"max_drawdown_pct\",\"recommended\":bool}]}"
      echo "The files on disk are the deliverable. Chat reply: 3 lines max."
    } > "$pf"
    run_agent "strategy-reporter" "Strategy-Report-Writer" "$pf"; rm -f "$pf"
    valid_json "$ws/findings.json" && break
    attempt=$((attempt+1)); warn "invalid findings.json — retry $attempt"
  done

  [ -f "$ws/REPORT.md" ] && ok "DONE. Report: $ws/REPORT.md"
  [ -f "$ws/findings.json" ] && ok "Data:    $ws/findings.json"
  echo "Workspace: $ws"
}

cmd_status() {
  echo "profiles : $(for p in "${AGENTS[@]}"; do [ -d "$PROFILES_DIR/$p" ] && echo -n "$p "; done)"
  echo "workspace: $TEAM_DIR/workspace"
  echo "last runs:"
  ls -1dt "$TEAM_DIR"/workspace/sl-* 2>/dev/null | head -3
}

case "${1:-}" in
  setup) cmd_setup ;;
  run) shift; cmd_run "$@" ;;
  status) cmd_status ;;
  *) usage ;;
esac