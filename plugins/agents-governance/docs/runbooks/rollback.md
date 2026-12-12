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
