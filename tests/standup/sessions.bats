#!/usr/bin/env bats

load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
  export STANDUP_NOW=2026-12-08T09:00:00-06:00
}

# section <header prefix>: print the lines under one "== " section.
section() {
  printf '%s\n' "$output" | awk -v h="== $1" '
    /^== / { on = (index($0, h) == 1); next }
    on'
}

@test "live session prompts in range are printed in local time" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-07T20:30:00Z "look at the build"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section sessions)" = "sess-a /Users/x/code/app
  2026-12-07 14:30 look at the build" ]
}

@test "prompts before the window are dropped" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-06T05:00:00Z "too early"
  add_prompt sess-a 2026-12-07T20:30:00Z "in range"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"too early"* ]]
  [[ "$output" == *"in range"* ]]
}

@test "prompts after now are dropped" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-08T16:00:00Z "future"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section sessions)" ]
}

@test "dead pid is skipped" {
  sleep 0 &
  local dead=$!
  wait "$dead"
  make_session "$dead" sess-dead /Users/x/code/app
  add_prompt sess-dead 2026-12-07T20:30:00Z "ghost"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section sessions)" ]
}

@test "current session is skipped" {
  make_session $$ sess-me /Users/x/code/app
  add_prompt sess-me 2026-12-07T20:30:00Z "this one"
  export CLAUDE_CODE_SESSION_ID=sess-me
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section sessions)" ]
}

@test "command and notification noise is dropped" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-07T20:30:00Z "<command-message>foo</command-message>"
  add_prompt sess-a 2026-12-07T20:31:00Z "<task-notification>x</task-notification>"
  add_prompt sess-a 2026-12-07T20:32:00Z "real prompt"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section sessions)" = "sess-a /Users/x/code/app
  2026-12-07 14:32 real prompt" ]
}

@test "meta and tool-result entries are dropped" {
  make_session $$ sess-a /Users/x/code/app
  add_raw sess-a '{"type":"user","isMeta":true,"timestamp":"2026-12-07T20:30:00Z","message":{"role":"user","content":"meta text"}}'
  add_raw sess-a '{"type":"user","timestamp":"2026-12-07T20:31:00Z","message":{"role":"user","content":[{"type":"tool_result","content":"tool text"}]}}'
  add_raw sess-a '{"type":"assistant","timestamp":"2026-12-07T20:32:00Z","message":{"role":"assistant","content":"assistant text"}}'
  add_prompt sess-a 2026-12-07T20:33:00Z "kept"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section sessions)" = "sess-a /Users/x/code/app
  2026-12-07 14:33 kept" ]
}

@test "bad JSON line does not hide the rest" {
  make_session $$ sess-a /Users/x/code/app
  add_raw sess-a 'this is not json {'
  add_prompt sess-a 2026-12-07T20:30:00Z "still here"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"still here"* ]]
}

@test "unreadable session file is skipped with a stderr note" {
  mkdir -p "$STANDUP_CLAUDE_DIR/sessions"
  echo nope >"$STANDUP_CLAUDE_DIR/sessions/123.json"
  run --separate-stderr "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"123.json"* ]]
  [ -z "$(section sessions)" ]
}

@test "missing sessions folder is fine" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"== sessions"* ]]
  [ -z "$(section sessions)" ]
}

@test "exclude drops a session by cwd basename" {
  printf 'standup:\n  exclude:\n    - opensource\n' >"$STANDUP_CONFIG"
  make_session $$ sess-a /x/opensource
  add_prompt sess-a 2026-12-07T20:30:00Z "hidden"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$(section sessions)" ]
}

@test "prompt text is one line cut to 200 characters" {
  make_session $$ sess-a /Users/x/code/app
  long="$(printf 'a%.0s' $(seq 1 250))"
  add_prompt sess-a 2026-12-07T20:30:00Z "first
second $long"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  line="$(section sessions | sed -n 2p)"
  [[ "$line" == "  2026-12-07 14:30 first second aaa"* ]]
  [ "${#line}" -eq $((2 + 16 + 1 + 200)) ]
}

@test "sessions are ordered by session id" {
  make_session $$ sess-b /Users/x/code/app
  add_prompt sess-b 2026-12-07T20:30:00Z "bee"
  sleep 30 &
  local other=$!
  make_session "$other" sess-a /Users/x/code/other
  add_prompt sess-a 2026-12-07T20:30:00Z "ay"
  run "$SCRIPT"
  kill "$other"
  [ "$status" -eq 0 ]
  [ "$(section sessions | grep -c '^sess-')" -eq 2 ]
  [ "$(section sessions | grep '^sess-' | head -1)" = "sess-a /Users/x/code/other" ]
}

@test "compaction summaries are dropped" {
  make_session $$ sess-a /Users/x/code/app
  add_raw sess-a '{"type":"user","isCompactSummary":true,"timestamp":"2026-12-07T20:30:00Z","message":{"role":"user","content":"This session is being continued from a previous conversation"}}'
  add_prompt sess-a 2026-12-07T20:31:00Z "real one"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"being continued"* ]]
  [[ "$output" == *"real one"* ]]
}

@test "fractional-second timestamps print in local time" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-07T20:30:12.345Z "fractional"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section sessions | sed -n 2p)" = "  2026-12-07 14:30 fractional" ]
}

@test "a bad timestamp skips only that line" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a "not-a-time" "broken stamp"
  add_prompt sess-a 2026-12-07T20:30:00Z "valid one"
  run --separate-stderr "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" != *"broken stamp"* ]]
  [[ "$output" == *"valid one"* ]]
}

@test "control characters in a prompt become spaces" {
  make_session $$ sess-a /Users/x/code/app
  add_prompt sess-a 2026-12-07T20:30:00Z "$(printf 'a\tb')"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(section sessions | sed -n 2p)" = "  2026-12-07 14:30 a b" ]
}
