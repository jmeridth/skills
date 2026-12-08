#!/usr/bin/env bats

load helpers

setup() {
  setup_env
  R="$HANDOFF_ROOT"
}

@test "migrate without --apply prints the plan and moves nothing" {
  touch_legacy myrepo 2026-12-01-dispatch.md
  run "$SCRIPT" migrate
  [ "$status" -eq 0 ]
  [ "$output" = "move: $R/myrepo/2026-12-01-dispatch.md -> $R/2026-12-01--myrepo--dispatch.md" ]
  [ -f "$R/myrepo/2026-12-01-dispatch.md" ]
  [ ! -e "$R/2026-12-01--myrepo--dispatch.md" ]
}

@test "migrate --apply moves files and removes emptied folders" {
  touch_legacy myrepo 2026-12-01-dispatch.md
  touch_legacy grc.store 2026-11-01-deploy.md
  run "$SCRIPT" migrate --apply
  [ "$status" -eq 0 ]
  [ -f "$R/2026-12-01--myrepo--dispatch.md" ]
  [ -f "$R/2026-11-01--grc-store--deploy.md" ]
  [ ! -e "$R/myrepo" ]
  [ ! -e "$R/grc.store" ]
}

@test "migrate skips undated files and nested folders and keeps their folder" {
  touch_legacy myrepo 2026-12-01-dispatch.md
  touch_legacy myrepo notes.md
  touch_legacy myrepo/sub 2026-12-01-patch.md
  run "$SCRIPT" migrate --apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"skip: $R/myrepo/notes.md"* ]]
  [ -f "$R/2026-12-01--myrepo--dispatch.md" ]
  [ -f "$R/myrepo/notes.md" ]
  [ -f "$R/myrepo/sub/2026-12-01-patch.md" ]
}

@test "migrate never overwrites an existing target" {
  touch_legacy myrepo 2026-12-01-dispatch.md
  echo keep >"$R/2026-12-01--myrepo--dispatch.md"
  run "$SCRIPT" migrate --apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"skip: $R/myrepo/2026-12-01-dispatch.md (target exists)"* ]]
  [ "$(cat "$R/2026-12-01--myrepo--dispatch.md")" = "keep" ]
  [ -f "$R/myrepo/2026-12-01-dispatch.md" ]
}

@test "migrate with nothing to do prints nothing" {
  touch_handoff 2026-12-01--myrepo--dispatch.md
  run "$SCRIPT" migrate --apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "migrate rejects unknown arguments" {
  run "$SCRIPT" migrate --force
  [ "$status" -eq 2 ]
}
