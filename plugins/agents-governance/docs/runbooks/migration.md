# Migration to Agents 6

Use the installed distribution with PowerShell 7.4+ and Git. Both managed v5
root and dot layouts migrate explicitly. Resolve any current transaction,
active writer or local modification to managed files before proceeding.
Never use install to bypass a failed migration.

```powershell
$p = pwsh -NoProfile -File $cli deploy migrate -TargetPath $target -DryRun | ConvertFrom-Json
$p | ConvertTo-Json -Depth 15
# Only after reviewing source, warnings, ownership, backups and removals
pwsh -NoProfile -File $cli deploy migrate -TargetPath $target -Apply -ExpectedDigest $p.plan_digest
```

The migration checks known catalog paths and Git blob identities in addition to
the old manifest. It installs the new payload before retiring obsolete owned
paths. Original records in docs/memory/entries remain immutable. Eligible local
facts have new records with predecessor IDs and hashes. Official or stale claims
need fresh review. Review every excluded or conflicted entry before relying on it.

Older runtime files remain pinned in place. Archived tasks and receipts are
historical evidence. Active revisions are copied into new owned runs with origin
hashes. Resolve ledger mismatches explicitly. No action is replayed. Keep the
transaction ID and use the rollback guide before modifying migrated state.
Run the installed doctor, memory recall and task list. Check the target's own
configuration and wrapper registrations, then validate changed.
