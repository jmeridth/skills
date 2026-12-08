#!/usr/bin/env bats

load helpers

setup() {
  setup_env
  R="$HANDOFF_ROOT"
}

@test "read finds exact match in the current repo" {
  touch_handoff 2026-12-01--myrepo--dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--dispatch.md" ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "read picks newest of several dates and lists older" {
  touch_handoff 2026-11-01--myrepo--dispatch.md
  touch_handoff 2026-12-01--myrepo--dispatch.md
  touch_handoff 2026-10-15--myrepo--dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--dispatch.md" ]
  [ "${lines[1]}" = "older: $R/2026-11-01--myrepo--dispatch.md" ]
  [ "${lines[2]}" = "older: $R/2026-10-15--myrepo--dispatch.md" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "read slugs the topic before matching" {
  touch_handoff 2026-12-01--myrepo--github-policy.md
  run "$SCRIPT" read "$REPO" "GitHub Policy"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--github-policy.md" ]
}

@test "read prefers the current repo over a newer exact match elsewhere" {
  touch_handoff 2026-12-05--other--dispatch.md
  touch_handoff 2026-12-01--myrepo--dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--dispatch.md" ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "read finds an exact match in another repo" {
  touch_handoff 2026-12-01--other--dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--other--dispatch.md" ]
}

@test "read reports exact matches in several other repos as ambiguous" {
  touch_handoff 2026-12-01--aaa--main.md
  touch_handoff 2026-12-03--bbb--main.md
  run "$SCRIPT" read "$REPO" main
  [ "$status" -eq 3 ]
  [ "${lines[0]}" = "AMBIGUOUS" ]
  [ "${lines[1]}" = "$R/2026-12-03--bbb--main.md" ]
  [ "${lines[2]}" = "$R/2026-12-01--aaa--main.md" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "read prefers an exact match elsewhere over a keyword match here" {
  touch_handoff 2026-12-05--myrepo--dispatch-v2.md
  touch_handoff 2026-12-01--other--dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--other--dispatch.md" ]
}

@test "read matches keywords on whole words" {
  touch_handoff 2026-12-01--myrepo--feat-skip-draft-review.md
  run "$SCRIPT" read "$REPO" skip-draft
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--feat-skip-draft-review.md" ]
}

@test "read keyword match ignores partial words" {
  touch_handoff 2026-12-01--myrepo--dispatcher.md
  touch_handoff 2026-12-01--myrepo--redispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
}

@test "read keyword match does not look at the repo part" {
  touch_handoff 2026-12-01--dispatch--other.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
}

@test "read keyword match in the current repo wins over other repos" {
  touch_handoff 2026-12-05--other--fix-dispatch.md
  touch_handoff 2026-12-01--myrepo--dispatch-v2.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-12-01--myrepo--dispatch-v2.md" ]
}

@test "read reports keyword matches on several topics as ambiguous" {
  touch_handoff 2026-12-01--myrepo--dispatch-v2.md
  touch_handoff 2026-12-02--myrepo--pre-dispatch.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 3 ]
  [ "${lines[0]}" = "AMBIGUOUS" ]
  [ "${lines[1]}" = "$R/2026-12-02--myrepo--pre-dispatch.md" ]
  [ "${lines[2]}" = "$R/2026-12-01--myrepo--dispatch-v2.md" ]
}

@test "read works outside a git repo" {
  mkdir -p "$BATS_TEST_TMPDIR/code"
  touch_handoff 2026-11-27--code--jobs.md
  run "$SCRIPT" read "$BATS_TEST_TMPDIR/code" jobs
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$R/2026-11-27--code--jobs.md" ]
}

@test "read no match lists the current repo's 3 newest handoffs" {
  touch_handoff 2026-09-01--myrepo--a.md
  touch_handoff 2026-10-01--myrepo--b.md
  touch_handoff 2026-11-01--myrepo--c.md
  touch_handoff 2026-12-01--myrepo--d.md
  touch_handoff 2026-12-06--other--e.md
  touch_handoff notes.md
  touch_handoff 2026-12-05--myrepo--f.txt
  touch_legacy myrepo 2026-12-05-old.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
  [ "${lines[1]}" = "$R/2026-12-01--myrepo--d.md" ]
  [ "${lines[2]}" = "$R/2026-11-01--myrepo--c.md" ]
  [ "${lines[3]}" = "$R/2026-10-01--myrepo--b.md" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "read no match falls back to the 3 newest overall when the repo has none" {
  touch_handoff 2026-10-01--aaa--b.md
  touch_handoff 2026-11-01--bbb--c.md
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
  [ "${lines[1]}" = "$R/2026-11-01--bbb--c.md" ]
  [ "${lines[2]}" = "$R/2026-10-01--aaa--b.md" ]
}

@test "read with missing root prints NONE and exits 1" {
  run "$SCRIPT" read "$REPO" dispatch
  [ "$status" -eq 1 ]
  [ "$output" = "NONE" ]
  [ ! -e "$R" ]
}

@test "read with topic that slugs to empty exits 2" {
  run "$SCRIPT" read "$REPO" '...'
  [ "$status" -eq 2 ]
}

@test "read with no topic lists 3 newest handoffs" {
  touch_handoff 2026-10-01--myrepo--b.md
  touch_handoff 2026-11-01--myrepo--c.md
  run "$SCRIPT" read "$REPO"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "NONE" ]
  [ "${lines[1]}" = "$R/2026-11-01--myrepo--c.md" ]
  [ "${lines[2]}" = "$R/2026-10-01--myrepo--b.md" ]
}
