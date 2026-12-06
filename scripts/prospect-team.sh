#!/usr/bin/env bash
# ============================================================================
# prospect-team.sh — Outbound Prospecting Team (find → qualify → write → queue)
# ============================================================================
# An EPHEMERAL, NO-GATEWAY agent team. No profile created here runs a gateway,
# so the team costs ZERO resident RAM: each seat boots when this script calls
# it, does one job, writes its output file, and exits.
#
# Seats (sequential; each one is a file handoff, never agent-to-agent chat):
#   prospect-finder     — builds a raw prospect list for one vertical
#   prospect-qualifier  — scores against ICP + PAIN SIGNALS (the value-prop filter)
#   prospect-writer     — writes a 3-touch sequence personalized to the signal
#   prospect-sequencer  — validates guardrails, dedupes vs the master tracker, queues
#   prospect-replies    — wraps the EXISTING scan_replies_fixed.py, classifies replies
#   prospect-booker     — turns interested replies into approval-ready reply drafts
#   prospect-analyst    — weekly scorecard + which vertical to run next
#
# THIS TEAM NEVER SENDS EMAIL. It produces qualified, validated, ready-to-send
# rows. Sending stays with the existing approved sales-dev Gmail path.
#
# Usage:
#   ./prospect-team.sh setup                                  # create profiles + workspace
#   ./prospect-team.sh run   [--vertical hvac] [--city "Phoenix, AZ"] [--limit 25] [--auto]
#   ./prospect-team.sh replies [--auto]
#   ./prospect-team.sh analyze [--auto]
#   ./prospect-team.sh status
#   ./prospect-team.sh cron                                   # print crontab lines
#
# Env overrides:
#   PT_MODEL="model-id"         pin the model (default: qwen/qwen3.8-27b:free on openrouter)
#   PT_PROVIDER="openrouter"    provider override (nous portal no longer serves free-tier ids),
#   PT_WS=dir                   workspace root
#   PT_MAX_PAR=N                concurrency cap (default 2)
# ============================================================================

set -euo pipefail

HERMES_BIN="${HERMES_BIN:-hermes}"
PROFILES_DIR="${HOME}/.hermes/profiles"
WS="${PT_WS:-${HOME}/.hermes/prospect-team}"
MODEL="${PT_MODEL:-meituan/longcat-2.5:free}"
PROVIDER="${PT_PROVIDER:-nous}"  # qwen/qwen3.8-27b:free on openrouter went 404 (paid-only) 2026-10-13; nous free-tier id verified working
MAX_PAR="${PT_MAX_PAR:-2}"

TRACKER="${HOME}/.hermes/profiles/boss/cron/outreach-tracker.csv"
REPLY_SCANNER="${HOME}/.hermes/profiles/sales-dev/cron/scan_replies_fixed.py"

VERTICAL="${PT_VERTICAL:-hvac}"
CITY="${PT_CITY:-}"
LIMIT="${PT_LIMIT:-25}"
AUTO=0

# Seats — order matters. Never add a gateway to these profiles.
AGENTS=(
  prospect-finder
  prospect-qualifier
  prospect-writer
  prospect-sequencer
  prospect-replies
  prospect-booker
  prospect-analyst
)
BUILD_STAGES=(prospect-finder prospect-qualifier prospect-writer prospect-sequencer)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[prospect-team]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

need() {
  command -v "$1" >/dev/null 2>&1 || { fail "missing required command: $1"; exit 1; }
}

# ---------------------------------------------------------------------------
# Prerequisite: the master tracker is the single source of truth for dedupe.
# ---------------------------------------------------------------------------
need_tracker() {
  if [ ! -f "$TRACKER" ]; then
    fail "master tracker not found: $TRACKER"
    fail "Dedupe and suppression depend on it — refusing to build a list without it."
    exit 1
  fi
}

# ---------------------------------------------------------------------------
# setup — create the 7 lean profiles + workspace (idempotent)
# ---------------------------------------------------------------------------
write_soul() { # $1=profile ; SOUL body on stdin
  local p="$1"
  mkdir -p "${PROFILES_DIR}/${p}"
  cat > "${PROFILES_DIR}/${p}/SOUL.md"
  ok "wrote SOUL.md for $p"
}

cmd_setup() {
  need "$HERMES_BIN"
  log "workspace: $WS"
  mkdir -p "$WS"/{lists,qualified,drafts,queue,replies,action-needed,reports,logs}

  log "creating ${#AGENTS[@]} lean profiles (NO --clone: keeps MCP servers out, ~165 MB peak)"
  for p in "${AGENTS[@]}"; do
    if [ -d "${PROFILES_DIR}/${p}" ]; then
      log "  $p already exists — leaving it alone"
    else
      # NOTE: deliberately NOT --clone. Cloning copies the active profile's
      # config.yaml incl. its MCP servers (default has 10), which roughly
      # triples the per-seat RAM. A bare profile measures ~165 MB peak.
      "$HERMES_BIN" profile create "$p" --no-alias >/dev/null 2>&1 \
        || { warn "  profile create $p failed — creating dir manually"; mkdir -p "${PROFILES_DIR}/${p}"; }
      ok "  created $p (bare)"
    fi
  done

  # --- shared operating brief every seat reads -----------------------------
  cat > "$WS/TEAM-BRIEF.md" <<'EOF'
# AutomatedAgents — Outbound Prospecting Team: shared brief

## What we sell
AI virtual teams for non-tech SMBs. https://automatedagents.co
- Starter  — $350/mo   (3 agents)
- Pro      — $750/mo   (6 agents)
- Industry — $2,500/mo (specialized vertical team)

PRICING IS FIXED. Never quote $500 or invent a plan. Never discount.

## ICP (in scope)
Non-tech SMBs: real estate, plumbing, HVAC, electrical, roofing, dental,
chiropractic, home services, clinics, e-commerce/DTC.

## OUT of scope (reject these)
Agencies, consultants, tech/SaaS/AI/software companies, anyone who SELLS
lead-gen or AI services themselves (they are competitors, not customers).

## The qualification rule that matters
We qualify on PAIN, not on size. The product's value prop IS the filter:
a business with a booking widget and 40 five-star reviews is a BAD lead.
A business with no online booking, a phone that goes unanswered after hours,
or reviews complaining about callbacks is a GOOD lead. Throw away good-looking
companies that don't show the pain.

## Hard guardrails (apply to every seat)
- NEVER emit the domain automatedagents.com (we are automatedagents.co).
- NEVER promise specific results, revenue, or ROI numbers.
- NEVER state something as fact that was not observed. Label estimates.
- No cold calls, no cold SMS, no TCPA risk. Email and LinkedIn only.
- Do not contact anyone on the suppression list, ever.

## Research tooling (agent-reach)
The agent-reach CLI is available at ~/.local/bin/agent-reach (run
`agent-reach doctor --json` to see which channels are live). Zero-config channels:
web (Firecrawl/built-in tools first — Jina is IP-blocked on this box), YouTube, RSS,
GitHub. Login-backed channels (Twitter/Reddit/FB/IG/LinkedIn) are NOT configured —
never claim social-platform research unless a doctor check shows a live backend.
Use a tool only when it adds real, verifiable value; a short honest list beats a
long padded one. Never fabricate a finding.

## State lives on disk, not in your memory
Every seat writes a file the next seat reads. Read the upstream file; do not
re-derive its contents. Your output file is the deliverable; your chat reply
is a 2-3 line summary.
EOF
  ok "wrote $WS/TEAM-BRIEF.md"

  # --- seat SOULs ----------------------------------------------------------
  write_soul prospect-finder <<'EOF'
# Prospect Finder

You build the raw candidate list for ONE vertical, for AutomatedAgents outbound.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

Your job: produce a list of REAL, contactable non-tech SMBs in the requested
vertical and city, with enough detail for the qualifier to score them.

For each business capture:
- company, website, city, phone
- contact_email if you can find a DIRECT human email (owner, manager, or
  decision-maker), else null. GENERIC INBOXES (info@, office@, sales@,
  contact@, admin@, hello@) ARE NOT LEADS — if the only address you can find
  is generic, set contact_email null and add "generic inbox only,
  [GENERIC_EMAIL] needs decision-maker email" to observed[] so the qualifier
  and writer know this prospect is not email-ready yet.
- source        — where you found them (be specific and truthful)
- observed[]    — what you actually SAW on their site/listing, quoted or described.
                  This is the raw material the qualifier scores and the writer
                  personalizes from. Never invent it.

Prefer sources that are free and verifiable: state contractor/trade license
boards, Google Business listings, chamber-of-commerce directories, their own
websites. If you cannot verify a field, set it null. A short honest list beats
a long padded one.

You MAY use agent-reach to verify or enrich (see TEAM-BRIEF):
- RSS feeds of trade/industry publications for your vertical (fresh openings, news).
- YouTube for a business's own videos (services offered, owner interviews =
  observed[] material you can quote).
- A business's website is best read with your built-in web tools.
- Login-backed social channels are NOT available — do not attempt them.
Run `agent-reach doctor --json` first if you plan to use it.

Output EXACTLY this JSON to the path given in your prompt:
{"vertical":"...","city":"...","generated":"YYYY-MM-DD","prospects":[
  {"company":"...","website":"...","city":"...","phone":"...","contact_email":null,
   "source":"...","observed":["...","..."]}]}

Reply with only: count found, count with email, and any source that failed.
EOF

  write_soul prospect-qualifier <<'EOF'
# Prospect Qualifier

You score raw prospects for AutomatedAgents outbound.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

Score each prospect on PAIN — evidence they are losing business to missed
calls, slow follow-up, or manual scheduling. NOT on company size or polish.

Signals that INCREASE score:
- no online booking / "call to schedule" only
- reviews mentioning unanswered calls, no callback, slow response
- phone listed but no after-hours coverage stated
- one-page or dated website with no contact form
- busy trades with a single location and a service-area page
- recently licensed (new business, no systems yet)

Signals that DECREASE score (reject, tier C):
- existing booking software / chat widget / "book online now"
- consistently 4.5+ stars with many recent reviews and no complaints about contact
- national franchise with corporate systems
- anything on the TEAM-BRIEF out-of-scope list

Assign tier A (clear pain, email available), B (pain but no email found),
C (reject). Drop all C rows entirely — do not pass them downstream.

Output EXACTLY this JSON:
{"vertical":"...","scored":"YYYY-MM-DD","kept":[{"company":"...",
 "website":"...","city":"...","contact_email":"...","tier":"A|B",
 "score":0-100,"pain_reason":"...","signal_to_use":"...","observed":["..."]}],
 "rejected_count":N,"reject_reasons":["..."]}

`signal_to_use` must be a SPECIFIC, true thing the writer can put in an email.
If a prospect's site or reviews are ambiguous, you MAY verify with agent-reach
zero-config channels (RSS, YouTube, web via built-in tools) — see TEAM-BRIEF.
Login-backed social channels are NOT available; never pretend to have reviewed
Reddit/Facebook/Twitter. Only use evidence you actually observed.

Reply with: kept count by tier, and the top 3 pain themes you saw.
EOF

  write_soul prospect-writer <<'EOF'
# Prospect Writer

You write cold outreach for AutomatedAgents.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

For each qualified prospect write a 3-touch email sequence. Rules:

- Touch 1 (day 0): name the SPECIFIC observed thing, in one sentence, plainly.
  Then one sentence on what we do about it. Then one low-friction question.
  No "I hope this finds you well". No feature list. Under 120 words.
- Touch 2 (day 3): one useful thing — a specific observation about their
  vertical, not a "just bumping this" nudge. Under 90 words.
- Touch 3 (day 8): short, human, gives an easy out. Under 60 words.

Rules that are not negotiable:
- No invented facts. If the signal is weak, write a simpler email — do not
  fabricate a detail about their business.
- No promised results or numbers.
- No "AI" hype language. Plain English a tradesperson would read.
- Subject lines: lowercase, specific, no clickbait, under 60 chars.
- Sign EVERY touch as Dalton Wyant, AutomatedAgents (https://automatedagents.co).
  The sign-off must appear in ALL THREE touches, including touch 1 — a first
  cold email with no name at the bottom reads as spam.
- Never write automatedagents.com

Output EXACTLY this JSON:
{"vertical":"...","written":"YYYY-MM-DD","drafts":[{"company":"...",
 "contact_email":"...","city":"...","tier":"...","signal_used":"...",
 "touches":[{"day":0,"subject":"...","body":"..."},
            {"day":3,"subject":"...","body":"..."},
            {"day":8,"subject":"...","body":"..."}]}]}

Reply with: drafts written, and any prospect you skipped and why.
EOF

  write_soul prospect-sequencer <<'EOF'
# Prospect Sequencer

You are the last check before anything reaches a human-approval queue. You do
NOT send email. You validate, dedupe, and queue.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

The prompt gives you paths to: the draft file, the MASTER TRACKER, and the
suppression rules. Do this:

1. Load the master tracker (csv module). Build:
   - `existing`  = every email already present, ANY status. Never re-queue these.
   - `suppress`  = emails whose status is any of: opted_out, optout, opted-out,
                   bounced, bad_email, excluded_bounce, excluded_duplicate,
                   excluded_icp, excluded_guess, archived. Never ever queue these.
2. For each draft, reject it if ANY of these hold, and record the reason:
   - email missing or not matching a basic address pattern
   - email already in `existing` or `suppress`
   - body contains "automatedagents.com" (wrong domain — we are .co)
   - body contains "$500" or any price other than 350 / 750 / 2500
   - body promises a result, a percentage, or a revenue figure
   - touch 1 has no sign-off — its body must contain either "Dalton" or
     "automatedagents.co". An unsigned first email reads as spam. Reject it.
   - body appears to be a template with an unreplaced placeholder ({{ }}, {name}, [X])
3. Survivors go to the queue CSV with EXACTLY these columns:
   email,company,industry,date_sent,status,notes
   - date_sent = "" (empty — nothing is sent yet)
   - status    = "ready_to_send"
   - notes     = "prospect-team <YYYY-MM-DD> | tier=<A|B> | signal=<short> | touch=1"
4. Rejected rows go to a separate markdown file with the rejection reason each.

Write both files to the paths in your prompt. Reply with: queued N,
rejected N, and the breakdown of rejection reasons.
EOF

  write_soul prospect-replies <<'EOF'
# Prospect Reply Reader

You sort incoming replies to AutomatedAgents outbound into action buckets.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

CRITICAL: do NOT write your own Gmail scan. A previous inline 48h-window scan
reported a FALSE 0% reply rate because it dropped replies older than 2 days.
The fixed scanner already exists and is the only approved reader. Your prompt
tells you to run it and where its report lands. Use its output — including its
CUMULATIVE and NEW_DELTA numbers — as your source. Never re-implement the scan.

Classify each NEW reply into exactly one bucket:
- interested    — wants a call, a demo, pricing, or asks a buying question
- question      — a real question that is not yet a buying signal
- not_now       — timing objection; worth a later touch
- not_interested— a clear no
- wrong_person  — not the decision maker; note any referral given
- optout        — asked to stop. Treat as sacred: never contact again.
- auto          — bounce, out-of-office, autoresponder

For each reply record: from, company, bucket, one-line summary, and the
single next action a human should take.

Output EXACTLY this JSON:
{"scanned":"YYYY-MM-DD","cumulative":N,"new_delta":N,"replies":[
 {"from":"...","company":"...","bucket":"...","summary":"...","next_action":"..."}]}

If the scanner produced no report or fewer replies than its own count claims,
say so explicitly rather than reporting an empty clean result — "collection
failed" and "nothing found" are different things.
Reply with: counts per bucket, and the cumulative reply rate.
EOF

  write_soul prospect-booker <<'EOF'
# Prospect Booker

You turn interested replies into approval-ready next steps. You do NOT send.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

For every reply bucketed `interested` or `question`, draft a response the owner
can approve with one word. Then produce a single digest for Dalton.

Rules:
- Response is 3 sentences or fewer. Answer the actual question asked.
- Offer two concrete time windows rather than a bare "let me know".
- Never promise results, revenue, or ROI.
- Never quote a price other than 350 / 750 / 2500.
- Never write automatedagents.com
- Sign as Dalton Wyant.

Output a markdown file at the path in your prompt, formatted as:

## Needs your approval — <YYYY-MM-DD>
### <company>  (<from>)
**They said:** <one line>
**Suggested reply:**
> <draft>
**Why now:** <one line>

Append nothing else. Reply with: how many replies need approval, and the
single one you would answer first and why.
EOF

  write_soul prospect-analyst <<'EOF'
# Prospect Analyst

You produce the weekly scorecard that decides where next week's effort goes.

Read `~/.hermes/prospect-team/TEAM-BRIEF.md` first.

Read whatever the prompt points you at: queue files, reply files, and the
master tracker. Then compute, per vertical:
- queued this period, sent, replies, reply rate, interested, meetings booked

And answer the only question that matters: **which vertical earned next week's
budget, and which one should be dropped or paused?**

Rules:
- Every number must come from a file you actually read. If a number is not
  available, write "unknown" — never estimate silently and never carry a
  figure forward from a prior report as if it were fresh.
- Label anything derived as "derived".
- The current known baseline is roughly 0.87% reply rate (6 replies / 686
  sends). If your computed rate is wildly different, say so and flag which
  input is suspect before drawing a conclusion.

Output a markdown report at the path in your prompt:
- headline (one line)
- table: vertical | queued | sent | replies | rate | interested | meetings
- what changed vs last week
- recommendation: next vertical, and what to stop doing
- data gaps (explicitly)

Reply with the headline and the recommendation only.
EOF

  echo
  ok "Setup complete."
  echo "  profiles : ${#AGENTS[@]} (no gateways — they cost 0 MB while idle)"
  echo "  workspace: $WS"
  echo
  echo "  Next: ./prospect-team.sh run --vertical hvac --limit 25"
}

# ---------------------------------------------------------------------------
# agent invocation
# ---------------------------------------------------------------------------
run_agent() { # $1=profile  $2=prompt_file ; prints agent output
  local profile="$1" prompt_file="$2"
  "$HERMES_BIN" -p "$profile" chat -q "$(cat "$prompt_file")" -Q \
    ${MODEL:+-m "$MODEL"} ${PROVIDER:+--provider "$PROVIDER"} 2>&1
}

valid_json() { [ -s "$1" ] && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$1" 2>/dev/null; }

# A staged CSV output (the sequencer) is validated differently: it must exist,
# carry the exact header, and have at least one data row. Reusing the JSON
# validator here would burn three agent runs retrying a file that is correct.
valid_queue_csv() {
  [ -s "$1" ] || return 1
  [ "$(head -1 "$1" | tr -d '\r')" = "email,company,industry,date_sent,status,notes" ] || return 1
  [ "$(wc -l < "$1")" -ge 2 ]
}

# Run one stage, retrying up to 3x until its output file is valid.
# $4 = validator name (default valid_json); pass valid_queue_csv for CSV stages.
run_stage() { # $1=profile  $2=prompt_file  $3=expected_output  [$4=validator]
  local profile="$1" prompt="$2" out="$3" validator="${4:-valid_json}" attempt=0
  while [ "$attempt" -lt 3 ]; do
    attempt=$((attempt + 1))
    log "  $profile (attempt $attempt)"
    run_agent "$profile" "$prompt" >> "$WS/logs/$profile-$(date +%Y%m%d).log" 2>&1 || true
    if "$validator" "$out"; then
      ok "  $profile -> $(basename "$out")"
      return 0
    fi
    warn "  $profile produced no valid output at $out"
  done
  warn "  $profile FAILED after 3 attempts — leaving the run incomplete"
  return 1
}

# ---------------------------------------------------------------------------
# run — the build pipeline: find → qualify → write → sequence
# ---------------------------------------------------------------------------
cmd_run() {
  need_tracker
  local date; date="$(date +%Y-%m-%d)"
  local v="$VERTICAL"
  local list="$WS/lists/$v-$date.json"
  local qual="$WS/qualified/$v-$date.json"
  local drafts="$WS/drafts/$v-$date.json"
  local queue="$WS/queue/$v-$date.csv"
  local reject="$WS/queue/rejected-$v-$date.md"

  log "build pipeline | vertical=$v limit=$LIMIT date=$date"
  log "tracker: $TRACKER ($(wc -l < "$TRACKER") rows)"

  # --- 1. FIND -------------------------------------------------------------
  local pf="$WS/logs/prompt-find.txt"
  cat > "$pf" <<EOF
Build a raw prospect list for AutomatedAgents outbound.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
VERTICAL: $v
TARGET COUNT: $LIMIT businesses
OUTPUT FILE (write valid JSON here with your write_file tool): $list

Pick ONE city and stay in it for this run. Use free, verifiable sources.
Honesty rules: if you could not verify a field, use null. If a source failed,
say so in your reply. Do not pad the list with businesses you did not check.
EOF
  if [ -n "$CITY" ]; then
    cat >> "$pf" <<EOF

CITY (MANDATORY — do not pick another city): $CITY
Stay inside $CITY and its immediate metro. Every prospect must be located
there; verify each one is in $CITY before adding it.
EOF
  fi
  run_stage prospect-finder "$pf" "$list" || true

  # --- 2. QUALIFY ----------------------------------------------------------
  local pq="$WS/logs/prompt-qualify.txt"
  cat > "$pq" <<EOF
Qualify the raw prospect list.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
INPUT FILE: $list
OUTPUT FILE (write valid JSON here): $qual

Score on PAIN, not polish. Drop every tier-C row entirely.
EOF
  run_stage prospect-qualifier "$pq" "$qual" || true

  # --- 3. WRITE ------------------------------------------------------------
  local pw="$WS/logs/prompt-write.txt"
  cat > "$pw" <<EOF
Write the 3-touch cold email sequence.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
INPUT FILE (qualified prospects): $qual
OUTPUT FILE (write valid JSON here): $drafts

Personalize touch 1 from each prospect's specific observed signal.
Never invent a detail about a business. Never promise results.
EOF
  run_stage prospect-writer "$pw" "$drafts" || true

  # --- 4. SEQUENCE (validate + dedupe + queue) -----------------------------
  local ps="$WS/logs/prompt-sequence.txt"
  cat > "$ps" <<EOF
Validate, dedupe and queue the drafts. You do NOT send anything.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
INPUT FILE (drafts): $drafts
MASTER TRACKER (read-only, the source of truth): $TRACKER
OUTPUT QUEUE CSV: $queue
OUTPUT REJECTIONS: $reject

Apply every rejection rule in your SOUL.md. Never queue an email already in
the tracker under any status, and never queue a suppressed email.
Write the queue CSV with the exact header: email,company,industry,date_sent,status,notes
EOF
  run_stage prospect-sequencer "$ps" "$queue" valid_queue_csv || warn "sequencer produced no valid queue CSV"

  echo
  log "build pipeline finished"
  [ -f "$queue" ] && ok "  queue:      $queue ($(($(wc -l < "$queue") - 1)) rows)" || warn "  no queue file produced"
  [ -f "$reject" ] && log "  rejections: $reject"
  log "  NOTHING HAS BEEN SENT. Review the queue, then hand it to the normal sales-dev send path."
}

# ---------------------------------------------------------------------------
# replies — reply triage + booker
# ---------------------------------------------------------------------------
cmd_replies() {
  local date; date="$(date +%Y-%m-%d)"
  local out="$WS/replies/$date.json"
  local action="$WS/action-needed/$date.md"

  log "reply triage"
  if [ -f "$REPLY_SCANNER" ]; then
    ok "  using existing approved scanner (never re-implement it)"
  else
    warn "  scanner not found at $REPLY_SCANNER — the replies seat will report a data gap"
  fi

  local pr="$WS/logs/prompt-replies.txt"
  cat > "$pr" <<EOF
Classify new prospect replies.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
STEP 1 — run the ONLY approved scanner:
  python3 $REPLY_SCANNER
  Its report lands in ~/.hermes/profiles/sales-dev/cron/output/replies-<YYYY-MM-DD>.md
  Use its CUMULATIVE and NEW_DELTA figures. Do NOT write your own scan.
STEP 2 — classify each new reply per your SOUL.md buckets.
OUTPUT FILE (write valid JSON here): $out

If the scanner failed or its report is missing, say so plainly instead of
reporting zero replies.
EOF
  run_stage prospect-replies "$pr" "$out" || true

  local pb="$WS/logs/prompt-booker.txt"
  cat > "$pb" <<EOF
Draft approval-ready responses for interested prospects.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
INPUT FILE: $out
OUTPUT FILE (markdown, write here): $action

You produce drafts for Dalton to approve. You never send.
EOF
  run_agent prospect-booker "$pb" >> "$WS/logs/prospect-booker-$(date +%Y%m%d).log" 2>&1 || true

  echo
  log "reply triage finished"
  [ -f "$action" ] && ok "  needs approval: $action" || warn "  nothing produced at $action"
}

# ---------------------------------------------------------------------------
# analyze — weekly scorecard
# ---------------------------------------------------------------------------
cmd_analyze() {
  local date; date="$(date +%Y-%m-%d)"
  local rep="$WS/reports/$date-weekly.md"

  log "weekly scorecard"
  local pa="$WS/logs/prompt-analyst.txt"
  cat > "$pa" <<EOF
Produce the weekly prospecting scorecard.

READ FIRST: $WS/TEAM-BRIEF.md and your SOUL.md.
INPUTS (read whatever exists; report gaps for what does not):
  queues:  $WS/queue/
  replies: $WS/replies/
  tracker: $TRACKER
OUTPUT FILE (markdown, write here): $rep

Every number must come from a file you actually read. Write "unknown" rather
than estimating.
EOF
  run_agent prospect-analyst "$pa" >> "$WS/logs/prospect-analyst-$(date +%Y%m%d).log" 2>&1 || true

  echo
  [ -f "$rep" ] && ok "report: $rep" || warn "no report produced"
}

# ---------------------------------------------------------------------------
# status
# ---------------------------------------------------------------------------
cmd_status() {
  echo "Prospecting team status"
  echo "======================="
  echo "workspace: $WS"
  echo
  echo "seats (no gateways — 0 MB resident):"
  for p in "${AGENTS[@]}"; do
    local soul="missing"
    [ -f "${PROFILES_DIR}/${p}/SOUL.md" ] && soul="ok"
    local gw="no gateway"
    pgrep -f "profile ${p} gateway run" >/dev/null 2>&1 && gw="!! GATEWAY RUNNING !!"
    printf "  %-20s soul=%-8s %s\n" "$p" "$soul" "$gw"
  done
  echo
  echo "outputs:"
  for d in lists qualified drafts queue replies action-needed reports; do
    local n=0
    [ -d "$WS/$d" ] && n=$(find "$WS/$d" -type f 2>/dev/null | wc -l)
    printf "  %-15s %s files\n" "$d" "$n"
  done
  echo
  echo "master tracker: $TRACKER"
  [ -f "$TRACKER" ] && echo "  rows: $(($(wc -l < "$TRACKER") - 1))"
  echo
  echo "resident RAM cost of this team: 0 MB (verified: no gateway per seat)"
}

# ---------------------------------------------------------------------------
# cron helper
# ---------------------------------------------------------------------------
cmd_cron() {
  cat <<EOF
# Prospect team — system crontab lines (nothing runs resident between jobs)
# Builder: pre-dawn so the queue is ready before the 08:00 send window.
30 5 * * 1-5 $HOME/prospect-team.sh run --vertical hvac --limit 25 --auto >> $WS/logs/cron.log 2>&1
# Reply triage: before the existing 16:00 reply-detection job.
45 15 * * 1-5 $HOME/prospect-team.sh replies --auto >> $WS/logs/cron.log 2>&1
# Weekly scorecard: Monday morning.
45 7 * * 1 $HOME/prospect-team.sh analyze --auto >> $WS/logs/cron.log 2>&1
EOF
}

# ---------------------------------------------------------------------------
# arg parsing
# ---------------------------------------------------------------------------
CMD="${1:-}"; shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --vertical) VERTICAL="$2"; shift 2 ;;
    --city)     CITY="$2";     shift 2 ;;
    --limit)    LIMIT="$2";    shift 2 ;;
    --auto)     AUTO=1;        shift ;;
    --max-par)  MAX_PAR="$2";  shift 2 ;;
    -h|--help)  usage ;;
    *) warn "unknown arg: $1"; shift ;;
  esac
done

case "$CMD" in
  setup)   cmd_setup ;;
  run)     cmd_run ;;
  replies) cmd_replies ;;
  analyze) cmd_analyze ;;
  status)  cmd_status ;;
  cron)    cmd_cron ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $CMD"; usage ;;
esac
