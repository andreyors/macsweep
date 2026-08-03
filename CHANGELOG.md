# Changelog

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
