#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

setup() {
  setup_stub
  export REASSESS_NOW="2026-10-31T00:00:00Z"
  CACHE="$BATS_TEST_TMPDIR/cache.json"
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
  rows=()
}

# run_repo [flags...]: single-repo mode against o/r with the test's cache.
run_repo() {
  run --separate-stderr "$SCRIPT" --cache "$CACHE" "$@" o/r
}
# batches: how many batched PR queries the stub has answered so far.
batches() { grep -c 'query reassessBatch' "$GH_STUB_DIR/calls.log" || true; }

@test "an unchanged PR is not read again on the next run" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
  run_repo
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
  [ "$(jq -r '.prs[0].bucket' <<<"$output")" = "A" ]
}

@test "a moved updatedAt reads the PR again" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo
  pr 1 me false 2026-10-30T01:00:00Z
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z), $(c me 2026-10-30T01:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo
  [ "$(batches)" -eq 2 ]
  [ "$(jq '.prs | length' <<<"$output")" -eq 0 ]
}

@test "a changed draft flag reads the PR again" {
  pr 4 me true
  publish
  run_repo
  [ "$(batches)" -eq 1 ]
  pr 4 me false
  publish
  run_repo
  [ "$(batches)" -eq 2 ]
}

@test "the time-based rules move with the clock on cached facts" {
  # dave engaged at 2026-10-28T00:00Z, so the 3-day wait ends at 2026-10-31T00:00Z.
  REASSESS_NOW="2026-10-30T23:50:00Z"
  pr 3 carol
  publish
  view 3 "[$(c dave 2026-10-28T00:00:00Z MEMBER)]" "[]" "[$(cm carol 2026-10-20T00:00:00Z)]"
  run_repo
  [ "$(jq -r '.prs[0].maintainer_wait' <<<"$output")" = "true" ]
  REASSESS_NOW="2026-10-31T00:10:00Z" run_repo
  [ "$(batches)" -eq 1 ]
  [ "$(jq -r '.prs[0].maintainer_wait' <<<"$output")" = "false" ]
}

@test "someone else's PR is reused inside the checks TTL and read again after it" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-28T00:00:00Z)]"
  awaiting o_r sha3 '[101]'
  run_repo
  [ "$(batches)" -eq 1 ]
  [ "$(grep -c 'actions/runs' "$GH_STUB_DIR/calls.log")" -eq 1 ]
  REASSESS_NOW="2026-10-31T00:29:00Z" run_repo
  [ "$(batches)" -eq 1 ]
  [ "$(grep -c 'actions/runs' "$GH_STUB_DIR/calls.log")" -eq 1 ]
  [ "$(jq -c '.prs[0].ci_awaiting' <<<"$output")" = "[101]" ]
  REASSESS_NOW="2026-10-31T00:30:00Z" run_repo
  [ "$(batches)" -eq 2 ]
  [ "$(grep -c 'actions/runs' "$GH_STUB_DIR/calls.log")" -eq 2 ]
}

@test "my own PR has no TTL" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo
  REASSESS_NOW="2026-11-05T00:00:00Z" run_repo
  [ "$(batches)" -eq 1 ]
}

@test "a cache written for another login is ignored" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo
  echo "someone" >"$GH_STUB_DIR/user"
  run_repo
  [ "$(batches)" -eq 2 ]
  [ "$(jq -r .login "$CACHE")" = "someone" ]
}

@test "a corrupt cache is ignored and rewritten" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  echo "not json" >"$CACHE"
  run_repo
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].bucket' <<<"$output")" = "A" ]
  [ "$(jq -r '.prs | keys[0]' "$CACHE")" = "o/r#1" ]
}

@test "--no-cache reads everything and writes no cache" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_repo --no-cache
  run_repo --no-cache
  [ "$(batches)" -eq 2 ]
  [ ! -e "$CACHE" ]
  [ ! -e "$XDG_STATE_HOME/jmeridth-skills/reassess-cache.json" ]
}

@test "the default cache lives under XDG_STATE_HOME" {
  pr 1 me
  publish
  run --separate-stderr "$SCRIPT" o/r
  [ "$status" -eq 0 ]
  [ -f "$XDG_STATE_HOME/jmeridth-skills/reassess-cache.json" ]
}

@test "a PR that left the searches drops out of the cache" {
  pr 1 me
  pr 2 me
  publish
  run_repo
  [ "$(jq -c '.prs | keys' "$CACHE")" = '["o/r#1","o/r#2"]' ]
  pr 2 me
  publish
  run_repo
  [ "$(jq -c '.prs | keys' "$CACHE")" = '["o/r#2"]' ]
}

@test "an unwritable cache only warns" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  : >"$BATS_TEST_TMPDIR/file"
  run --separate-stderr "$SCRIPT" --cache "$BATS_TEST_TMPDIR/file/cache.json" o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].bucket' <<<"$output")" = "A" ]
  [[ "$stderr" == *"could not write cache"* ]]
}

@test "a closed PR is read once" {
  fixture search_prs__closed "$(jq -cn '[{repository: {nameWithOwner: "o/r", name: "r", isArchived: false},
    number: 12, title: "t", author: {login: "alice"}, isDraft: false, updatedAt: "2026-10-30T00:00:00Z"}]')"
  fixture pr_view__12 '{"state":"MERGED","closedAt":"2026-10-30T00:00:00Z","mergedBy":{"login":"bob"}}'
  run_repo
  run_repo
  [ "$(grep -c '^pr view 12' "$GH_STUB_DIR/calls.log")" -eq 1 ]
  [ "$(jq -c '.closed[0] | {state, mergedBy}' <<<"$output")" = '{"state":"MERGED","mergedBy":"bob"}' ]
}

@test "a reopened PR is not cached as closed" {
  fixture search_prs__closed "$(jq -cn '[{repository: {nameWithOwner: "o/r", name: "r", isArchived: false},
    number: 14, title: "t", author: {login: "alice"}, isDraft: false, updatedAt: "2026-10-30T00:00:00Z"}]')"
  fixture pr_view__14 '{"state":"OPEN","closedAt":null,"mergedBy":null}'
  run_repo
  [ "$(jq -c '.closed' "$CACHE")" = '{}' ]
}

@test "PRs are read in batches of 10, never with pr view" {
  local n
  for n in $(seq 1 12); do pr "$n" me; done
  publish
  run_repo
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 2 ]
  run ! grep -q '^pr view' "$GH_STUB_DIR/calls.log"
}

@test "batched rows keep their own facts" {
  pr 1 me
  pr 2 alice
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]" s1
  view 2 "[]" "[$(rv me 2026-10-20T00:00:00Z COMMENTED)]" "[$(cm alice 2026-10-25T00:00:00Z)]" s2
  run_repo
  [ "$(batches)" -eq 1 ]
  [ "$(jq -c '[.prs[] | {number, bucket, head_sha}]' <<<"$output")" = '[{"number":1,"bucket":"A","head_sha":"s1"},{"number":2,"bucket":"B","head_sha":"s2"}]' ]
}

@test "required checks map to gh pr checks buckets" {
  pr 3 carol
  publish
  view 3 "[]" "[]" "[$(cm carol 2026-10-28T00:00:00Z)]"
  fixture pr_rollup__3 '[
    {"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"FAILURE","isRequired":true},
    {"__typename":"CheckRun","name":"slow","status":"COMPLETED","conclusion":"TIMED_OUT","isRequired":true},
    {"__typename":"StatusContext","context":"ci/legacy","state":"ERROR","isRequired":true},
    {"__typename":"CheckRun","name":"stopped","status":"COMPLETED","conclusion":"CANCELLED","isRequired":true},
    {"__typename":"CheckRun","name":"running","status":"IN_PROGRESS","conclusion":null,"isRequired":true},
    {"__typename":"CheckRun","name":"optional","status":"COMPLETED","conclusion":"FAILURE","isRequired":false},
    {"__typename":"StatusContext","context":"ci/ok","state":"SUCCESS","isRequired":true}
  ]'
  run_repo
  [ "$(jq -r '.prs[0].draft_candidate' <<<"$output")" = "true" ]
  [ "$(jq -r '.prs[0].reasons[]' <<<"$output")" = "required checks failing: build, ci/legacy, slow" ]
}
