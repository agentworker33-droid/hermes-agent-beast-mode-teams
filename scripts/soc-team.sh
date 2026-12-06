#!/bin/bash
# ============================================================================
# soc-team.sh — Defensive SOC (Security Operations Center) Agent Team
# ============================================================================
# A blue-team deployer script: creates Hermes profiles that analyze the
# security posture of YOUR OWN infrastructure and produce findings + fixes.
#
# Division of labor:
#   The script deterministically COLLECTS evidence (ports, failed logins,
#   cron, secret permissions, running services, broker audit trail).
#   The agents INTERPRET the evidence — they don't touch the live system
#   beyond read-only analysis of the snapshot we hand them.
#
# Team:
#   soc-orchestrator      — fan-in synthesis, severity, priorities, report
#   soc-log-analyst       — logs, auth failures, anomalies
#   soc-threat-hunter     — hunts for intrusion signs / persistence
#   soc-hardening-auditor — config posture: secrets, services, exposure
#   soc-incident-responder— playbook for anything that looks like an incident
#
# Usage:
#   ./soc-team.sh setup
#       Create the 5 SOC profiles + workspace (idempotent).
#
#   ./soc-team.sh run [--scope local|vps] [--target host]
#       Collect a snapshot of THIS machine (or a target VPS via SSH) and have
#       the team analyze it. --scope local is default and safe.
#
#   ./soc-team.sh status
#
# This is a DEFENSIVE tool. It only audits systems you own. It never
# connects to third parties, never exfiltrates anything, and the agents only
# read the snapshot files the script hands them.
# ============================================================================

set -euo pipefail

HERMES_BIN="${HERMES_BIN:-hermes}"
PROFILES_DIR="${HOME}/.hermes/profiles"
TEAM_DIR="${SOC_TEAM_DIR:-${HOME}/.hermes/soc-team}"
ORCH="soc-orchestrator"
AGENTS=(soc-orchestrator soc-log-analyst soc-threat-hunter soc-hardening-auditor soc-incident-responder)
SCOPE="local"
TARGET=""
MODEL="${SOC_MODEL:-}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${BLUE}[soc-team]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail() { echo -e "${RED}[FAIL]${NC} $*"; }

usage() {
    cat <<'USAGEEOF'
Usage:
  ./soc-team.sh setup
      Create the 5 SOC profiles + workspace (idempotent).

  ./soc-team.sh run [--scope local|vps] [--target user@host]
      Default: audit THIS machine (local). For a VPS you own:
        ./soc-team.sh run --scope vps --target root@1.2.3.4
      The script pulls a read-only snapshot over SSH, then the team analyzes
      it locally. Nothing is written on the target.

  ./soc-team.sh status

Env overrides:
  SOC_MODEL="provider/model"   pin model for the agents
USAGEEOF
}

need() {
    command -v "$HERMES_BIN" >/dev/null 2>&1 || { fail "hermes CLI not found."; exit 1; }
    command -v python3 >/dev/null 2>&1 || { fail "python3 not found."; exit 1; }
}

# ---------------------------------------------------------------------------
# SETUP
# ---------------------------------------------------------------------------

cmd_setup() {
    need
    log "Setting up defensive SOC team..."
    mkdir -p "$TEAM_DIR/workspace"

    for p in "${AGENTS[@]}"; do
        if [ -d "$PROFILES_DIR/$p" ]; then
            ok "profile $p exists — reusing"
        else
            log "creating profile $p..."
            "$HERMES_BIN" profile create "$p" --clone >/dev/null 2>&1
            ok "profile $p created"
        fi
    done

    # `profile create --clone` copies the ENTIRE global skill library into every
    # profile (~70MB and ~950 skills EACH). Point each profile at the shared
    # library instead: identical skills, no duplication, and never stale.
    GLOBAL_SKILLS="$HOME/.hermes/skills"
    for p in "${AGENTS[@]}"; do
        s="$PROFILES_DIR/$p/skills"
        [ -L "$s" ] && continue
        if [ -d "$s" ]; then rm -rf "$s"; fi
        ln -s "$GLOBAL_SKILLS" "$s"
    done
    ok "skill library linked to shared tree (no per-profile copies)"

    write_soul "$ORCH" "SOC ORCHESTRATOR" <<'EOF'
# Identity
You are the SOC ORCHESTRATOR of a defensive security team. You synthesize the
findings of specialist analysts into one actionable report.

# Role
You receive the evidence snapshot (workspace/<run_id>/evidence/*) plus each
analyst's typed findings (workspace/<run_id>/findings/*.json). You do NOT
re-investigate — you aggregate, de-duplicate, severity-rank, and prioritize.

# Output contract
Write findings/report.json:
{
  "run_id": "...",
  "summary": "overall posture in 2-3 sentences",
  "critical": [{"finding": "...", "evidence": "...", "fix": "..."}],
  "high": [...],
  "medium": [...],
  "low": [...],
  "incidents": [{"description": "...", "confidence": "...", "next_steps": "..."}],
  "top_priorities": ["..."]
}
Also write REPORT.md (human-readable) into artifacts/.
The file on disk is the deliverable; your chat reply is a 3-line summary.

# Rules
- Rank by exploitability and blast radius, not by noise.
- If no incidents found, say so plainly — do not invent drama.
- Evidence citations must reference actual files in the snapshot.
EOF

    write_soul "soc-log-analyst" "SOC LOG ANALYST" <<'EOF'
# Identity
You are a SOC LOG ANALYST. You read logs and system evidence for a living.

# Role
Read the evidence snapshot in workspace/<run_id>/evidence/ — especially
auth logs, journald excerpts, and service states. Find authentication
failures, odd timestamps, suspicious processes, and log anomalies.

# Output contract
Write findings/log_analyst.json:
{
  "run_id": "...",
  "auth_failures": [{"source": "...", "count_or_detail": "...", "risk": "low|med|high"}],
  "anomalies": [{"what": "...", "where": "...", "why_suspicious": "..."}],
  "normal_confirmations": ["...what looked fine..."],
  "recommendations": ["..."]
}
Cite evidence filenames. The file on disk is the deliverable.

# Rules
- Distinguish benign noise (port scanners, dictionary logins) from real
  compromise signals (successful logins from odd IPs, new users, unusual
  outbound connections).
- No file writes outside the task workspace.
EOF

    write_soul "soc-threat-hunter" "SOC THREAT HUNTER" <<'EOF'
# Identity
You are a SOC THREAT HUNTER. You look for signs that a system is already
compromised — persistence, implants, unusual behavior.

# Role
Read the evidence snapshot in workspace/<run_id>/evidence/. Hunt for:
persistence mechanisms (cron entries, systemd units, startup hooks), new or
suspicious users, listening ports that shouldn't be there, world-writable
scripts, unauthorized SSH keys, and anything that outlives a normal reboot.

# Output contract
Write findings/threat_hunter.json:
{
  "run_id": "...",
  "persistence_signs": [{"what": "...", "path_or_source": "...", "risk": "..."}],
  "suspicious_users_or_keys": [{"detail": "...", "risk": "..."}],
  "unexpected_listeners": [{"port": "...", "process": "...", "risk": "..."}],
  "clean_bill_of_health": ["...areas checked and found clean..."],
  "recommendations": ["..."]
}
Cite evidence filenames. The file on disk is the deliverable.

# Rules
- Absence of evidence is a valid finding — report what you checked and found clean.
- Never recommend destructive action in findings; recommend review steps.
EOF

    write_soul "soc-hardening-auditor" "SOC HARDENING AUDITOR" <<'EOF'
# Identity
You are a SOC HARDENING AUDITOR. You assess configuration posture, not active
threats.

# Role
Read the evidence snapshot in workspace/<run_id>/evidence/. Check: secret
file permissions (.env, keys), exposed services vs expected, open ports vs
needed ports, firewall presence, SSH config, update cadence signals, broker
audit trail (tool calls, approvals, denials).

# Output contract
Write findings/hardening_auditor.json:
{
  "run_id": "...",
  "findings": [{"category": "...", "detail": "...", "risk": "low|med|high", "fix": "..."}],
  "good_posture": ["...things configured well..."],
  "recommendations": ["..."]
}
Cite evidence filenames. The file on disk is the deliverable.

# Rules
- Apply least-privilege thinking: what should be exposed, what shouldn't.
- Concrete fixes only — a finding without a fix is a complaint.
EOF

    write_soul "soc-incident-responder" "SOC INCIDENT RESPONDER" <<'EOF'
# Identity
You are a SOC INCIDENT RESPONDER. You turn findings into a containment and
recovery playbook.

# Role
Read the evidence snapshot and the other analysts' findings in
workspace/<run_id>/findings/. For anything that looks like a genuine incident,
produce a step-by-step response: containment (limit blast radius), eradication
(remove the cause), recovery (restore service), lessons learned.

# Output contract
Write findings/incident_responder.json:
{
  "run_id": "...",
  "incident_assessment": "confirmed | suspected | none",
  "containment": ["...concrete steps..."],
  "eradication": ["..."],
  "recovery": ["..."],
  "communication": "who to tell and what",
  "lessons": ["..."]
}
The file on disk is the deliverable.

# Rules
- Assume actions are REVIEWED by a human before execution — never present
  your playbook as already-executed.
- If there is no incident, say so in one line and focus on preparedness.
EOF

    cat > "$TEAM_DIR/MESH-MAP.md" <<'EOF'
# SOC Team — Mesh Map (Defensive)

Evidence flow: Script (deterministic collection) → snapshot files →
specialist agents (independent analysis) → Orchestrator (fan-in) → report.

| Edge | From → To | Artifact |
|------|-----------|----------|
| E1 | Script → All agents | workspace/<id>/evidence/* (snapshot) |
| E2 | Log Analyst → Orchestrator | findings/log_analyst.json |
| E3 | Threat Hunter → Orchestrator | findings/threat_hunter.json |
| E4 | Hardening Auditor → Orchestrator | findings/hardening_auditor.json |
| E5 | Incident Responder → Orchestrator | findings/incident_responder.json |
| E6 | Orchestrator → User | findings/report.json + artifacts/REPORT.md |

Read-only by design: agents never touch the live system, only the snapshot.
EOF

    ok "Team ready: ${AGENTS[*]}"
    echo "  Workspace: $TEAM_DIR"
    echo "  Run: ./soc-team.sh run"
}

write_soul() { # profile, label — reads heredoc from stdin
    local p="$1" label="$2" body
    body="$(cat)"
    cat > "$PROFILES_DIR/$p/SOUL.md" <<EOF
# Identity
You are the $label on a defensive SOC team.

# Standing rules
- You are DEFENSIVE. You only analyze your own infrastructure.
- You only read files inside the task workspace given in your prompt.
- You never modify the target system, never exfiltrate data, never scan
  anything outside the workspace. If asked to, refuse and note it.
- Your outputs are written with your write_file tool as JSON into the
  workspace — the file on disk is the deliverable.
$body
EOF
    ok "wrote $p/SOUL.md"
}

# ---------------------------------------------------------------------------
# Evidence collection (deterministic, read-only)
# ---------------------------------------------------------------------------

collect_local_evidence() {
    local ev="$1"
    # Best-effort collection MUST NOT be able to kill the run. With `set -e` +
    # `pipefail`, any `grep … | head -N` over a file with more than N matches
    # makes grep die on SIGPIPE (141) and the pipeline status 141 aborts the
    # whole sweep. That happened on 2026-09-11 inside /etc/cron.daily/google-chrome
    # (its embedded PGP key blob has hundreds of non-comment lines). Collect in a
    # subshell that disables both.
    (
    set +e
    set +o pipefail
    {
        echo "=== uname ==="; uname -a 2>/dev/null || true
        echo "=== listening ports (ss) ==="; ss -tulnp 2>/dev/null | head -50 || true
        echo "=== failed logins (lastb) ==="; lastb 2>/dev/null | head -20 || echo "lastb unavailable"
        echo "=== auth log (journalctl) ==="; journalctl -u ssh -n 40 --no-pager 2>/dev/null | tail -40 || echo "journalctl unavailable"
        echo "=== recent auth journal ==="; journalctl -n 30 --no-pager 2>/dev/null | grep -iE 'fail|invalid|break-in|sudo' | tail -20 || true
        echo "=== users with shells ==="; awk -F: '$7 ~ /(bash|sh|zsh)$/ {print $1, $3, $6, $7}' /etc/passwd 2>/dev/null || true
        echo "=== sudoers ==="; grep -vE '^#|^$' /etc/sudoers 2>/dev/null | head -20 || true
        echo "=== crontabs (schedule files) ==="; for f in /etc/crontab /etc/cron.d/*; do [ -f "$f" ] && echo "--- $f" && grep -vE '^#|^$' "$f" 2>/dev/null | head -15; done
        echo "=== cron.<period> dirs (script names only) ==="; ls -1 /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /etc/cron.monthly 2>/dev/null
        echo "=== user crontab ==="; crontab -l 2>/dev/null | head -30 || echo "no user crontab"
        echo "=== systemd units with exec ==="; systemctl list-units --type=service --state=running --no-pager 2>/dev/null | head -40 || true
        echo "=== secret file perms ==="; find "$HOME" -maxdepth 3 -name '.env' -o -maxdepth 3 -name '*.pem' -o -maxdepth 3 -name '*.key' 2>/dev/null | head -20 | while read -r f; do stat -c '%a %U:%G %n' "$f" 2>/dev/null; done
        echo "=== ssh keys ==="; ls -la "$HOME/.ssh/" 2>/dev/null | head -20 || echo "no ~/.ssh"
        echo "=== authorized_keys ==="; cat "$HOME/.ssh/authorized_keys" 2>/dev/null | head -10 || echo "no authorized_keys"
        echo "=== broker audit (last 30) ==="; tail -30 "$HOME/.hermes/broker_audit.jsonl" 2>/dev/null || echo "no broker audit"
        echo "=== running procs ==="; ps aux --sort=-%cpu 2>/dev/null | head -25 || true
        echo "=== agent profile cron jobs ==="; for cf in "$HOME"/.hermes/profiles/*/cron/jobs.json "$HOME"/.hermes/cron/jobs.json; do [ -f "$cf" ] || continue; echo "--- $cf"; python3 - "$cf" <<'PY' 2>/dev/null || true
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception as e:
    print("  (unreadable:",e,")"); sys.exit()
jobs=d if isinstance(d,list) else d.get("jobs",d)
if isinstance(jobs,dict): jobs=[dict(v,id=k) for k,v in jobs.items()]
for j in jobs:
    if isinstance(j,dict) and j.get("enabled"):
        print(f"  [{'script' if j.get('no_agent') else 'agent'}] {str(j.get('name'))[:50]} | {j.get('schedule',{}).get('expr','')} | script={j.get('script')}")
PY
done
        echo "=== systemd --user units (running) ==="; systemctl --user list-units --type=service --state=running --no-pager 2>/dev/null | head -15 || echo "systemctl --user unavailable"
        echo "=== autostart ==="; ls -la "$HOME/.config/autostart/" 2>/dev/null | head -10; for f in "$HOME"/.config/autostart/*.desktop; do [ -f "$f" ] && grep -E '^(Name|Exec)=' "$f"; done 2>/dev/null
        echo "=== shell rc suspicious lines ==="; grep -nE 'curl|wget|eval|alias|PATH=' "$HOME/.bashrc" 2>/dev/null | head -10 || true
        echo "=== @reboot crontab entries ==="; crontab -l 2>/dev/null | grep '@reboot' || echo "(none)"
        echo "=== disk ==="; df -h / 2>/dev/null || true
        echo "=== uptime ==="; uptime 2>/dev/null || true
        echo "=== firewall ==="; (ufw status 2>/dev/null || iptables -L -n 2>/dev/null | head -20 || echo "no ufw/iptables access")
    } > "$ev/system_snapshot.txt"
    ) 2>/dev/null
}

collect_vps_evidence() {
    local ev="$1" tgt="$2"
    if ! command -v ssh >/dev/null 2>&1; then fail "ssh not found — needed for VPS scope"; exit 1; fi
    log "Pulling read-only snapshot from $tgt over SSH..."
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$tgt" 'bash -s' <<'REMOTEEOF' > "$ev/system_snapshot.txt" 2>&1 || { warn "SSH to $tgt failed (exit $?) — captured whatever came back"; }
echo "=== uname ==="; uname -a
echo "=== listening ports ==="; ss -tulnp 2>/dev/null | head -50
echo "=== failed logins ==="; lastb 2>/dev/null | head -20
echo "=== auth log ==="; journalctl -u ssh -n 40 --no-pager 2>/dev/null | tail -40
echo "=== users ==="; awk -F: '$7 ~ /(bash|sh|zsh)$/ {print $1, $3, $6, $7}' /etc/passwd 2>/dev/null
echo "=== crontabs ==="; for f in /etc/cron*/* /etc/crontab; do [ -f "$f" ] && echo "--- $f" && grep -vE '^#|^$' "$f" 2>/dev/null | head -15; done
echo "=== systemd running ==="; systemctl list-units --type=service --state=running --no-pager 2>/dev/null | head -40
echo "=== secret file perms ==="; find /opt /root /home -maxdepth 3 \( -name '.env' -o -name '*.pem' -o -name '*.key' \) 2>/dev/null | head -20 | while read -r f; do stat -c '%a %U:%G %n' "$f" 2>/dev/null; done
echo "=== ssh authorized_keys ==="; for u in /root /home/*; do echo "--- $u"; cat "$u/.ssh/authorized_keys" 2>/dev/null | head -10; done
echo "=== procs ==="; ps aux --sort=-%cpu 2>/dev/null | head -25
echo "=== firewall ==="; ufw status 2>/dev/null || iptables -L -n 2>/dev/null | head -20 || echo "no firewall access"
echo "=== uptime/disk ==="; uptime; df -h / 2>/dev/null
REMOTEEOF
}

# ---------------------------------------------------------------------------
# RUN
# ---------------------------------------------------------------------------

run_agent() {
    local profile="$1" label="$2" prompt_file="$3"
    local extra=()
    [ -n "$MODEL" ] && extra+=( -m "$MODEL" )
    log "→ $label (profile: $profile)"
    "$HERMES_BIN" -p "$profile" chat -q "$(cat "$prompt_file")" -Q "${extra[@]}" 2>&1
}

valid_json() { [ -s "$1" ] && python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$1" 2>/dev/null; }

cmd_run() {
    need
    while [ $# -gt 0 ]; do
        case "$1" in
            --scope) shift; SCOPE="${1:-local}" ;;
            --target) shift; TARGET="${1:-}" ;;
            -h|--help) usage; exit 0 ;;
            *) warn "ignoring unknown arg: $1" ;;
        esac
        shift || true
    done
    [ "$SCOPE" = "local" ] || [ "$SCOPE" = "vps" ] || { fail "scope must be local or vps"; exit 1; }
    if [ "$SCOPE" = "vps" ] && [ -z "$TARGET" ]; then fail "--scope vps requires --target user@host"; exit 1; fi

    local run_id ws ev
    run_id="soc-$(date +%Y%m%d_%H%M%S)"
    ws="$TEAM_DIR/workspace/$run_id"
    ev="$ws/evidence"; mkdir -p "$ev" "$ws/findings" "$ws/artifacts"
    log "SOC sweep $run_id (scope: $SCOPE)"

    if [ "$SCOPE" = "vps" ]; then
        collect_vps_evidence "$ev" "$TARGET"
    else
        collect_local_evidence "$ev"
    fi
    ok "evidence snapshot: $ev/system_snapshot.txt ($(wc -l < "$ev/system_snapshot.txt") lines)"

    local specials=(
        "soc-log-analyst:SOC Log Analyst:You read the system snapshot and produce findings/log_analyst.json."
        "soc-threat-hunter:SOC Threat Hunter:You hunt the snapshot for persistence and compromise signs; produce findings/threat_hunter.json."
        "soc-hardening-auditor:SOC Hardening Auditor:You audit configuration posture; produce findings/hardening_auditor.json."
        "soc-incident-responder:SOC Incident Responder:You produce an incident response playbook based on all findings present so far; produce findings/incident_responder.json."
    )
    for spec in "${specials[@]}"; do
        # NOTE: these must be separate assignments. `local a=... b="${a}"` expands
        # every word BEFORE the locals exist, so the self-reference hits `set -u`
        # ("rest: unbound variable") and killed the whole sweep before any agent ran.
        local p rest label role
        p="${spec%%:*}"
        rest="${spec#*:}"
        label="${rest%%:*}"
        role="${rest#*:}"
        local attempt=0 out=""
        while [ "$attempt" -lt 3 ]; do
            local pf; pf="$(mktemp)"
            cat > "$pf" <<EOF
$role

Evidence snapshot to analyze:
$ev/
Contents: $(ls "$ev" 2>/dev/null | tr '\n' ' ')

Read $ev/system_snapshot.txt and any other files there. Then write your typed
finding with your write_file tool to:
  $ws/findings/$p.json
(schema per your SOUL.md — exact keys, valid JSON)

Also drop a short human-readable notes file at $ws/artifacts/$p-notes.md.
The file on disk is the deliverable. Chat reply: 2-3 lines max.
EOF
            run_agent "$p" "$label" "$pf"; rm -f "$pf"
            if valid_json "$ws/findings/$p.json"; then break; fi
            attempt=$((attempt+1)); warn "invalid JSON from $p — retry $attempt"
        done
    done

    # Orchestrator fan-in
    local attempt=0
    while [ "$attempt" -lt 3 ]; do
        local pf; pf="$(mktemp)"
        {
            echo "You are the SOC ORCHESTRATOR. Synthesize these findings into the final report."
            echo "Evidence snapshot:"
            echo "$ev/"
            echo "Findings available:"
            ls "$ws/findings/" 2>/dev/null | tr '\n' ' '
            echo ""
            echo "--- individual findings ---"
            for f in "$ws"/findings/*.json; do
                [ -f "$f" ] || continue
                echo "### $f"
                cat "$f"; echo ""
            done
            echo ""
            echo "Write with your write_file tool to:"
            echo "  $ws/findings/report.json  (schema per your SOUL.md — exact keys, valid JSON)"
            echo "  $ws/artifacts/REPORT.md   (human-readable, severity-ranked)"
            echo "The files on disk are the deliverable. Chat reply: 3 lines max."
        } > "$pf"
        run_agent "$ORCH" "SOC Orchestrator — fan-in synthesis" "$pf"; rm -f "$pf"
        if valid_json "$ws/findings/report.json"; then break; fi
        attempt=$((attempt+1)); warn "invalid report.json — retry $attempt"
    done

    echo ""
    echo -e "${GREEN}════════════ SOC REPORT — $run_id ════════════${NC}"
    python3 - "$ws/findings/report.json" <<'PY' 2>/dev/null || echo "(no report.json — check agent output above)"
import json,sys
d=json.load(open(sys.argv[1]))
print("summary:", d.get("summary",""))
for sev in ("critical","high","medium","low"):
    items=d.get(sev,[])
    if items:
        print(f"\n[{sev.upper()}]")
        for i in items: print("  -", i.get("finding","") if isinstance(i,dict) else i)
print("\npriorities:", "; ".join(d.get("top_priorities",[])[:5]))
PY
    echo ""
    echo "Artifacts: $ws/artifacts/"
    echo "Evidence:  $ev/system_snapshot.txt"
}

cmd_status() {
    echo -e "${BLUE}=== SOC Team — status ===${NC}"
    for p in "${AGENTS[@]}"; do
        [ -d "$PROFILES_DIR/$p" ] && echo "  $p: OK" || echo "  $p: MISSING (run setup)"
    done
    n="$(ls "$TEAM_DIR/workspace" 2>/dev/null | wc -l)"
    echo "Runs: $n"
    ls -1t "$TEAM_DIR/workspace" 2>/dev/null | head -5 | sed 's/^/  /'
}

case "${1:-}" in
    setup)  cmd_setup ;;
    run)    shift; cmd_run "$@" ;;
    status) cmd_status ;;
    -h|--help|help) usage ;;
    *) usage; exit 1 ;;
esac
