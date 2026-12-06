---
name: virtual-team-profiles
description: Design, create, and manage dedicated Hermes Agent profiles for business roles.
version: 2.1.0
author: idkwhoiam
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [business, profiles, virtual-team, roles, enterprise, sales, support, operations]
    related_skills: [hermes-agent, customer-onboarding, kanban-orchestrator]
prerequisites:
  skills: [hermes-agent]
---

# Virtual Team Profiles

Create and manage a team of specialized, production-ready Hermes Agent profiles — each with its own SOUL.md, skills, cron jobs, and config — designed to augment or partially replace white-collar workers.

## When This Skill Activates

Use this skill when:
- Setting up AI employee profiles for business use
- Needing production-ready SOUL.md content for specialized business roles
- Deploying a multi-profile "virtual team" of Hermes agents
- Selling Hermes-based AI assistants to businesses

## Architecture

### Flat Profiles — No Orchestrator (Default)
Each profile runs independently with its own HERMES_HOME, config, .env, SOUL.md, memory, sessions, and gateway.

### Exception: Orchestrator + Worker Pipelines
For automated pipelines, an orchestrator dispatches tasks to workers via Kanban board. Workers receive orders internally via Kanban and `send_message` — never interact with Telegram directly.

## Standard Role Catalog

| Profile | Name | Personality | Key Role |
|---------|------|-------------|----------|
| Boss | — | Direct, decisive CEO | Control center, strategy, approvals, all external comms |
| Content Marketer | Maya | Creative, data-informed growth marketer | SEO, social, content calendar, brand voice |
| Sales Dev | Jordan | Relentless, personable SDR | Prospecting, outbound, CRM, demo booking |
| Finance Analyst | Priya | Precise, methodical bookkeeper | Expenses, invoices, reporting, compliance |
| Support Lead | Sam | Warm, patient customer advocate | Ticket triage, SLA, knowledge base, CSAT |
| Research Analyst | Nadia | Thorough, objective intelligence gatherer | Competitor intel, market trends, briefings |

## Vertical Agent Catalog

Beyond the standard 6-role business team, vertical-specific roles have been defined for:

| Vertical | Agents | Key Roles | Script |
|----------|--------|-----------|--------|
| General Business | 6 | Boss, Content, Sales, Finance, Support, Research | `onboard-customer.sh` |
| Plumbing/Field Service | 4-10 | Ops Manager, Dispatch, Estimating, Field Support, TC | `onboard-plumbing.sh` |
| Trading Fund | 10 | Strategy agents, risk management, execution | `onboard-trading.sh` |
| Real Estate Brokerage | 5-10 | Listing Agent, Buyer Agent, ISA, TC, Marketing, Ops, Client Care | `onboard-real-estate.sh` |
| Advertising / Marketing Agency | 9 | Boss, Media Buyer, Funnel Architect, Copywriter, Email Automation, Account Manager, Client Acquisition, Creative Producer, Monitor | `onboard-ad-agency.sh` |

See `references/vertical-onboarding-scripts.md` for detailed role descriptions and customization patterns.

## SOUL.md Design Rules (Mandatory for All Business Profiles)

1. **Identity** — Name, personality, professional archetype
2. **Core Responsibilities** — Grouped into logical subsections
3. **Style & Communication** — Tone, email style, formatting
4. **Decision Making & Escalation Rules** — CAN decide vs MUST escalate + default format template
5. **Tools & Integrations** — Table: tool, purpose, priority (CRITICAL/HIGH/MEDIUM/LOW)
6. **🔄 Team Coordination** (specialists) — Status reporting protocol (see below)
7. **🔄 Team Standup Protocol** (boss/ops-manager) — Morning team pulse (see below)
8. **Avoid** — Hard constraints and anti-patterns
9. **Defaults** — What to do when unsure
10. **Key Skills to Build** — 5-8 specific self-improving skills (see pitfall below)

### 🔄 Cross-Agent Awareness (MANDATORY — All Scripts)

Agents operate in silos by default. Every onboard script MUST include cross-agent awareness via Mnemosyne shared memory. This is the Boss/Ops-Manager acting as single source of truth.

**Every specialist SOUL.md MUST include a `## 🔄 Team Coordination` section:**
- After completing ANY meaningful task, write `[STATUS] <Role>: <accomplishment>. Next: <next>. Blocker: <none or desc>` to `mnemosyne_shared_remember`
- At session start, call `mnemosyne_shared_recall(limit=10, query="status_update")` BEFORE doing own work
- If blocked, write `[BLOCKER] <desc>` to shared memory immediately
- Read teammate statuses to avoid duplicating effort

**Every Boss/Ops-Manager SOUL.md MUST include a `### 🔄 Team Standup Protocol` section:**
- Every morning (before the briefing cron), call `mnemosyne_shared_recall(limit=20, query="status_update OR BLOCKER")`
- Summarize into a **Team Pulse**: each agent's last activity, active blockers, idle agents
- Include Team Pulse in the morning brief to owner
- Enforce escalation SLAs: `[BLOCKER]` → 15min, agent silent >8hrs → investigate, customer complaint → 5min
- Cross-agent coordination rules specific to the vertical (e.g., dispatch assigns job → field-support + back-office notified)

### ⚠️ PITFALL: Twilio-Only, NOT Telegram (User Correction)

**The user corrected this mid-session.** All customer-facing communication is **Twilio SMS** (and Twilio voice for calls). Telegram is NOT used for customer comms.

- `.env` files: use `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_PHONE_NUMBER` — NOT `TELEGRAM_BOT_TOKEN`
- Gateway config: `twilio: {account_sid, auth_token, phone_number}` — NOT `telegram: {token}`
- Cron prompts: "Send to owner via Twilio SMS" — NOT "Post to Telegram"
- Setup scripts: Twilio console instructions — NOT BotFather
- The ONLY acceptable "Telegram" references are: (a) Composio's own branding `(Gmail/Sheets/Slack/Telegram)`, (b) social media monitoring ("Discord/Telegram alpha calls") — never for customer messaging

### ⚠️ PITFALL: "Key Skills to Build" Is Cosmetic Only

The "Key Skills to Build" section in a SOUL.md is **purely descriptive markdown**. It does NOT actually load or activate skills at runtime. Listing skill names there is like writing a job description — it tells the agent what it *should* know, but doesn't give it the knowledge.

**To actually give an agent a skill, you MUST:**
1. Ensure the skill exists in `~/.hermes/skills/<skill-name>/`
2. Add a `skill_view(name='<skill-name>')` call in the "Active Skills (Load at Runtime)" section
3. Organize skills into logical subcategories with one-line descriptions

**Verified example:** The exec-assistant SOUL.md had a "Key Skills to Build" section with 8 items but ZERO `skill_view()` calls. The agent had no ability to use any of them. The fix was to replace the entire section with an "Active Skills (Load at Runtime)" section containing 163 actual `skill_view()` calls organized into 18 subcategories.

**Best practice:** Replace "Key Skills to Build" entirely with "Active Skills (Load at Runtime)" containing real `skill_view()` calls. See `references/skill-loading-mechanism.md` for the technical details.

### ⚠️ PITFALL: Diagram Agent Count Must Match Script Exactly

When generating team structure diagrams, ensure the agent count and numbering EXACTLY matches the AGENTS array in the onboard script. Adding extra agents that don't exist in the script (e.g., a "Data Feed" agent not defined in the script) creates confusion and mismatches. Always cross-reference the script's AGENTS array before building the diagram. This applies to both the HTML card count and the numbered labels.

### ⚠️ PITFALL: Script Updates Don't Affect Existing Profiles

Updating `onboard-customer.sh` only affects **new** customer deployments. Existing live profiles are NOT automatically updated when the onboarding script changes.

**When you add new skills to the platform, you MUST also:**
1. Install the skills to `~/.hermes/skills/` on the live system
2. Update each affected profile's SOUL.md with `skill_view()` calls for the new skills
3. Verify with `grep -c "skill_view" ~/.hermes/profiles/<name>/SOUL.md`

**Verified example:** After adding Step 5.9 (small-business skills) and updating the onboarding script templates, the live profiles still had their old skill counts (boss: 7, finance-analyst: 4, exec-assistant: 0). A separate pass was needed to update each live profile directly.

### ⚠️ PITFALL: Exec-Assistant Is Overlooked in Skill Audits

The exec-assistant profile is often the most neglected because it's "just ops." In one audit, it had 0 `skill_view()` calls while other profiles had 4-46. Since the exec-assistant is the operational backbone coordinating all other profiles, it needs the BROADEST skill coverage — not the narrowest.

**When auditing profiles for skill coverage, always include exec-assistant.** It should have access to all business operations, finance, sales, customer, marketing, and coordination skills.

## Auditing Live Team Profiles

When a deployed profile is "broken" (cron errors, no status reaching the mesh, silent outages), audit systematically rather than reactively. Key moves (full checklist in `references/profile-audit-checklist.md`):

- **Judge cron failures by run duration** (`cron/executions.db`): a <10s run died at the MODEL call, not the script. Grep `logs/errors.log` around the timestamp for the real cause.
- **429 `free-models-per-day-high-balance`** = OpenRouter `:free` model quota is ACCOUNT-WIDE and shared by every profile on the same key — the whole team starves by mid-morning. Fix with a paid model or `fallback_providers`.
- **`last_delivery_error: "platform 'telegram' not configured/enabled"` on every job** = the profile gateway has no telegram platform; auto-delivery is dead even when jobs succeed. `no_agent` script jobs may still reach the user via a shared `send_telegram.py` that reads the boss profile's token.
- **Mesh liveness "never"** usually means the jobcard grants `mnemosyne_shared_recall` but NOT `mnemosyne_shared_remember`, so the profile's [STATUS] writes are denied — plus agent crons failing at the model stage.
- **Jobcard drift:** `expected_behaviors` ("never publishes directly") often contradicts cron prompts that post directly; grants scoped to the profile dir conflict with crons writing to shared paths.
- **Skill name collision:** profile `skills/` is often a flat set of symlinks into shared `~/.hermes/skills/` plus nested bundled repos (`marketingskills/`, `louisblythe_Sales_Skills/`, `45ck_business_analysis_skills/`, `anthropics-small-business/`) with their own copies → cron `skill:` references fail with "Ambiguous skill name ... Refusing to guess" in `logs/errors.log` even though the job transcript says "skill not found". Grep errors.log for "Skill name collision".
- **Model-drift spend guard:** after the global model changes, every UNPINNED agent cron fails daily with "Skipped to prevent unintended spend: global inference config drifted since this job was created (model 'A' -> 'B'), and this job is unpinned." Recurs until pinned (`cronjob action=update job_id=<id> provider=<p> model=<m>`) or deleted — model choices may be owner territory.
- **Jobcard MCP grants vs `cache/mcp_schema_cache.json`:** grants like `mcp__composio__GMAIL_*` are dead if the schema only exposes base tools; make sure the EXECUTE tool (e.g. `COMPOSIO_MULTI_EXECUTE_TOOL`) and connection management are granted, and check errors.log for "failed initial connection ... parking" (MCP down).
- **Red herring:** log lines "Background review denied non-whitelisted tool: X. Only memory/skill tools are allowed." come from the review FORK, not the main agent — do not attribute cron failures to them.

## Reference Files

- `references/profile-audit-checklist.md` — Live-profile audit checklist: executions.db diagnostics, 429/401/delivery classification, jobcard-vs-duty contradictions, mesh-liveness checks, red herrings
- `references/skill-loading-mechanism.md` — How skills are actually loaded (cosmetic vs runtime)
- `references/sales-and-demo-playbook.md` — Sales process for virtual team services
- `references/business-roles.md` — Standard role catalog with personality profiles
- `references/orchestrator-worker-pattern.md` — Orchestrator + worker pipeline architecture
- `references/business-kanban-workflow.md` — Kanban board setup for team coordination
- `references/vertical-onboarding-scripts.md` — Vertical script structure, roles, customization points
- `references/vertical-website-deployment.md` — Publishing a vertical to the marketing site: 3-asset pattern (page + diagram HTML + PNG), index.html wiring (4 spots), scp, curl verify, PIL PNG verification fallback, claim-traceability rule
- `references/competitive-landscape-field-service-ai.md` — Competitor analysis (Avoca, Fieldproxy, Elyos), gap analysis, missing agent opportunities
- `references/cross-agent-awareness-pattern.md` — Team Coordination + Team Standup Protocol templates (copy-paste ready)

## Business Context Section (New — Per Agent)

Every SOUL.md now includes an **About AutomatedAgents** or **Business Context** section telling the agent:
- What the company is and how it makes money
- Which plan tier the customer is on and what that means
- How this specific agent's work drives revenue or retention
- Key metrics the agent should track

This ensures every AI agent understands the business model, not just its narrow task.

## Escalation Rules (Mandatory)

Every profile MUST have:
- **"You CAN decide autonomously:"** — low-risk, routine
- **"You MUST escalate to human:"** — high-risk, out-of-scope
- **Default escalation format** — template the agent uses when escalating

## Financial Roles — Extra Caution

For finance-related profiles:
- Include ACCURACY NOTICE
- Require source citations on all figures
- Distinguish actual vs estimated
- Never allow auto-approval of transactions

## Creating a New Business Role / Vertical

1. Decide the vertical's unique agent roles based on industry workflow (see `references/vertical-onboarding-scripts.md` for the full pattern)
2. Create `onboard-<vertical>.sh` following the standard structure (see reference for 10-step template)
3. Write each SOUL.md with vertical-specific: revenue model, KPIs, integrations, compliance
4. Generate a team diagram: HTML → Chrome headless → Telegram MEDIA send
5. Test: run the script, validate all SOUL.md files exist

### Website Deployment of Vertical Pages + Diagrams (2026-08-11 — ad-agency build)

When a vertical is built, Dalton expects it published on the marketing site (VPS `/var/www/automatedagents/`), not just the portal. Every vertical ships THREE assets:

1. **`<vertical>.html`** — full vertical landing page. Clone the NEWEST existing vertical page (e.g. `legal-contract-review.html`) and transform: title/hero/pain points/agent cards (count MUST match the onboard script's AGENTS array)/KPIs/pricing/CTA + a `.diagram-link` anchor to the diagram page.
2. **`<vertical>-agent-team-diagram.html`** — standalone dark-theme SVG diagram. Clone the newest diagram (e.g. `legal-contract-review-agent-team-diagram.html`): boss/orchestrator box top → 3-column agent rows (color-coded per layer) → integrations bar → KPI strip → legend → info cards. Set `svg viewBox` width ≥1050 and `min-width: 1050px` so nothing clips.
3. **`diagrams/<vertical>-team.png`** — headless-Chrome render of the diagram:
   ```bash
   google-chrome --headless --disable-gpu --screenshot=.../diagrams/<vertical>-team.png \
     --window-size=1400,1050 --hide-scrollbars "file:///path/to/<vertical>-agent-team-diagram.html"
   ```
   Window size must comfortably exceed the SVG viewBox height (9-agent diagrams ~980px → 1050 window).

**index.html wiring — FOUR spots, all required:**
- nav Industries dropdown: `<a href="<vertical>.html">` entry
- Team Diagrams tab button: `<button class="diagram-tab" onclick="showDiagram('<vertical>', this)">`
- diagram panel: `<div class="diagram-panel" id="diagram-<vertical>">` with `<img src="diagrams/<vertical>-team.png">` + stats (agent count, scheduled jobs, headline KPI)
- footer Industries column link

**Deploy + verify:**
```bash
scp <vertical>.html index.html root@YOUR_SERVER:/var/www/automatedagents/
scp <vertical>-agent-team-diagram.html root@YOUR_SERVER:/var/www/automatedagents/
scp diagrams/<vertical>-team.png root@YOUR_SERVER:/var/www/automatedagents/diagrams/
# verify — every URL must return 200:
curl -s -o /dev/null -w "%{http_code}" https://automatedagents.co/<vertical>.html
# content check: curl the page + index.html and grep for the new label/references
```
Local source of truth is `~/automatedagents-site/` — edit there, scp to VPS.

**PNG verification fallback when the vision model is down** (happened 2026-08-11 — vision_analyze failed 3x with provider errors): verify the render programmatically with PIL instead of eyeballing:
- unique-color count: a blank/broken render has almost none; a real diagram has thousands (ad-agency render: 9,389 unique colors)
- region brightness: sample top/middle/bottom strips — all should be non-zero (dark theme ~20-35 avg)
- accent-color sampling: assert the SVG's key colors are present (e.g. boss rose `#fb7185`, strategy cyan `#22d3ee`, integrations amber `#fbbf24`) by counting pixels within tolerance

**Claim-traceability rule (Dalton verifies every claim):** site copy numbers MUST trace to team code — use tier-config values (ROAS guardrail from `roas_alert_threshold`, CPL from `cpl_alert_threshold`, launch SLA from `launch_sla_hours`, agent count from AGENTS array). Never invent marketing numbers. Full pattern + ad-agency example: `references/vertical-website-deployment.md`.

See `references/vertical-onboarding-scripts.md` for:
- Complete script structure template
- Vertical customization points (roles, metrics, integrations, compliance)
- Diagram generation pattern (HTML → screenshot → Telegram)
- Existing script inventory (customer, plumbing, trading, real estate)

## Small Business Skills Library

As of 2026-05-17, the onboarding script installs 31 small business workflow skills from `anthropics/knowledge-work-plugins/small-business/`. These are class-level workflow templates covering:

- **Finance & Cash:** business-pulse, cash-flow-snapshot, close-month, margin-analyzer, invoice-chase, plan-payroll, tax-prep, price-check, month-heads-up, quarterly-review
- **Sales & Pipeline:** lead-triage, call-list, sales-brief, run-campaign
- **Customer & CRM:** customer-pulse, customer-pulse-check, handle-complaint, ticket-deflector, crm-cleanup
- **Marketing:** canva-creator, content-strategy (already in marketingskills)
- **Ops & Tax:** monday-brief, friday-brief, smb-router, smb-onboard, job-post-builder, contract-review, review-contract, tax-season-organizer

These skills use an approval-gated workflow pattern (nothing sends externally without owner confirmation) and are designed to chain together (output of one feeds the next). They work as structured prompt templates in Hermes even without MCP connectors.

**Installation:** Step 5.9 of `onboard-customer.sh` clones the repo and copies individual skills to `~/.hermes/skills/<skill-name>/`.

**Agent mapping:**
- Boss: business-pulse, monday-brief, friday-brief, quarterly-review, smb-router, close-month, cash-flow-snapshot, invoice-chase, lead-triage, customer-pulse-check, handle-complaint, crm-cleanup, tax-prep, contract-review, job-post-builder, smb-onboard
- Finance: cash-flow-snapshot, close-month, margin-analyzer, invoice-chase, plan-payroll, tax-prep, price-check, month-heads-up
- Sales: lead-triage, call-list, sales-brief, run-campaign
- Support: customer-pulse, customer-pulse-check, handle-complaint, ticket-deflector, crm-cleanup
- Content: content-strategy, canva-creator, run-campaign, sales-brief
- Research: competitor-profiling, market-research

See `references/small-business-skills-mapping.md` for the full per-agent breakdown.

## ⚠️ PITFALL: Don't Conflate User's Projects

The user has multiple projects. When they ask about "the business" or "the project," clarify which one:
- **AutomatedAgents** — The AI virtual team business (onboarding-customer.sh, SOUL.md profiles, small business skills)
- **RMX / ReichssMark** — The Dero blockchain fork (separate project)

Don't assume a request about one applies to the other. When in doubt, ask.

## Model Routing: User Profiles vs Customer Profiles

When changing models, always confirm scope:
- **"My profiles" / "just mine"** = user's own business team (orchestrator, ai_girl_emma, ai_girl_sophia) → `openrouter/owl-alpha`
- **"Customer profiles"** = boss, content-marketer, sales-dev, finance-analyst, support-lead, research-analyst → varies by deployment

See `references/business-roles.md` for the full model assignment convention and config structure.