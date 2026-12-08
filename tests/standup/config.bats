#!/usr/bin/env bats

load helpers

setup() {
  setup_env
  export STANDUP_NOW=2026-12-08T09:00:00-06:00
}

@test "no config file: channel none, exclude none" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "config: channel=none exclude=none" ]
}

@test "channel and exclude are read" {
  cat >"$STANDUP_CONFIG" <<'YAML'
standup:
  slack:
    channel: C0TEST
  exclude: [alpha, beta]
YAML
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "config: channel=C0TEST exclude=alpha,beta" ]
}

@test "empty standup section is fine" {
  printf 'standup:\n' >"$STANDUP_CONFIG"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "config: channel=none exclude=none" ]
}

@test "other skills' keys are ignored" {
  cat >"$STANDUP_CONFIG" <<'YAML'
monitor:
  repos: [example/one]
pr-labels:
  - triage
YAML
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "config: channel=none exclude=none" ]
}

@test "invalid YAML exits 3" {
  printf 'standup: [\n' >"$STANDUP_CONFIG"
  run "$SCRIPT"
  [ "$status" -eq 3 ]
}

@test "exclude that is not a list exits 3" {
  printf 'standup:\n  exclude: alpha\n' >"$STANDUP_CONFIG"
  run "$SCRIPT"
  [ "$status" -eq 3 ]
}
