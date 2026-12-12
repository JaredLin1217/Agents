# Release procedure

Use agents.json for the version and declared evidence path. Edit canonical
Provider files, run package sync and review its generated plugin. Run plan and
validate changed, then commit source. Run one Provider validate checkpoint -Json
on that clean commit. Use release capture -InputPath <receipt_path> from the
same checkout and host. Commit only the declared evidence file. Require
release verify -RequireReleaseReady before pushing and again on the tag.
A new source digest requires new evidence. Expiry is thirty days after the check.

Wait for platform CI on the evidence commit. Recheck remote identity, write
access and tag availability. Push the matching annotated version tag. Only the
tag workflow's publication job has contents write. It validates the candidate,
stages a draft with checksums, downloads and checks every asset, then publishes.
Verify the public release and tagged marketplace. Never replace another tag.
Offline evidence covers disposable targets. Report CI results separately.

Use a full Git checkout with the predecessor objects and an installed Codex CLI
for the native marketplace acceptance test. The test uses a temporary CODEX_HOME.
Review the [Actions permission model](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)
before changing job permissions. A failed draft check leaves the release private
for inspection. Never publish an unverified draft or overwrite a release asset.
