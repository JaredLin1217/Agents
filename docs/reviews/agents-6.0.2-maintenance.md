# Maintenance retest for Agents 6.0.2

Reviewed on 2026-12-12 against the public [v6.0.1 release](https://github.com/JaredLin1217/Agents/releases/tag/v6.0.1).
The baseline was commit `2d27a65`. Tests used disposable Git projects on
Windows, PowerShell 7.4.22 and 7.6.9, Git 2.55.0.windows.5 and Codex CLI
0.177.1. Keep separate evidence for hosted runners and real project pilots.

## What matters in an installed project

| Risk reproduced | Expected behavior | Regression coverage |
| --- | --- | --- |
| A selected wrapper ran in the calling directory or silently dropped out of Changed. | Resolve paths relative to the project. Select changed wrappers and all registrations after a config edit. Preserve separate invocations of the same wrapper. | `Test-ProductMaintenance` |
| A check edited a tracked input and still reported a clean pass. Removal of the configuration silently disabled coverage. | Compare Git and file state again. Fail visibly for missing settings or checks. Report the number of registered checks in doctor. | `Test-ProductMaintenance` |
| Output from a failing product check appeared in its receipt. | Preserve the exit code, omit raw output and arguments. A pending source review returns exit 3 and a false pass flag. A failed check takes precedence. | `Test-ProductMaintenance` |
| A lock collision could leave a completed pointer and an active task. | Keep the previous revision readable. Require a matching revision and digest to recover a recorded completion. Preserve completed external actions. | `Test-CheckpointRecovery` |
| Source drift could conceal a competing claim or leave a task without its latest correction. | Suppress conflicts, inspect changed sources and prioritize the current correction during compaction. Reject temporary evidence and damaged chains. | `Test-DurableSources`, `Test-Hooks` |
| Cleanup could encounter a directory that disappeared during deletion, or only some members of a run could close. | Preserve unreviewed content. Verify the deletion event or original closure intent and every member before resuming. | `Test-RunRecovery` |
| A partial manifest looked healthy. A rollback could stop after restoring only some files. | Compare ownership against the versioned catalog. Require the recorded journal, a fresh preview and unchanged bytes. | `Test-Deployment`, `Test-InterruptedRollback` |
| A background Windows process decoded Chinese Git paths using code page 950. This changed the task index digest and broke root discovery. | Decode Git output as UTF-8, preserve Unicode JSON and use the relative path to the Git root in both hook commands. | `Test-RedirectedSession` |

See the [maintenance tests](../../tests/test-maintenance.ps1) and
[workflow tests](../../tests/test-workflow.ps1). The former includes negative
cases. Their expected failures are asserted inside isolated fixtures.

## Installation and continuity

The README marketplace commands installed the published plugin into a
temporary Codex home. All 53 installed files matched the verified ZIP by
SHA-256. Removal was confined to that home. For local candidates, the
marketplace suite installs from the checkout and exercises the returned
`installedPath`.

A separate v6.0.1 checkout held a CSV inventory, a registered import check,
a scoped instruction override, verified knowledge, an open task, an earlier
receipt and a completed action. Upgrading to the candidate preserved the
project records. The import test still checked for 15 units. A second upgrade
reported `unchanged`. Rollback restored all 40 sampled file hashes and removed
only the two newly installed catalog files. The earlier task resumed without
drift. Both supported v5 layouts were also migrated, rolled back and retried.

An additional skip-version trial used the published v6.0.0 ZIP with staged
and unstaged edits to the same CSV and an untracked draft. Upgrade and
rollback preserved the index and 36 sampled hashes. In a separate trial,
two PowerShell versions tried to save the same task revision concurrently.
One succeeded and one was rejected. Resuming in the foreground agreed with
the background writer's index digest. The reviewed third revision retained
the single completed action.

## Local scale observations

Elapsed seconds include process startup. These are diagnostic samples during
development. They depend on host load, filesystem and data shape.

| Scenario | Baseline | Candidate |
| --- | ---: | ---: |
| Changed for a documentation path with 612–615 registered artifacts | 5.50–5.63 | 1.55–1.57 |
| Read-only inventory in the same four runs | 4.45–4.52 | 3.01–3.12 |
| SessionStart with one task and 1,000 independent records sharing a file | 41.20 | 5.25 |
| SessionStart with a chain of 1,000 revisions of one fact | 22.33 before the traversal change | 1.26 |

The first two rows used candidate, baseline, baseline and candidate in that
order against the same project. Each validation added one receipt. An earlier
round under different load took 12.5–14.6 seconds for the baseline Changed
and 3.5–4.1 seconds for the candidate. Use comparable data when timing a
local project. A complete inventory examines all registered paths and may
take longer than a daily check.

The two session samples used read-only event JSON. Changing the shared file
suppressed all 1,000 facts. The revision test returned only the last entry.
The latter baseline was an intermediate build. These timings do not guarantee
a deadline for arbitrary projects, network drives or live model interactions.

## Operational boundaries

All 11 hashes in the [source registry](../agents/sources.json) matched at
comparison. No deadline was extended. The review used the documented
[CLI](https://learn.chatgpt.com/docs/developer-commands),
[instruction discovery](https://learn.chatgpt.com/docs/agent-configuration/agents-md),
[hooks](https://learn.chatgpt.com/docs/hooks) and
[memory settings](https://learn.chatgpt.com/docs/customization/memories).
Native trust and global settings stayed unchanged.

In an installed project, run doctor, register reviewed project checks and
inspect the affected plan before relying on validation. A governance-only
pass gives no product test coverage. For a delivery, use one checkpoint and
inspect its receipt. Consult the [operator guide](../runbooks/agents-operator-guide.md)
and [rollback procedure](../runbooks/rollback.md) before acting on drift.
