# Profile Memory & User Context Sharing

## MEMORY.md / USER.md in Profiles

Each Hermes profile has its own `memory/` directory. Adding a `USER.md` (or `MEMORY.md`) file
injects persistent user context into the system prompt for that profile every session.

### What It Does
- **Without it:** Each profile starts cold every session — no knowledge of the user's project,
  wallet addresses, preferences, or prior decisions.
- **With it:** The profile remembers who the user is, what project they're working on, key
  addresses/passwords/env-vars, and recurring preferences.

### What to Include
For business profiles sharing a single human operator:
```markdown
## User Profile
- **Project:** RMX (Dero blockchain fork)
- **Working directory:** ~/derohe/
- **Premine address:** dero1qy98ts2ht9q5wplm4njq8u2ap8em3wfxqr0lxnwkm4m6zqcn8e9mgqqw77qj8
- **Model preference:** inclusionai/ring-2.6-1t:free via OpenRouter
- **User style:** Prefers direct, actionable solutions. Concise commands, not lengthy explanations.
  Structured output with numbered sections and copy-pasteable code blocks.
```

### Setup
```bash
for profile in exec-assistant content-marketer sales-dev finance-analyst \
  support-lead research-analyst boss; do
  mkdir -p ~/.hermes/profiles/$profile/memory
done
```

> All business profiles share the same human operator. Context can be identical or
> role-specific depending on whether the profile needs tailored instructions.