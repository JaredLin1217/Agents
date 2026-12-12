# Agents Governance

Local, offline-first governance for Codex projects. Keep shared rules in Git,
verify knowledge against durable sources, resume interrupted work and deploy
only owned files. PowerShell 7.4+ and Git are required. The distribution version
comes from [agents.json](agents.json). No telemetry or background service.

## Install the plugin

Use the [Codex marketplace CLI](https://learn.chatgpt.com/docs/developer-commands)
from outside the source checkout. Review the [latest public release](https://github.com/JaredLin1217/Agents/releases/latest)
first. This online example resolves a published 6.x tag, even on a development branch.
Keep the tag to reproduce the installation across machines.

```powershell
$release = Invoke-RestMethod 'https://api.github.com/repos/JaredLin1217/Agents/releases/latest'
$tag = $release.tag_name
if ($release.draft -or $release.prerelease -or $tag -cnotmatch '^v6\.\d+\.\d+$') { throw 'Review the release' }
codex plugin marketplace add JaredLin1217/Agents --ref $tag
if ($LASTEXITCODE) { throw 'Review the marketplace registration' }
$plugin = codex plugin add agents-governance@agents-local-marketplace --json | ConvertFrom-Json
if ($LASTEXITCODE -or $plugin.version -cne $tag.Substring(1)) { throw 'Check the installed version' }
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
$previewExit = $LASTEXITCODE
$plan | ConvertTo-Json -Depth 12
if ($previewExit -or $plan.conflicts.Count -or !$plan.plan_digest) { throw 'Review this target before installing' }
# After reviewing all changes and confirming there are no conflicts
pwsh -NoProfile -File $cli deploy install -TargetPath $target -Apply -ExpectedDigest $plan.plan_digest
if ($LASTEXITCODE) { throw 'Inspect the deployment result' }
pwsh -NoProfile -File (Join-Path $target '.agents/scripts/agents.ps1') doctor -Json
```

Keep the returned transaction ID. An unowned AGENTS.md stops installation.
For managed 6.x projects use `deploy upgrade` in both commands with a new
preview. For managed 5.x projects use the [migration guide](docs/runbooks/migration.md).
Project installation and marketplace registration have separate lifecycles.

## Work in an installed project

Start with `doctor`. An empty project check list covers governance only.
[Register your project's tests](docs/runbooks/agents-operator-guide.md#project-checks)
to validate the product. Inspect `plan.checks` before editing. A delivery
checkpoint runs all registered checks once.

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
[review](docs/reviews/agents-6-review.md), [maintenance tests](docs/reviews/agents-6.0.2-maintenance.md)
and [releases](docs/runbooks/release.md).

Apache-2.0. Copyright 2026 Yu-Jie, Lin. See LICENSE and NOTICE.
