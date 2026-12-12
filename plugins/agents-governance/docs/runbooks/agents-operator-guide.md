# Operator guide

Use the local launcher in .agents/bin inside an installed repository. The
distribution provides bin/agents and scripts/agents.ps1. Run help to see each
verb and accepted arguments. JSON is the default. Options accept one or two
leading hyphens. Exit 0 means success, 1 failed checks, 2 invalid or blocked
actions and 3 review required. Conflict lists in a preview must be empty before
applying. Set AGENTS_READ_ONLY=1 or pass -ReadOnly for inspection.

## Working agreement

Read the latest goal and applicable instructions. Inspect relevant files and
Git first. For material work, run plan -Objective <goal> -Acceptance <outcome>.
Use -Path with comma-separated repository-relative files for a narrow plan or
validate changed. Without paths Changed inspects staged, unstaged and new paths.
Use validate checkpoint once for a handoff. Check the returned receipt and scope.
A narrow check cannot establish full coverage. The release gate is separate.

## After a fresh checkout

Run the installed doctor before upgrading. Git can change LF to CRLF on
checkout. Ownership checks accept a different line ending only when the
normalized bytes match the Git index and the alternate bytes match the saved
hash. Edits and mixed line endings still require review. Preview an upgrade
with the distribution CLI. A current installation should need no changes.

## Project checks

Only add reviewed local PowerShell wrappers to .agents/config.json. A check is
an object in consumer_checks with path, arguments (string array) and optional
paths (project-relative wildcards). Configure product checks explicitly.
Checkpoint runs every registered wrapper. Changed selects matching wrappers.
A wrapper must exit nonzero on failure. Execution uses local permissions.
No program should write secrets or customer data to receipts.

## Project evidence

Run memory recall with -Query, -Tag, -Module or -File (comma-separated), and
-Scope or -Expand as needed. memory recheck -VerifyOfficial compares official
documents live. memory export emits the expanded active set to stdout. memory
index and task index rebuild advisory views. Source files remain authoritative.

Prepare a reviewed copy of templates/knowledge-entry.json in a registered run.
Use memory promote -InputPath <path> -Automatic. Review semantic support,
verification time, source kind, hash and deadline before publication. Exclude
sensitive data. Automated official promotions verify live. Replace with a fresh
ID and supersedes, or use memory retract with status retracted and retracts.
Conflicts suspend recall. Native memory has no authority.

Use templates/task-input.json in registered scratch space. task save -InputPath
<path> -ExpectedRevision 0 creates an immutable revision. Subsequent saves and
task complete require the actual revision. task list and task resume -Id <id>
check state. Inspect all reported drift. Never replay completed external actions.
After a crash, task reconcile requires Id, InputPath, ExpectedRevision, the
orphan revision's ExpectedDigest and a Reason. Multiple candidates need a choice.

## Runtime

Run runtime create -Purpose <purpose>, then runtime register -RunId <id> -Path
.agents/runtime/runs/<id>/<new-directory> -Category scratch -Purpose <purpose>.
Write under that directory, then runtime complete -RunId <id> -Status completed,
failed or interrupted. Inspect runtime list -Expand. Ledger and state are scoped
to the active contract. Earlier data stays protected. Scratch and packages expire
after seven days, validation after thirty and completed tasks after ninety.
Deployment backups and unresolved failures require explicit retirement.

Preview runtime plan-cleanup -Id <artifact> or omit Id to inspect all. Store the
JSON in an already registered, open scratch folder. Use runtime cleanup -InputPath
<plan> -ExpectedDigest <digest>. Review exclusions and global blockers. Recheck
on any change. runtime retire needs Id and Reason. runtime reconcile takes the
observed record digest, Id and Reason for an interrupted delete, failed write
or abandoned lock. Preserve unknown bytes. Git state, host memory and external
caches remain outside this contract.

## Deployment

Use the installed plugin or distribution launcher. Choose deploy install,
migrate, upgrade, uninstall or rollback with -TargetPath <existing Git root>.
Preview using -DryRun, review the exact operations and apply using -Apply
-ExpectedDigest <plan_digest>. Rollback additionally requires -Id. The target
keeps its settings, knowledge, protected runtime and runtime ignore rule when
uninstalled. Hooks are separate, opt-in and require native trust review.
sources check runs offline. sources compare makes explicit HTTPS requests to
official documents and reports drift without renewing review dates.
