# Skill Loading Mechanism — How Skills Actually Work

> Technical reference for how Hermes Agent skills are discovered, loaded, and activated at runtime.

---

## The Three Layers of "Having a Skill"

### Layer 1: Skill File Exists on Disk
Location: `~/.hermes/skills/<skill-name>/SKILL.md`

This is necessary but not sufficient. The skill being on disk means it *can* be loaded, but nothing happens automatically just because the file exists.

### Layer 2: Skill Is Listed in SOUL.md
Example in SOUL.md:
```markdown
## Key Skills to Build
1. **`objection-handling`** — Address prospect concerns...
2. **`closing`** — Recognize buying signals...
```

**This is purely cosmetic.** It's a markdown list that the agent reads as part of its identity description. It has zero runtime effect. The agent does NOT automatically load these skills.

**Verified:** The sales-dev profile's SOUL.md lists 23 skills in "Key Skills to Build" but none are loaded at runtime. The agent cannot use any of them unless explicitly told to.

### Layer 3: Skill Is Actually Loaded at Runtime
This is the ONLY way a skill's instructions take effect. The agent must call `skill_view(name='<skill-name>')` during execution, which injects the skill's SKILL.md content into the agent's context.

---

## How to Actually Give an Agent Skills

### Method A: Load via skill_view() in Workflow
Include explicit instructions in the SOUL.md that cause the agent to load skills:

```markdown
## Startup Sequence
When starting any task, load the relevant skills:
- Sales tasks: skill_view(name='objection-handling'), skill_view(name='closing')
- Research tasks: skill_view(name='customer-research')
```

### Method B: Load in Cron Job Prompts
Reference skills directly in cron job task descriptions so the agent loads them when executing.

### Method C: Agent Self-Discovers
If the SOUL.md says "When handling objections, consult the objection-handling skill" AND the agent has been conditioned to call `skill_view()` for skills it references, it may self-load. Unreliable — explicit loading is better.

---

## Verifying What an Agent Actually Has

```bash
# List all installed skills
ls ~/.hermes/skills/

# Check if a specific skill exists
ls ~/.hermes/skills/objection-handling/

# Check what a SOUL.md actually loads vs what it merely mentions
grep -c "skill_view" ~/.hermes/profiles/<profile>/SOUL.md  # >0 = actual loading
grep "Key Skills to Build" ~/.hermes/profiles/<profile>/SOUL.md  # Cosmetic only
```

---

## Common Mistake Pattern

1. Update `onboard-customer.sh` template with new skill names in "Key Skills to Build"
2. Run the script to regenerate profiles
3. Assume the agents now have those skills
4. **Reality:** The agents have a markdown list they can read but can't execute

**Fix:** After updating templates, either:
- Add `skill_view()` calls to the SOUL.md, OR
- Instruct the agent to load skills relevant to each task

---

## Skill Existence Check (as of 2026-05-16)

For the sales-dev profile's 23 listed skills:

**Installed (14):** objection-handling, objection-recognition, objection-pattern-learning, closing, negotiation, lead-qualification, ideal-customer-profile-matching, pipeline-management, deal-review-win-loss, deal-upselling, email-sequence, sales-tactics, sales-psychology, conversation-ab-testing

**Missing (9):** prospect-researcher, outreach-sequencer, crm-sync-agent, personalization-engine, objection-handler, meeting-prep-specialist, performance-tracker, lead-scoring-model, multichannel-coordination

**Loaded at runtime (0):** None. Zero `skill_view()` calls in the deployed SOUL.md.
