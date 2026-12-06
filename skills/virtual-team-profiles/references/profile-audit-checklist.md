# Live-Profile Audit Checklist (Hermes Team Profiles)

Use when auditing a deployed team profile (or whole team) for breakage: broken cron,
stale config, dead references, jobcard-vs-duty contradictions, mesh-liveness gaps.
Verified against a full content-marketer profile audit (2026-08).

## Files to read (batch independent reads)

1. `SOUL.md` — pricing/domain claims, tool claims ("API key in config"), path references, [STATUS] protocol.
2. `config.yaml` — `model:`/`provider:`/`fallback_providers:`, `mcp_servers` (check `enabled:` flag per server — an entry without `enabled:` may still be live), platform sections (telegram token present?), `memory.provider`.
3. `cron/jobs.json` — per job: `schedule.expr` vs `schedule_display` (drift is common), `last_status`, `last_error`, `last_delivery_error`, `workdir`, `script` (bare path only — `/bin/python3 <path>` in the script field is a blocked-path bug), `no_agent`.
4. `cron/output/<jobid>/` — recent transcripts; FAILED files include the full prompt + error.
5. `cron/executions.db` — sqlite3; table `executions`. **Run duration is the key signal:** `started_at`→`finished_at` < ~10s means the run died at the MODEL call, not the script (a 5-min hyperframes render etc. never started).
6. `lib/jobcards/<profile>.yaml` — grants/deny/expected_behaviors vs the cron prompts' actual requirements.
7. `memories/` + shared bank `~/.hermes/memories/shared/` — presence of `status_<profile>*.json|.md` = mesh liveness evidence.
8. `gateway_state.json` + `channel_directory.json` — which platforms are ACTUALLY connected (explains delivery errors).
9. `.env` — KEY NAMES ONLY (`grep -oE '^[A-Z_]+'`), never print values.
10. `logs/errors.log` — real stack traces; grep around the job's run timestamp for the actual cause (429 vs 401 vs script error).
11. `cache/mcp_schema_cache.json` — ACTUAL MCP tool names per server; verify jobcard grant names against reality (see diagnostic below).
12. `logs/gateway-exit-diag.log` — repeated `SystemExit: 75` + `suspected_oom: true` = crash-looping gateway (check `last_heartbeat_mem.mem_available_kib`).
13. `templates/customer/<profile>.md` — legacy persona templates; often contradict SOUL.md (e.g. "NEVER contact customer" vs customer-facing persona) and document cron jobs that were never created in `jobs.json`.

## Diagnostic recipes

- **`last_delivery_error: "platform 'telegram' not configured/enabled"` on EVERY job** → the profile's gateway has no telegram platform: `gateway_state.json` `platforms` lacks telegram, `config.yaml` telegram section has no token. Auto-delivery (`deliver: origin`) silently fails. `no_agent` script jobs may STILL reach the user via a shared `send_telegram.py` that reads the **boss** profile's token — check `scripts/send_telegram.py` for the config source before concluding "no notifications at all."
- **`HTTP 429: free-models-per-day-high-balance`** → the model is an OpenRouter `:free` model; the free quota (header `X-RateLimit-Limit`, often 1000/day) is **account-wide**, shared by every profile on the same key. By mid-morning the whole team starves — check sibling profiles for the same 429. Fix = paid model or `fallback_providers`/`fallback_model` (often both empty).
- **`HTTP 401: User not found`** from the model provider on one job while a sibling job gets 429 → auth-level failure in that job's context; non-retryable. Also check X/Twitter session cookies (`auth/<platform>/cookies.json` mtime — >2 weeks old → posting scripts will fail at `verify_session`).
- **Mesh liveness "never"** → profile never lands a `[STATUS]` in the shared bank. Check in order: (1) jobcard grants `mnemosyne_shared_remember`? (granting only `mnemosyne_recall`/`mnemosyne_shared_recall` = writes denied); (2) is there a status-tick cron? (3) do the agent crons even RUN (model failures block everything)? (4) local `memories/shared.md` or `workspace/.mesh-orch-state` may show local-only ticks that never reach the shared bank the orchestrator reads.
- **Jobcard vs duty contradictions** — `expected_behaviors` ("never publishes directly", "drafts only") vs cron prompts that post to public channels daily; grants scoped to the profile dir vs crons writing to shared paths (`~/reagents/...`, ObsidianVault); missing `terminal`/`browser`/`web` grants while prompts require them.
- **Latent script-flag bugs** — compare flag names in the cron prompt against the actual script's `argparse` (real case: prompt used `--text-file`, script defined only `--text`). A job failing at the model stage MASKS the next failure — fix the model first, then re-verify the script invocation.
- **Skill name collision from symlinked bundles** — a profile's `skills/` is usually a flat set of SYMLINKS into shared `~/.hermes/skills/`, and that shared tree also contains bundled repos (`marketingskills/`, `louisblythe_Sales_Skills/`, `45ck_business_analysis_skills/`, `anthropics-small-business/`) each with their OWN nested copies of the same skills. Any skill referenced by a cron job (`"skill": "<name>"`) or `skill_view` that exists in >1 bundle fails resolution: `logs/errors.log` shows `Skill name collision for '<name>': 2 candidates — <pathA>; <pathB>` then `Ambiguous skill name ... Refusing to guess`, while the cron transcript reports "Skill(s) not found and skipped". The collision evidence is in errors.log even when the job output claims the skill is missing — check both. Real case: `churn-prevention` (support-lead, 2026-08).
- **Model-drift spend guard on unpinned cron jobs** — after the global model config changes, every UNPINNED agent cron fails daily (not transient): `RuntimeError: Skipped to prevent unintended spend: global inference config drifted since this job was created (model 'A' -> 'B'), and this job is unpinned.` Recurs every run until pinned or deleted. Fix: `cronjob action=update job_id=<id> provider=<p> model=<m>` (pin old or new values) or delete the job if redundant; model choices may be owner territory — flag, don't silently repin.
- **`deliver: origin` with `origin: null`** — output goes ONLY to `cron/output/<id>/`; nothing is delivered anywhere. Check `deliver` AND `origin` together — a job can be `last_status: ok` and still invisible to every human.
- **Jobcard MCP grants vs `cache/mcp_schema_cache.json`** — grants like `mcp__composio__GMAIL_*`/`HUBSPOT_*`/`PAYPAL_*` are dead if the schema only exposes base tools (real case: Composio = exactly 7 — `COMPOSIO_SEARCH_TOOLS`, `COMPOSIO_MULTI_EXECUTE_TOOL`, `COMPOSIO_MANAGE_CONNECTIONS`, `COMPOSIO_REMOTE_BASH_TOOL`, `COMPOSIO_REMOTE_WORKBENCH`, `COMPOSIO_WAIT_FOR_CONNECTIONS`, `COMPOSIO_GET_TOOL_SCHEMAS`). The killer: the tool that EXECUTES (`COMPOSIO_MULTI_EXECUTE_TOOL`) and connection management (`MANAGE_CONNECTIONS`) not granted = agent can search schemas but act on nothing. Hedge the claim: per-app tools may materialize dynamically after OAuth connection, so also check `logs/errors.log` for `MCP server '<name>' failed initial connection after 3 attempts, parking ... TimeoutError` (integration down) before concluding.
- **`HTTP 401: User not found` on jobs WITH a telegram origin** = DELIVERY-side failure (dead bot token / stale user id), hits every job sharing that origin → deployment-wide silence, distinct from provider 401s. Compare `origin.chat_id`/`user_id` across failing jobs.
- **Mesh "all peers stale" while status files exist** — compare `workspace/.mesh-orch-state`'s "per boss tick <ts>" against `memories/shared/status_<profile>_*.json` mtimes. Fresh statuses + stale orchestrator view = agents write to a different surface than the orchestrator reads (write-surface mismatch), not necessarily dead agents.
- **Stale claims sweep** — "API key in config" tool claims: grep .env key names (missing key = dead reference, e.g. PixelDojo). Path references (`workspace/mesh-map/X.md`, `plans/...`): ls the actual dir; the file often lives one level up. Pricing/business model in MEMORY.md: compare against SOUL.md and the pricing source of truth (e.g. `onboard-self-serve/app.py` PLANS dict).

## Red herrings

- **"Background review denied non-whitelisted tool: <tool>. Only memory/skill tools are allowed."** — emitted by the background-review FORK (`agent/background_review.py`), not the main agent. Do NOT attribute cron failures or agent tool-blocking to these warnings.
- **Terminal lifecycle guard** blocks commands whose text references gateway lifecycle actions (throws `RuntimeError: Could not determine home directory` from `pathlib.expanduser`). For `gateway_state.json`, process listings, etc., use `read_file`/`search_files` instead of shell one-liners containing the trigger words.

## Content/acquisition profiles — improvement angles

- Missing cadence crons (blog/SEO/LinkedIn) despite SOUL naming them primary channels (WP_URL set + WordPress skill present, zero blog crons).
- Duplicate ownership: boss profile running a "Content Performance Review" that mimics the content profile's own weekly report.
- Orphan `cron/output/<id>/` dirs for deleted jobs; stale `.last-cron-status.json`; debug scripts (`debug_editor*.py`, `_post*.txt`, `_run_posts*.sh`) left in `scripts/`.
- Outage blindness: when auto-delivery is broken AND the agent crons fail at the model stage, days of silence pass with no alerts — always check `last_delivery_error` + `last_status` together, not just `last_status`.
- **No-op scaffolding jobs** — scripts with `DATA_SOURCES` hardcoded `False` and dead config dicts (e.g. `PRICING_TIERS` never referenced) produce "$0 / 0 customers" reports daily; with 0 customers and 0 connected sources they're pure readiness scaffolding. Classify before recommending: a `no_agent` script job costs ~nothing (keep one as readiness), an agent job would burn LLM tokens restating "no customers" (repurpose or disable until first customer). Check the data dir the script reads (`~/.hermes/data/customers/` etc.) is actually populated.
- **Pre-sales repurposing angles** — with 0 customers, agent slots that monitor churn/health are premature; higher-leverage swaps: objection-handling KB drafting for sales-dev, post-onboarding welcome/CSAT sequence templates (build before first customer signs), support-as-social-proof content drafts for content-marketer, website/uptime health check of the signup funnel.

## Audit report format

Findings reports for profile audits: sections **CRITICAL / MODERATE / MINOR / IMPROVEMENT OPPORTUNITIES**, every finding with `file:line` evidence, verified-only (read the file, quote it), and explicitly hedge claims you couldn't fully verify (e.g. dynamic MCP tools, toolset blanket grants) instead of asserting them. Write the full report to a file; keep the chat summary to top findings + file path.
