#!/bin/bash
# ============================================================================
# content-engine.sh — AI Content Engine (ephemeral agent team, zero RAM cost)
# ============================================================================
# A broadcast-based content engine: ONE voice → N distribution lanes.
# Implemented with Hermes' built-in one-shot `hermes chat -q` sessions —
# NO persistent profiles, NO gateways, NO extra RAM. Each agent spins up,
# does its job, and dies. Same pattern as research-swarm.sh, but built
# for the content pipeline: strategist → writers → critic → distributor.
#
# Pipeline (each stage = ephemeral agent calls):
#   1. STRATEGIST  — one call. Reads brand voice + last analytics + calendar,
#                    writes the weekly editorial plan (topics per channel).
#   2. WRITERS     — N calls in PARALLEL (one per topic). Each writes a draft.
#   3. CRITIC      — N calls in PARALLEL. Reviews each draft against brand +
#                    quality bar; issues REVISE with notes or APPROVE.
#                    Revisions are BOUNDED (default max 2) to stop cost loops.
#   4. DISTRIBUTOR — N calls (one per channel). Adapts an approved draft to
#                    the channel (X thread, LinkedIn post, blog post).
#                    Default: DRAFT ONLY. You approve before anything publishes.
#   5. ANALYTICS   — one call. Pulls performance signals (GSC/LinkedIn/X files)
#                    and writes a feedback brief for next week's strategist.
#
# Hard rules baked in:
#   - NO auto-publish unless --approve is passed explicitly (Dalton reviews
#     marketing assets before they go live).
#   - Critic revisions capped (--max-rev) — no infinite cost loops.
#   - Never posts the competitor domain (guardrail, mirrors daily-x-video-post).
#
# Usage:
#   ./content-engine.sh setup                               # create workspace (idempotent)
#   ./content-engine.sh plan [--auto]                       # strategist → weekly plan
#   ./content-engine.sh write [--topic "X"] [--limit N] [--auto]
#   ./content-engine.sh review [--max-rev 2] [--auto]
#   ./content-engine.sh distribute [--channel x|linkedin|blog|all] [--approve]
#   ./content-engine.sh analytics
#   ./content-engine.sh run [--approve] [--auto]            # full pipeline
#   ./content-engine.sh status
#   ./content-engine.sh cron                                # print crontab lines
#
# Env overrides:
#   CE_MODEL="provider/model"    pin model for all agent calls
#   CE_WORKSPACE=dir             override workspace root
#   CE_HERMES=/path/to/hermes    override hermes binary
# ============================================================================

set -u

HERMES_BIN="${CE_HERMES:-${HERMES_BIN:-hermes}}"
WORKSPACE="${CE_WORKSPACE:-${HOME}/.hermes/content-engine}"
MODEL="${CE_MODEL:-meituan/longcat-2.5:free}"
AUTO=0
APPROVE=0
MAX_REV=2
LIMIT=""
TOPIC=""
CHANNELS="all"
QUESTION=""

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[content-engine]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

BRAND="$WORKSPACE/brand-voice.md"
CALENDAR="$WORKSPACE/calendar.md"
PLAN_DIR="$WORKSPACE/plan"
DRAFT_DIR="$WORKSPACE/drafts"
REV_DIR="$WORKSPACE/reviewed"
DIST_DIR="$WORKSPACE/dist"
AN_DIR="$WORKSPACE/analytics"
LOG_DIR="$WORKSPACE/logs"

need() {
    command -v "$HERMES_BIN" >/dev/null 2>&1 || { fail "hermes CLI not found at $HERMES_BIN"; exit 1; }
}

slug() { echo "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9 ' '-' | tr -s '-' | sed 's/^-*//;s/-*$//' | cut -c1-50; }

usage() {
    cat <<'EOF'
Usage:
  ./content-engine.sh setup
      Create workspace + brand voice + calendar (idempotent).

  ./content-engine.sh plan [--auto]
      Strategist call → weekly editorial plan (topics per channel).

  ./content-engine.sh write [--topic "T"] [--limit N] [--auto]
      Writer lanes in parallel → drafts in $WORKSPACE/drafts/.

  ./content-engine.sh review [--max-rev 2] [--auto]
      Critic pass → reviewed drafts. Bounded revisions.

  ./content-engine.sh distribute [--channel x|linkedin|blog|all] [--approve]
      Channel-adapt approved drafts. --approve = actually publish X posts.

  ./content-engine.sh analytics
      Pull performance files → feedback brief for next strategist.

  ./content-engine.sh run [--approve] [--auto]
      Full pipeline: plan → write → review → distribute.

  ./content-engine.sh status
  ./content-engine.sh cron
EOF
}

# --- setup ---------------------------------------------------------------
cmd_setup() {
    need
    mkdir -p "$PLAN_DIR" "$DRAFT_DIR" "$REV_DIR" "$DIST_DIR" "$AN_DIR" "$LOG_DIR"
    if [ ! -f "$BRAND" ]; then
        cat > "$BRAND" <<'EOF'
# Brand Voice — AutomatedAgents
- We sell AI virtual teams for non-tech businesses (real estate, trades, healthcare, e-commerce).
- Plain English, no hype, no AI jargon. Prove it, don't promise it.
- Honest about limits. No fake success stories, no exaggerated numbers.
- Voice: direct, practical, a little dry. Like a smart colleague, not a cheerleader.
- Always end with a concrete next step (visit automatedagents.co, book a call).
- NEVER claim verified performance for the trading team unless backtested (paper/verified only).
- NEVER post the competitor domain (automatedagents.com).
EOF
        ok "created $BRAND"
    fi
    if [ ! -f "$CALENDAR" ]; then
        cat > "$CALENDAR" <<'EOF'
# Editorial Calendar (append rows as you go)
# Format: | YYYY-MM-DD | Channel | Topic | Status (plan/write/review/approved/posted) |
EOF
        ok "created $CALENDAR"
    fi
    ok "workspace ready: $WORKSPACE"
    echo "  Next: ./content-engine.sh plan --auto"
}

# --- plan (strategist) ----------------------------------------------------
cmd_plan() {
    need
    local out="$PLAN_DIR/$(date +%Y-W%U).md"
    local brand_cal anal=""
    brand_cal="$(cat "$BRAND" 2>/dev/null)"
    if [ -f "$AN_DIR/latest.md" ]; then
        anal="--- LAST WEEK ANALYTICS ---
$(cat "$AN_DIR/latest.md")"
    fi
    {
        echo "You are the STRATEGIST for AutomatedAgents' content engine."
        echo "Your job: write this week's editorial plan."
        echo ""
        echo "--- BRAND VOICE (follow strictly) ---"
        echo "$brand_cal"
        echo ""
        echo "--- EDITORIAL CALENDAR (so far) ---"
        cat "$CALENDAR" 2>/dev/null || echo "(empty)"
        echo ""
        echo "$anal"
        echo ""
        echo "Write a 1-week plan with 5 topics (max). For each topic: title, target"
        echo "channel (x / linkedin / blog), one-line angle, who it's for, CTA."
        echo "Prioritize topics that map to our ICP: real estate, HVAC/plumbing,"
        echo "insurance claims, property management, legal, ad agencies, e-commerce."
        echo "Mix: 2 evergreen/SEO listicle ideas + 2 proof/practical + 1 opinion."
        echo "Include the reason each topic matters THIS week (timeliness)."
        echo "Save to: $out"
    } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1
    if [ -s "$out" ]; then
        ok "plan written: $out"
        return 0
    fi
    fail "plan not written: $out"
    return 1
}

# --- writers --------------------------------------------------------------
extract_topics() {
    # Pull topic lines from the latest plan: lines that look like "- Topic:" or "## Topic"
    local plan
    plan="$(ls -1t "$PLAN_DIR"/*.md 2>/dev/null | head -1)"
    [ -z "$plan" ] && return 0
    grep -E '^\s*[-*#]+\s*(Topic|Title)\s*:' "$plan" | sed -E 's/^\s*[-*#]+\s*(Topic|Title)\s*:\s*//' | sed 's/^"//;s/"$//'
}

run_writer() {
    local topic="$1" outfile="$2" planfile="$3"
    {
        echo "You are a WRITER for AutomatedAgents' content engine."
        echo "Write ONE high-quality content draft for this topic."
        echo ""
        echo "TOPIC: $topic"
        echo ""
        echo "--- BRAND VOICE (follow strictly) ---"
        cat "$BRAND" 2>/dev/null
        echo ""
        echo "--- THIS WEEK'S PLAN (context) ---"
        cat "$planfile" 2>/dev/null
        echo ""
        echo "Requirements:"
        echo "- 300-600 words (blog) or thread outline (x) depending on channel."
        echo "- Plain English. No hype. Specific > vague. No fake stats."
        echo "- Fact-check: if you state a number, it must be verifiable."
        echo "- End with a concrete CTA to automatedagents.co."
        echo "Write the draft to this file with your write_file tool:"
        echo "$outfile"
        echo "Format: ## <title> / ## Channel / ## Draft / ## CTA"
    } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1
}

cmd_write() {
    need
    local planfile
    planfile="$(ls -1t "$PLAN_DIR"/*.md 2>/dev/null | head -1)"
    if [ -z "$planfile" ]; then
        warn "no plan found — run: ./content-engine.sh plan"
        [ "$AUTO" = "1" ] && return 1
        read -r -p "Generate a plan first? [Y/n]: " ans
        [ "${ans:-Y}" != "Y" ] && [ "${ans:-Y}" != "y" ] && return 1
        cmd_plan || return 1
        planfile="$(ls -1t "$PLAN_DIR"/*.md 2>/dev/null | head -1)"
    fi

    local topics=()
    if [ -n "$TOPIC" ]; then
        topics=("$TOPIC")
    else
        while IFS= read -r t; do [ -n "$t" ] && topics+=("$t"); done < <(extract_topics)
    fi
    if [ "${#topics[@]}" -eq 0 ]; then
        warn "no topics extracted from $planfile — pass --topic \"...\""
        return 1
    fi
    if [ -n "$LIMIT" ]; then
        topics=("${topics[@]:0:$LIMIT}")
    fi

    local total="${#topics[@]}" idx=1 pids=() 
    ok "spawning $total writer(s) in parallel..."
    for t in "${topics[@]}"; do
        local outf="$DRAFT_DIR/$(date +%Y%m%d)-$(printf '%02d' "$idx")-$(slug "$t").md"
        echo "## Draft $idx/$total — $t" > "$outf"
        log "  writer $idx/$total: $(echo "$t" | head -c 70)"
        run_writer "$t" "$outf" "$planfile" &
        pids+=("$!")
        idx=$((idx+1))
    done
    local i=0 fails=0
    for pid in "${pids[@]}"; do
        wait "$pid" || fails=$((fails+1))
        i=$((i+1))
    done
    [ "$fails" -gt 0 ] && warn "$fails writer(s) exited nonzero"
    local written=0
    for f in "$DRAFT_DIR"/*.md; do [ -s "$f" ] && written=$((written+1)); done
    ok "$written/$total drafts have content"
}

# --- critic ---------------------------------------------------------------
# A clean approve is an unqualified "VERDICT: APPROVE". A qualified approve
# ("APPROVE — but fix X before posting") is NOT clean: the old grep treated it
# as approved and silently shipped the draft with the critic's required edits
# never applied. Qualified approvals now fall through to the revision loop.
is_clean_approve() {
    local v
    v="$(grep -i -m1 'VERDICT:' "$1" 2>/dev/null \
         | tr '[:lower:]' '[:upper:]' \
         | sed -E 's/[^A-Z: ]//g; s/[[:space:]]+/ /g; s/^ //; s/ $//')"
    [ "$v" = "VERDICT: APPROVE" ]
}

# Guard: never let a critic review document land in a publishable slot.
is_review_doc() {
    head -3 "$1" 2>/dev/null | grep -qiE 'critic.? review|critic.?s review' && return 0
    return 1
}

# A file is an approved-content candidate only if it is the base slot (not a
# .critic-rN / .draft-rN intermediate) and is not itself a review document.
is_approved_slot() {
    case "$(basename "$1")" in
        *.critic-r*.md|*.draft-r*.md) return 1 ;;
    esac
    is_review_doc "$1" && return 1
    grep -q "APPROVED" "$1" 2>/dev/null
}

run_critic() {
    local draft="$1" outfile="$2" maxrev="$3"
    local rev=1 latest="$draft"
    while [ "$rev" -le "$maxrev" ]; do
        # NOTE: critic verdicts and revised drafts MUST use different suffixes.
        # They previously shared "$outfile.rev$N.md", so at rev 2 the critic's
        # review overwrote the rewritten draft — and the approve path then
        # copied a review document into the publishable slot.
        local verdict="$outfile.critic-r$rev.md"
        {
            echo "You are the CRITIC for AutomatedAgents' content engine."
            echo "Review this draft as a demanding editor. Be specific."
            echo ""
            echo "--- BRAND VOICE (check against it) ---"
            cat "$BRAND" 2>/dev/null
            echo ""
            echo "--- DRAFT ---"
            cat "$latest" 2>/dev/null
            echo ""
            echo "Check for: hype/fake claims, AI slop phrases, weak CTA,"
            echo "brand drift, factual unsupported numbers, wrong audience."
            echo "If it needs work, output VERDICT: REVISE plus a numbered list of"
            echo "exactly what to change. If it's good, output VERDICT: APPROVE."
            echo "Write your review to: $verdict"
        } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1

        if is_clean_approve "$verdict"; then
            if is_review_doc "$latest"; then
                warn "  $latest is a review doc, not a draft — falling back to original draft"
                cp "$draft" "$outfile"
            else
                cp "$latest" "$outfile"
            fi
            echo "APPROVED on revision $((rev-1))" >> "$outfile"
            ok "  critic APPROVED: $(basename "$draft") (rev $((rev-1)))"
            return 0
        fi
        # REVISE → rewrite via writer role with critique
        local revised="$outfile.draft-r$((rev+1)).md"
        {
            echo "You are the WRITER. Rewrite your draft addressing the critic's"
            echo "feedback exactly. Keep the good parts, fix the listed issues."
            echo ""
            echo "--- YOUR DRAFT ---"
            cat "$latest" 2>/dev/null
            echo ""
            echo "--- CRITIC FEEDBACK ---"
            cat "$verdict" 2>/dev/null
            echo ""
            echo "Write the revised draft to: $revised"
        } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1
        if [ -s "$revised" ]; then
            latest="$revised"
        else
            warn "  rewrite failed for $(basename "$draft") at rev $rev — keeping last"
            break
        fi
        rev=$((rev+1))
    done
    # exhausted revisions
    if is_review_doc "$latest"; then
        cp "$draft" "$outfile"
    else
        cp "$latest" "$outfile"
    fi
    echo "REVISION LIMIT REACHED (max $maxrev) — still needs human eyes" >> "$outfile"
    warn "  critic could not approve: $(basename "$draft") (rev limit $maxrev)"
    return 1
}

cmd_review() {
    need
    local drafts=() pids=()
    while IFS= read -r f; do [ -s "$f" ] && drafts+=("$f"); done < <(ls -1 "$DRAFT_DIR"/*.md 2>/dev/null)
    if [ "${#drafts[@]}" -eq 0 ]; then
        warn "no drafts in $DRAFT_DIR — run: ./content-engine.sh write"
        return 1
    fi
    ok "critic pass on ${#drafts[@]} draft(s), max revisions: $MAX_REV..."
    local idx=1
    for d in "${drafts[@]}"; do
        local out="$REV_DIR/$(basename "$d")"
        log "  critic $idx/${#drafts[@]}: $(basename "$d")"
        run_critic "$d" "$out" "$MAX_REV" &
        pids+=("$!")
        idx=$((idx+1))
    done
    local i=0
    for pid in "${pids[@]}"; do wait "$pid" || true; i=$((i+1)); done
    local appr=0
    for f in "$REV_DIR"/*.md; do
        is_approved_slot "$f" && appr=$((appr+1))
    done
    ok "$appr/${#drafts[@]} approved. Review files in $REV_DIR"
}

# --- distributor ----------------------------------------------------------
dist_channel() {
    local src="$1" ch="$2" outdir="$DIST_DIR/$ch" out
    mkdir -p "$outdir"
    out="$outdir/$(basename "$src")"
    {
        echo "You are the DISTRIBUTOR for AutomatedAgents' content engine."
        echo "Adapt this approved draft for the $ch channel."
        echo ""
        echo "CHANNEL RULES:"
        case "$ch" in
            x) echo "- x: write a thread (5-8 tweets, 280 chars each) with a hook.";;
            linkedin) echo "- linkedin: 150-250 words, professional but plain, 3-5 line breaks.";;
            blog) echo "- blog: keep full draft, add an H2 structure, 600-1000 words.";;
        esac
        echo "- Always include CTA: automatedagents.co"
        echo "- NEVER include automatedagents.com (competitor)."
        echo ""
        echo "--- APPROVED DRAFT ---"
        cat "$src" 2>/dev/null
        echo ""
        echo "Write the channel-ready copy to: $out"
    } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1
    [ -s "$out" ] && ok "  $ch: $(basename "$out")" || warn "  $ch: no output for $(basename "$src")"
}

cmd_distribute() {
    need
    local approved=() 
    while IFS= read -r f; do
        if is_approved_slot "$f"; then approved+=("$f"); fi
    done < <(ls -1 "$REV_DIR"/*.md 2>/dev/null)
    if [ "${#approved[@]}" -eq 0 ]; then
        warn "no approved drafts in $REV_DIR — run: ./content-engine.sh review"
        return 1
    fi
    ok "${#approved[@]} approved draft(s) → distribution ($CHANNELS)"

    for src in "${approved[@]}"; do
        case "$CHANNELS" in
            all) dist_channel "$src" x; dist_channel "$src" linkedin; dist_channel "$src" blog;;
            x|linkedin|blog) dist_channel "$src" "$CHANNELS";;
            *) fail "unknown channel: $CHANNELS"; return 1;;
        esac
    done

    if [ "$APPROVE" = "1" ]; then
        local xpost="$DIST_DIR/x"
        if [ -d "$xpost" ] && [ -n "$(ls -A "$xpost" 2>/dev/null)" ]; then
            local post_script="${X_POST_SCRIPT:-$HOME/.hermes/skills/x-twitter-browser/scripts/post_from_file.py}"
            if [ -f "$post_script" ]; then
                for f in "$xpost"/*.md; do
                    # strip markdown-ish decorations, keep text
                    log "publishing X thread from: $(basename "$f")"
                    python3 "$post_script" --text-file "$f" --headless 2>&1 | tail -3
                done
            else
                warn "X post script not found at $post_script — copy is ready in $xpost"
            fi
        fi
    else
        echo ""
        echo -e "${YELLOW}DRAFT MODE: channel copy is ready in $DIST_DIR/.${NC}"
        echo -e "${YELLOW}Review it, then run: ./content-engine.sh distribute --approve${NC}"
        echo -e "${YELLOW}(X posts publish via post_from_file.py; LinkedIn/WordPress copy is paste-ready)${NC}"
    fi
}

# --- analytics ------------------------------------------------------------
cmd_analytics() {
    need
    local out="$AN_DIR/latest.md"
    local gsc_file="${CE_GSC_FILE:-}"
    {
        echo "You are the ANALYTICS agent for AutomatedAgents' content engine."
        echo "Write a concise feedback brief (max 200 words) from the signals below."
        echo "For each signal: what it means, what to do MORE of / LESS of next week."
        echo "If no signals are provided, say so and give 3 generic measurement"
        echo "questions the team should answer (traffic, engagement, leads)."
        echo ""
        echo "--- SIGNALS ---"
        if [ -n "$gsc_file" ] && [ -f "$gsc_file" ]; then
            echo "[Google Search Console]"
            head -30 "$gsc_file"
        fi
        for d in "$DIST_DIR"/x "$DIST_DIR"/linkedin; do
            if [ -d "$d" ] && [ -n "$(ls -A "$d" 2>/dev/null)" ]; then
                echo "[$d]"
                ls -1 "$d" | head -10
            fi
        done
        echo ""
        echo "Write the brief to: $out"
    } | "$HERMES_BIN" chat -q "$(cat)" -Q -m "$MODEL" >/dev/null 2>&1
    if [ -s "$out" ]; then ok "analytics brief: $out"; else warn "no analytics output"; return 1; fi
}

cmd_status() {
    echo "Workspace: $WORKSPACE"
    echo "  plans:      $(ls -1 "$PLAN_DIR"/*.md 2>/dev/null | wc -l)"
    echo "  drafts:     $(ls -1 "$DRAFT_DIR"/*.md 2>/dev/null | wc -l)"
    echo "  reviewed:   $(ls -1 "$REV_DIR"/*.md 2>/dev/null | wc -l)"
    local appr_n=0
    for f in "$REV_DIR"/*.md; do is_approved_slot "$f" && appr_n=$((appr_n+1)); done
    echo "  approved:   $appr_n"
    echo "  dist x:     $(ls -1 "$DIST_DIR/x"/*.md 2>/dev/null | wc -l)"
    echo "  dist li:    $(ls -1 "$DIST_DIR/linkedin"/*.md 2>/dev/null | wc -l)"
    echo "  dist blog:  $(ls -1 "$DIST_DIR/blog"/*.md 2>/dev/null | wc -l)"
    echo "  analytics:  $(ls -1 "$AN_DIR"/*.md 2>/dev/null | wc -l)"
}

cmd_cron() {
    cat <<EOF
Add to crontab for a weekly Monday 8am plan + Thursday review cycle:
  0 8 * * 1 $PWD/content-engine.sh plan --auto >> $WORKSPACE/logs/plan.log 2>&1
  30 8 * * 2 $PWD/content-engine.sh write --auto >> $WORKSPACE/logs/write.log 2>&1
  30 8 * * 3 $PWD/content-engine.sh review --auto >> $WORKSPACE/logs/review.log 2>&1
  30 8 * * 4 $PWD/content-engine.sh distribute >> $WORKSPACE/logs/dist.log 2>&1
(NOTE: distribute WITHOUT --approve = draft mode. Add --approve only when you
have verified the X post script path and want auto-publishing.)
EOF
}

# --- arg parsing ----------------------------------------------------------
cmd=""
while [ $# -gt 0 ]; do
    case "$1" in
        setup|plan|write|review|distribute|analytics|run|status|cron) cmd="$1" ;;
        --auto) AUTO=1 ;;
        --approve) APPROVE=1 ;;
        --max-rev) shift; MAX_REV="${1:-2}" ;;
        --limit) shift; LIMIT="${1:-}" ;;
        --topic) shift; TOPIC="$1" ;;
        --channel) shift; CHANNELS="$1" ;;
        -h|--help|help) usage; exit 0 ;;
        *) [ -z "$QUESTION" ] && QUESTION="$1" || QUESTION="$QUESTION $1" ;;
    esac
    shift || true
done

[ -z "$cmd" ] && { usage; exit 1; }

case "$cmd" in
    setup) cmd_setup ;;
    plan) cmd_plan ;;
    write) cmd_write ;;
    review) cmd_review ;;
    distribute) cmd_distribute ;;
    analytics) cmd_analytics ;;
    status) cmd_status ;;
    cron) cmd_cron ;;
    run)
        cmd_plan || exit 1
        cmd_write || exit 1
        cmd_review || exit 1
        cmd_distribute
        ;;
esac
