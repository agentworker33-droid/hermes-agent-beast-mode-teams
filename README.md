# Hermes Agent Beast Mode Teams

Multi-agent orchestration for [Hermes Agent](https://hermes-agent.nousresearch.com) with **shared state**, **peer coordination**, and **built-in review loops** — without forcing you to hand-manage a pile of separate profiles.

This repo is a working, battle-tested setup (not a demo): every script here runs daily in production for real tasks — research, content, security, coding, legal review, and more.

## What you get

**1. Shared state**
- Typed JSON handoffs between roles (`arch_spec.json` → `tech_plan.json` → `implementation.json`) — the durable, debuggable state layer of every run
- Shared team workspaces that all agents read/write
- Checkpointed goal ledgers for multi-session work

**2. Peer coordination**
- Role-based teams (Architect → Tech Lead → Developer, Chair → Operator → Analyst, etc.) that coordinate through the shared workspace and direct peer messaging
- Orchestration watchers that monitor agent-to-agent handoffs
- No fragile prompt-chaining — agents are real peers with defined lanes

**3. Built-in review loops**
- Every pipeline stage has a machine-checkable gate (compiles, tests pass, counts reconcile, claims map to real lines)
- Adversarial QA loops: a second agent attacks the first agent's output before it ships
- Red-team/blue-team lanes: one agent builds, one attacks, one hardens, the attacker re-attacks and must fail
- Feedback loops back to the user at every stage — you approve or send work back

**4. Plug-and-play (no separate profiles to manage)**
- One command launches a full team: `./research-swarm.sh "task"` or `./agentic-coding-team.sh run "task"`
- Ephemeral teams run as one-shot agents and vanish — no persistent profiles, nothing to clean up
- Persistent profiles exist only where durable state genuinely matters (monitoring, trading, SOC)

## Quick start

```bash
# Coding team: 3 roles, typed handoffs, per-stage gates
./agentic-coding-team.sh setup
./agentic-coding-team.sh run "Build a Flask TODO API with tests"

# Research swarm: fan-out researchers + skeptic verification
./research-swarm.sh "What are the top 5 AI agents for SMBs?"

# Content engine: strategist → writer → designer, nothing ships without approval
./content-engine.sh "Q4 launch blog post"
```

## The launchers

| Script | Team | Gate |
|---|---|---|
| `agentic-coding-team.sh` | Architect → Tech Lead → Developer (18 lanes: code, content, migration, test-harness, data-wrangling, integration, paper-to-production, adversarial-audit, debug, code-review, architecture-spike, competitive-intel, and more) | compiles + tests pass + lint clean + diff reviewed |
| `research-swarm.sh` | Fan-out researchers + skeptic verifier | every claim cited, fact-labeled output |
| `content-engine.sh` | Strategist → Writer → Designer | page renders, links work, human approval before publish |
| `re-team.sh` | Static → Dynamic → Verifier | fact-labeled reports |
| `pentest-team.sh` | Authorized security testing team | findings map to real configs/ports, no fabricated CVEs |
| `soc-team.sh` | Threat hunter → Log analyst → Incident responder | findings map to real logs |
| `war-room.sh` | Chair → Operator → Analyst → Buyer → Risk → Skeptic | decision record with dissenting view |
| `strategy-lab.sh` | Ideator → Backtester → Skeptic → Reporter | backtest integrity checks |
| `contract-review-burst.sh` | Clause extractor → Reviewer → Compliance checker → Risk flagger | every finding maps to a real clause |
| `prospect-team.sh` | Finder → Qualifier → Writer → Sequencer → Booker | every prospect verified live + deduped |

## Skills (docs)

- `SOUL.template.md` — a scrubbed, genericized version of the default agent's identity file: the discipline, routing, and orchestration patterns that make a main agent team-aware (personal data removed — replace the placeholders with your own)
- `skills/team-agent-orchestration/` — running team-based orchestration: work items, role lanes, gates
- `skills/route-build-equip/` — routing work to the right team, building new teams, equipping them with vetted skills
- `skills/virtual-team-profiles/` — designing dedicated agent profiles, orchestrator/worker patterns, cross-agent awareness, audit checklists
- `skills/ephemeral-agent-team-scripts/` — low-RAM one-shot agent teams (the "no separate profiles" pattern)
- `skills/kanban-orchestrator/` — decomposition playbook + specialist-roster conventions for kanban-style orchestration
- `skills/kanban-worker/` — pitfalls, examples, and edge cases for kanban workers
- `skills/parallel-subagent-orchestration/` — orchestrating multiple subagents in parallel on independent workstreams
- `skills/mesh-map-wiring/` — wiring agent-to-agent interconnect (mesh maps)
- `skills/mesh-orchestrator-watcher/` — synchronous-style orchestration watcher for agent teams
- `skills/agent-factory-proving-ground/` — the Agent Factory pattern: generating new team scripts from templates with validation gates

**Deeper workflow skills** (goal ledgers, consensus planning, adversarial QA loops, team/worker execution) come from the [oh-my-hermes](https://github.com/witt3rd/oh-my-hermes) project — install that plugin for the full `ulw-*` / `omh-*` workflow suite this repo's scripts are designed to complement.

## Design notes

- **Architecture beats model.** Based on Andrew Ng's agentic design patterns (Reflection, Tool Use, Planning, Multi-Agent Collaboration) — see [the original thread](https://x.com/darkfactorr/status/2097758520313544818): GPT-3.5 wrapped in an agentic workflow scored 95.1% on HumanEval vs 67% zero-shot.
- **Gates, not vibes.** Every lane ends in a machine-checkable gate. A run is not "done" because an agent said so — the gate verifies it.
- **Ephemeral by default.** One-shot teams leave no residue. Persistent profiles are the exception, justified by durable state needs.

## License

MIT — use it, fork it, ship it. Attribution appreciated.
