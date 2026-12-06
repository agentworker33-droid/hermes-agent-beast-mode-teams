#!/bin/bash
# Measure the REAL RAM cost of one agent run on this host.
#
#   bash ram_probe.sh <profile> [prompt]
#
# Prints: resident gateway cost before, the PEAK MB spawned by the run itself, and the
# process count at peak (must be 1 for a one-shot run), then resident cost after.
#
# WHY the before/after PID-set diff and NOT a PID-descendant walk:
# walking the tree from the launched PID reels in long-running gateways via a stale or
# reparented parent and over-counts wildly (reported 2.9 GB for a run that peaked at
# 461 MB). Snapshot the hermes PIDs first, then sum only PIDs present during the run and
# absent before it -- filtering BOTH snapshots to comm ~ /hermes/.

PROFILE="$1"
PROMPT="${2:-Reply with exactly: ok}"
[ -z "$PROFILE" ] && { echo "usage: bash ram_probe.sh <profile> [prompt]"; exit 2; }

BIN=$(command -v hermes || echo "$HOME/.hermes/hermes-agent/venv/bin/hermes")
echo "=== profile: $PROFILE ==="
echo "binary: $BIN"

ps -eo pid,comm --no-headers | awk '$2 ~ /hermes/ {print $1}' | sort -n > /tmp/rp_before.txt
echo "resident hermes procs before: $(wc -l < /tmp/rp_before.txt)"

echo "--- resident cost (always-on gateways) ---"
ps -eo pid,rss,comm --no-headers | awk '$3 ~ /hermes/ {printf "%8.0f MB  pid %s\n", $2/1024, $1}' | sort -rn | head -8

"$BIN" --profile "$PROFILE" chat -q "$PROMPT" >/tmp/rp_out.txt 2>&1 &
LAUNCH=$!
PEAK=0
while kill -0 "$LAUNCH" 2>/dev/null; do
  ps -eo pid,rss,comm --no-headers | awk '$3 ~ /hermes/ {print $1, $2, $3}' | sort -n > /tmp/rp_now.txt
  NEW=$(awk 'NR==FNR{b[$1]=1; next} !($1 in b){s+=$2; n++} END{printf "%d %d", s/1024, n}' \
        /tmp/rp_before.txt /tmp/rp_now.txt)
  V=${NEW%% *}
  if [ -n "$V" ] && [ "$V" -gt "$PEAK" ]; then PEAK=$V; echo "$NEW" > /tmp/rp_peak.txt; fi
  sleep 1
done

echo "PEAK_SPAWNED_MB=$PEAK  (procs at peak: $(cut -d' ' -f2 /tmp/rp_peak.txt 2>/dev/null))"
echo "  -> procs at peak should be 1. Higher means you counted something already running."
echo "--- result (first 2 lines) ---"; head -2 /tmp/rp_out.txt
echo "--- resident after (gateways should still be up) ---"
ps -eo pid,rss,comm --no-headers | awk '$3 ~ /hermes/ {printf "%8.0f MB  pid %s\n", $2/1024, $1}' | sort -rn | head -8
