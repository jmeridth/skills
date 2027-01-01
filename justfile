precommit:
    pre-commit run --all-files

test:
    bats tests/reassess tests/issue-dedupe tests/handoff tests/standup tests/triage
