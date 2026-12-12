# Release notes

## 6.0.2

- Run affected project checks from the project root, preserve the actual exit
  code, and keep raw wrapper output out of receipts. Detect missing settings,
  missing checks and Git-visible input changes during validation.
- Return `passed=false` for pending source reviews. A failed project check
  still fails the run when another check needs review.
- Decode Git output as UTF-8 and preserve Unicode in redirected JSON.
  The optional hook commands locate the checkout from nested directories
  without decoding its absolute path through the host's console code page.
- Preserve the last resumable task on lock contention and support explicit
  recovery of a recorded completion. Protect exact external action history.
- Prioritize current requirements after compaction. Check affected knowledge
  sources, suppress stale conflicts and reject temporary evidence.
- Walk knowledge revisions once, including branches and withdrawn claims.
  Prioritize relevant records without trusting cached indexes.
- Limit routine writes to the current run. Block cleanup after a partial
  closure and allow a retry only for unchanged members and the same outcome.
- Check installed files against the catalog for their version. Recover an
  interrupted rollback using the recorded transaction and a new preview.
  Keep backups protected after recovery.

## 6.0.1

- Allow a fresh migration after rolling back a project with active v5 tasks.
- Check imported task directories against the rollback journal and remove only
  empty directories. Preserve local additions and stop on unexpected content.
- Recognize verified empty task directories left by a 6.0.0 rollback.
- Verify Git checkout line endings against the index and recorded hashes so
  that a clean Windows clone can pass ownership checks and idempotent upgrades.
- Handle a new checkout without a knowledge directory and keep Git diagnostics
  separate from file names during validation.

## 6.0.0

- One project layout, strict JSON CLI and a self-contained offline plugin.
- Explicit migration from managed predecessor projects, reversible deployments
  and protected project settings.
- Immutable verified knowledge, revision recovery and audited runtime retention.
- Affected checks during iteration and a single committed delivery receipt.
- Separate opt-in hooks and deterministic archives with SHA-256 checksums.

Read the migration and rollback guides before upgrading a project.
