#!/usr/bin/env bats

load helpers

setup() {
  setup_env
}

@test "--help exits 0 with usage" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "no args exits 2" {
  run "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "unknown subcommand exits 2" {
  run "$SCRIPT" frob "$REPO" dispatch
  [ "$status" -eq 2 ]
}

@test "write prints dated slug path and creates dir" {
  run "$SCRIPT" write "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/myrepo/2026-12-07-dispatch.md" ]
  [ -d "$HANDOFF_ROOT/myrepo" ]
}

@test "write slugs mixed case, slashes, spaces" {
  run "$SCRIPT" write "$REPO" "Feat/Big Thing"
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/myrepo/2026-12-07-feat-big-thing.md" ]
}

@test "write reuses same-day file" {
  touch_handoff myrepo 2026-12-07-dispatch.md
  run "$SCRIPT" write "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/myrepo/2026-12-07-dispatch.md" ]
  [ "$(find "$HANDOFF_ROOT/myrepo" -type f | wc -l | tr -d ' ')" -eq 1 ]
}

@test "write with topic that slugs to empty exits 2" {
  run "$SCRIPT" write "$REPO" '!!!'
  [ "$status" -eq 2 ]
  [ ! -e "$HANDOFF_ROOT/myrepo" ]
}

@test "write with missing topic exits 2" {
  run "$SCRIPT" write "$REPO"
  [ "$status" -eq 2 ]
}

@test "write inside a worktree uses main repo name" {
  git -C "$REPO" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wt
  run "$SCRIPT" write "$BATS_TEST_TMPDIR/wt" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/myrepo/2026-12-07-dispatch.md" ]
}

@test "write from a repo subdirectory uses repo name" {
  mkdir -p "$REPO/sub/dir"
  run "$SCRIPT" write "$REPO/sub/dir" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/myrepo/2026-12-07-dispatch.md" ]
}

@test "write outside a git repo exits 2" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  run "$SCRIPT" write "$BATS_TEST_TMPDIR/plain" dispatch
  [ "$status" -eq 2 ]
}

@test "write inside a submodule uses the submodule name" {
  SUB_SRC="$BATS_TEST_TMPDIR/subsrc"
  git init -q -b main "$SUB_SRC"
  git -C "$SUB_SRC" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  git -C "$REPO" -c protocol.file.allow=always submodule add -q "$SUB_SRC" libs/mysub
  run "$SCRIPT" write "$REPO/libs/mysub" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/mysub/2026-12-07-dispatch.md" ]
}

@test "write inside a worktree of a bare repo uses the bare name without .git" {
  git clone -q --bare "$REPO" "$BATS_TEST_TMPDIR/proj.git"
  git -C "$BATS_TEST_TMPDIR/proj.git" worktree add -q "$BATS_TEST_TMPDIR/proj-wt" -b wt
  run "$SCRIPT" write "$BATS_TEST_TMPDIR/proj-wt" dispatch
  [ "$status" -eq 0 ]
  [ "$output" = "$HANDOFF_ROOT/proj/2026-12-07-dispatch.md" ]
}
