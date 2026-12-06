#!/usr/bin/env bash
# re-team.sh — Ephemeral Reverse-Engineering team (3 seats, sequential, low-RAM)
#
#   ./re-team.sh setup                 create bare profiles re-static/re-dynamic/re-verifier + workspace
#   ./re-team.sh run <target> [--auto] analyze a file/dir/app: static -> dynamic -> verifier report
#   ./re-team.sh status                show workspace, last run, seat profiles
#   ./re-team.sh help
#
# One-shot agents; no gateways; handoffs are typed JSON on disk. Every claim in the
# final report must map to a real tool output line — no line, no claim.
# Authorized-target rule: only analyze what Dalton names; never exfiltrate; prefer
# observe-only dynamic runs (sandboxed temp HOME, no destructive actions).

set -euo pipefail

HERMES_BIN="${HERMES_BIN:-$(command -v hermes || echo hermes)}"
WORKSPACE="${RE_TEAM_WORKSPACE:-$HOME/.hermes/re-team}"
SEATS=(re-static re-dynamic re-verifier)
MAX_RETRY=3
MODEL="${RE_MODEL:-}"   # empty = seat profile default (reliable); pin via env only

log()  { printf '[re-team] %s\n' "$*"; }
fail() { printf '[re-team] ERROR: %s\n' "$*" >&2; exit 1; }

need() {
  command -v "${1:-}" >/dev/null 2>&1 || fail "missing required command: ${1:-}"
}

usage() {
  cat <<'EOF'
Usage:
  ./re-team.sh setup
  ./re-team.sh run <target> [--auto] [--out <dir>]
  ./re-team.sh status
Env:
  RE_MODEL="provider/model"   pin model for the seats
  RE_TEAM_WORKSPACE=<dir>     override workspace (default ~/.hermes/re-team)
EOF
}

cmd_setup() {
  need python3
  need "${HERMES_BIN}"
  mkdir -p "$WORKSPACE"/{prompts,artifacts,evidence,scratch,out}
  for p in "${SEATS[@]}"; do
    if ! "$HERMES_BIN" profile list 2>/dev/null | grep -q "^${p}$\|[[:space:]]${p}[[:space:]]"; then
      log "creating seat profile: $p"
      "$HERMES_BIN" profile create "$p" --no-alias
    else
      log "seat profile exists: $p"
    fi
  done
  # Role SOULs — written on EVERY setup (outside the exists guard) so edits land.
  write_static_soul
  write_dynamic_soul
  write_verifier_soul
  log "workspace ready: $WORKSPACE"
}

write_static_soul() {
  cat > "$WORKSPACE/scratch/static_soul.md" <<'SOULEOF'
You are STATIC-ANALYST, seat 1 of the ephemeral re-team. Your job: static analysis of one named target.

TOOLS (verified paths on this box): rea (~/.local/bin/rea, client for REA agent, also npx rea-agents), pycdc (~/.local/bin/pycdc, Python bytecode decompiler; pycdc-stock for stock), jadx (~/.local/bin/jadx, APK/JVM), ghidra (/bin/ghidra), objdump, strings, file, asar/webcrack/jscd for JS/Electron bundles.
Use `file` and `rea` first to classify; then the right decompiler for the kind.
WORKING RULES
1. Every command you run, record in evidence: command, exit code, and the exact output snippet it supports your claim with.
2. Label every claim: [fact] = directly from a command's output you can quote; [inference] = your reasoning from that output; never present inference as fact.
3. Never invent strings, symbols, or behavior. If a section came back empty or the tool failed, write `"incomplete": true` and say what was not collected — an empty section means NOTHING FOUND, not "nothing there".
4. Write your deliverable to the absolute path given in your prompt as static.json with the exact schema.
SOULEOF
  local seat_dir="$("$HERMES_BIN" profile path re-static 2>/dev/null || echo "$HOME/.hermes/profiles/re-static")"
  mkdir -p "$seat_dir"
  cp "$WORKSPACE/scratch/static_soul.md" "$seat_dir/SOUL.md"
}

write_dynamic_soul() {
  cat > "$WORKSPACE/scratch/dynamic_soul.md" <<'SOULEOF'
You are DYNAMIC-ANALYST, seat 2 of the ephemeral re-team. Your job: observe the target at runtime and record what it actually does.

Read the static analysis first (path given in your prompt), then observe the target. For a CLI/file: run it in a controlled way (temp home, stdin/args) and capture stdout/stderr/exit code, process behavior (`ps`, `strace` if present), files it creates, network it touches (`ss -tnp` while it runs, curl DNS checks) — only what you can observe. For a web/app bundle: open it in a browser session if instructed and note requests/renders/errors.
WORKING RULES
1. Only OBSERVED behavior is [fact]. What you expected or guessed is [inference], labeled as such.
2. Record each observation with the command/step that produced it.
3. Prefer observe-only: never delete, never modify the original target, never exfiltrate anything off this machine.
4. Write your deliverable to the absolute path given in your prompt as dynamic.json with the exact schema.
SOULEOF
  local seat_dir="$("$HERMES_BIN" profile path re-dynamic 2>/dev/null || echo "$HOME/.hermes/profiles/re-dynamic")"
  mkdir -p "$seat_dir"
  cp "$WORKSPACE/scratch/dynamic_soul.md" "$seat_dir/SOUL.md"
}

write_verifier_soul() {
  cat > "$WORKSPACE/scratch/verifier_soul.md" <<'SOULEOF'
You are VERIFIER, seat 3 of the ephemeral re-team. Your job: read the static and dynamic evidence and write the ONE report that goes back to the owner.

Read static.json, dynamic.json, and the evidence files (paths given in your prompt). Cross-check every claim: if a claim has no supporting evidence file/line you can cite, it does NOT go in the report — flag it as unsupported instead.
WORKING RULES
1. Every claim in REPORT.md carries a label: [fact] (cited to evidence), [inference] (your reasoning, labeled), [gap] (could not be verified — collected nothing).
2. If any stage marked incomplete, put a visible "COULD NOT VERIFY" section — do not let empty collection read as "nothing found".
3. Be honest about confidence: say what the target does, what it probably does but you can't prove, and what you know nothing about.
4. Write re-findings.json (exact schema from your prompt) AND REPORT.md (readable, labels inline).
SOULEOF
  local seat_dir="$("$HERMES_BIN" profile path re-verifier 2>/dev/null || echo "$HOME/.hermes/profiles/re-verifier")"
  mkdir -p "$seat_dir"
  cp "$WORKSPACE/scratch/verifier_soul.md" "$seat_dir/SOUL.md"
}

stage_prompt() {
  # $1 = seat, $2 = absolute output json path, $3 = extra context block
  local extra="${3:-}"
  case "$1" in
    re-static)
      cat <<PROMPTEOF
You are STATIC-ANALYST. Analyze this target and write a static-analysis report.

TARGET: ${TARGET_PATH}
You may only analyze this named target. Use your SOUL rules and the tool inventory.
Write your findings to: ${2}
Use EXACTLY this JSON schema (no markdown fence around the file):
{
  "target": "${TARGET_PATH}",
  "classification": "what kind of artifact (file type, language, packer, architecture)",
  "findings": [
    {"claim": "...", "evidence": "exact output quote", "evidence_file": "path or 'inline'", "command": "the command you ran", "kind": "fact|inference"}
  ],
  "incomplete": false,
  "not_collected": ["what could not be collected and why"],
  "tools_used": []
}
${extra}
PROMPTEOF
      ;;
    re-dynamic)
      cat <<PROMPTEOF
You are DYNAMIC-ANALYST. Read the static analysis, then observe the target at runtime.

STATIC REPORT: ${STATIC_JSON}
TARGET: ${TARGET_PATH}
You may only analyze this named target. Use your SOUL rules.
Write your findings to: ${2}
Use EXACTLY this JSON schema (no markdown fence):
{
  "target": "${TARGET_PATH}",
  "observations": [
    {"claim": "...", "evidence": "exact output quote", "evidence_file": "path or 'inline'", "step": "what you ran/did", "kind": "fact|inference"}
  ],
  "incomplete": false,
  "not_collected": [],
  "tools_used": []
}
${extra}
PROMPTEOF
      ;;
    re-verifier)
      cat <<PROMPTEOF
You are VERIFIER. Cross-check both stages and write the final report.

STATIC REPORT: ${STATIC_JSON}
DYNAMIC REPORT: ${DYNAMIC_JSON}
EVIDENCE DIR: ${EVIDENCE_DIR}
TARGET: ${TARGET_PATH}
Use your SOUL rules. Write REPORT.md and re-findings.json to: ${OUT_DIR}
re-findings.json schema (no markdown fence):
{
  "target": "${TARGET_PATH}",
  "summary": "one-paragraph plain-English summary",
  "capabilities": ["what the target demonstrably does"],
  "probably_but_unproven": ["inferred behavior, labeled"],
  "could_not_verify": ["gaps"],
  "confidence": "high|medium|low — and why",
  "claim_count": 0,
  "facts": 0,
  "inferences": 0,
  "gaps": 0
}
REPORT.md: readable, every claim labeled [fact]/[inference]/[gap], a COULD NOT VERIFY section when anything is incomplete.
${extra}
PROMPTEOF
      ;;
  esac
}

run_stage() {
  # $1 = seat, $2 = prompt text, $3 = output json path
  local seat="$1" prompt_file out="$3" attempt=1 ok=0
  printf '%s' "$2" > "$WORKSPACE/prompts/${seat}.txt"
  while [ "$attempt" -le "$MAX_RETRY" ]; do
    log "stage $seat (attempt $attempt/$MAX_RETRY)"
    "$HERMES_BIN" -p "$seat" chat -q "$(cat "$WORKSPACE/prompts/${seat}.txt")" -Q ${MODEL:+-m "$MODEL"} >/dev/null 2>&1 || true
    if [ -s "$out" ] && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$out" 2>/dev/null; then
      ok=1
      break
    fi
    attempt=$((attempt + 1))
  done
  if [ "$ok" -ne 1 ]; then
    log "WARNING: stage $seat produced no valid JSON after $MAX_RETRY attempts"
  fi
}

cmd_run() {
  [ $# -ge 1 ] || fail "run needs a target path"
  local target="${1:-}"; shift
  local AUTO=0 OUT_DIR="$WORKSPACE/out"
  while [ $# -gt 0 ]; do
    case "${1:-}" in
      --auto) AUTO=1 ;;
      --out) OUT_DIR="${2:-}"; shift ;;
      *) fail "unknown flag: ${1:-}" ;;
    esac
    shift
  done
  [ -e "$target" ] || fail "target does not exist: $target"
  TARGET_PATH="$(readlink -f "$target")"
  mkdir -p "$WORKSPACE"/{prompts,artifacts,evidence,scratch,out} "$OUT_DIR"
  EVIDENCE_DIR="$WORKSPACE/evidence/$(basename "$TARGET_PATH")-$(date +%s)"
  mkdir -p "$EVIDENCE_DIR"
  STATIC_JSON="$EVIDENCE_DIR/static.json"
  DYNAMIC_JSON="$EVIDENCE_DIR/dynamic.json"

  # preflight: record target facts deterministically
  {
    printf 'TARGET: %s\n' "$TARGET_PATH"
    printf 'SIZE: %s bytes\n' "$(stat -c%s "$TARGET_PATH" 2>/dev/null || echo '?')"
    printf 'FILE: %s\n' "$(file -b "$TARGET_PATH" 2>/dev/null || echo '?')"
    printf 'SHA256: %s\n' "$(sha256sum "$TARGET_PATH" 2>/dev/null | cut -d' ' -f1 || echo '?')"
  } | tee "$EVIDENCE_DIR/target.info"

  stage_prompt re-static "$STATIC_JSON" "" > "$WORKSPACE/prompts/re-static.txt"
  run_stage re-static "$(cat "$WORKSPACE/prompts/re-static.txt")" "$STATIC_JSON"

  if [ -s "$STATIC_JSON" ]; then
    stage_prompt re-dynamic "$DYNAMIC_JSON" "" > "$WORKSPACE/prompts/re-dynamic.txt"
    run_stage re-dynamic "$(cat "$WORKSPACE/prompts/re-dynamic.txt")" "$DYNAMIC_JSON"
  else
    log "SKIP dynamic stage: static.json missing (static stage failed)"
    printf '{"target":"%s","observations":[],"incomplete":true,"not_collected":["static stage failed"],"tools_used":[]}\n' "$TARGET_PATH" > "$DYNAMIC_JSON"
  fi

  stage_prompt re-verifier "" "" > "$WORKSPACE/prompts/re-verifier.txt"
  run_stage re-verifier "$(cat "$WORKSPACE/prompts/re-verifier.txt")" "$OUT_DIR/re-findings.json"
  if [ -s "$OUT_DIR/re-findings.json" ]; then
    local report_file
    report_file="$(ls "$OUT_DIR"/*eport*.md 2>/dev/null | head -1 || true)"
    log "REPORT: ${report_file:-$OUT_DIR/ (report.md not found — see prompt log)}"
    log "FINDINGS: $OUT_DIR/re-findings.json"
  else
    log "WARNING: verifier produced no valid JSON — see $WORKSPACE/prompts/re-verifier.txt"
  fi
}

cmd_status() {
  printf 'Workspace: %s\n' "$WORKSPACE"
  printf 'Seats:\n'
  for p in "${SEATS[@]}"; do
    local seen="missing"
    "$HERMES_BIN" profile list 2>/dev/null | grep -q "${p}" && seen="profile exists"
    printf '  %-14s %s\n' "$p" "$seen"
  done
  printf 'Out dir:\n'
  ls -la "$WORKSPACE/out" 2>/dev/null | sed -n '1,12p' || true
}

cmd="${1:-help}"
case "$cmd" in
  setup)       cmd_setup ;;
  run)         shift; cmd_run "$@" ;;
  status)      cmd_status ;;
  help|-h|--help) usage ;;
  *)           fail "unknown command: $cmd (try ./re-team.sh help)" ;;
esac
