<div align="center">

# macsweep

**Safe, auditable disk cleanup for macOS** — Xcode DerivedData, Homebrew, Docker,
npm/pip/Yarn caches, and local AI model caches (Ollama, Hugging Face, LM Studio).

[![CI](https://github.com/andreyors/macsweep/actions/workflows/ci.yml/badge.svg)](https://github.com/andreyors/macsweep/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
![Shell: bash](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnu-bash&logoColor=white)

</div>

---

Free up disk space on a Mac without wondering what you just deleted. Dry-run by
default, a confirmation prompt before anything changes, and the everyday
"safe" tier (caches, logs) moves to Trash instead of `rm -rf` — so a mistake
is a normal Finder undo, not a support ticket.

## Quick start

```bash
git clone https://github.com/andreyors/macsweep.git
cd macsweep
./macsweep
```

Real output, captured from this repo's own author's machine:

```
$ ./macsweep
macsweep
Mode: DRY RUN — nothing will change. Re-run with --execute to apply.

== Safe tier (Caches, Logs, Trash) ==
  User app caches                              27.83G   /Users/you/Library/Caches
  User logs                                    539.9M   /Users/you/Library/Logs

Estimated reclaimable: 28.36G

This was a dry run. Re-run with --execute to apply.
Add --dev / --docker / --ai to include more categories.
```

`--verbose` breaks each category down further:

```
$ ./macsweep --verbose
  User app caches                              27.83G   /Users/you/Library/Caches
      top 5 in /Users/you/Library/Caches:
        5.96G    JetBrains/
        5.19G    Yarn/
        3.63G    go-build/
        3.37G    Homebrew/
        1.62G    Google/
```

Nothing happens until you say so:

```bash
./macsweep --execute          # prompts to confirm, then applies the safe tier
./macsweep --execute --yes    # no prompt — for cron/launchd
```

## Why another one

This space is crowded — [MacOS-Maid](https://github.com/jgamblin/MacOS-Maid),
[disky](https://github.com/biliboss/disky), [Mole](https://github.com/tw93/Mole),
[mac-cleaner-cli](https://github.com/guhcostan/mac-cleaner-cli), and even
[MacPaw's own free CLI](https://github.com/MacPaw/cleanmymac-cli) all solve
some version of this problem, several of them well. macsweep doesn't claim to
do more than they do. What it offers instead:

- **One bash file, no dependencies.** Read the whole thing in five minutes —
  there's nothing to trust that you haven't personally verified.
- **Dry-run by default**, with a confirmation prompt before `--execute` ever
  touches disk.
- **Reversible where it matters.** The safe tier (caches/logs) moves to Trash
  instead of deleting — undo via Finder until you empty it yourself.
- **Every deletion attempt is logged**, failures included — a locked file
  fails loudly, not silently, and the live progress bar visibly stalls
  instead of reporting false success.
- **macOS-specific correctness**: refuses to run under `sudo`, checks whether
  Xcode/Simulator/Docker are in a state where clearing their caches is safe
  before touching them, and explains *why* a `df` delta after cleanup can be
  smaller than expected (APFS purgeable space / local Time Machine snapshots
  — a real and common source of confusion, not a bug in this tool).

## What it cleans

| Flag | Category | Deletion | Notes |
|---|---|---|---|
| *(default)* | User Caches, Logs, QuickLook thumbnails, crash reports, Trash; Chromium/Electron cache folders in Application Support (`Code Cache`, `GPUCache`, shader caches, `Service Worker/CacheStorage`) | **Trash-based** (reversible) | Denylisted subpaths (e.g. `com.docker.docker`, `com.apple.bird`) are skipped — see the script for why. App cache folders keep their path under `~` inside the Trash folder, so same-named caches never collide; the browser profile around them is never touched. Also detaches mounted `.dmg` installers stored under your home folder (reversible — open the `.dmg` again). |
| `--dev` | Xcode DerivedData/DeviceSupport/simulator caches, Homebrew, npm, Yarn, pip, CocoaPods, Cargo, RubyGems, mise (unused tool versions), uv, pnpm store, NuGet | Permanent | DerivedData/simulator items modified in the last 24h are skipped by default (`--include-recent` to force). Skips if Xcode/Simulator is running and you decline to quit it. |
| `--docker` | `docker system prune -af`, caches of `docker-container` buildx builders, Colima disk trim | Permanent | Only runs if the Docker daemon is actually reachable — otherwise it's skipped with a message, not a cryptic connection error. The estimate comes from `docker system df` (volumes excluded — they are never pruned). A stopped buildx builder is stopped again after its prune. If Colima is running, `fstrim` inside the VM hands the pruned space back to macOS — without it the VM's disk file does not shrink. |
| `--ai` | Ollama models, Hugging Face cache, LM Studio models, Xcode predictive code models | Permanent | Kept separate from `--dev` — these are multi-GB model weights, not rebuild-cheap build caches. |

## Usage

```
macsweep                    # dry run, safe tier only
macsweep --execute          # apply safe tier (prompts to confirm)
macsweep --execute --yes    # apply safe tier, no prompt (cron/automation)
macsweep --dev               # + developer tool caches
macsweep --docker            # + docker system prune (if the daemon is up)
macsweep --ai                 # + local AI model caches
macsweep --verbose            # show top-5 largest subdirectories per category
macsweep --include-recent     # don't skip DerivedData/simulator items modified <24h ago
macsweep --history            # print a summary of past runs
```

Flags compose: `macsweep --dev --docker --ai --execute --yes` runs everything,
unattended.

## Safety model

What this script **never** touches, under any flag:

- Anything under `/System` or the root-owned system caches (`/Library/Caches`)
  — Apple manages these; clearing them is low-reward and occasionally breaks
  things in ways that are hard to diagnose.
- Anything requiring `sudo` for its main operation — the script refuses to
  run under `sudo`/root outright (it only needs your own home directory).
  The Colima trim runs `sudo fstrim` *inside the Linux VM* (passwordless
  there), never on your Mac.
  The one exception is a single, explicitly opt-in, scoped `sudo
  tmutil thinlocalsnapshots` call, offered only if local Time Machine
  snapshots are detected holding purgeable space, never under `--yes`.
- The Downloads folder, Xcode Archives (your exported builds), or anything
  outside the specific paths listed in the table above.

What it does before deleting anything:

1. Computes every item's size first (dry-run pass) and shows you the total.
2. Prompts `Proceed with cleanup? [y/N]` before `--execute` changes anything
   (skippable with `--yes` for scripted use; refuses instead of hanging if
   there's no TTY to prompt on).
3. Checks whether Xcode/Simulator is running before touching DerivedData or
   simulator caches, and whether the Docker daemon is actually reachable
   before pruning.
4. Logs every deletion attempt — including failures — to
   `~/Library/Logs/macsweep/<timestamp>.log`.

## Testing

```bash
brew install bats-core
bats tests/macsweep.bats
```

The suite exercises pure functions (size formatting, the denylist matcher,
progress-bar math) directly, and side-effecting behavior (locking, Trash
moves, the Docker/root guards) against a throwaway fake `$HOME` — it never
touches your real machine. CI runs the same suite plus `shellcheck` on every
push.

## License

[MIT](LICENSE)
