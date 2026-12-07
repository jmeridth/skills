precommit:
    pre-commit run --all-files

test:
    bats tests/reassess tests/handoff
