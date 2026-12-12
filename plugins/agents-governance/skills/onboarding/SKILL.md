---
name: onboarding
description: Inspect a local project and prepare its first offline Agents Governance installation.
---

# Install Agents

Use the plugin root two levels above this skill directory. Locate its
scripts/agents.ps1 relative to this file. Never infer a user's cache path.
Run doctor and deploy install -TargetPath <absolute Git root> -DryRun -Json.
Explain the plan, conflicts and local data boundary. The CLI writes only after
explicit authorization, with -Apply -ExpectedDigest <plan_digest>. Use deploy
migrate for existing predecessor projects. Stop on unowned rules. After install
use the target .agents/bin launcher. Hooks require separate trust review.
