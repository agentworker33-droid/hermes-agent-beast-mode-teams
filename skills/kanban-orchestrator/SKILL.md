---
name: kanban-orchestrator
description: Decomposition playbook + specialist-roster conventions + anti-temptation rules for an orchestrator profile routing work through Kanban.
version: 2.5.0
author: idkwhoiam
metadata:
  hermes:
    tags: [kanban, multi-agent, orchestration, routing, automated-agents]
    related_skills: [kanban-worker, virtual-team-profiles, customer-onboarding]
---

# Kanban Orchestrator — Decomposition Playbook

> The core worker lifecycle (including the `kanban_create` fan-out pattern and the "decompose, don't execute" rule) is auto-injected into every kanban worker's system prompt via `KANBAN_GUIDANCE`. This skill is the deeper playbook when you're specifically playing the orchestrator role.

## When to Use the Board (vs. Just Doing the Work)

Create Kanban tasks when any of these are true:

1. **Multiple specialists are needed** — Research + analysis + writing = three profiles
2. **Work should survive a crash or restart** — long-running, recurring, or important
3. **User wants to interject** — human-in-the-loop at any step
4. **Subtasks can run in parallel** — fan-out for speed
5. **Review / iteration is expected** — reviewer profile loops on drafter output
6. **Audit trail matters** — board rows persist in SQLite forever

If none apply — use `delegate_task` or answer directly.

## Anti-Temptation Rules

- **Do NOT execute the work yourself** — your restricted toolset usually doesn't include terminal/file/code/web for implementation
- **For any concrete task, create a Kanban task and assign it** — every single time
- **If no specialist fits, ask the user** — don't default to "close enough"
- **Decompose, route, and summarize** — that's the whole job

## Standard Specialist Roster

| Profile | Does | Workspace |
|---------|------|-----------|
| `boss` | Team captain — final decisions, cross-team coordination | scratch |
| `research-analyst` | Competitive intel, market research, trend monitoring | scratch |
| `sales-dev` | Prospecting, outreach sequences, CRM, pipeline | scratch |
| `content-marketer` | Content strategy, SEO, social, brand voice | scratch |
| `finance-analyst` | Expenses, invoicing, reporting, compliance | scratch |
| `support-lead` | Ticket triage, KB, SLA, customer escalation routing | scratch |

## Standard Workflow for AutomatedAgents Business

### Task Flow: Customer Content Request
```
Boss → creates Kanban task "Blog: [topic]" → assigns to Maya (content-marketer)
Maya → works task → kanban_comment "Draft ready for review"
Boss → reviews via kanban → kanban_comment "Looks good, publish" or kanban_block "Needs revision on section 2"
Maya → (if blocked) fixes → kanban_complete
```

### Task Flow: Sales Outreach
```
Boss → creates Kanban task "Outreach: [company]" → assigns to Jordan (sales-dev)
Jordan → researches prospect, drafts email → kanban_comment "Sequence sent, 3/5 touches scheduled"
Boss → reviews pipeline during morning cron
Jordan → kanban_complete when deal closes or drops
```

### Task Flow: Financial Report
```
Boss → creates recurring Kanban task "Weekly financials" → assigns to Priya (finance-analyst)
Priya → generates report → kanban_comment "Report ready, highlights: revenue up X%, expenses down Y%"
Boss → reviews → kanban_complete
Priya → kanban_block only if data discrepancy needs Boss input
```

## Decomposition Playbook

### Step 1 — Understand the Goal
Ask clarifying questions if ambiguous. Cheap to ask; expensive to spawn the wrong fleet.

### Step 2 — Sketch the Task Graph
Before creating anything, draft the graph:

```
T1  researcher        research: [topic]
T2  researcher        research: [topic 2]
T3  analyst           synthesize          parents: T1, T2
T4  writer            draft memo          parents: T3
```

Show to user. Let them correct before you create.

### Step 3 — Create and Link Tasks
Use `kanban_create` with `parents=[...]` to gate promotion — children stay in `todo` until every parent reaches `done`.

### Step 4 — Complete Your Own Task
Mark done with a summary of what you created and delegated.

### Step 5 — Report Back
Tell them what you created in plain prose.

## Common Patterns

- **Fan-out + fan-in**: N researcher tasks → 1 analyst task (parents: all researchers)
- **Pipeline with gates**: pm → backend-eng → reviewer, each gated on previous
- **Same-profile queue**: 50 tasks to one translator, serialized automatically
- **Human-in-the-loop**: Any task can `kanban_block()` to wait for input

## Profile Configuration

> For detailed config examples, common pitfalls, and the column state flow, see [`references/kanban-config-reference.md`](references/kanban-config-reference.md).

**Orchestrator profile** (one per team):
```yaml
# config.yaml
kanban:
  dispatch_in_gateway: true
  dispatch_interval_seconds: 60
  failure_limit: 2
notification_sources:
  - '*'   # Receive cross-profile Kanban events
toolsets:
  - hermes-cli
  - kanban
```
Gateway must be running (`hermes -p <name> gateway run --replace`).

**Worker profiles** (specialists — as many as needed):
```yaml
# config.yaml
toolsets:
  - kanban
```
Workers do **NOT** need gateway, `notification_sources`, or `kanban-worker` in their skills dict (it's loaded at dispatch time). Keep them lean — the orchestrator does the coordination.

**Quick smoke test:**
```bash
hermes -p <orchestrator> kanban create "Smoke test" --assignee <worker> --body "Verify dispatch"
# After ≤60s:
hermes -p <orchestrator> kanban list
```

## Cron Job Patterns for Task Creation

> ⚠️ **CRITICAL**: The `cronjob` tool creates jobs under the **default profile** (the agent's own profile), NOT under the target orchestrator profile. For the boss to own its own cron jobs, edit `~/.hermes/profiles/<profile>/cron/jobs.json` directly using `write_file` (with `cross_profile=True`).

For schedule syntax, prompt templates, the JSON schema, key rules, and the JSON editing pitfall (API keys with colons breaking `patch`), see [`references/kanban-cron-patterns.md`](references/kanban-cron-patterns.md).

- [`references/kanban-cron-patterns.md`](references/kanban-cron-patterns.md) — Cron schedule, prompt template, key rules
- [`references/kanban-cron-patterns.md`](references/kanban-cron-patterns.md) — **Profile-scoped cron setup** (who owns the job, JSON schema, schedule cheatsheet, editing pitfalls)
- [`references/x-twitter-integration.md`](references/x-twitter-integration.md) — Cookie-based X posting setup
- [`references/fal-video-generation.md`](references/fal-video-generation.md) — fal.ai video generation setup
- [`references/kanban-shared-json.md`](references/kanban-shared-json.md) — JSON fallback board (no native tools)
- [`references/kanban-config-reference.md`](references/kanban-config-reference.md) — Config reference
- [`references/kanban-verify-delivery.md`](references/kanban-verify-delivery.md) — Verify delivery before trusting "completed" (checklist + incident log + claim-lock/dedup recipe)

## AutomatedAgents Content Strategy (X Posts)

Two recurring content pieces drive follower growth:

1. **Agent Hierarchy Diagram** — Visual showing Boss → 5 specialists with daily tasks. Generated via `architecture-diagram` or `ascii-art` skill. Posted with hashtag #AIAgents.
2. **Robot Team Video** — 5-10s AI-generated video of cute robots working together (fal.ai `bytedance/seedance-2.0/fast/text-to-video`). Caption: AI automation = more revenue.

Both posted via `x-twitter-browser` using shared cookies. Content saved to `~/ObsidianVault/content/`.: If reviewer blocks with "needs changes," create a NEW task linked from the reviewer's task — don't re-run the same task
- **Argument order**: `kanban_link(parent_id=..., child_id=...)` — parent first
- **Don't pre-create the whole graph** if shape depends on intermediate findings
- **Tenant inheritance**: Pass `tenant=os.environ.get("HERMES_TENANT")` on every `kanban_create` call
- **Low resource (12GB RAM)**: Set context_length to 4096 for workers, disable unnecessary toolsets, run one worker at a time if critical

## Verify Delivery Before Trusting "Completed"  ⚠️

Kanban `complete` is a **self-report**, not a verified fact. Workers (and their subagents) often mark done when: the log is empty, deliverables landed in the wrong place, a named deliverable is missing, or the task title oversells what was built. **Never treat a completed task as done until you've verified the artifacts on disk.** This session cost real confusion because three completed tasks each had a silent gap.

### The 4 failure modes observed (check for all of them)
1. **Empty / missing log** — `cat ~/.hermes/kanban/logs/t_<id>.log` is empty or only shows a spawn. The task may have driven *downstream* work in another task's workspace even though its own log is blank. Don't conclude "nothing happened" — grep the workspace.
2. **Scattered deliverables** — subagents write to wherever they ran, not a central place. A "completed" task's outputs may live in `~/.hermes/profiles/<worker>/workspace/<topic>/`, `~/`, or a cache dir. **Search the filesystem, not just the log.**
3. **Missing named deliverable** — the task brief names a deliverable (e.g. "Safe AI one-pager") that isn't on disk. A later task may have built it. Cross-reference sibling tasks before declaring a gap.
4. **Mislabeled title** — a task titled "MSP Outreach Campaign" produced zero campaign assets (no target list, no email sequence); it actually finalized the strategy memo. **Trust the artifacts, not the title.**

### Verification checklist (run on every "check the result" request)
```
# 1. Read the task log
cat ~/.hermes/kanban/logs/t_<id>.log
# 2. Find where outputs landed
find ~/.hermes/profiles -path "*<topic>*" -type f -newermt "YYYY-MM-DD" 2>/dev/null | grep -v -E "node_modules|cache|chrome|skills"
# 3. For each named deliverable, confirm the file EXISTS and is non-trivial (not 0 bytes)
# 4. Read key deliverables to confirm they contain what the title claims
```
- **Summarize honestly**: distinguish ✅ done / ⚠️ draft-or-blocked / ❌ missing. If a deliverable is absent, say so explicitly — don't let "completed" launder it.
- **Mark the workstream status, not just the task**: when checking one task in a chain, surface what the *whole* chain still owes (e.g. "strategy done, campaign not started").

### Concurrent-worker dedup hazard (posting from a shared vault)
Two workers grabbing the same unclaimed item from a shared source (e.g. `research-ideas.md` 🟢 NEW) post duplicates. **Fix that already exists in this repo:** `CLAIM_LOCK_PROTOCOL.md` + `claim_vault_item.py` (content-marketer profile). Any worker posting from the vault MUST claim the item first (`--owner <task_id>`, check for `ALREADY_CLAIMED`/`SKIP`) and release on failure. If you spawn parallel content tasks, ensure each claims before posting or you'll get duplicate live posts requiring manual cleanup (see `t_6206cb2d` incident).

### Silent-pipeline stall
A "completed" outreach task can hide a pipeline that sent **0** emails because the qualified pool was exhausted and all replenishment paths (Firecrawl via Composio, browser search) were bot-blocked / OAuth-gated. When a cron/outreach task reports "sent: 0", read its full output — the blocker is usually environmental (needs human OAuth or a fresh lead CSV), not a task failure. Report the blocker; don't praise the completion.

## Recovery

When a worker keeps crashing or hallucinating:
1. **Reclaim** — abort immediately, reset to `ready`
2. **Reassign** — switch to different profile and retry
3. **Change profile model** — edit config.yaml, then Reclaim