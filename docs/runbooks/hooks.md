# Optional local hooks

Install the project first. Verify the hooks ZIP checksum, inspect the commands
and merge only intended entries from docs/templates/codex-hooks.json into the
trusted project's .codex/hooks.json. Review and trust definitions in /hooks.
Review changes again. No trust or host setting is granted by this package.

When upgrading an earlier template, compare both command fields. The
commands use Git's relative path back to the worktree root, including from
subdirectories with non-ASCII names. Replace only the reviewed definitions
you own. A changed hook still requires native review.

SessionStart handles startup, resume, clear, compact and fork. PreCompact and
PostCompact check saved state for manual and automatic compaction. Stop uses
stop_hook_active and one marker per session and turn to avoid repeated requests.
Read-only, plan and unknown modes never continue or write. No event parses a
transcript. The fast path checks task pointers and evidence, staging and the
current run when supplied. The context prioritizes the latest correction and
knowledge linked to the single active task. It checks conflicts across all
records, then verifies a limited selection of sources. Summaries can be
truncated. Use task resume, memory recheck and runtime list for full inspection.
Remove only your own hook definitions before uninstalling project tools.
