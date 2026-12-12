# Release notes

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
