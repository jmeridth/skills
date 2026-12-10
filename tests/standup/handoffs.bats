#!/usr/bin/env bats

load helpers

setup() {
  setup_env
  mkdir -p "$HANDOFF_ROOT"
  export STANDUP_NOW=2026-12-08T09:00:00-06:00
}

# mk <name> <touch -t stamp>: create a handoff with the given mtime.
mk() {
  : >"$HANDOFF_ROOT/$1"
  touch -t "$2" "$HANDOFF_ROOT/$1"
}

# section <header prefix>: print the lines under one "== " section.
section() {
  printf '%s\n' "$output" | awk -v h="== $1" '
    /^== / { on = (index($0, h) == 1); next }
    on'
}

@test "mtime decides, not the filename date" {
  mk 2026-12-01--repo--old.md 202612071000
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-01--repo--old.md" ]
  [ -z "$(section 'handoffs (today)')" ]
}

@test "files before the window are skipped" {
  mk 2026-12-06--repo--early.md 202612062359
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section 'handoffs (window)')" ]
  [ -z "$(section 'handoffs (today)')" ]
}

@test "today's files go in the today section" {
  mk 2026-12-08--repo--new.md 202612080800
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section 'handoffs (window)')" ]
  [ "$(section 'handoffs (today)')" = "$HANDOFF_ROOT/2026-12-08--repo--new.md" ]
}

@test "files are sorted by name" {
  mk 2026-12-07--b--x.md 202612071000
  mk 2026-12-07--a--x.md 202612071100
  run "$SCRIPT"
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-07--a--x.md
$HANDOFF_ROOT/2026-12-07--b--x.md" ]
}

@test "exclude drops by repo or topic word" {
  printf 'standup:\n  exclude: [opensource]\n' >"$STANDUP_CONFIG"
  mk 2026-12-07--opensource--x.md 202612071000
  mk 2026-12-07--app--opensource-fix.md 202612071000
  mk 2026-12-07--app--opensourcery.md 202612071000
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-07--app--opensourcery.md" ]
}

@test "non-standard filenames are listed and exclude matches the basename" {
  printf 'standup:\n  exclude: [opensource]\n' >"$STANDUP_CONFIG"
  mk notes-opensource.md 202612071000
  mk notes.md 202612071000
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/notes.md" ]
}

@test "exclude matches case-insensitively" {
  printf 'standup:\n  exclude: [Opensource]\n' >"$STANDUP_CONFIG"
  mk 2026-12-07--OPENSOURCE--x.md 202612071000
  run "$SCRIPT"
  [ -z "$(section 'handoffs (window)')" ]
}

@test "paths with spaces survive" {
  mk "2026-12-07--my repo--x.md" 202612071000
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-07--my repo--x.md" ]
}

@test "empty handoff folder prints empty sections, exit 0" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"== handoffs (window)"* ]]
  [[ "$output" == *"== handoffs (today)"* ]]
  [ -z "$(section 'handoffs (window)')" ]
  [ -z "$(section 'handoffs (today)')" ]
}

@test "missing handoff folder prints empty sections, exit 0" {
  rmdir "$HANDOFF_ROOT"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"== handoffs (window)"* ]]
  [[ "$output" == *"== handoffs (today)"* ]]
}

@test "exclude word with a hyphen matches consecutive tokens" {
  printf 'standup:\n  exclude: [go-linear]\n' >"$STANDUP_CONFIG"
  mk 2026-12-07--go-linear--x.md 202612071000
  mk 2026-12-07--go--linear.md 202612071000
  mk 2026-12-07--go--other.md 202612071000
  mk 2026-12-07--app--golinear.md 202612071000
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-07--app--golinear.md
$HANDOFF_ROOT/2026-12-07--go--other.md" ]
}

@test "symlinks in the handoff root are not listed" {
  mk 2026-12-07--app--real.md 202612071000
  ln -s "$HANDOFF_ROOT/2026-12-07--app--real.md" "$HANDOFF_ROOT/link.md"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section 'handoffs (window)')" = "$HANDOFF_ROOT/2026-12-07--app--real.md" ]
  [ -z "$(section 'handoffs (today)')" ]
}
