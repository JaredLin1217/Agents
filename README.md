# Agents Governance

Local, offline-first governance for Codex projects. Keep shared rules in Git,
verify knowledge against durable sources, resume interrupted work and deploy
only owned files. PowerShell 7.4+ and Git are required. The distribution version
comes from [agents.json](agents.json). No telemetry or background service.

## Install the plugin

With a Codex CLI that supports plugin marketplaces, run the following from
outside the source checkout. Review the source before installing.

```powershell
codex plugin marketplace add JaredLin1217/Agents --ref v6.0.0
$plugin = codex plugin add agents-governance@agents-local-marketplace --json | ConvertFrom-Json
$cli = Join-Path $plugin.installedPath 'scripts/agents.ps1'
pwsh -NoProfile -File $cli doctor -Json
```

For offline use, download the governance ZIP and matching SHA-256 file from
[Releases](https://github.com/JaredLin1217/Agents/releases). Compare
`Get-FileHash -Algorithm SHA256` with the first checksum field, extract into
a new directory, and set `$cli` to the extracted `scripts/agents.ps1`.
The same CLI works without Codex. Only the optional hooks require native trust.

## Install in an existing Git repository

```powershell
$target = (Resolve-Path -LiteralPath './my-project').Path
$plan = pwsh -NoProfile -File $cli deploy install -TargetPath $target -DryRun -Json | ConvertFrom-Json
$plan | ConvertTo-Json -Depth 12
# After reviewing all changes and confirming there are no conflicts
pwsh -NoProfile -File $cli deploy install -TargetPath $target -Apply -ExpectedDigest $plan.plan_digest
```

Keep the returned transaction ID. An unowned AGENTS.md stops installation.
Use the [migration guide](docs/runbooks/migration.md) for existing managed
projects. The plugin survives removing a project installation and vice versa.

## Work in an installed project

```powershell
pwsh -NoProfile -File .agents/scripts/agents.ps1 doctor
pwsh -NoProfile -File .agents/scripts/agents.ps1 plan -Objective 'Fix import' -Acceptance 'Existing fixtures import successfully'
pwsh -NoProfile -File .agents/scripts/agents.ps1 validate changed
# At handoff
pwsh -NoProfile -File .agents/scripts/agents.ps1 validate checkpoint
```

Use `.agents/bin/agents` or `.agents/bin/agents.cmd` as shortcuts.
In the Provider use `bin/agents` or `scripts/agents.ps1`.
See [operations](docs/runbooks/agents-operator-guide.md), [rollback](docs/runbooks/rollback.md),
[hooks](docs/runbooks/hooks.md), [compatibility](docs/compatibility.md),
[review](docs/reviews/agents-6-review.md) and [releases](docs/runbooks/release.md).

Apache-2.0. Copyright 2026 Yu-Jie, Lin. See LICENSE and NOTICE.
