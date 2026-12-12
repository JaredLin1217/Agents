# Recover or remove an installation

Keep the installation's transaction_id and its protected backup. Invoke the
distribution CLI, including when the project tools are missing. Inspect the
proposal, backup identity and current hashes before applying.

```powershell
$p = pwsh -NoProfile -File $cli deploy rollback -Id $id -TargetPath $target -DryRun | ConvertFrom-Json
$p | ConvertTo-Json -Depth 12
# Only after reviewing the exact proposed restoration
pwsh -NoProfile -File $cli deploy rollback -Id $id -TargetPath $target -Apply -ExpectedDigest $p.plan_digest
```

Conflicting bytes, a changed journal or a missing backup require investigation.
Do not force restoration. Interrupted deployments must be rolled back first.
A rollback restores recorded original bytes, including the previous manifest.
Ignored provenance and the runtime ignore rule stay available. Retire backups explicitly only after the
rollback window is closed. An uninstall uses the same preview and apply sequence
with deploy uninstall. It preserves project knowledge, configuration and runtime.
Removing the marketplace plugin does not uninstall project files.

If a rollback stops mid-operation, inspect the reported transaction and
obtain a fresh rollback preview for the same ID. The rollback marker pins both
journal hashes. Each destination must still match the reviewed pre-deployment
or deployed bytes. Preserve unexpected content for manual review. Reapply only
with the new digest. Once restored, the retained backup remains protected and
the deployment run is closed. A completed rollback cannot run again.

## Retry a migration

Check the restored manifest and original task revisions. The deployment journal
and backup stay protected. A v5 inventory may flag these newer records as
unknown. Keep them in place and use the current distribution for recovery.

Preview `deploy migrate` again and use the new digest. After a 6.0.0 rollback,
an empty imported task directory may remain. The distribution checks the
rolled-back transaction and every original task hash before reusing that
directory. Extra content or a changed task requires review. Never clear the
runtime directory to bypass this check.
