#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

setup() {
  setup_stub
  export REASSESS_NOW="2026-10-31T00:00:00Z"
  STATE="$BATS_TEST_TMPDIR/state/acted.json"
}

rows=()
pr() {
  rows+=("$(search_row o/r "$1" "$2" "${3:-false}" false "${4:-2026-10-30T00:00:00Z}")")
}
publish() {
  fixture search_prs__o_r "[$(
    IFS=,
    echo "${rows[*]}"
  )]"
}

# run_repo [flags...]: single-repo mode against o/r with the test's memo.
run_repo() {
  run --separate-stderr "$SCRIPT" --state "$STATE" "$@" o/r
}
row() { jq -c --argjson n "$1" '.prs[] | select(.number == $n)' <<<"$output"; }
field() { jq -r --argjson n "$1" --arg f "$2" '.prs[] | select(.number == $n) | .[$f]' <<<"$output"; }

@test "rows carry head_sha and the recommended action for each bucket" {
  pr 1 me
  pr 2 alice
  pr 3 carol
  pr 4 dave
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  view 2 "[]" "[$(rv me 2026-10-20T00:00:00Z COMMENTED)]" "[$(cm alice 2026-10-25T00:00:00Z)]"
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]"
  view 4 "[$(c erin 2026-10-30T00:00:00Z MEMBER)]" "[]" "[$(cm dave 2026-10-25T00:00:00Z)]"
  run_repo
  [ "$status" -eq 0 ]
  [ "$(field 1 head_sha)" = "sha1" ]
  [ "$(field 1 action)" = "comments" ]
  [ "$(field 2 action)" = "review" ]
  [ "$(field 3 action)" = "review" ]
  [ "$(field 4 action)" = "wait" ]
}

@test "draft candidate with no bucket gets the draft action and never auto-runs" {
  pr 5 alice
  publish
  view 5 "[]" "[$(rv me 2026-10-01T00:00:00Z COMMENTED)]" "[$(cm alice 2026-09-30T00:00:00Z)]"
  run_repo
  [ "$(field 5 action)" = "draft" ]
  [ "$(field 5 auto)" = "false" ]
}

@test "review and comments rows auto-run; wait rows do not" {
  pr 1 me
  pr 3 carol
  pr 4 dave
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]"
  view 4 "[$(c erin 2026-10-30T00:00:00Z MEMBER)]" "[]" "[$(cm dave 2026-10-25T00:00:00Z)]"
  run_repo
  [ "$(field 1 auto)" = "true" ]
  [ "$(field 3 auto)" = "true" ]
  [ "$(field 4 auto)" = "false" ]
}

@test "a recorded action at the same head marks the row acted and stops auto" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" abc123
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r#3' review abc123
  [ "$status" -eq 0 ]
  run_repo
  [ "$(field 3 acted)" = "true" ]
  [ "$(field 3 auto)" = "false" ]
  [ "$(field 3 bucket)" = "C" ]
}

@test "a new head SHA after a recorded action auto-runs again" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" def456
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r#3' review abc123
  run_repo
  [ "$(field 3 acted)" = "false" ]
  [ "$(field 3 auto)" = "true" ]
}

@test "memo keys match the repo case-insensitively" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" abc123
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'O/R#3' review abc123
  run_repo
  [ "$(field 3 acted)" = "true" ]
}

@test "--max-auto caps auto rows in sort order" {
  pr 3 carol false 2026-10-30T03:00:00Z
  pr 6 frank false 2026-10-30T02:00:00Z
  pr 7 gina false 2026-10-30T01:00:00Z
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]"
  view 6 "[]" "[]" "[$(cm frank 2026-10-25T00:00:00Z)]"
  view 7 "[]" "[]" "[$(cm gina 2026-10-25T00:00:00Z)]"
  run_repo --max-auto 2
  [ "$(field 3 auto)" = "true" ]
  [ "$(field 6 auto)" = "true" ]
  [ "$(field 7 auto)" = "false" ]
  [ "$(jq -r '.deferred' <<<"$output")" = "1" ]
}

@test "acted rows do not count against --max-auto" {
  pr 3 carol false 2026-10-30T03:00:00Z
  pr 6 frank false 2026-10-30T02:00:00Z
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]"
  view 6 "[]" "[]" "[$(cm frank 2026-10-25T00:00:00Z)]"
  "$SCRIPT" --state "$STATE" --record 'o/r#3' review sha3
  run_repo --max-auto 1
  [ "$(field 3 auto)" = "false" ]
  [ "$(field 6 auto)" = "true" ]
}

@test "--max-auto defaults to 5" {
  for n in 11 12 13 14 15 16; do pr "$n" "u$n"; done
  publish
  for n in 11 12 13 14 15 16; do view "$n" "[]" "[]" "[$(cm "u$n" 2026-10-25T00:00:00Z)]"; done
  run_repo
  [ "$(jq '[.prs[] | select(.auto)] | length' <<<"$output")" -eq 5 ]
}

@test "--record needs no gh auth and stores action, head and time" {
  export GH_STUB_UNAUTH=1
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r#9' comments f00
  [ "$status" -eq 0 ]
  [ "$(jq -r '."o/r#9".head_sha' "$STATE")" = "f00" ]
  [ "$(jq -r '."o/r#9".action' "$STATE")" = "comments" ]
  [ "$(jq -r '."o/r#9".at' "$STATE")" = "2026-10-31T00:00:00Z" ]
}

@test "--record drops entries older than 30 days" {
  mkdir -p "$(dirname "$STATE")"
  echo '{"o/r#1": {"head_sha": "a", "action": "review", "at": "2026-09-01T00:00:00Z"}}' >"$STATE"
  "$SCRIPT" --state "$STATE" --record 'o/r#2' review b
  [ "$(jq -r 'has("o/r#1")' "$STATE")" = "false" ]
  [ "$(jq -r 'has("o/r#2")' "$STATE")" = "true" ]
}

@test "--record rejects a malformed PR key or action" {
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r-3' review abc
  [ "$status" -eq 1 ]
  run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r#3' approve abc
  [ "$status" -eq 1 ]
  [ ! -f "$STATE" ]
}

@test "a corrupt memo file is an error, not an empty memo" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]"
  mkdir -p "$(dirname "$STATE")"
  echo 'not json' >"$STATE"
  run_repo
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"memo"* ]]
}

@test "rows list CI runs waiting for approval and the risky paths the PR touches" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" sha3 '[".github/workflows/ci.yaml", "Makefile", "cmd/a.go", "test/x.sh", "go.mod", "README.md"]'
  awaiting o_r sha3 '[101, 102]'
  run_repo
  [ "$(jq -c '.prs[0].ci_awaiting' <<<"$output")" = "[101,102]" ]
  [ "$(jq -c '.prs[0].ci_risk_paths' <<<"$output")" = '[".github/workflows/ci.yaml","Makefile","test/x.sh","go.mod"]' ]
}

@test "no CI runs waiting gives an empty list and no risky paths" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" sha3 '["cmd/a.go"]'
  run_repo
  [ "$(jq -c '.prs[0].ci_awaiting' <<<"$output")" = "[]" ]
  [ "$(jq -c '.prs[0].ci_risk_paths' <<<"$output")" = "[]" ]
}

@test "my own PRs skip the CI approval lookup" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  awaiting o_r sha1 '[7]'
  run_repo
  [ "$(jq -c '.prs[0].ci_awaiting' <<<"$output")" = "[]" ]
  run ! grep -q 'actions/runs' "$GH_STUB_DIR/calls.log"
}

@test "a recorded ci scan at the same head marks ci_scanned without touching the review entry" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" abc
  "$SCRIPT" --state "$STATE" --record 'o/r#3' review abc
  "$SCRIPT" --state "$STATE" --record 'o/r#3' ci abc
  run_repo
  [ "$(field 3 ci_scanned)" = "true" ]
  [ "$(field 3 acted)" = "true" ]
}

@test "a ci scan recorded at an older head does not count" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-25T00:00:00Z)]" new
  "$SCRIPT" --state "$STATE" --record 'o/r#3' ci old
  run_repo
  [ "$(field 3 ci_scanned)" = "false" ]
}
