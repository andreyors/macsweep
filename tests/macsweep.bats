#!/usr/bin/env bats
#
# Tests run against a throwaway HOME sandbox (never the real one). Sourcing
# the script (via BASH_SOURCE guard in macsweep) loads all functions without
# executing main().

setup() {
  export SCRIPT="$BATS_TEST_DIRNAME/../macsweep"
  export TESTDIR
  TESTDIR="$(mktemp -d)"
  export HOME="$TESTDIR/home"
  mkdir -p "$HOME"
  export MACSWEEP_LOCKFILE="$TESTDIR/macsweep.lock"
  ORIGINAL_PATH="$PATH"
  source "$SCRIPT"
}

teardown() {
  # use_stub_path points PATH into $TESTDIR; restore it first, or deleting
  # $TESTDIR removes the very `rm` bats calls after teardown.
  export PATH="$ORIGINAL_PATH"
  rm -rf "$TESTDIR"
}

# Seeds a small cache item under the fake HOME's ~/Library/Caches.
seed_cache_file() {
  local app="${1:-com.example.app}"
  mkdir -p "$HOME/Library/Caches/$app"
  echo hello > "$HOME/Library/Caches/$app/blob"
}

# Path of the Trash folder this run's macsweep --execute created, if any.
trash_run_dir() {
  find "$HOME/.Trash" -maxdepth 1 -name 'macsweep-*' -type d | head -1
}

# Where stubbed commands record "<name> <args>" for every call.
CALLS_LOG_NAME="calls.log"

# Base utilities macsweep (and make_stub's chmod) need to run at all. Cleanup
# tools that ship in /usr/bin (gem, pip3, xcrun, hdiutil, ...) are left out.
SANDBOX_SYSTEM_TOOLS=(bash awk basename cat chmod date df dirname du find grep
  head mkdir mv pgrep rm sed sleep sort tail tput tr wc)

# Restricts PATH to stubs plus SANDBOX_SYSTEM_TOOLS, so a test sees only the
# tools it stubbed — never the developer's real docker, mise, gem, etc.
use_stub_path() {
  local tool
  mkdir -p "$TESTDIR/bin" "$TESTDIR/sysbin"
  for tool in "${SANDBOX_SYSTEM_TOOLS[@]}"; do
    ln -s "$(command -v "$tool")" "$TESTDIR/sysbin/$tool"
  done
  export PATH="$TESTDIR/bin:$TESTDIR/sysbin"
}

# Writes an executable stub: it logs its call, then runs the optional body.
make_stub() {
  local name="$1" body="${2:-}"
  mkdir -p "$TESTDIR/bin"
  cat > "$TESTDIR/bin/$name" <<EOF
#!/bin/bash
echo "$name \$*" >> "$TESTDIR/$CALLS_LOG_NAME"
$body
EOF
  chmod +x "$TESTDIR/bin/$name"
}

calls_log() {
  cat "$TESTDIR/$CALLS_LOG_NAME" 2>/dev/null
}

# ---------------------------------------------------------------------------
# human()
# ---------------------------------------------------------------------------

@test "human: 0 KB" {
  [ "$(human 0)" = "0K" ]
}

@test "human: sub-megabyte stays in K" {
  [ "$(human 1023)" = "1023K" ]
}

@test "human: exactly 1 MB" {
  [ "$(human 1024)" = "1.0M" ]
}

@test "human: exactly 1 GB" {
  [ "$(human 1048576)" = "1.00G" ]
}

@test "human: negative input clamps to 0K instead of crashing" {
  [ "$(human -500)" = "0K" ]
}

# ---------------------------------------------------------------------------
# size_kb()
# ---------------------------------------------------------------------------

@test "size_kb: nonexistent path is 0" {
  [ "$(size_kb "$TESTDIR/does-not-exist")" = "0" ]
}

@test "size_kb: reports nonzero for a populated dir" {
  mkdir -p "$TESTDIR/data"
  dd if=/dev/zero of="$TESTDIR/data/f1" bs=1024 count=2 >/dev/null 2>&1
  local kb
  kb=$(size_kb "$TESTDIR/data")
  [ "$kb" -ge 2 ]
}

# ---------------------------------------------------------------------------
# skip-list matcher
# ---------------------------------------------------------------------------

@test "skip-list: denylisted subpath is excluded" {
  is_skipped_cache_subpath "com.docker.docker"
}

@test "skip-list: sibling not on the list is not excluded" {
  ! is_skipped_cache_subpath "com.example.randomapp"
}

# ---------------------------------------------------------------------------
# render_progress()
# ---------------------------------------------------------------------------

@test "render_progress: 0 percent" {
  run render_progress 0 4194304 "starting"
  [[ "$output" == *"0%"* ]]
}

@test "render_progress: 50 percent" {
  run render_progress 2097152 4194304 "halfway"
  [[ "$output" == *" 50%"* ]]
}

@test "render_progress: 100 percent" {
  run render_progress 4194304 4194304 "done"
  [[ "$output" == *"100%"* ]]
}

@test "render_progress: zero total shows nothing-to-clean, no divide by zero" {
  run render_progress 0 0 "empty"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to clean"* ]]
}

@test "render_progress: current exceeding total clamps to 100 percent" {
  run render_progress 5000000 4194304 "overflow"
  [[ "$output" == *"100%"* ]]
}

# ---------------------------------------------------------------------------
# require_not_root()
# ---------------------------------------------------------------------------

@test "require_not_root: refuses when euid is 0" {
  run require_not_root 0
  [ "$status" -ne 0 ]
}

@test "require_not_root: allows a normal euid" {
  run require_not_root 501
  [ "$status" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Lock acquisition
# ---------------------------------------------------------------------------

@test "acquire_lock: first call succeeds and records its pid" {
  acquire_lock
  [ -f "$MACSWEEP_LOCKFILE/pid" ]
  release_lock
}

@test "acquire_lock: refuses while held by a genuinely running process" {
  acquire_lock
  # overwrite pid with our own long-lived subshell's pid, still alive
  sleep 30 &
  local holder=$!
  echo "$holder" > "$MACSWEEP_LOCKFILE/pid"
  run acquire_lock
  [ "$status" -ne 0 ]
  kill "$holder" 2>/dev/null || true
  release_lock
}

@test "acquire_lock: reclaims a stale lock whose pid is gone" {
  mkdir -p "$MACSWEEP_LOCKFILE"
  echo "99999999" > "$MACSWEEP_LOCKFILE/pid"
  run acquire_lock
  [ "$status" -eq 0 ]
  release_lock
}

# ---------------------------------------------------------------------------
# confirm_or_abort()
# ---------------------------------------------------------------------------

@test "confirm_or_abort: --yes bypasses the prompt" {
  run confirm_or_abort 1 "proceed?"
  [ "$status" -eq 0 ]
}

@test "confirm_or_abort: non-TTY without --yes aborts instead of hanging" {
  run bash -c "source '$SCRIPT'; confirm_or_abort 0 'proceed?'" < /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"no TTY"* ]]
}

# ---------------------------------------------------------------------------
# docker_daemon_up()
# ---------------------------------------------------------------------------

@test "docker guard: absent docker command is treated as daemon down" {
  run bash -c '
    export PATH="/usr/bin:/bin"
    source "'"$SCRIPT"'"
    docker_daemon_up
  '
  [ "$status" -ne 0 ]
}

# ---------------------------------------------------------------------------
# Integration: safe-tier dry run against the fake HOME
# ---------------------------------------------------------------------------

@test "verbose: an existing but empty registered dir prints no dangling breakdown header" {
  mkdir -p "$HOME/Library/Caches"

  run "$SCRIPT" --verbose
  [ "$status" -eq 0 ]
  [[ "$output" != *"top 5 in"* ]]
}

@test "dry run against fake HOME reports the seeded cache size, changes nothing" {
  mkdir -p "$HOME/Library/Caches/com.example.app"
  dd if=/dev/zero of="$HOME/Library/Caches/com.example.app/blob" bs=1024 count=10 >/dev/null 2>&1

  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Estimated reclaimable"* ]]
  [ -f "$HOME/Library/Caches/com.example.app/blob" ]
}

@test "execute --yes moves safe-tier items to a dated Trash folder, not permanent delete" {
  seed_cache_file

  run "$SCRIPT" --execute --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/Library/Caches/com.example.app" ]
  local moved
  moved=$(trash_run_dir)
  [ -n "$moved" ]
  [ -e "$moved/com.example.app/blob" ]
}

@test "execute --yes does not empty Trash items created by this same run" {
  mkdir -p "$HOME/.Trash"
  echo old > "$HOME/.Trash/preexisting-file"
  seed_cache_file

  run "$SCRIPT" --execute --yes
  [ "$status" -eq 0 ]
  # pre-existing trash entry was cleared (it's part of the safe tier's
  # "existing trash contents" item)...
  [ ! -e "$HOME/.Trash/preexisting-file" ]
  # ...but what THIS run moved into Trash survives.
  [ -n "$(trash_run_dir)" ]
}

@test "execute --yes with nothing to clean succeeds instead of crashing" {
  run "$SCRIPT" --execute --yes

  [ "$status" -eq 0 ]
}

@test "history: --history with no prior runs says so instead of erroring" {
  run "$SCRIPT" --history
  [ "$status" -eq 0 ]
  [[ "$output" == *"No run history"* ]]
}

@test "history: a completed execute run appends a history line readable by --history" {
  seed_cache_file
  "$SCRIPT" --execute --yes >/dev/null

  run "$SCRIPT" --history
  [ "$status" -eq 0 ]
  [[ "$output" == *"total runs recorded: 1"* ]]
}

@test "root guard: refuses before touching anything when euid is 0" {
  run bash -c '
    source "'"$SCRIPT"'"
    require_not_root 0 || exit 1
  '
  [ "$status" -ne 0 ]
}

# ---------------------------------------------------------------------------
# Docker sizing
# ---------------------------------------------------------------------------

BYTES_PER_KIB=1024

@test "docker_size_to_kb: converts docker's decimal units to KiB" {
  local size expected_kb
  # docker prints decimal SI sizes; each row is "<docker size> <bytes>".
  while read -r size bytes; do
    expected_kb=$(( bytes / BYTES_PER_KIB ))
    [ "$(docker_size_to_kb "$size")" = "$expected_kb" ] || {
      echo "docker_size_to_kb $size: got $(docker_size_to_kb "$size"), want $expected_kb"
      return 1
    }
  done <<'TABLE'
0B 0
2048B 2048
1.5kB 1500
109.2MB 109200000
4.21GB 4210000000
1.2TB 1200000000000
TABLE
}

@test "docker_prunable_kb: sums images, containers and build cache, never volumes" {
  local images_size="4.21GB" containers_size="1.171MB" volumes_size="3.841GB" build_cache_size="3.359GB"
  local expected_kb=$(( $(docker_size_to_kb "$images_size") + $(docker_size_to_kb "$containers_size") + $(docker_size_to_kb "$build_cache_size") ))

  run docker_prunable_kb < <(printf 'Images\t%s (92%%)\nContainers\t%s (98%%)\nLocal Volumes\t%s (98%%)\nBuild Cache\t%s\n' \
    "$images_size" "$containers_size" "$volumes_size" "$build_cache_size")

  [ "$output" = "$expected_kb" ]
}

# ---------------------------------------------------------------------------
# buildx builders
# ---------------------------------------------------------------------------

BUILDER_NAME="nginx-modsec-builder"

# Two lines of real `docker buildx ls --format json`, trimmed: one
# docker-container builder (stopped) and the engine's own docker builder.
buildx_ls_json() {
  printf '%s\n' \
    '{"Current":false,"Driver":"docker-container","Name":"'"$BUILDER_NAME"'","Nodes":[{"Endpoint":"colima","Name":"'"$BUILDER_NAME"'0","Status":"stopped"}]}' \
    '{"Current":true,"Driver":"docker","Name":"colima","Nodes":[{"Endpoint":"colima","Name":"colima","Status":"running"}]}'
}

@test "docker_container_builders: lists only docker-container builders with their status" {
  run docker_container_builders < <(buildx_ls_json)

  [ "$output" = "$(printf '%s\tstopped' "$BUILDER_NAME")" ]
}

# ---------------------------------------------------------------------------
# Docker tier against stubbed docker / colima
# ---------------------------------------------------------------------------

DOCKER_IMAGES_RECLAIMABLE="2GB"
DOCKER_IMAGES_RECLAIMABLE_BYTES=2000000000

# docker stub: daemon up, one image row in `system df`, the buildx fixture.
stub_docker() {
  make_stub docker '
case "$1 $2" in
  "system df") printf "Images\t'"$DOCKER_IMAGES_RECLAIMABLE"' (50%%)\n" ;;
  "buildx ls") printf "%s\n" '"'$(buildx_ls_json | sed "s/'/'\\\\''/g")'"' ;;
esac'
}

@test "docker tier: dry run sizes the prune from docker system df" {
  use_stub_path
  stub_docker

  run "$SCRIPT" --docker

  [ "$status" -eq 0 ]
  local expected_kb=$(( DOCKER_IMAGES_RECLAIMABLE_BYTES / BYTES_PER_KIB ))
  [[ "$output" == *"docker system prune -af"*"$(human "$expected_kb")"* ]]
}

@test "docker tier: execute prunes a stopped buildx builder, then stops it again" {
  use_stub_path
  stub_docker

  run "$SCRIPT" --docker --execute --yes

  [ "$status" -eq 0 ]
  [[ "$(calls_log)" == *"docker buildx prune --builder $BUILDER_NAME -af"*"docker buildx stop $BUILDER_NAME"* ]]
}

@test "docker tier: execute trims the Colima disk after pruning when Colima runs" {
  use_stub_path
  stub_docker
  make_stub colima

  run "$SCRIPT" --docker --execute --yes

  [ "$status" -eq 0 ]
  [[ "$(calls_log)" == *"docker system prune -af"*"colima ssh -- sudo fstrim -a"* ]]
}

@test "docker tier: no Colima trim when Colima is not running" {
  use_stub_path
  stub_docker
  make_stub colima 'exit 1'

  run "$SCRIPT" --docker

  [ "$status" -eq 0 ]
  [[ "$output" != *"fstrim"* ]]
}

# ---------------------------------------------------------------------------
# Dev tier: version managers and package caches
# ---------------------------------------------------------------------------

# Each row: "<tool>|<exact command macsweep must run>".
DEV_TOOL_COMMANDS=(
  "mise|mise prune --yes"
  "uv|uv cache prune"
  "pnpm|pnpm store prune"
  "dotnet|dotnet nuget locals all --clear"
)

@test "dev tier: execute runs each tool's own cleanup command" {
  use_stub_path
  local row
  for row in "${DEV_TOOL_COMMANDS[@]}"; do make_stub "${row%%|*}"; done

  run "$SCRIPT" --dev --execute --yes

  [ "$status" -eq 0 ]
  for row in "${DEV_TOOL_COMMANDS[@]}"; do
    [[ "$(calls_log)" == *"${row#*|}"* ]] || { echo "missing call: ${row#*|}"; return 1; }
  done
}

@test "dev tier: tools that are not installed are not listed" {
  use_stub_path

  run "$SCRIPT" --dev

  [ "$status" -eq 0 ]
  [[ "$output" != *"mise prune"* ]]
}

# ---------------------------------------------------------------------------
# Safe tier: Chromium/Electron caches in Application Support
# ---------------------------------------------------------------------------

APP_SUPPORT_REL="Library/Application Support"
CHROME_PROFILE_REL="$APP_SUPPORT_REL/Google/Chrome/Default"
ELECTRON_APP_REL="$APP_SUPPORT_REL/SomeElectronApp"

seed_app_caches() {
  mkdir -p "$HOME/$CHROME_PROFILE_REL/Code Cache/js" \
           "$HOME/$CHROME_PROFILE_REL/Service Worker/CacheStorage" \
           "$HOME/$ELECTRON_APP_REL/Code Cache"
  echo blob > "$HOME/$CHROME_PROFILE_REL/Code Cache/js/blob"
  echo blob > "$HOME/$CHROME_PROFILE_REL/Service Worker/CacheStorage/blob"
  echo blob > "$HOME/$ELECTRON_APP_REL/Code Cache/blob"
  echo keep > "$HOME/$CHROME_PROFILE_REL/Bookmarks"
}

@test "app caches: dry run lists Chromium/Electron caches and changes nothing" {
  seed_app_caches

  run "$SCRIPT"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Chromium/Electron app caches"* ]] || return 1
  [ -f "$HOME/$ELECTRON_APP_REL/Code Cache/blob" ]
}

@test "app caches: execute moves same-named caches to distinct Trash paths" {
  seed_app_caches

  run "$SCRIPT" --execute --yes

  [ "$status" -eq 0 ]
  local trash
  trash=$(trash_run_dir)
  [ -f "$trash/$CHROME_PROFILE_REL/Code Cache/js/blob" ]
  [ -f "$trash/$ELECTRON_APP_REL/Code Cache/blob" ]
  [ -f "$trash/$CHROME_PROFILE_REL/Service Worker/CacheStorage/blob" ]
}

@test "app caches: execute leaves the browser profile around the caches alone" {
  seed_app_caches

  run "$SCRIPT" --execute --yes

  [ "$status" -eq 0 ]
  [ -f "$HOME/$CHROME_PROFILE_REL/Bookmarks" ]
  [ -d "$HOME/$CHROME_PROFILE_REL/Service Worker" ]
}

# ---------------------------------------------------------------------------
# Safe tier: mounted installer disk images
# ---------------------------------------------------------------------------

DMG_VOLUME="/Volumes/VS Code"
SIMULATOR_VOLUME="/Library/Developer/CoreSimulator/Volumes/iOS_23A"

# Shape of real `hdiutil info`: one image under HOME mounted in /Volumes, one
# system-owned simulator runtime image, one partition line with no mount.
hdiutil_info_fixture() {
  printf '%s\n' \
    'framework       : 683.100.3' \
    '================================================' \
    "image-path      : $HOME/Downloads/VSCode-darwin.dmg" \
    'process ID      : 10209' \
    $'/dev/disk5\tGUID_partition_scheme\t' \
    $'/dev/disk5s1\t48465300-0000-11AA-AA11-00306543ECAC\t'"$DMG_VOLUME" \
    '================================================' \
    'image-path      : /Library/Developer/CoreSimulator/Images/iOS_23A.dmg' \
    $'/dev/disk7s1\t41504653-0000-11AA-AA11-00306543ECAC\t'"$SIMULATOR_VOLUME"
}

@test "home_dmg_mount_points: only images stored under HOME, only /Volumes mounts" {
  run home_dmg_mount_points "$HOME" < <(hdiutil_info_fixture)

  [ "$output" = "$DMG_VOLUME" ]
}

@test "dmg: execute detaches a mounted installer from HOME" {
  use_stub_path
  hdiutil_info_fixture > "$TESTDIR/hdiutil-info.txt"
  make_stub hdiutil "if [ \"\$1\" = info ]; then cat '$TESTDIR/hdiutil-info.txt'; fi"

  run "$SCRIPT" --execute --yes

  [ "$status" -eq 0 ]
  [[ "$(calls_log)" == *"hdiutil detach $DMG_VOLUME"* ]] || return 1
  [[ "$(calls_log)" != *"hdiutil detach $SIMULATOR_VOLUME"* ]]
}

# ---------------------------------------------------------------------------
# ITEMS field delimiter
# ---------------------------------------------------------------------------

@test "add_item: refuses a target containing the | field delimiter" {
  local before=${#ITEMS[@]} refused=0

  add_item "label" "$HOME/odd|name" trash safe 1 || refused=1

  [ "$refused" -eq 1 ]
  [ "${#ITEMS[@]}" -eq "$before" ]
}
