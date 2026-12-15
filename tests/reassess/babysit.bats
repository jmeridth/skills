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

run_bs() {
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" "$@" o/r
}

@test "babysit queries only the author role, open and closed" {
  run --separate-stderr "$SCRIPT" --babysit --dump-queries o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.[].role] | unique | join(",")' <<<"$output")" = "author" ]
  [ "$(jq '[.[] | select(.state == "closed")] | length' <<<"$output")" -eq 1 ]
  [ "$(jq '[.[] | select(.role == "open")] | length' <<<"$output")" -eq 0 ]
}

@test "babysit reads checks and merge facts for my PRs in the batch" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs
  [ "$status" -eq 0 ]
  grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  # shellcheck disable=SC2016 # literal GraphQL variable
  grep -q 'pullRequestNumber: \$n0' "$GH_STUB_DIR/calls.log"
}

@test "normal mode does not read merge facts" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run --separate-stderr "$SCRIPT" --state "$STATE" o/r
  [ "$status" -eq 0 ]
  grep -q 'reassessBatch' "$GH_STUB_DIR/calls.log"
  grep -q 'databaseId' "$GH_STUB_DIR/calls.log"
  run ! grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
}

@test "babysit prints the empty babysit envelope for now" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r .mode <<<"$output")" = "babysit" ]
  [ "$(jq -c .prs <<<"$output")" = "[]" ]
}

@test "babysit facts carry merge fields and comment ids for my PRs" {
  pr 1 me
  publish
  view 1 "[$(jq -cn '{author: {login: "bob"}, createdAt: "2026-10-25T00:00:00Z", databaseId: 7, url: "u"}')]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  bsview 1 '{"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","reviewDecision":"APPROVED","baseRefName":"main","headRefName":"feat","headRepository":{"nameWithOwner":"me/r"}}'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  f=$(jq -c '.prs["o/r#1"].facts' "$cache")
  [ "$(jq -r '[.bs, .mergeable, .merge_state, .review_decision, .base_ref, .head_ref, .head_repo] | join(",")' <<<"$f")" = "true,MERGEABLE,BLOCKED,APPROVED,main,feat,me/r" ]
  [ "$(jq -r '.comments[0].databaseId' <<<"$f")" = "7" ]
}

@test "normal mode facts leave merge fields null" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$(jq -c '.prs["o/r#1"].facts | [.bs, .mergeable, .head_repo]' "$cache")" = '[false,null,null]' ]
}

@test "babysit rereads a PR that a normal run cached without merge facts" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  run ! grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(grep -c 'reassessBatch' "$GH_STUB_DIR/calls.log")" -eq 2 ]
  grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  [ "$(jq -r '.prs["o/r#1"].facts.bs' "$cache")" = "true" ]
}
