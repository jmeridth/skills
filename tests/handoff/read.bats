#!/usr/bin/env bats

load helpers

setup() {
  setup_env
  DIR="$HANDOFF_ROOT/myrepo"
}

@test "read finds exact match" {
  touch_handoff myrepo 2026-12-01-dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$DIR/2026-12-01-dispatch.md" ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "read ignores prefix/suffix near-misses" {
  touch_handoff myrepo 2026-12-01-dispatcher.md
  touch_handoff myrepo 2026-12-01-dispatch-v2.md
  touch_handoff myrepo 2026-12-01-pre-dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
}

@test "read picks newest of several dates and lists older" {
  touch_handoff myrepo 2026-11-01-dispatch.md
  touch_handoff myrepo 2026-12-01-dispatch.md
  touch_handoff myrepo 2026-10-15-dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$DIR/2026-12-01-dispatch.md" ]
  [ "${lines[1]}" = "older: $DIR/2026-11-01-dispatch.md" ]
  [ "${lines[2]}" = "older: $DIR/2026-10-15-dispatch.md" ]
}

@test "read slugs the topic before matching" {
  touch_handoff myrepo 2026-12-01-github-policy.md
  run "$SCRIPT" read "$REPO" "GitHub Policy"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$DIR/2026-12-01-github-policy.md" ]
}

@test "read no match lists 3 newest dated handoffs" {
  touch_handoff myrepo 2026-09-01-a.md
  touch_handoff myrepo 2026-10-01-b.md
  touch_handoff myrepo 2026-11-01-c.md
  touch_handoff myrepo 2026-12-01-d.md
  touch_handoff myrepo notes.md
  touch_handoff myrepo 2026-12-05-e.txt
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
  [ "${lines[1]}" = "$DIR/2026-12-01-d.md" ]
  [ "${lines[2]}" = "$DIR/2026-11-01-c.md" ]
  [ "${lines[3]}" = "$DIR/2026-10-01-b.md" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "read with missing repo dir prints NONE and exits 1" {
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "$output" = "NONE" ]
  [ ! -e "$DIR" ]
}

@test "read with topic that slugs to empty exits 2" {
  run "$SCRIPT" read "$REPO" '...'
  [ "$status" -eq 2 ]
}

@test "read with no topic lists 3 newest dated handoffs" {
  touch_handoff myrepo 2026-10-01-b.md
  touch_handoff myrepo 2026-11-01-c.md
  run "$SCRIPT" read "$REPO"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
  [ "${lines[1]}" = "$DIR/2026-11-01-c.md" ]
  [ "${lines[2]}" = "$DIR/2026-10-01-b.md" ]
}
