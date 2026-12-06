# Skill Install Pattern & Current State

> Reference for how skills are installed and tracked in the AutomatedAgents platform.

## Installation Pattern (onboard-customer.sh)

The onboarding script installs skills from git repos using a consistent pattern:

```bash
# 1. Clone the repo (if not already present)
SKILLS_DIR="$HERMES_SKILLS_DIR/<repo-name>"
if [ ! -d "$SKILLS_DIR" ]; then
    git clone <repo-url> "$SKILLS_DIR"
else
    cd "$SKILLS_DIR" && git pull
fi

# 2. Copy individual skills to the main skills directory
for skill_dir in "$SKILLS_DIR/<path-to-skills>"/*; do
    if [ -d "$skill_dir" ] && [ -f "$skill_dir/SKILL.md" ]; then
        skill_name=$(basename "$skill_dir")
        if [ ! -d "$HERMES_SKILLS_DIR/$skill_name" ]; then
            cp -r "$skill_dir" "$HERMES_SKILLS_DIR/"
        fi
    fi
done
```

## Currently Installed Repos (as of 2026-05-17)

| Step | Repo | Skills Dir | ~Count | Status |
|------|------|------------|--------|--------|
| 5.5 | coreyhaines31/marketingskills | `skills/` | 40 | Pre-existing |
| 5.6 | louisblythe/Sales-Skills | `skills/` | 100+ | Pre-existing |
| 5.7 | markdown-viewer/skills | `skills/` | 0 (empty) | Pre-existing |
| 5.8 | 45ck/business-analysis-skills | `workflows/` + `quality/` | 12 | Installed this session |
| 5.9 | anthropics/knowledge-work-plugins | `small-business/skills/` | 31 | Added this session |

**Total skills with SKILL.md on disk: ~211** (excluding blockchain skills)

## Adding a New Repo

1. Add a new step in `onboard-customer.sh`
2. Follow the pattern above
3. Update the step numbering in all echo labels
4. **Also install directly to the live system** — onboarding script only affects new deployments
5. Update each affected profile's SOUL.md with `skill_view()` calls

## Important Notes

- Skills are copied to `~/.hermes/skills/<skill-name>/` — flat structure
- The `if [ ! -d ... ]` check prevents overwriting (safe to re-run)
- **Updating onboarding script does NOT update existing live profiles**

## Profile Skill Coverage (as of 2026-05-17)

| Profile | skill_view calls |
|---------|-----------------|
| boss | 135 |
| content-marketer | 144 |
| sales-dev | 131 |
| finance-analyst | 117 |
| support-lead | 115 |
| research-analyst | 113 |
| exec-assistant | 163 |
| **TOTAL** | **918** |

**Coverage: 211 of 211 installed non-blockchain skills referenced by at least one profile.**

## Audit Checklist

1. `find ~/.hermes/skills -maxdepth 2 -name "SKILL.md" | wc -l` — total installed
2. For each profile: `grep -c "skill_view" ~/.hermes/profiles/<name>/SOUL.md`
3. Check for unreferenced skills across all profiles
4. **Don't forget exec-assistant** — often overlooked, needs broadest coverage
5. Verify no "Key Skills to Build" sections without corresponding `skill_view()` calls
