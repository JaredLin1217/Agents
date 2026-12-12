# Compatibility matrix

| Platform | Launcher | CI coverage |
| --- | --- | --- |
| Windows | .agents/bin/agents.cmd | PowerShell, Git, offline installation, core, hooks, rollback |
| Linux | .agents/bin/agents | PowerShell, Git, offline installation, core, hooks, rollback |
| macOS | .agents/bin/agents | PowerShell, Git, offline installation, core, hooks, rollback |

Requires Git and PowerShell 7.4 or later in the 7.x series. Use pwsh -NoProfile
-File .agents/scripts/agents.ps1 if archive extraction stripped executable bits.
See the GitHub Actions run for the tested runner versions. A Codex CLI supporting
plugin marketplaces is needed only for the native install route. Local project
hooks are optional. No hosted service, API key or global configuration is needed.
