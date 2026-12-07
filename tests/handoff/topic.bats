#!/usr/bin/env bats

load helpers

setup() {
  setup_env
}

@test "topic uses herdr label" {
  HERDR_WORKSPACE_ID=w1 HERDR_STUB_LABEL=dispatch run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 0 ]
  [ "$output" = "dispatch" ]
}

@test "topic keeps multi-word label raw" {
  HERDR_WORKSPACE_ID=w1 HERDR_STUB_LABEL="github policy work" run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 0 ]
  [ "$output" = "github policy work" ]
}

@test "topic falls back to branch when HERDR_WORKSPACE_ID unset" {
  HERDR_STUB_LABEL=dispatch run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 0 ]
  [ "$output" = "feat/x" ]
}

@test "topic inside herdr exits 1 when herdr fails" {
  HERDR_WORKSPACE_ID=w1 HERDR_STUB_FAIL=1 run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 1 ]
  [[ "$output" != *"feat/x"* ]]
}

@test "topic inside herdr exits 1 when label empty" {
  HERDR_WORKSPACE_ID=w1 HERDR_STUB_LABEL="" run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 1 ]
  [[ "$output" != *"feat/x"* ]]
}

@test "topic inside herdr exits 1 when herdr is not installed" {
  HERDR_WORKSPACE_ID=w1 PATH="/usr/bin:/bin" run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 1 ]
  [[ "$output" != *"feat/x"* ]]
}

@test "topic defaults repo-dir to current directory" {
  cd "$REPO"
  run "$SCRIPT" topic
  [ "$status" -eq 0 ]
  [ "$output" = "feat/x" ]
}

@test "topic on detached HEAD outside herdr exits 1 with no output" {
  git -C "$REPO" checkout -q --detach
  run "$SCRIPT" topic "$REPO"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
