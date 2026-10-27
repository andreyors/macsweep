# Changelog

## Unreleased

- Safe tier: Chromium/Electron cache folders in `~/Library/Application Support` (moved to Trash at
  their path under `~`, so same-named caches never collide); detach mounted `.dmg` installers stored
  under the home folder.
- `--dev`: `mise prune`, `uv cache prune`, `pnpm store prune`, `dotnet nuget locals all --clear`.
- `--docker`: size estimate from `docker system df` (was 0K); prune caches of `docker-container`
  buildx builders (re-stopping builders that were stopped); `fstrim` inside a running Colima VM so
  pruned space returns to macOS.
- Fix: `--execute` with nothing to clean crashed with `ITEMS[@]: unbound variable` on macOS's
  bash 3.2.
- Items whose name contains the `|` field separator are skipped instead of corrupting the run.

## 0.1.0 — 2026-08-03

Initial release.

- Dry-run by default; safe tier moves items to Trash instead of permanent delete.
- Categories: safe (Caches/Logs/Trash), `--dev` (Xcode, Homebrew, npm, Yarn, pip, CocoaPods, Cargo,
  gem), `--docker`, `--ai` (Ollama, Hugging Face, LM Studio, Xcode predictive models).
- Confirmation gate on `--execute` with a `--yes` bypass for automation.
- Root/sudo guard; scoped, opt-in `sudo tmutil thinlocalsnapshots` for local Time Machine snapshot
  purgeable space.
- Xcode/Simulator running-process guard before touching DerivedData/simulator caches; Docker
  daemon-reachability check before pruning.
- Denylisted `~/Library/Caches` subpaths, each with an inline rationale.
- Stale-lock recovery, live progress bar (TTY-only), `--verbose` per-category breakdown,
  `--include-recent` override for the 24h age gate on DerivedData/simulator caches, `--history`
  summary of past runs.
- Full bats-core test suite.
