---
name: migration
description: Preview a managed v5 project migration to the single .agents layout and verify rollback.
---

# Migration

Read docs/runbooks/migration.md in the plugin root. Run the installed CLI with
deploy migrate -TargetPath <root> -DryRun. Examine conflicts, prior state,
review items and the exact digest. Do not apply from a summary. Preserve
original knowledge, all task history and rollback evidence. Check the installed
CLI using doctor and validate changed. Recover a transaction with deploy
rollback, the recorded Id and a fresh reviewed preview.
