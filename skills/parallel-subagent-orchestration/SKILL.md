---
name: parallel-subagent-orchestration
description: Orchestrate multiple subagents to work in parallel on independent sub-tasks of a larger project, handling concurrency limits, context provision, and result synthesis.
version: 1.0.0
author: Hermes Agent
license: MIT
metadata:
  hermes:
    tags: [parallel, subagent, delegation, orchestration, multi-agent]
    related_skills: [subagent-driven-development, writing-plans, requesting-code-review]
---

# Parallel Subagent Orchestration

## Overview

Orchestrate multiple subagents to work in parallel on independent sub-tasks, respecting concurrency limits, providing rich context, and synthesizing results into a cohesive output.

**Core principle:** Split work into independent chunks, spawn subagents per chunk (within concurrency limits), monitor progress, and combine results.

## When to Use

Use this skill when:
- You have a project that can be decomposed into independent sub-tasks.
- Sub-tasks do not heavily depend on each other's intermediate results.
- You want to leverage parallelism to save time.
- You need to manage concurrency limits (e.g., max_concurrent_children).
- You need to ensure subagents stay on track with clear goals and context.

## The Process

### 1. Decompose the Project

Break down the project into independent sub-tasks. Each sub-task should have:
- A clear, self-contained goal.
- Sufficient context (file paths, constraints, relevant information).
- Desired output format.

### 2. Read the Delegation Topology Before Planning the Tree

Two keys in `config.yaml` decide what shape of tree you can actually build:

- `delegation.max_concurrent_children` — how many children run at once. Read it; do not assume 3.
- `delegation.max_spawn_depth` — how many levels deep delegation goes. At `1` the tree is exactly
  one level: you → children → stop. Children cannot call `delegate_task` themselves, so this is
  **fan-out, not recursion**. Never describe the system to the user as a recursive agent tree when
  depth is 1, and never plan a sub-task that depends on a child spawning its own children.

If a task genuinely needs depth > 1, the built-in tool cannot do it. The honest alternative is
process-level recursion: a script that spawns `hermes chat -q` child agents, which are real
separate agents and *can* spawn their own. Budget for it — each child is a full process, so a
box with limited RAM supports only a handful concurrently, and the process tree is yours to
supervise.

If you have more tasks than the concurrency limit, split them into batches.

### 3. Prepare Subagent Context

For each sub-task, prepare a context string that includes:
- The specific goal for that sub-task.
- Relevant project background (but keep it focused).
- Any necessary constraints, file paths, or examples.
- Avoid making the subagent read large documents; instead, summarize and provide key details.

### 4. Spawn Subagents in Batches

Use `delegate_task` with the `tasks` array for parallel execution (up to the limit). For each batch:

```python
delegate_task(
    tasks=[
        {
            "goal": "Goal for sub-task 1",
            "context": "Context for sub-task 1...",
            "output_schema": {...},  # optional JSON Schema the child's final answer must match
        },
        {
            "goal": "Goal for sub-task 2",
            "context": "Context for sub-task 2...",
        },
        # ... up to concurrency limit
    ]
)
```

A task entry has `goal`, `context`, optional `output_schema`, optional `images` — there is no
per-task toolset field. Children inherit the toolset from `delegation.default_toolsets` in
config.yaml (plus MCP when `inherit_mcp_toolsets` is on). Tell the child in `context` which tools
it should reach for instead of trying to grant them per task.

If you have more tasks than the limit, run multiple `delegate_task` calls sequentially for each batch.

### 5. Monitor and Redirect (If Needed)

After spawning, check the results. If a subagent's output is off-topic or incomplete:
- Analyze why (often insufficient context or ambiguous goal).
- Optionally, spawn a new subagent with corrected context to redo the task.
- Do not try to manually fix in the controller session to avoid context pollution.

### 6. Synthesize Results

Collect all subagent outputs and synthesize them into a unified final output:
- Combine code/files into a coherent directory structure.
- Ensure consistency (e.g., naming, versions).
- Write a summary or README that ties everything together.
- Provide step-by-step instructions if needed.

### 7. Verify the Deliverables Yourself — Mandatory

A child's final summary is a **self-report, not evidence**. A child that says "all files created,
verification passed" may have written half of them, and the summary reads exactly the same either
way. Never relay a child's completion claim to the user without opening the artifacts.

For every deliverable, check the actual artifact exists on disk and matches the claim:

```bash
ls -la <each claimed file/dir>          # a present-but-EMPTY directory is a failure, not a success
bash -n <each generated script>         # syntax gate for scripts
python3 -m py_compile <each .py>        # syntax gate for modules
```

Then report the split honestly: what landed, what did not. A partial build reported as partial is
useful; the same build reported as complete poisons every downstream decision.

A reviewer subagent is a useful *addition* (spec-compliance pass, then code-quality pass), never a
substitute for you checking the files. Ask the child for a verifiable handle — absolute paths, a
count, a URL — and validate that handle, not its prose.

## Best Practices

### Context Provision
- Be specific and concise in the context.
- Include only what the subagent needs to know to complete its task.
- Avoid irrelevant information that could distract.
- If the task involves modifying existing code, include snippets or file paths.

### Goal Formulation
- Make the goal self-contained; the subagent should not need to refer back to the original conversation.
- Use clear action verbs: "Create", "Modify", "Write", "Implement".
- Specify the expected output (e.g., "Provide the modified source code", "Create a README file").

### Handling Off-Track Subagents
If a subagent goes off track:
1. Do not persist with its output.
2. Analyze the context and goal you provided.
3. Provide a new, clearer context and possibly more constraints.
4. Spawn a new subagent to redo the task.
5. Treat the off-track output as a learning moment for context improvement.

### File Management
- Have subagents write files to a designated subdirectory or with a clear naming scheme.
- After all subagents finish, collect files and organize them into the final project structure.
- Use consistent naming conventions across subagents.

## Example: Blockchain Fork Project

For a blockchain fork with multiple components (core modification, DEX, wallet, whitepaper, website):

1. **Decompose into 5 sub-tasks**:
   - Blockchain-Fork: Modify emission curve, genesis, rename coin.
   - DEX: Write DVM-BASIC AMM contract.
   - Wallet: Build browser extension wallet.
   - Whitepaper & Mining: Draft whitepaper, modify miner.
   - Website: Create static site with whitepaper, downloads, docs.

2. **Concurrency limit**: Assuming limit of 3, split into two batches:
   - Batch 1: Blockchain-Fork, DEX, Wallet.
   - Batch 2: Whitepaper & Mining, Website.

3. **Context for Blockchain-Fork subagent**:
   ```
   Goal: Fork the DERO Homomorphic Encryption blockchain (derohe) to create Reichss_Mark (RMK) with exactly 6,000,000 max supply and 2-year halving. Update all references from DERO to Reichss_Mark/RMK. Provide the modified source code, build instructions, and genesis config.
   Context: 
   - Base repo: https://github.com/deroproject/derohe (already cloned at ~/.hermes/hermes-agent/derohe)
   - Need to modify emission curve: total supply 6M RMK, halving every ~3,942,000 blocks (2 years at 16s block time).
   - Update all string references: "DERO" -> "Reichss_Mark", "dero" -> "reichssmark", etc.
   - Key files to examine: config/genesis.json, source files defining coin parameters, etc.
   - Output: Provide full modified source code or key diff patches + instructions, build/compile commands, and new genesis block config.
   ```

4. **After collecting results**, synthesize into a repository structure:
   ```
   reichss_mark/
   ├── blockchain/          # modified derohe source
   ├── dex/                 # dex_contract.dvm, deployment_and_test.md
   ├── wallet/              # browser extension files
   ├── whitepaper/          # whitepaper.md, miner modifications
   └── website/             # website source
   ```

## Integration with Other Skills

- Use with `writing-plans` to first create a detailed implementation plan, then execute sub-tasks in parallel.
- Use with `requesting-code-review` to have a reviewer subagent check the combined output.
- Use with `test-driven-development` if sub-tasks involve testable code; include TDD instructions in context.

## Remember

- Clear context prevents subagents from going off track.
- Respect concurrency limits; batch tasks if needed.
- Synthesize results into a unified output.
- Treat off-track outputs as feedback to improve context, not as final work.

**Parallel orchestration leverages agentic AI for faster completion of complex decomposable projects.**