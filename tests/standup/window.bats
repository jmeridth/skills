#!/usr/bin/env bats

load helpers

bats_require_minimum_version 1.5.0

setup() {
  setup_env
}

@test "monday reaches back to friday" {
  STANDUP_NOW=2026-12-07T09:00:00-06:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-04T00:00:00-06:00 2026-12-07T00:00:00-06:00" ]
}

@test "tuesday reaches back one day" {
  STANDUP_NOW=2026-12-08T09:00:00-06:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-07T00:00:00-06:00 2026-12-08T00:00:00-06:00" ]
}

@test "saturday reaches back to friday" {
  STANDUP_NOW=2026-12-12T09:00:00-06:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-11T00:00:00-06:00 2026-12-12T00:00:00-06:00" ]
}

@test "sunday reaches back to friday" {
  STANDUP_NOW=2026-12-13T09:00:00-06:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-11T00:00:00-06:00 2026-12-13T00:00:00-06:00" ]
}

@test "local day wins over the UTC day" {
  # 19:00 Sunday in Chicago is 01:00 Monday in UTC.
  STANDUP_NOW=2026-12-13T19:00:00-06:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-11T00:00:00-06:00 2026-12-13T00:00:00-06:00" ]
}

@test "an offset that differs from TZ converts to local time" {
  # 02:00 Tuesday in UTC+0 is 20:00 Monday in Chicago.
  STANDUP_NOW=2026-12-08T02:00:00+00:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-04T00:00:00-06:00 2026-12-07T00:00:00-06:00" ]
}

@test "window offset follows daylight saving" {
  # Monday 2026-03-09 follows the 2026-03-08 spring-forward.
  STANDUP_NOW=2026-03-09T09:00:00-05:00 run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-03-06T00:00:00-06:00 2026-03-09T00:00:00-05:00" ]
}

@test "--since overrides the start" {
  STANDUP_NOW=2026-12-08T09:00:00-06:00 run "$SCRIPT" --since 2026-12-03
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "window: 2026-12-03T00:00:00-06:00 2026-12-08T00:00:00-06:00" ]
}

@test "--since with a bad date exits 2" {
  run "$SCRIPT" --since 12/03
  [ "$status" -eq 2 ]
}

@test "--since with an impossible date exits 2" {
  run "$SCRIPT" --since 2026-02-30
  [ "$status" -eq 2 ]
}

@test "--since without a value exits 2" {
  run "$SCRIPT" --since
  [ "$status" -eq 2 ]
}

@test "unknown flag exits 2" {
  run "$SCRIPT" --bogus
  [ "$status" -eq 2 ]
}

@test "--help exits 0 with Usage:" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "--since later than today exits 2" {
  STANDUP_NOW=2026-12-08T09:00:00-06:00 run --separate-stderr "$SCRIPT" --since 2026-12-09
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"after today"* ]]
}

@test "--help shows the full output shape" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"== handoffs (window)"* ]]
  [[ "$output" == *"== handoffs (today)"* ]]
  [[ "$output" == *"== sessions"* ]]
}
