#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

A1=GHSA-2222-3333-4444
A2=GHSA-5555-6666-7777
A3=GHSA-8888-9999-cccc

setup() {
  setup_stub
}

run_script() {
  run --separate-stderr "$SCRIPT" "$@"
}

@test "--help prints usage" {
  run_script --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"advisory-candidates [--state PATH]"* ]]
}

@test "rejects a malformed repo" {
  run_script not-a-repo
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"expected OWNER/REPO"* ]]
}

@test "exits 4 when gh is not authenticated" {
  GH_STUB_UNAUTH=1 run_script o/r
  [ "$status" -eq 4 ]
  [[ "$stderr" == *"gh auth login"* ]]
}

@test "exits 3 on a rate limit" {
  GH_STUB_FAIL_MSG="HTTP 403: API rate limit exceeded" run_script o/r
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"rate limited"* ]]
}

@test "reports access denied instead of failing when the token cannot list advisories" {
  GH_STUB_FAIL_MSG="HTTP 404: Not Found" run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.access' <<<"$output")" = "denied" ]
  [ "$(jq -c '.advisories' <<<"$output")" = '[]' ]
  [ "$(jq -c '.news' <<<"$output")" = '[]' ]
}

@test "exits 1 on another gh failure and shows its stderr" {
  GH_STUB_FAIL_MSG="HTTP 502: bad gateway" run_script o/r
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"bad gateway"* ]]
}

@test "lists only triage and draft advisories, oldest first, across pages" {
  advisories_fixture o/r \
    "$(page "$(advisory $A2 draft 2026-12-20T00:00:00Z)" "$(advisory $A3 published 2026-12-01T00:00:00Z)")" \
    "$(page "$(advisory $A1 triage 2026-12-10T00:00:00Z)" "$(advisory GHSA-2345-6789-cfgh closed 2026-12-02T00:00:00Z)")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.access' <<<"$output")" = "ok" ]
  [ "$(jq -c '[.advisories[].ghsa_id]' <<<"$output")" = "[\"$A1\",\"$A2\"]" ]
}

@test "normalizes fields and computes age in whole days" {
  advisories_fixture o/r "$(page "$(advisory $A1 triage 2026-12-10T00:00:00Z 2026-12-11T00:00:00Z \
    '{"private_fork": {"full_name": "o/r-ghsa-2222"}, "collaborating_users": [{"login": "helper"}],
      "vulnerabilities": [{"vulnerable_version_range": "< 1.2.0", "patched_versions": "1.2.0"}]}')")"
  run_script o/r
  a=$(jq -c '.advisories[0]' <<<"$output")
  [ "$(jq -r '.age_days' <<<"$a")" = "20" ]
  [ "$(jq -r '.author' <<<"$a")" = "reporter" ]
  [ "$(jq -r '.private_fork' <<<"$a")" = "o/r-ghsa-2222" ]
  [ "$(jq -c '.collaborators' <<<"$a")" = '["helper"]' ]
  [ "$(jq -r '.vulnerable_version_range' <<<"$a")" = "< 1.2.0" ]
  [ "$(jq -c '.credits' <<<"$a")" = '[{"login":"reporter","type":"reporter"}]' ]
}

@test "every advisory is new on the first run" {
  advisories_fixture o/r "$(page "$(advisory $A1 triage 2026-12-29T00:00:00Z)" "$(advisory $A2 draft 2026-12-28T00:00:00Z)")"
  run_script o/r
  [ "$(jq -c '[.news[] | .reason] | unique' <<<"$output")" = '["new"]' ]
  [ "$(jq -r '.news | length' <<<"$output")" = "2" ]
}

@test "an acked advisory drops out of news until it changes" {
  advisories_fixture o/r "$(page "$(advisory $A1 triage 2026-12-29T00:00:00Z)")"
  run_script --ack o/r $A1 2026-12-29T00:00:00Z
  [ "$status" -eq 0 ]
  run_script o/r
  [ "$(jq -c '.news' <<<"$output")" = '[]' ]
  advisories_fixture o/r "$(page "$(advisory $A1 draft 2026-12-29T00:00:00Z 2026-12-30T01:00:00Z)")"
  run_script o/r
  [ "$(jq -c '.news' <<<"$output")" = "[{\"ghsa_id\":\"$A1\",\"reason\":\"changed\"}]" ]
}

@test "an acked advisory still in triage past the aging window is reminded weekly" {
  advisories_fixture o/r "$(page "$(advisory $A1 triage 2026-12-01T00:00:00Z)")"
  TRIAGE_NOW=2026-12-20T00:00:00Z run_script --ack o/r $A1 2026-12-01T00:00:00Z
  TRIAGE_NOW=2026-12-25T00:00:00Z run_script o/r
  [ "$(jq -c '.news' <<<"$output")" = '[]' ]
  TRIAGE_NOW=2026-12-27T00:00:00Z run_script o/r
  [ "$(jq -c '.news' <<<"$output")" = "[{\"ghsa_id\":\"$A1\",\"reason\":\"aging\"}]" ]
}

@test "a draft advisory never ages" {
  advisories_fixture o/r "$(page "$(advisory $A1 draft 2026-11-01T00:00:00Z)")"
  TRIAGE_NOW=2026-11-02T00:00:00Z run_script --ack o/r $A1 2026-11-01T00:00:00Z
  run_script o/r
  [ "$(jq -c '.news' <<<"$output")" = '[]' ]
}

@test "--aging-days changes the window" {
  advisories_fixture o/r "$(page "$(advisory $A1 triage 2026-12-20T00:00:00Z)")"
  TRIAGE_NOW=2026-12-21T00:00:00Z run_script --ack o/r $A1 2026-12-20T00:00:00Z
  TRIAGE_NOW=2026-12-29T00:00:00Z run_script --aging-days 30 o/r
  [ "$(jq -c '.news' <<<"$output")" = '[]' ]
  TRIAGE_NOW=2026-12-29T00:00:00Z run_script --aging-days 3 o/r
  [ "$(jq -r '.news[0].reason' <<<"$output")" = "aging" ]
}

@test "--ack keeps other repos and advisories and needs no gh" {
  run_script --ack o/a $A1 2026-12-01T00:00:00Z
  run_script --ack o/a $A2 2026-12-02T00:00:00Z
  run_script --ack o/b $A1 2026-12-03T00:00:00Z
  [ "$status" -eq 0 ]
  state="$XDG_STATE_HOME/jmeridth-skills/triage.json"
  [ "$(jq -c '[.["o/a"]["'$A1'"].seen_updated_at, .["o/a"]["'$A2'"].seen_updated_at, .["o/b"]["'$A1'"].seen_updated_at]' "$state")" \
    = '["2026-12-01T00:00:00Z","2026-12-02T00:00:00Z","2026-12-03T00:00:00Z"]' ]
  [ ! -s "$GH_STUB_DIR/calls.log" ]
}

@test "--ack rejects a malformed GHSA id or timestamp" {
  run_script --ack o/r GHSA-nope 2026-12-01T00:00:00Z
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"GHSA id"* ]]
  run_script --ack o/r $A1 2026-12-01
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"UTC timestamp"* ]]
}

@test "--state overrides the memo path" {
  run_script --state "$BATS_TEST_TMPDIR/memo.json" --ack o/r $A1 2026-12-01T00:00:00Z
  [ "$(jq -r '.["o/r"]["'$A1'"].seen_updated_at' "$BATS_TEST_TMPDIR/memo.json")" = "2026-12-01T00:00:00Z" ]
}

@test "--aging-days rejects a non-number" {
  run_script --aging-days soon o/r
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"whole number"* ]]
}
