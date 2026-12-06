---
name: ephemeral-agent-team-scripts
description: Use when making a low-RAM shell-script agent team.
---

# Ephemeral Agent Team Scripts

## When to use
- User asks for an "AI team" to run on HIS machine and has limited RAM — deploying persistent profiles + gateways (the onboard-*.sh customer pattern) is too heavy. Default to ephemeral one-shot agents.
- User wants a deployable script product (hand to a company/friend) built on the same pattern: `research-swarm.sh` (research), `content-engine.sh` (content pipeline), `soc-team.sh`, `pentest-team.sh` are the canonical examples in `~/`.

## The pattern
1. **Each agent = one `hermes chat -q` process** with a self-contained prompt. The prompt must carry the full brief (brand voice, plan, file paths, format spec) because the agent has no conversation memory — **but it is still a full Hermes agent: it has tools, can read the filesystem, and can recall memory.** It knows what its prompt says PLUS whatever it chooses to go look up. Never assume it is sandboxed to the prompt.
2. **Lanes run with a CONCURRENCY CAP, not all at once.** Each lane is a full agent process (~200-500 MB RSS, measured), so fan-out is a RAM decision, not a style choice. Launch through a throttle that waits on the OLDEST pid before starting the next, and expose it as an env/flag override: `while [ "${#pids[@]}" -ge "$MAX_PAR" ]; do wait "${pids[0]}"; pids=("${pids[@]:1}"); done`. Wait on the oldest by pid rather than `wait -n` — `wait -n` reaps a job you can no longer `wait <pid>` for, which destroys the per-lane exit-status accounting. Default the cap to 2. Unbounded fan-out (7 lanes) got a cron worker OOM-killed on an 11 GB box with no swap, leaving seven header-only lane files and no error surfaced to the owner. Isolated output files still give structural independence — the cap does not weaken it.
3. **One synthesizer call** reads all lane files and writes the final artifact. Summaries in, not raw dumps.
4. **Two shapes, and they have different persistence costs.** (a) *Pure one-shot* — `content-engine.sh`, `research-swarm.sh`: no profiles, no gateways, nothing persists, only workspace files. (b) *Profile-backed* — `soc-team.sh`, `pentest-team.sh`, `agentic-coding-team.sh`: `setup` runs `hermes profile create <name> --clone` and writes a role `SOUL.md`, then `run` invokes each role as `hermes -p <profile> chat -q … -Q` **sequentially**. Shape (b) costs DISK, not resident RAM: a profile is just a config directory, and a gateway is what actually holds RAM 24/7 — none of these scripts reference gateways (`grep -c gateway` = 0). Sequential profile agents also cannot OOM the way parallel lanes can. When explaining this to the user: the shell script sequences the roles; the handoff is a FILE on disk, not agent-to-agent chat; the agents never know each other exist; each process starts, does one job, exits.

## Sizing the host — the measured RAM profile (measure, never estimate)

When the user asks "how much RAM does the team use" or "will this fit on <box>", answer with
MEASURED numbers for that host. Run `scripts/ram_probe.sh <profile>` — numbers below are from
Dalton's 11 GB Linux box and are a starting reference, not a substitute for measuring.

| What | Cost |
|---|---|
| One always-on profile (`gateway run`), ordinary profile | ~200 MB resident (197–222 MB observed) |
| A `boss`-type profile | ~540 MB resident |
| A profile loaded with MCP servers + the full skill set | ~890 MB resident |
| One agent DOING work (one-shot run) | **~460 MB, exactly ONE process** |

- **Agents work one at a time.** A cron job fires a single one-shot process: it wakes, does
the job, writes its output, exits. Handoffs are files on disk. Peak RAM is therefore never
N×agents — it is one run stacked on the resident gateways. Say this plainly; it is the
reassuring half of the answer and it is true.
- **The additive cost is the GATEWAYS, not the agents.** A team wired the customer-deploy way
(one systemd gateway per agent) costs N×~200 MB resident. A team with 1–2 always-on seats and
the rest schedule-only costs ~200–400 MB resident. When asked, give BOTH numbers — the full
number and the lean one — then recommend the lean one.
- **Watch for a DUPLICATE gateway service in customer deploy scripts.** The per-agent loop
  creates `hermes-<business>-<agent>.service` for every agent, and then a separate
  `hermes-<business>-gateway.service` runs the same orchestrator profile a second time. Both
  use `--replace` (kill-the-other-instance), so the two units for one profile restart-fight.
  Rule: exactly one service per profile. If a dedicated gateway service exists, exclude its
  profile from the per-agent loop instead of running both.
- **Design rule: 1–2 always-on seats.** Only the seat that must watch something continuously
and the seat the owner messages need to stay resident. Everything else is schedule-only and
idles at zero.
- **Peak varies with profile WEIGHT, so budget the ceiling.** A lean profile measured 165 MB
peak; a profile carrying many skills + cron jobs measured 461 MB. Quote the heavy number as
the planning figure and the light one as best case — seats that drive a browser sit at the top.

### Gateway vs no-gateway — "does this make it a worse team?"

The question always comes. Answer it as a trade, not a downgrade, and answer the memory part
first because it is the one that actually worries the owner.
- **A profile with NO gateway runs fine as a one-shot — verified.** Ran `hermes --profile
exec-assistant chat -q …` on a profile with no gateway process: it answered correctly, peaked
at 165 MB, and left the resident hermes process count unchanged (7 before, 7 after). A gateway
is not a prerequisite for using a profile; it is only what makes the profile *reachable*.
- **You KEEP identity, instructions, skills, and MEMORY.** Memory lives in the profile's
on-disk DB, not in the process, so the team still remembers prior prospects, past replies, and
per-vertical results across runs. Nothing important is lost by dropping the gateway. (This is
what makes a no-gateway prospecting team safe: a team that forgot who it emailed would spam
the same people twice. Recall the state from disk, don't hold it in a process.)
- **You LOSE exactly three things:** instant inbound (a reply is seen at the next poll, ~30 min
— fine, arguably better for cold email, which should not be answered in 5 seconds like a bot);
the ability to just message the team and get a live reply (you run `./team.sh status` instead);
and live supervision (logs instead of a running process). All three matter only for teams that
must be REACHED — phone answering, inbound SMS, live chat. Batch work (find → qualify → write →
send) does not need them.
- **You GAIN zero idle RAM, crash isolation (one seat dying cannot touch the others), and no
OOM risk.** Say this plainly: for batch work the no-gateway shape is the *better* architecture,
and a gateway can be added later to a single profile as one systemd unit if a customer ever
needs the team reachable.
- **Keep the reply-watcher on a tight schedule** (every 10–15 min in business hours) so an
interested reply still gets booked fast. That is a cron setting, not a reason to run a gateway.
- **"Ephemeral" describes the PROCESSES, not the machine.** When the owner asks whether a
hosted team is "also ephemeral on the little box", separate the three layers explicitly: the
host runs 24/7 permanently; the agent processes are ephemeral (cron fires → seat boots → work
→ exit); the data is permanent (lists, memory, sent-history on disk). On a 4 GB host the
ephemeral shape is not a preference, it is what makes the host viable at all.

### Zero swap is the real fragility on Dalton's box
His 11.6 GB EliteBook (i5-4300U, 2013) runs **no swap at all** while running 7 gateways — so
RAM exhaustion is an instant SIGKILL, not a slowdown, and the kernel picks the victim. It has
already happened once (documented in `research-swarm.sh` line 48 as an OOM-killed cron worker,
with a matching `signal 9: SIGKILL` in `~/.hermes/logs/errors.log`). Adding 4–8 GB of swap is
the single cheapest fix; recommend it before adding any new load. Note also that journal/dmesg
OOM records need root — if you cannot pull them, say the incident is script-documented + log-
corroborated rather than claiming a kernel receipt.
- **The ready fix exists: `~/scripts/add-swap.sh`** (6 GB swapfile, automatic dd fallback for
  kernels that reject fallocate-created swap files, swappiness 10, fstab persistence, prints
  the undo command). It needs ROOT and this box has no passwordless sudo — hand the one-liner
  to Dalton to run; never attempt a sudo command yourself. Full recipe + rationale:
  `references/host-swap-safety-net.md`.

### Choosing the host (the question that always follows)

Decide from what ELSE runs on the box, and measure that baseline rather than trusting total RAM:
```bash
free -h
ps -eo rss,comm --sort=-rss --no-headers | head -12 | awk '{printf "%.0f MB  %s\n", $1/1024, $2}'
```
- **Headless Linux** — OS ~0.5 GB; a 7-seat team fits a 4 GB box with room to spare.
- **With a desktop GUI** — a modern desktop plus a browser eats 2.5 GB+ BEFORE any agent
starts (observed: plasmashell ~286 MB, kwin ~120 MB, Xorg ~59 MB, Chrome ~700 MB). On a 4 GB
box only the lean 1–2-gateway design fits.
- **Windows** — the OS plus WSL2 overhead makes a 4 GB host a non-starter.
- **Any second host must stay awake 24/7.** A sleeping laptop silently misses cron — the team
looks like it works until it quietly stops. Plugged in, lid set to never sleep, restart on
boot. State this out loud when recommending the host; it matters more than the RAM number.
- **A borrowed/consumer host has no snapshots.** Fine for a bounded trial; say so before the
user makes something customer-facing depend on it.

### Pitfall — a PID-descendant walk cannot measure this
Walking the process tree from the launched PID over-counts badly: it reels in long-running
gateways through a stale or reparented parent. One attempt reported 2.9 GB for a run that
actually peaked at 461 MB. Instead snapshot the hermes PIDs BEFORE the run, then sum only the
PIDs present during the run and absent before it — filtering BOTH snapshots to `comm ~
/hermes/`. Assert the process count at peak is 1; if it is higher, you are counting something
that was already alive.
- **Write probe scripts to a FILE and run them as `timeout <n> bash /tmp/probe.sh`,** rather
than inlining them in a terminal command. A foreground command containing `&` is rejected
outright, and multi-line shell is painful to correct in place.
- **Run the probe more than once if the first result looks impossible.** A number far above
the resident total is a measurement bug, not a finding.

## `set -euo pipefail` hazards — two bugs that made a team unrunnable
These scripts are written with `set -euo pipefail`, which turns ordinary shell sloppiness into a full abort. `bash -n` catches neither, and both leave a run that "looked like it started" with a half-written artifact. Smoke-run the script end-to-end before handing it over or wiring it into cron — a script that has never executed is not a script that works.
- **`grep … | head -N` is a SIGPIPE landmine.** When a source file has more matches than `head` wants, `head` exits, `grep` dies on SIGPIPE (status 141), `pipefail` propagates 141 as the pipeline status, and `set -e` kills the whole script. It fires on files nobody expects: a `/etc/cron.*` dump containing an embedded PGP key blob has hundreds of non-comment lines. Run best-effort collection inside a subshell that disables both, rather than appending `|| true` to every line: `( set +e; set +o pipefail; { …collection…; } > "$out" ) 2>/dev/null`.
- **`local a="$1" b="${a}"` is unbound under `set -u`.** Bash expands every word in a `local` before the locals exist, so a self-reference hits an unset variable and aborts. Split it: declare `local a b`, then assign on separate lines. Same trap in any compound assignment reading a variable it is simultaneously declaring.
- **A helper that reads `$1` crashes when called with no argument under `set -u`.** `need` (the missing-command guard) fired `line 51: $1: unbound variable` the first time a new script ran because `cmd_setup` called it bare. Call it with an explicit tool name (`need python3`) or default the parameter (`${1:-}`).
- **Smoke-run a new script BEFORE wiring it into anything** — several of these (unbound `$1`, SIGPIPE, heredoc-EOF) only surface at first execution, never in `bash -n`. `setup` on an ephemeral team is the cheap first exercise of the plumbing.
- **Guard variable-substituted paths in broad commands.** `find "$D" …` with an empty `$D` because a glob didn't match silently searches the whole home directory (worst case: hundreds of MB of paths into your context). Resolve the variable on its own line and bail if empty, or `cd` into the parent and glob there.
- **Separate "collection" from "analysis" failures.** A collector that dies mid-way still leaves a partial file that looks like evidence — and downstream the empty sections read as "nothing found" rather than "nothing collected". Re-run the collector standalone and assert the section count before trusting any finding built on it.

## Profile-backed security teams (`soc-team.sh`, `pentest-team.sh`)
- Pipeline: `setup` (idempotent: profiles + role SOUL.md + team `MESH-MAP.md`) → `run` (collect evidence → N specialists sequentially → orchestrator fan-in) → findings as typed JSON + a human-readable report.
- **Deterministic evidence collection is the load-bearing design.** The script gathers the facts with plain shell (`ss`, `lastb`, `crontab -l`, service list, secret-file `stat`, audit tails), writes ONE snapshot file, and the agents may only *interpret* it — never touch the live system. This costs zero tokens for collection, is reproducible, and makes every finding citable against a line number. Copy this shape for any audit-style team.
- **Loop each specialist with a JSON validation retry** (up to 3): accept the stage only if `python3 -c 'json.load(open(f))'` succeeds, else re-run that role. The file on disk is the deliverable; the chat reply is a 2-3 line summary.
- **The collector needs root for real coverage.** Run without it and the auth/sudoers/firewall sections come back empty — label the snapshot INCOMPLETE rather than reporting it clean, and say so in the delivered report.
- **A security team that has never been run is an untested tool, not a working one.** Report it that way until a sweep completes and produces findings.

## Content-engine pipeline (the stage ordering that works)
strategist → N writer lanes (parallel) → critic loop (bounded) → distributor (per channel) → analytics feedback.
- **Strategist** writes a weekly plan with topics in a MACHINE-PARSEABLE format (e.g. `Topic: <title>` lines) — the write stage greps that exact format to extract topics.
- **Writers** each draft one topic; the prompt names the absolute output file and the agent writes via its `write_file` tool.
- **Critic** reviews each draft and emits `VERDICT: APPROVE` or `VERDICT: REVISE` + numbered fixes; on REVISE the writer rewrites addressing the feedback. **Cap revisions (default 2) — an unbounded writer-critic loop burns tokens forever.**
- **Distributor** adapts an approved draft per channel (x thread / linkedin / blog); the prompt embeds channel rules (char limits, format).
- **Analytics** reads performance signal files and writes a feedback brief for the next strategist — closes the loop.
- **content-engine.sh's own write/review stages currently have NO concurrency cap** (unlike research-swarm's `RS_MAX_PAR`) — `cmd_write` and `cmd_review` spawn one full agent per topic in parallel, unbounded. Before scaling topics past 2-3 on the 11 GB no-swap box, add the same oldest-pid throttle (default cap 2); a 5-topic batch is ~2.3 GB of transient one-shot agents.

## Creating the seat profiles: bare, never `--clone`
- **Create seats with `hermes profile create <name> --no-alias` and NO `--clone`.** A bare
profile has no `config.yaml` and therefore **zero MCP servers**; measured one-shot peak was
**165 MB**. `--clone` copies the ACTIVE profile's `config.yaml` (the `default` profile carries
10 MCP servers) plus its whole skill set (278 skills) into every seat — that is what makes a
seat cost 3x more RAM, and it is easy to do by accident.
- `soc-team.sh` and `agentic-coding-team.sh` both use `profile create … --clone`. If you copy
their pattern, change it. Copying the scaffolding is right; copying the clone flag is not.
- Diagnose a suspiciously heavy seat with:
  `grep -c mcp ~/.hermes/profiles/<seat>/config.yaml` (0 = lean) and `ls ~/.hermes/profiles/<seat>/skills | wc -l`.
- Seats written by a script's `setup` should be regenerated on every `setup` run: put the
  `write_soul` calls OUTSIDE the "profile already exists" guard so an edited SOUL.md actually
  lands on existing seats. Otherwise a fixed prompt silently never reaches the deployed team.

## Giving bare seats a user-level CLI (no MCP, no RAM)
Bare seats are zero-MCP by design; give them a research capability without breaking that:
- **Install the tool into its own venv and symlink into `~/.local/bin`.**
  `python3 -m venv ~/<tool>-venv && ~/<tool>-venv/bin/pip install … && ln -sf ~/<tool>-venv/bin/<tool> ~/.local/bin/<tool>`.
  Every profile runs as the same user, so every bare seat can then call `<tool>` from the shell —
  zero MCP servers, zero resident RAM, negligible disk. (agent-reach and theHarvester both live this way.)
- **Teach the tool to ONLY the seats that need it**: copy its SKILL.md profile-local into
  `~/.hermes/profiles/<seat>/skills/<name>/`. Profile-local is invisible to other teams; installing
the same skill globally would pollute every profile's skill list.
- **npm-global installs land in `~/.npm-global/bin`, NOT on `PATH`.** After
  `npm install --global <pkg>`, symlink `~/.npm-global/bin/<binary>` into `~/.local/bin` or
  `command -v <binary>` fails even though the package installed. Check `npm prefix -g` and
  `ls ~/.npm-global/bin/` before declaring an npm CLI installed.
- **GitHub Python CLIs: pin a release tag that matches the box's Python.** The PyPI entry can be a
  stale stub (theHarvester on PyPI is 0.0.1 while GitHub ships 4.11.x), and the LATEST tag may
  demand a Python the box lacks (4.11.1 required >=3.14; 4.11.0 ran on 3.13). Read the
  `requires a different Python` error and install `<repo>@<older-tag>` instead of retrying main.
- **Installing is not proof the capability works — smoke the REAL operation on a REAL input.**
  `--version` passing only proves the binary runs; the operation has its own input rules (REA:
  `rea analyze` expects binaries/APKs, `analyze-javascript-application` accepts a DIRECTORY or
  `.asar`, not a single `.js` file — `rea analyze` on a bare HTML file fails `unsupported binary format`).
  Run the exact command the seat will use before wiring it into a prompt.

## Prospect-team wiring gates (sales-dev → ephemeral team)
- **An ephemeral team feeding a business flow has NO cron of its own.** The owning profile's cron is
  the only trigger. `prospect-team.sh` is launched by sales-dev's `Prospect Intelligence Refresh`
  (06:00) and its output is consumed there; `Prospect Team - Daily Builder` stays DISABLED. A
  separate team cron duplicates the launch and piles up unused drafts.
- **Real-email rule (non-negotiable):** a prospect is outreach-eligible only with a DIRECT human
  email (owner/manager/decision-maker). Generic inboxes (info@/office@/sales@/contact@/admin@/hello@)
  are NOT leads — set `contact_email: null`, flag `[GENERIC_EMAIL] needs decision-maker email`,
  route to stale/removal, never to outreach. The rule lives in the finder SOUL AND the owning
  cron prompt so both ends enforce it.
- **Login-gated research channels are OFF in the lean seats.** agent-reach Twitter/Reddit/FB/IG/LinkedIn
  need cookies not configured on the box; the seat SOULs must say "not available" rather than
  pretend to use them. Zero-config channels only (GitHub/YouTube/RSS/web).
- **theHarvester (`~/scripts/harvest-emails.sh`) is host discovery, not an email resolver, from a
  residential box.** Keyless sources (crtsh/hackertarget/rapiddns/commoncrawl) reliably return
  HOSTS; email-capable sources (intelx, rocketreach, tomba, securitytrails) need API keys; search
  engines block the residential IP. Keep it as host/subdomain context, do NOT wire it as the
  "resolve info@ → real email" step.

## `hermes cron create` takes the prompt POSITIONALLY — `--prompt` silently creates nothing
**This is a live bug in 11 of Dalton's `onboard-*.sh` customer deploy scripts.** They all call:
```bash
$HERMES_BIN --profile "$profile" cron create "$schedule" --name "$name" --prompt "$prompt" 2>/dev/null || echo "  warning"
```
`--prompt` is not a valid flag (verified on Hermes v0.21.0): argparse aborts with
`error: unrecognized arguments: --prompt …`. Because stderr is sent to `/dev/null` and the
failure is caught by `|| echo`, the operator sees only a soft "⚠️ Could not create … cron" and
the job count does not change — **the team deploys with zero scheduled jobs and looks fine.**
- Correct form — prompt is the second positional: `cron create "$schedule" "$prompt" --name …`
- Verify a cron was really created by READING THE JOB BACK, not by exit status:
  `python3 -c "import json;d=json.load(open('…/profiles/<p>/cron/jobs.json'));j=d if isinstance(d,list) else d.get('jobs',d);print(len(j))"`
  before vs after. A count that does not move means nothing was scheduled.
- General rule: **never `2>/dev/null` on a state-changing command.** Suppressing stderr on a
  create/delete hides exactly the failure you need to see.
- **The same bug also lived in the shared mesh lib** (`~/lib/graph-orchestration.sh`,
  `create_mesh_orchestrator_crons()` — 3 tier branches). Always grep the whole deploy tree
  for a flag you are fixing, not just the scripts: `grep -rn -- '--prompt' ~/onboard-*.sh ~/lib/`.
- After fixing local sources, RUN `~/deploy-onboard.sh` and then VERIFY ON THE VPS:
  `ssh root@YOUR_SERVER 'grep -c -- "--prompt" /opt/onboard-self-serve/onboard-*.sh /opt/onboard-self-serve/lib/graph-orchestration.sh'`
  — a local edit is not a customer fix until the VPS copy shows it.
- Audit cron coverage with the helper names used per script — HVAC uses `_cc`, others use
  `_cron_create`; one helper name does not cover every script. Parse `AGENTS=(...)` (quoted)
  and check each agent has >= 1 call before declaring a team complete.
- **A declared schedule is not an installed schedule.** A team can ship a `cron-schedule.yaml`
  (or any schedule file) that NOTHING consumes — verified: `onboard-vertical.sh` writes a
  full trading schedule (daily Donchian check, hourly monitor, watchdog) into a YAML with zero
  consumers and zero `cron create` calls; a customer team deploys looking complete and never
  checks the market. When auditing, trace the INSTALLER: a cron only exists if `hermes cron
  create` creates it or a real consumer reads the schedule file. A YAML written to `config/`
  is documentation, not a schedule.
- **Verify the team's RUNTIME ARCHITECTURE before writing a cron installer.** Profile-based
  teams (create Hermes profiles + gateways) can take `cron create --profile X`; jobcard/broker
  teams (SOUL files + jobcard YAMLs in a customer dir, NO Hermes profiles, no systemd units)
  CANNOT — the command fails on a profile that does not exist. A fix written for the wrong
  architecture must be reverted, not shipped. Check first whether the script creates profiles
  and services before assuming `--profile` works.

## Measuring processes: filter by `comm`, never by args text
`ps | grep <pattern>` matches the pipeline's OWN command line, so every check silently returns 1.
This burned several attempts at a simple "is any seat running?" question.
- Hermes processes have `comm` set to **`hermes`** (via prctl) — not `python`. Filter on that:
  `ps -eo pid,comm,args --no-headers | awk '$2 == "hermes" && /gateway run/'`
- An `awk` program containing the search pattern also matches itself; filtering on `$2 == "hermes"`
  excludes `awk`, `bash`, and the wrapper shell in one step.
- Sanity check the result: a bare `grep -c` that returns exactly `1` when you expect `0` is
  almost always self-matching, not a real process.
- **`pkill -f <pattern>` kills the calling shell too when the pattern appears in its own command string.** A foreground kill command like `pkill -f "agentic-coding-team.sh run"` matched the very shell/terminal call that invoked it (its full command line contains the pattern), SIGTERM-ing itself mid-call. For a run launched through `terminal(background=true)`, stop it with the process manager by session_id (`process_manage kill session_id=<id>`) instead of pkill; for unknown stray processes, match on a comm/args field that cannot be in the pkill command itself (e.g. `pkill -f 'ego'`), or list PIDs with `pgrep -af` first, read them, then `kill <pid>` them by number.

## `hermes profile create` hangs on a stale source-update marker
Symptom: `setup` creates the first 1-2 profiles then the next `profile create --clone` hangs for 10+ minutes, and every subsequent `hermes` command (even `--version`) says "a source update is unfinished; run `hermes update` from a shell to finish it". Root cause: a leftover `source-completion-pending` marker in `~/.hermes/installs/<id>/` from an interrupted desktop-app update; each profile-create spawns `source_completion.py --finish-update` which deadlocks in a wait loop, and a gateway-spawned cron scheduler worker can hold `.git/hermes-update.lock` so the CLI refuses work.
- Fix (documented in the hermes-agent skill): run `hermes update` (detached, e.g. `hermes update --yes --no-backup >> log 2>&1 &` via the terminal background flag) — it finishes the dependency tail and clears the marker. `hermes update --check` does the same tail-finish for free. Do NOT hand-delete the marker; the doc says rerun the update.
- Before killing "stuck" processes: read `head -1 .git/hermes-update.lock` and check whether that PID is a gateway-spawned cron scheduler worker (e.g. `cron.scheduler --external-worker-file`) — killing it pauses that profile's cron until the gateway respawns it. Kill only the `source_completion.py` chain (`pstree` from the lock owner first).
- After the update finishes, re-run `setup` — profiles already created are reused, so the burst resumes instead of starting over.

## Always-on rules (Dalton's gates)
- **Draft-by-default publishing.** No auto-publish without an explicit `--approve` flag. Default writes channel-ready copy to files for Dalton to review; he reviews/approves marketing assets before they go live.
- **Bounded loops everywhere** (critic max-rev, timeout wrappers) — the failure mode is cost, not correctness.
- **Guardrail: never emit the competitor domain** (`automatedagents.com`) in copy.
- **Model pin via env override** (`RS_MODEL` / `CE_MODEL`), default EMPTY so the seat uses its profile's `config.yaml` `model.default`. Do NOT hardcode a `:free` model id as the default — free-tier ids get retired by the provider (404) and every seat then fails until re-pinned. A bare profile inherits the global default (deepseek-v4-flash-0731 on nous), which is the reliable fallback; pin only via env when a run needs a specific model.
- Cron-safe: `--auto` flag skips interactive prompts; `set -u`; `bash -n` + `chmod +x` before handing over.
- Smoke-test ONE stage end-to-end before claiming done — a plan stage that produces a real file proves the `hermes chat -q` plumbing works.

## Pitfalls
- **Prompts must be fully self-contained** — the ephemeral agent has no conversation memory, no profile memory. Missing brand voice / paths / format spec = garbage output with no way to recover mid-run.
- **Keep plan output machine-parseable or the next stage can't find topics.** If extraction comes back empty, fall back to a `--topic` argument rather than silently writing nothing.
- **Foreground long scripts get pushed to background** mid-run when the user messages — don't kill blindly; check whether the output file was actually written first (it often was, and the run is already done).
- **Verify lane files non-empty** after `wait` (count `-s` files) — nonzero exit is not the only failure mode; a lane can exit 0 having written nothing.
- **Don't let parallel lanes share one output file** — writes clobber each other; one file per lane (slug the lane name).
- **NEVER give an intermediate artifact and a final artifact the same filename pattern.** In content-engine the critic verdict and the revised draft both used `$outfile.rev$N.md`; at rev 2 the critic's REVIEW overwrote the rewritten draft, and the approve path copied that file into the publishable slot — so `distribute --approve` would have posted a critic's review of the content as the content. Give every artifact role a distinct suffix (`.critic-rN.md` vs `.draft-rN.md`) and add a content guard (reject files whose head matches `critic.? review`) before any copy into a final/publishable slot.
- **A substring approve-gate silently ships unapplied edits.** `grep -qi "VERDICT: APPROVE"` matched `VERDICT: APPROVE (with two line edits before posting)` — so the draft shipped with the critic's required fixes never applied. Require a CLEAN verdict: extract the verdict line, strip markdown/punctuation, and accept only an unqualified `VERDICT: APPROVE`; anything qualified falls through to the revision loop.
- **Ephemeral agents are NOT context-free — they are full Hermes agents with tools and memory.** The prompt carries the brief, but the agent can still read the filesystem, run tools, and recall memory. In content-engine the strategist surfaced accurate, specific project details (a real portal pricing-vocabulary bug documented in `app.py` line 659 with the correct $750/$5,000 prices, and the real dynamically-counted 27-check validator in `validate-onboard.sh`) that were never in its prompt — it went and looked. Consequence: **before calling an agent's specific claim fabricated, grep the repo, backups, and history for it.** A narrow `grep` of one directory is not proof of fabrication.
- **The real risk with a well-informed agent is topical judgment, not truth.** Because the strategist could see internal history, it proposed PUBLIC marketing posts about the company's own live pricing bug and a website-auto-edit incident. The content may be factually correct and still be the wrong thing to publish. When a pipeline can see internal context, gate what it may *use as a topic*, not just whether it's accurate.
- **A strict critic legitimately blocks everything on a weak model.** With max-rev 2 and a free model, 0/5 drafts reached a clean approve — the correct outcome (nothing published), but it means `distribute` cannot run until a human picks a piece. Treat "0 approved, N need human eyes" as a valid, honest run result rather than a failure to fix by loosening the gate.
- **Security/audit teams produce DECISIONS, not edits.** Deliver the verdict, the evidence line numbers, the ranked fixes, and the explicit INCOMPLETE caveat — then stop. Do not `chmod`, rotate credentials, touch firewall/broker policy, or comment out cron entries off the back of a report: those are the owner's calls, and for this user security changes require analysis + recommendation FIRST with an explicit go-ahead. State plainly what was verified as good, since a report that only lists problems reads as a compromised machine.
- **"Collection failed" and "nothing found" look identical downstream.** An empty auth/firewall section is a visibility hole, not evidence of safety — say so in the report and in the summary you give the owner.

## Collect-monthly-review research cadence (2026-09-19)
When research crons keep producing weekly proposals that Dalton has to triage, the fix is to
separate COLLECTION from REVIEW — collect cheap and noisy, review hard and once. This replaced
the weekly mesh-fold proposal crons (trading + 8 verticals + 2 intel crons).
- **Collectors run on their normal schedule, append to a shared monthly ledger, respond
  `[SILENT]`.** Each fold cron runs `research-swarm.sh` with a per-team lanes file
  (`~/.hermes/research-swarm/vertical-lanes/<team>.txt`, `--limit 2 --max-par 1` for RAM),
  verifies findings against the real shipped script, appends to
  `~/.hermes/research-findings/YYYY-MM.md`, and delivers nothing. `[SILENT]` suppresses the
  weekly delivery — the noise is gone.
- **One monthly review cron reads the ledger, re-verifies, ranks, and presents a shortlist.**
  The `monthly-mesh-fold-review` cron (1st of month) re-checks every fold-candidate against
  current shipped state (no phantom endpoints, no duplicate R#, nothing already shipped),
  ranks the top 5-8, and delivers team → improvement → what changes → gate → verdict for
  Dalton to pick. It NEVER implements — implementation happens in a normal session after
  approval.
- **Urgent findings bypass the queue.** A real bug, security hole, or pricing mismatch gets
  fixed now, not batched to month-end. Classify every finding urgent (fix immediately) vs
  improvement (batch).
- **The ledger is the single source of truth** — one file per month, append-only, so the
  monthly review sees everything from every team in one place. Seed it with already-implemented
  folds so the first review isn't empty.
- **This also stops auto-apply.** The trading intel cron previously auto-applied findings to
  templates; collect-mode routes everything through Dalton's monthly approval instead. The
  verified flagship team (bull) gets NO silent changes from unvalidated research, ever.

## Ephemeral BURST versions of persistent teams (contract-review-burst.sh, strategy-lab.sh)
When the user asks "can I make team X ephemeral/temporary?", the answer is decided by the
WORK, not the roster: burst work (a batch of contracts Monday, nothing Tuesday) → ephemeral;
continuous inbound needing SLA → persistent. When building the burst version of a persistent
squad:
- **Drop the liveness/surveillance roles.** The persistent team's Monitor (or orchestrator
  watcher) exists to watch a 24/7 team's crons and edges; a burst run has no liveness to watch.
  Keep only the roles that do the actual work, then fan out stage-by-stage with typed JSON on
  disk and retry-on-invalid-JSON (same as soc-team.sh).
- **Feed batch inputs by copying them into the workspace and flattening text** (`.txt`/`.md`
  via `cat`, `.pdf` via `pdftotext`, `.docx` via python-docx) into one `contracts.all.txt` for
  the agent prompts; bail if nothing readable. Agents write deliverables to `artifacts/*.json`;
  the orchestrator role fans in and writes the final REPORT.

A **strategy find+backtest burst team** (`~/strategy-lab.sh`) makes the trading-backtest-integrity
discipline the TEAM ITSELF instead of a review step: Cycle-Locator (where are we in the ~4yr BTC
halving/rainbow cycle + maturity read) → Strategy-Ideator (4-6 parameterized candidates fitted to
that cycle) → Backtester (writes and RUNS real Python against the local daily CSVs, costs
modeled) → **Skeptic with veto** (attacks every backtest: lookahead, survivorship, overfitting,
costs, first-half-vs-second-half edge decay, cycle dependency) → Reporter (ranked findings, honest
haircut label). The skeptic-veto stage is the load-bearing gate: any strategy flagged DECAYED or
BUSTED must appear flagged in the final report — no burying. This makes the user's "market is
maturing" concern a measured quantity (edge decay in the recent window) instead of a vibe.

## Health-monitor teams: deterministic collector + LLM report seat
For any team that watches a system (fleet health, uptime, cron freshness), split the work by what is a FACT vs what is JUDGMENT:
- **The collector is deterministic (bash/python, NO LLM).** Health checks are binary facts (disk %, log mtime vs expected schedule, process alive). Letting an LLM run them invites hallucinated numbers. The collector writes one FACTS-latest.json with per-check status (ok/warn/crit/unknown) + evidence, and the LLM may only interpret it.
- **The report seat is the only LLM.** It reads the facts json and writes the brief. Hard rule in its SOUL: every number it prints must appear in the facts file; a fact the collector marked "unknown" goes in a "could not verify" section, never in healthy/needs-attention. This is the same "collection failed ≠ nothing found" discipline as the security teams, applied to monitoring.
- **A deep-dive seat investigates on demand.** When a check fails, a separate investigator reads the facts + the actual logs and writes a root-cause findings file (expected vs saw, evidence cited, [fact] vs [inference], ONE most-likely fix for a human to decide). It never fixes — it diagnoses.
- **Reboot-aware freshness.** A box reboot wipes /tmp logs; a missing /tmp log right after boot is expected, not a fault. Read `/proc/uptime` into the facts and treat a missing /tmp log as ok-with-note when boot is recent, warn otherwise.
- **0-byte redirect logs are a false signal.** A cron line `>> /path` that the script never writes to (it logs internally) leaves a 0-byte file with a stale mtime — looks dead, isn't. Keep a LOG_OVERRIDES map (script basename → its real log) and treat a 0-byte log as "info, check the real log" not crit.
- **Watch the agent-fleet crons too, not just system crontab.** Hermes-managed jobs live in per-profile `cron/jobs.json` + `executions.db`. Parse those files directly (cheap, no CLI boot per profile) and flag jobs whose last 24h execution failed — this is how a fleet-wide dead-model outage surfaces as one warn instead of N silent failures.

## Canonical scripts (read these before rebuilding)
- **Never assert a team script is missing from memory — check disk first.** The fleet grows by accretion (research-swarm.sh, strategy-lab.sh, content-engine.sh, contract-review-burst.sh, …); claiming "we never built that" when the script exists costs trust and derails the session. `ls -la ~/*.sh` before answering any "do we have a …" question, and re-read the script's `--help`/presets before describing its capabilities.
- `~/research-swarm.sh` — generic N-lane research swarm (presets: market/competitors/jobs/custom; `RS_LANES_FILE` for custom lanes). Lane fan-out is capped by `RS_MAX_PAR` / `--max-par` (default 2).
- `~/content-engine.sh` — full strategist→writer→critic→distributor→analytics pipeline, draft-gated.
- `~/soc-team.sh`, `~/pentest-team.sh` — profile-backed defensive/authorized-security teams (sequential agents, read-only evidence snapshots, pentest gated by a hard `scope.txt` allowlist that refuses out-of-scope targets).
- `~/agentic-coding-team.sh` — profile-backed Architect → Tech Lead → Developer pipeline with typed JSON handoffs and per-stage feedback pauses.
- `~/contract-review-burst.sh` — ephemeral burst version of the legal-contract-review squad (clause-extractor + compliance-checker → contract-reviewer + risk-flagger → negotiation-drafter → redline-manager). Privilege/confidentiality rules from the shipped SOULs apply verbatim.
- `~/strategy-lab.sh` — ephemeral find+backtest strategy team (cycle-locator → ideator → backtester → skeptic-veto → reporter), runs REAL Python against local `backtest_timeseries.csv` / `*_daily.csv`.
- `~/war-room.sh` — decision committee: 5 voices (analyst, operator, buyer, risk, skeptic) research in parallel, each writes a one-page brief, then a chair reads all five and writes a DECISION.md (recommendation, conditions, kill-criteria, consensus vs dissent, labeled assumptions). The skeptic seat is mandatory — no yes-men. Voices are told to label every claim [fact]/[estimate]/[assumption] and to disagree openly; the chair must represent dissent, not paper it over.
- `~/re-team.sh` — ephemeral 3-seat RE team (re-static → re-dynamic → re-verifier, sequential bare profiles, typed JSON handoffs, retry-on-invalid-JSON, verifier cross-checks every claim against evidence; authorized-target only. Smoke-verified 2026-11-10 on a toy vault app: 15 claims/12 facts/2 gaps labeled).
- `~/fleet-health.sh` — health monitor: a DETERMINISTIC collector (bash/python, no LLM — health checks are facts, not opinions) writes FACTS-latest.json, then one LLM report seat writes a one-page brief that may only quote numbers present in the facts file. An on-call `deep-dive` seat investigates a specific failing check. Nightly cron. This is the canonical "facts are collected, not hallucinated" shape for any monitoring/audit team.

## The one-harness-N-lanes pattern (agentic-coding-team.sh, 2026-09-19)
When the user wants "all the team ideas" as one tool instead of N scripts, parameterize a single
profile-backed pipeline with a LANES table instead of forking the script per team. This is how
`agentic-coding-team.sh` became one harness with 18 lanes in four groups:
- **Factory lanes** (the original 11): code, content, agent-factory, migration, test-harness,
  data-wrangling, integration, paper-to-production, adversarial-audit, legacy-translator,
  incident-postmortem.
- **Meta lanes** (Grok-derived, one sitting): prompt-eval (Baseline-Definer→Variant-Generator→
  Judge), debug (Reproducer→Root-Cause-Hunter→Fix-Verifier), code-review (Diff-Reader→Critic→
  Maintainability-Judge). Each is a real ~5-line table entry; a lane is cheap, but an unproven
  lane is dead weight — prove each on a real task before trusting it.
- **prompt-eval is a META lane: it writes a better prompt, it does NOT execute the prompt's task.** Routing a research ask through `--lane prompt-eval` outputs an improved prompt, not research results. When the user wants both, the flow is two steps with an approval gate in between: (1) prompt-eval produces the improved prompt (find it in the run workspace JSON handoff), (2) STOP and show it to Dalton — he approves the prompt before any execution ("let me approve the prompt before step 2"), (3) run the approved prompt through the actual execution tool (research-swarm.sh / strategy-lab.sh). State this plan at launch — "step 1 improves the prompt, then you approve, then step 2 executes" — or the user reasonably assumes the lane is doing the real work and asks why a research run is only editing prompts.
- **Design/intel lanes**: architecture-spike (Requirements-Clarifier→Option-Generator→
  Decision-Recorder, ADR-style gate), competitive-intel (Fingerprinter→Comparator→Gap-Analyst,
  fact-checked-matrix gate).
- **Team-mirror lanes**: soc-sweep (Log-Scanner→Threat-Hunter→Hardening-Auditor),
  prospect-outreach (Prospect-Finder→Qualifier→Copy-Writer). These are 3-role lightweight
  stand-ins — the full standalone scripts (`soc-team.sh` 5 agents, `pentest-team.sh` 5,
  `prospect-team.sh` 7, `content-engine.sh` 4 stages) remain the real tools with their own
  orchestrators and gates.

**"Make a lane for team X" is ambiguous — clarify the shape before building.** For this user it
has meant two DIFFERENT things and both require distinct work: (a) a 3-role factory pipeline in
the harness (what `run --lane` executes), or (b) an EPHEMERAL version of a full multi-agent
squad (5-7 roles, one-shot `hermes chat -q` calls, zero resident RAM). Do not mirror a
multi-agent squad as a 3-role lane and report it done as "lanes for the SOC team" — that
conflates the two shapes. Ask which he means, or state the trade explicitly.

**Ephemeral vs persistent for a team is decided by the WORK, not the roster.** Burst work (review
20 contracts on Monday, nothing Tuesday) → ephemeral wins: spin up the N one-shot roles, feed
the batch, JSON handoffs, die. Zero cost between runs. Continuous work (inbound contracts all
day needing SLA response) → persistent wins: ephemeral spin-up adds seconds of latency to every
inbound. Sold teams stay persistent (that IS the product); an internal-use or demo version of
the same team can be ephemeral and doubles as a demo of the sold team.
- **The LANES table is four parallel associative arrays** keyed by lane name: `LANE_ROLES`
  (pipe-separated stage1|stage2|stage3), `LANE_GATE` (the machine-checkable pass condition),
  `LANE_HANDOFF` (final JSON contract filename), and per-lane stage filenames. Add a
  `lane_valid()` guard and a `lanes` command that prints roles + gate per lane.
- **CLI: `run --lane <name> "<task>" [--auto]`** (or `NG_LANE` env). Parse `--lane` in the
  run loop, validate, then split `LANE_ROLES[$lane]` on `|` into R1/R2/R3 and inject the lane's
  gate into every stage prompt so the final stage knows what "done" means.
- **Keep the baseline lane byte-identical.** The `code` lane must resolve to the ORIGINAL
  handoff filenames (`arch_spec.json`/`tech_plan.json`/`implementation.json`) so existing
  SOUL.md + MESH-MAP docs stay accurate. Give the baseline lane its own `LANE_STAGE1/2`
  entries; other lanes use generic `stage1.json`/`stage2.json`. A refactor that renames the
  baseline lane's handoff files silently breaks the SOUL contracts that still reference them.
- **Heredoc terminators must sit at column 0.** When a patch indents a `<<EOF` block's closing
  `EOF`, `bash -n` fails with "here-document delimited by end-of-file" — `<<EOF` (not `<<-EOF`)
  requires the terminator unindented. After any multi-line prompt edit, `bash -n` the script
  and grep for stray `EOF` indentation before smoke-running.
- **Smoke-run the baseline lane end-to-end before claiming the harness works.** A full
  3-stage run that produces the artifact and passes the lane's gates (compile, run-and-assert,
  lint, hygiene, diff-review) proves the `hermes -p <profile> chat -q` plumbing + lane
  injection both work. A foreground `timeout` on the run kills the child mid-stage — run it in
  the background and poll the workspace for the final handoff instead.
- **agent-factory lane PROVEN 2026-10-07** — first-ever agent-factory run (toy onboard-lawn-care.sh,
  3-agent team) completed end-to-end in ~20 min with valid JSON handoffs at every stage. The
  Validator stage wrote its OWN 17-check verify-*.sh (negative tests: phantom agent, duplicate
  schedule, leftover __TOKEN__ all produce exit 1), read real production conventions
  (~/onboard-customer.sh) and self-corrected a pricing mismatch ($199/$499/$1,499 →
  $350/$750/$2,500), dry-ran a sandboxed deploy with a mock hermes, and NEVER ran
  validate-onboard.sh (it provisions live teams — correct restraint). Independent re-verification
  passed: bash -n, 3 distinct _cron_create calls, 3 mesh edges, no placeholders, validator
  17/17. Scope of proof: DEV MODE only (no proving-ground/broker/Twilio/systemd/OMH/mesh-
  orchestrator — deliberately excluded); a FULL production vertical through this lane is still
  untested and would need the real validator on a throwaway VPS.
- **agent-factory lane ALSO proven for TIER-SCALED ROSTERS 2026-10-07** — second run built
  onboard-lawn-care-tiers.sh with AGENTS_STARTER(3)/AGENTS_PRO(4)/AGENTS_INDUSTRY(6) and
  runtime tier selection; its self-written verify-*.sh passed 59/59 incl. a 9-mutation negative
  battery (dup cron name/schedule, superset violation, phantom agent, wrong roster size, pricing
  drift, __TOKEN__, missing INBOX all exit 1) and positive dry-runs proving cron count == roster
  size per tier (3/4/6), no out-of-roster crons, 6 INBOX + 6 mesh edges on every tier. So the lane
  CAN build our real product shape (core + tier-gated satellites). Still DEV MODE only; the
  built-in phantom-agent gate assumes one roster, so a tiered spec MUST tell the Validator to
  check per-tier arrays or it will flag valid teams as broken.
- **Independently verify a lane's claimed output before reporting success — a PASS line in the
  lane's own report is not evidence.** After a data-wrangling run "verified" its own cleaned
  CSV, re-running the checks with a fresh script (duplicate emails, field counts, date-in-
  status, count reconciliation, md5 of the original) confirmed the claims but the real risk is
  a self-congratulating agent; a code-review lane's "caught the vuln" claim was only credible
  because it ran the exploit live (`echo hi; printf PWNED`) as proof. Write your own check
  script and exercise the finding; never trust the check_results array.
- **A lane that fixes real data creates a SECOND file — say which one is live.** The
  data-wrangling lane wrote `outreach-tracker.cleaned.csv` next to the original; the user must
  consciously choose swap-it-in (replace original, backups kept) vs use-the-copy. Replacing
  the original is the "make it live" step and needs an explicit OK per Dalton's
  irreversible-action gate; rollback is one `cp` from the timestamped pre-clean backup.
