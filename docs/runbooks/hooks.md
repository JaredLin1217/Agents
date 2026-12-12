# Optional local hooks

Install the project first. Verify the hooks ZIP checksum, inspect the commands
and merge only intended entries from docs/templates/codex-hooks.json into the
trusted project's .codex/hooks.json. Review and trust definitions in /hooks.
Review changes again. No trust or host setting is granted by this package.

SessionStart handles startup, resume, clear, compact and fork. PreCompact and
PostCompact check saved state for manual and automatic compaction. Stop uses
stop_hook_active and one marker per session and turn to avoid repeated requests.
Read-only, plan and unknown modes never continue or write. No event parses a
transcript. The fast path checks task pointers and evidence, staging and the
current run when supplied. Use task resume and runtime list for explicit checks.
Remove only your own hook definitions before uninstalling project tools.
