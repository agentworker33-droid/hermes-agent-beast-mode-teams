#!/bin/bash
# ============================================================================
# research-swarm.sh — Parallel Research Swarm (N lanes → 1 synthesizer)
# ============================================================================
# The "multiple independent researchers fan into one synthesizer" pattern,
# implemented with Hermes' built-in agent sessions — NO new profiles needed.
#
# How it works:
#   1. Each lane = one `hermes chat -q "<narrow prompt>"` process running with
#      its own isolated context and its own output file. Isolation is
#      structural: no lane sees another lane's output until the synthesizer
#      reads them all. This prevents herding (see rule #2).
#      Lanes run with a CONCURRENCY CAP (RS_MAX_PAR / --max-par, default 2):
#      each lane is a full agent process, so one-per-lane at once can OOM the
#      host. See MAX_PAR below.
#   2. When all lanes finish, ONE synthesizer call reads every lane summary
#      and writes the final report (rule #3: summaries, not raw dumps).
#   3. Optional devil's advocate stage attacks the consensus before you
#      accept it (rule #5 — cheapest quality boost per token).
#
# Presets (edit the arrays below to change lanes):
#   --lanes market      BTC / ETH / macro / on-chain / options
#   --lanes competitors AutomatedAgents verticals (default)
#   --lanes jobs        AI-implementation job-hunt lanes
#   --lanes ideas       AI-agent business ideas -> buildable with teams we have
#   --lanes osint       one USERNAME per line; each lane = sherlock scan + public-profile dig
#   --lanes custom      reads lanes from $LANES_FILE (one lane per line)
#
# Usage:
#   ./research-swarm.sh setup                       # create workspace (idempotent)
#   ./research-swarm.sh run --lanes competitors [--devils-advocate] [--limit N]
#   ./research-swarm.sh lanes                       # show lane definitions
#   ./research-swarm.sh cron                        # print a crontab line
#
# Cron: the script is cron-safe (no interactivity with --auto):
#   0 7 * * 1 ~/research-swarm.sh run --lanes competitors --auto >> ~/.hermes/research-swarm/cron.log 2>&1
#
# Env overrides:
#   RS_MODEL="provider/model"    pin model for lane + synth calls
#   RS_LANES_FILE=path           custom lanes file (--lanes custom)
#   RS_WORKSPACE=dir             override workspace root
# ============================================================================

set -u

HERMES_BIN="${HERMES_BIN:-hermes}"
WORKSPACE="${RS_WORKSPACE:-${HOME}/.hermes/research-swarm}"
LANES_FILE="${RS_LANES_FILE:-$WORKSPACE/custom-lanes.txt}"
OSINT_LANES_FILE="${RS_OSINT_LANES_FILE:-$WORKSPACE/osint-lanes.txt}"
MODEL="${RS_MODEL:-}"
# Concurrency cap. Every lane is its own `hermes chat -q` process (~200-500 MB
# RSS); launching all 7 at once on a 12 GB box with no swap has already been
# OOM-killed in production (hermes-worker-cron-5486a4428500, 2026-09-10 08:02).
# Keep this low unless the host has real headroom.
MAX_PAR="${RS_MAX_PAR:-2}"
DEVILS=0
AUTO=0
LIMIT=""
QUESTION=""
PRESET=""

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[research-swarm]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

# --- Lane definitions (edit here to change the swarms) ----------------------
LANES_MARKET=(
    "BTC spot: price structure, momentum, funding, key levels"
    "ETH: price structure, L2 activity, staking, key levels"
    "Macro: rates, dollar, liquidity, risk appetite"
    "On-chain: exchange flows, whale moves, stablecoin supply"
    "Options/derivatives: skew, term structure, positioning"
)
LANES_COMPETITORS=(
    "Real-estate AI agent teams: competitors, pricing, positioning"
    "Crypto trading AI agent teams: competitors, pricing, positioning"
    "Field-services (HVAC/plumbing/electrician) AI agents: competitors, pricing"
    "Insurance-claims AI agents: competitors, pricing"
    "Legal contract-review AI agents: competitors, pricing"
    "Property-management AI agents: competitors, pricing"
    "Ad-agency/marketing AI agents: competitors, pricing"
)
LANES_JOBS=(
    "AI implementation roles — Indianapolis (non-tech, enablement)"
    "AI implementation roles — remote US (non-tech, enablement)"
    "AI enablement/change-management roles — remote"
    "Property-tech AI roles (Indy + remote)"
    "Fintech/quant AI-implementation roles (Indy + remote)"
    "Healthcare AI enablement roles (Indy + remote)"
    "Manufacturing AI enablement roles (Indy + remote)"
    "Education/training AI enablement roles (Indy + remote)"
    "Logistics/supply-chain AI enablement roles (Indy + remote)"
)
LANES_IDEAS=(
    "Property management — pain points + new AI agent products for property managers/landlords (maps to onboard-property-management.sh)"
    "Real estate — pain points + new AI agent products for agents/brokers (maps to onboard-real-estate.sh)"
    "Trades field service — pain points + new AI agent products for HVAC/plumbing/electrical contractors (maps to electrician/field-service teams)"
    "Content marketing — pain points + new AI agent products for SMB content teams (maps to the 7-vertical content team)"
    "Sales & prospect development — pain points + new AI agent products for SMB sales (maps to prospect-team.sh/sales team)"
    "Customer support — pain points + new AI agent products for SMB support (maps to support team)"
    "Legal & contracts — pain points + new AI agent products for SMB contract workflows (maps to contract-review burst team)"
)
SITES_IDEAS=(
    "Hacker News (news.ycombinator.com — Show/Ask/New, AI & startup threads)"
    "Product Hunt (producthunt.com — AI and automation launches)"
    "Reddit — r/artificial, r/Entrepreneur, r/SaaS, r/smallbusiness"
    "Indie Hackers (indiehackers.com — interviews and product teardowns)"
    "GitHub trending — AI/agent/LLM repos (github.com/trending)"
    "X/Twitter — AI agent builders Dalton follows (via xurl)"
    "Newsletters — The Batch, Ben's Bites, TLDR AI"
    "Vertical-specific communities & industry news for the lane's niche"
)

usage() {
    cat <<'USAGEEOF'
Usage:
  ./research-swarm.sh setup
      Create the workspace + custom lanes file (idempotent).

  ./research-swarm.sh run --lanes <market|competitors|jobs|ideas|osint|custom> [--devils-advocate] [--limit N] [--max-par N] [--auto]
      --lanes presets above. --limit N caps lanes (useful for smoke tests).
      --max-par N caps how many lane agents run AT ONCE (default 2 — each is a
      separate process; raising this can OOM the host). --auto skips any
      interactive pause.
      Question: pass as positional text, or it will prompt.

  ./research-swarm.sh lanes
      Show the lane definitions for each preset.

  ./research-swarm.sh cron
      Print a crontab line to schedule the swarm.

  ./research-swarm.sh osint <username>
      Quick OSINT check: sherlock scans ONE username across ~400 platforms and
      saves found profiles to $WORKSPACE/osint/<username>.md

Env overrides:
  RS_MODEL="provider/model"    pin model for lane + synth calls
  RS_MAX_PAR=N                 max lane agents running at once (default 2)
  RS_LANES_FILE=path           custom lanes file (--lanes custom)
  RS_WORKSPACE=dir             override workspace root
USAGEEOF
}

need() {
    command -v "$HERMES_BIN" >/dev/null 2>&1 || { fail "hermes CLI not found."; exit 1; }
}

# --- Lane lookup -------------------------------------------------------------
lanes_for_preset() {
    case "$1" in
        market)      printf '%s\n' "${LANES_MARKET[@]}" ;;
        competitors) printf '%s\n' "${LANES_COMPETITORS[@]}" ;;
        jobs)        printf '%s\n' "${LANES_JOBS[@]}" ;;
        ideas)       printf '%s\n' "${LANES_IDEAS[@]}" ;;
        custom) [ -f "$LANES_FILE" ] && grep -vE '^\s*#|^\s*$' "$LANES_FILE" || { fail "no custom lanes file at $LANES_FILE (run setup first)"; exit 1; } ;;
        osint) [ -f "$OSINT_LANES_FILE" ] && grep -vE '^\s*#|^\s*$' "$OSINT_LANES_FILE" || { fail "no osint lanes file at $OSINT_LANES_FILE (run setup first)"; exit 1; } ;;
        *) fail "unknown preset: $1"; usage; exit 1 ;;
    esac
}

slug() { echo "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9 ' '-' | tr -s '-' | sed 's/^-\+//;s/-\+$//' | cut -c1-40 | sed 's/-\+$//;s/ *$//'; }

# --- Commands ---------------------------------------------------------------
cmd_setup() {
    need
    mkdir -p "$WORKSPACE/lanes" "$WORKSPACE/reports"
    if [ ! -f "$LANES_FILE" ]; then
        cat > "$LANES_FILE" <<'EOF'
# Custom research lanes — one lane per line, non-overlapping.
# Example:
# Competitor A: product, pricing, positioning, weaknesses
# Competitor B: product, pricing, positioning, weaknesses
EOF
        ok "created custom lanes file: $LANES_FILE"
    fi
    if [ ! -f "$OSINT_LANES_FILE" ]; then
        cat > "$OSINT_LANES_FILE" <<'EOF'
# OSINT swarm - one USERNAME per line. Each lane = sherlock scan (~400 platforms)
# then a dig into what is publicly visible on the hit sites.
# Example:
# someusername
# anotherhandle
EOF
        ok "created osint lanes file: $OSINT_LANES_FILE"
    fi
    if [ ! -f "$WORKSPACE/ideas-sites.txt" ]; then
        {
            echo "# Idea-scout source list — edit freely. One source per line."
            echo "# Used by: ./research-swarm.sh run --lanes ideas"
            printf '# %s\n' "${SITES_IDEAS[@]}"
        } > "$WORKSPACE/ideas-sites.txt"
        ok "created ideas source list: $WORKSPACE/ideas-sites.txt (edit anytime)"
    fi
    ok "workspace ready: $WORKSPACE"
    echo "  Run: ./research-swarm.sh run --lanes competitors"
}

cmd_lanes() {
    for p in market competitors jobs ideas osint; do
        echo -e "${BLUE}== $p ==${NC}"
        i=0
        while IFS= read -r lane; do
            [ -n "$lane" ] && echo "  $((i+=1)). $lane"
        done < <(lanes_for_preset "$p")
        echo ""
    done
    echo "custom: see $LANES_FILE"
}

cmd_cron() {
    cat <<EOF
Add this to your crontab (crontab -e) to run the IDEAS swarm every Monday 7am
(new AI-agent business ideas for AutomatedAgents, screened for what we can
build with the teams/scripts we already have):

0 7 * * 1 $PWD/research-swarm.sh run --lanes ideas --auto >> $WORKSPACE/cron.log 2>&1

Swap --lanes ideas for --lanes competitors to run competitor research instead.

Lane output goes to $WORKSPACE/reports/ — each run gets its own folder.
EOF
}

# --- Lane agent --------------------------------------------------------------
run_lane() {
    local lane="$1" outfile="$2" idx="$3" total="$4"
    local extra=() sherlock_seed=""
    [ -n "$MODEL" ] && extra+=( -m "$MODEL" )
    if [ "$PRESET" = "osint" ] && command -v sherlock >/dev/null 2>&1; then
        sherlock_seed=$(sherlock "$lane" --print-found --no-color --timeout 15 2>/dev/null | grep -E '^\[\+\]' || true)
        [ -n "$sherlock_seed" ] && sherlock_seed="SHERLOCK SCAN of \"$lane\" across ~400 platforms (where this handle exists):
${sherlock_seed}

Treat this as ground truth for WHERE the handle lives. Visit the URLs, then
research what is publicly visible on each platform.
"
    fi
    {
        echo "You are one independent research specialist in a swarm of $total lanes."
        [ -n "$sherlock_seed" ] && printf '%s\n' "$sherlock_seed"
        echo ""
        echo "YOUR LANE (cover ONLY this — do not wander into other lanes):"
        echo "$lane"
        echo ""
        echo "RESEARCH QUESTION: $QUESTION"
        echo ""
        if [ "$PRESET" = "ideas" ]; then
            echo "SOURCES TO SCAN (cover at least 3, plus vertical-specific;"
            echo "for idea discovery broad beats narrow):"
            if [ -f "$WORKSPACE/ideas-sites.txt" ]; then
                grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$WORKSPACE/ideas-sites.txt" | sed 's/^/  - /'
            else
                printf '  - %s\n' "${SITES_IDEAS[@]}"
            fi
            echo ""
            echo "VERIFICATION GATE: every idea candidate MUST point at a real"
            echo "source (URL or verified tool output) for demand/competition."
            echo "If you cannot verify, say so and mark confidence low — never"
            echo "invent evidence."
            echo ""
        fi
        echo "Use web search / web extract to gather evidence. Write your findings"
        echo "to this file with your write_file tool (plain markdown, max 500 words):"
        echo "$outfile"
        echo ""
        echo "Format:"
        echo "## Lane: <your lane>"
        echo "- Key facts (bullets, cite URLs inline)"
        echo "- Confidence: high|med|low and why"
        echo "- Open questions"
        echo ""
        echo "You have NOT seen the other lanes' findings and must not try to cover"
        echo "them — independence is the point of this swarm."
    } | "$HERMES_BIN" chat -q "$(cat)" -Q "${extra[@]}" >/dev/null 2>"${outfile%.md}.err"
}

cmd_run() {
    need
    # parse args
    while [ $# -gt 0 ]; do
        case "$1" in
            --lanes) shift; PRESET="${1:-competitors}" ;;
            --devils-advocate) DEVILS=1 ;;
            --auto) AUTO=1 ;;
            --limit) shift; LIMIT="${1:-}" ;;
            --max-par) shift; MAX_PAR="${1:-2}" ;;
            -h|--help) usage; exit 0 ;;
            *) [ -z "$QUESTION" ] && QUESTION="$1" || QUESTION="$QUESTION $1" ;;
        esac
        shift || true
    done
    [ -z "$PRESET" ] && PRESET="competitors"

    if [ -z "$QUESTION" ]; then
        if [ "$AUTO" = "1" ]; then
            case "$PRESET" in
                market) QUESTION="What is the current market picture and what matters for a trend-following strategy?" ;;
                competitors) QUESTION="Who are the strongest competitors in each vertical and how should AutomatedAgents position against them?" ;;
                jobs) QUESTION="What AI-implementation/enablement roles are open and what do they require?" ;;
                ideas) QUESTION="What new AI-agent business ideas should AutomatedAgents build next — products we can ship with the agent teams/scripts we already have (no new agents where possible), with real evidence and a hard verification gate?" ;;
                osint) QUESTION="Build an OSINT dossier for this username: where the handle exists, what is publicly visible on each platform, and overall public surface area." ;;
                *) QUESTION="Research this subject across the lanes and synthesize." ;;
            esac
        else
            read -r -p "Research question for the swarm: " QUESTION
        fi
    fi

    local run_id ws outdir
    run_id="swarm-$(date +%Y%m%d_%H%M%S)"
    outdir="$WORKSPACE/reports/$run_id"
    mkdir -p "$outdir/lanes" "$outdir/artifacts"
    log "swarm $run_id — preset: $PRESET — question: $(echo "$QUESTION" | head -c 80)"

    # gather lanes (respect --limit)
    local lanes=()
    while IFS= read -r lane; do
        [ -n "$lane" ] && lanes+=("$lane")
    done < <(lanes_for_preset "$PRESET")
    if [ -n "$LIMIT" ]; then
        lanes=("${lanes[@]:0:$LIMIT}")
    fi
    local total="${#lanes[@]}"
    [ "$total" -eq 0 ] && { fail "no lanes selected"; exit 1; }
    case "$MAX_PAR" in ''|*[!0-9]*) MAX_PAR=2 ;; esac
    [ "$MAX_PAR" -lt 1 ] && MAX_PAR=1
    ok "spawning $total lane agent(s), max $MAX_PAR at a time..."

    # Launch lanes with a concurrency cap. Waiting on the OLDEST pid keeps the
    # exit-status accounting below intact (unlike `wait -n`, which reaps a job
    # we could then no longer `wait` for by pid).
    local pids=() idx=1 fails=0
    for lane in "${lanes[@]}"; do
        local outf="$outdir/lanes/$(printf '%02d' "$idx")-$(slug "$lane").md"
        echo "## Lane $idx/$total" > "$outf"
        log "  lane $idx/$total: $(echo "$lane" | head -c 70)"
        run_lane "$lane" "$outf" "$idx" "$total" &
        pids+=("$!")
        idx=$((idx+1))
        while [ "${#pids[@]}" -ge "$MAX_PAR" ]; do
            if wait "${pids[0]}"; then : ; else fails=$((fails+1)); fi
            pids=("${pids[@]:1}")
        done
    done

    # drain whatever is still running
    for pid in "${pids[@]}"; do
        if wait "$pid"; then : ; else fails=$((fails+1)); fi
    done
    [ "$fails" -gt 0 ] && warn "$fails lane(s) exited nonzero — check files in $outdir/lanes/"

    # Count lanes that produced REAL content. The script pre-writes a
    # "## Lane N/M" header (~13 bytes) into every file, so a non-empty file is
    # NOT proof of work — size must clear the header.
    local written=0 empty=0
    for f in "$outdir"/lanes/*.md; do
        if [ -s "$f" ] && [ "$(wc -c < "$f")" -gt 200 ]; then
            written=$((written+1))
        else
            empty=$((empty+1))
        fi
    done
    ok "$written/$total lane files have content ($empty empty)"

    if [ "$written" -eq 0 ]; then
        fail "no lane produced findings — skipping synthesizer (nothing to synthesize)"
        echo "  Likely cause: host OOM-killed the workers, or the model returned"
        echo "  nothing. Check lane files in $outdir/lanes/ and try a lower"
        echo "  --max-par, or fewer lanes via --limit."
        exit 1
    fi
    [ "$empty" -gt 0 ] && warn "$empty lane(s) came back empty — report will cover $written"

    # --- synthesizer ---
    local sf="$outdir/artifacts/FINAL-REPORT.md"
    {
        echo "You are the SYNTHESIZER for a research swarm. Read every lane file"
        echo "below and write the final report to:"
        echo "$sf"
        echo ""
        if [ "$PRESET" = "ideas" ]; then
            echo "THIS IS AN IDEA-SCOUT SWARM. Report structure (markdown):"
            echo "## Executive Summary (best 3-5 ideas, answer first)"
            echo "## Idea Cards — one section per candidate, each with:"
            echo "   - Name + one-line pitch"
            echo "   - Customer and the job it does"
            echo "   - Build: maps 1:1 to an existing AutomatedAgents team/script"
            echo "     (name it), or what new template it would need"
            echo "   - Evidence: real sources with URLs; confidence high|med|low"
            echo "   - Pricing shape and why they would pay"
            echo "   - Red flags / why it could fail"
            echo "   - War-room question, verbatim:"
            echo "     ./war-room.sh run \"Should we build <idea>?\""
            echo "## Lane Summaries (one short section per lane)"
            echo "## Cross-Lane Insights (connections the individual lanes couldn't see)"
            echo "## Conflicts & Uncertainties (where lanes disagree, and why)"
            echo "## Recommended Next Steps (ranked)"
            echo ""
            echo "VERIFICATION GATE: drop any candidate with no real source, or"
            echo "label it UNVERIFIED. Honesty over volume — 3 verified ideas beat"
            echo "10 invented ones."
            echo ""
        else
            echo "Report structure (markdown):"
            echo "## Executive Summary (3-5 bullets, the answer first)"
            echo "## Lane Summaries (one short section per lane)"
            echo "## Cross-Lane Insights (connections the individual lanes couldn't see)"
            echo "## Conflicts & Uncertainties (where lanes disagree, and why)"
            echo "## Recommended Next Steps"
            echo ""
        fi
        echo "Read the SUMMARIES — do not re-do the research. Cite lane filenames."
        echo ""
        echo "--- LANE FILES ---"
        for f in "$outdir"/lanes/*.md; do
            [ -s "$f" ] || continue
            [ "$(wc -c < "$f")" -gt 200 ] || continue
            echo "### $(basename "$f")"
            cat "$f"
            echo ""
        done
    } | "$HERMES_BIN" chat -q "$(cat)" -Q ${MODEL:+-m "$MODEL"} >/dev/null 2>&1
    if [ -s "$sf" ]; then
        ok "final report: $sf"
    else
        fail "synthesizer produced no report"
        exit 1
    fi

    # --- devil's advocate (optional) ---
    if [ "$DEVILS" = "1" ]; then
        local da="$outdir/artifacts/DEVILS-ADVOCATE.md"
        {
            echo "You are the DEVIL'S ADVOCATE. Attack the consensus in this"
            echo "research report. Find: weakest claims, missing evidence,"
            echo "confirmation bias, blind spots, alternative explanations."
            echo "Then state what you would CHANGE about the report's conclusions."
            echo "Write your challenge to:"
            echo "$da"
            echo ""
            echo "--- REPORT ---"
            cat "$sf" 2>/dev/null || echo "(no report)"
        } | "$HERMES_BIN" chat -q "$(cat)" -Q ${MODEL:+-m "$MODEL"} >/dev/null 2>&1
        [ -s "$da" ] && ok "devil's advocate: $da"
    fi

    echo ""
    echo -e "${GREEN}════════════ SWARM DONE — $run_id ════════════${NC}"
    echo "  Lanes:   $outdir/lanes/"
    echo "  Report:  $sf"
    [ "$DEVILS" = "1" ] && echo "  Devil:   $outdir/artifacts/DEVILS-ADVOCATE.md"
    echo "  Question: $QUESTION"
}

cmd_osint() {
    need
    command -v sherlock >/dev/null 2>&1 || { fail "sherlock CLI not found - run: uv tool install sherlock-project"; exit 1; }
    local uname="${1:-}"
    [ -z "$uname" ] && { fail "usage: ./research-swarm.sh osint <username>"; exit 1; }
    mkdir -p "$WORKSPACE/osint"
    local out="$WORKSPACE/osint/$uname.md"
    log "scanning '$uname' across ~400 platforms (takes ~1 min)..."
    local found
    found=$(sherlock "$uname" --print-found --no-color --timeout 15 2>/dev/null | grep -E '^\[\+\]' || true)
    {
        echo "# Sherlock OSINT - $uname"
        echo ""
        if [ -n "$found" ]; then echo "$found"; else echo "No public profiles found."; fi
        echo ""
        echo "_Scanned $(date -Is)_"
    } > "$out"
    if [ -n "$found" ]; then
        ok "found profiles for '$uname':"
        echo "$found"
    else
        warn "no profiles found for '$uname' - that is a legit 'available' signal"
    fi
    ok "saved: $out"
}

case "${1:-}" in
    setup) cmd_setup ;;
    osint) shift; cmd_osint "$@" ;;
    run)   shift; cmd_run "$@" ;;
    lanes) cmd_lanes ;;
    cron)  cmd_cron ;;
    -h|--help|help) usage ;;
    *) usage; exit 1 ;;
esac
