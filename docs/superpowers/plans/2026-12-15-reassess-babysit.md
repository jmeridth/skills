# reassess babysit mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `/reassess babysit`, which finds every blocker on my own open PRs and drives them to ready to merge unattended.

**Architecture:** `reassess-candidates --babysit` does the deterministic work: it searches my PRs, reads the extra facts, looks up push permission, reads the base branch checks, computes blockers, status, and attempt counts, and keeps the memo. A new `babysit-worktree` script prepares and removes the per-PR detached worktrees. `reassess/SKILL.md` gets a Babysit section that acts on the rows, and `pr-comments/SKILL.md` gets an unattended mode.

**Tech Stack:** bash, jq, `gh`, git, bats. shellcheck and shfmt run through pre-commit.

**Spec:** `docs/superpowers/specs/2026-12-15-reassess-babysit-design.md`

## Global Constraints

- Bash and jq only, matching `reassess-candidates`. No new runtime dependencies.
- `just test` (bats) and `pre-commit run --all-files` (shellcheck, shfmt, markdownlint) pass after every task.
- Normal `reassess-candidates` output and behavior are unchanged without `--babysit`. Every existing test passes untouched.
- Exit codes keep their meaning: 1 generic, 2 config, 3 rate limit, 4 unauthenticated. A rate limit anywhere exits 3 with empty stdout.
- Timestamps compare in UTC as the API returns them. Tests pin time with `REASSESS_NOW`.
- Values from the spec: attempt cap 3, in-progress expiry 1800 s, babysit cache TTL 300 s for my PRs, permission cache 86400 s, babysit `--max-auto` default 3, trusted permissions `admin`, `maintain`, `write`.
- No em dashes and no internal company names in any file or commit. Commits are signed off and follow Conventional Commits.
- Before the version bump, `git fetch` and re-read `version` on `origin/main`. Bump one patch above it.

## Review Focus

1. **A deleted account (`ghost`) or a login with no permission record.** Babysit should treat the author as untrusted and keep going, not fail the run. Test in Task 2.
2. **A base branch with no checks at all.** Every failing PR check should count as `ci_failing`, not `ci_failing_on_main`, and the run should not error on an empty response. Test in Task 3.
3. **A PR from my fork when the clone has no remote for the fork.** The worktree script should report `skipped` with reason `no remote for head repo`, not crash. Test in Task 7.
4. **The PR's head branch deleted or moved between scan and worktree.** The worktree script should report `skipped` with reason `head fetch failed`, and leave nothing behind. Test in Task 7.
5. **A permission lookup that hits the rate limit.** The run should exit 3 with empty stdout, like every other lookup. A rate limit must never quietly turn a maintainer into "untrusted". Test in Task 2.

---

### Task 1: `--babysit` flag, searches, and extra facts

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates` (`usage`, `build_queries`, `PR_FIELDS`, `pr_batch_query`, `FACTS_JQ`, `detail_all`, `main`)
- Modify: `tests/reassess/bin/gh` (batched query branch)
- Modify: `tests/reassess/helpers.bash`
- Create: `tests/reassess/babysit.bats`

**Interfaces:**

- Produces: global `BABYSIT` (0 or 1), set by `--babysit` in `main`.
- Produces: `build_queries <config-json> <login> <with-open> <closed-since> <babysit>`. With babysit `true`, it emits only `author` open queries (no `open` query), plus `author` closed queries, alongside nothing from the other roles.
- Produces: batch items carry `bs: true` for my PRs in babysit mode. `pr_batch_query` reads head checks when `.drafty or .bs`, and appends `BABYSIT_FIELDS` when `.bs`.
- Produces: `BABYSIT_FIELDS` = `mergeable mergeStateStatus reviewDecision baseRefName headRefName headRepository { nameWithOwner }`.
- Produces: `PR_FIELDS` adds `databaseId url` to comment, review, and thread comment nodes, in every mode.
- Produces: facts gain `bs: true|false`, `mergeable`, `merge_state`, `review_decision`, `base_ref`, `head_ref`, `head_repo` (null when not `bs`). Each comment, review, and thread comment keeps `databaseId` and `url`.
- Produces helper: `bsview <n> <extras-json>` merges keys into `pr_view__<n>.json`. The stub copies `mergeable mergeStateStatus reviewDecision baseRefName headRefName headRepository` from the view fixture into the node when present.

- [ ] **Step 1: Write the failing tests** in `tests/reassess/babysit.bats` (setup mirrors `auto.bats`: `setup_stub`, `REASSESS_NOW="2026-10-31T00:00:00Z"`, `STATE`, `pr`, `publish`, `run_bs` = `run --separate-stderr "$SCRIPT" --babysit --state "$STATE" "$@" o/r`):

```bash
@test "babysit queries only the author role, open and closed" {
  run --separate-stderr "$SCRIPT" --babysit --dump-queries o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.[].role] | unique | join(",")' <<<"$output")" = "author" ]
  [ "$(jq '[.[] | select(.state == "closed")] | length' <<<"$output")" -eq 1 ]
  [ "$(jq '[.[] | select(.role == "open")] | length' <<<"$output")" -eq 0 ]
}

@test "babysit reads checks and merge facts for my PRs in the batch" {
  pr 1 me; publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs
  [ "$status" -eq 0 ]
  grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  grep -q 'pullRequestNumber: \$n0' "$GH_STUB_DIR/calls.log"
}

@test "normal mode does not read merge facts" {
  pr 1 me; publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run --separate-stderr "$SCRIPT" --state "$STATE" o/r
  ! grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
}
```

- [ ] **Step 2: Run them and confirm they fail**

Run: `bats tests/reassess/babysit.bats`
Expected: 3 failures (`unknown flag: --babysit`).

- [ ] **Step 3: Implement the flag, queries, fields, facts, and stub support** as listed in Interfaces. In babysit mode, skip classification for now: print `{"mode":"babysit","prs":[],"closed":[],"sync":[],"truncated":[],"deferred":0}` so Task 4 can fill `prs`. Add `--babysit` to `usage`.

- [ ] **Step 4: Run the tests**

Run: `just test`
Expected: all pass, including the 241 existing tests.

- [ ] **Step 5: Commit**

```bash
git add jmeridth-skills/skills/reassess/scripts/reassess-candidates tests/reassess
git commit --signoff -m "feat(reassess): add babysit flag, searches, and merge facts"
```

---

### Task 2: Push permission lookup with cache

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates` (`load_cache`, `save_cache`, new functions)
- Modify: `tests/reassess/babysit.bats`

**Interfaces:**

- Consumes: facts from Task 1.
- Produces: `fetch_perm <item-json>`, where the item is `{repo, login}`. It runs `gh api repos/<repo>/collaborators/<login>/permission --jq .permission` and prints `{"key": "<repo lowercased>/<login>", "permission": "<value or none>", "at": "<now>"}`. A rate limit returns 3. Any other failure prints `permission: "none"`.
- Produces: `perms_all <details-json> <cached-perms-json> <now>`. It collects distinct non-bot logins other than me from the comments, reviews, and thread comments of my PRs. It reuses cache entries younger than `PERM_TTL=86400` and fetches the rest with `parallel_map`. It prints the merged map `{key: {permission, at}}`.
- Produces: cache JSON gains an optional `perms` object. `load_cache` treats a missing `perms` as `{}` (`CACHE_VERSION` stays 1). `save_cache <path> <details> <closed> [perms]` writes it.
- Produces jq helper, used by Task 4: `def trusted($perms; $repo): (.who | endswith("[bot]")) or (["admin","maintain","write"] | index($perms[($repo | ascii_downcase) + "/" + .who].permission // "none") != null);`

- [ ] **Step 1: Write the failing tests.** Fixtures use the stub's slug rule: `fixture "api_repos_o_r_collaborators_bob_permission" '"write"'`.

```bash
@test "permissions are looked up once per author and cached for a day" {
  # bob comments twice on PR 1 and once on PR 2.
  # Assert: calls.log has exactly one 'collaborators/bob/permission' line.
  # Run again with REASSESS_NOW 23h later: still one line. 25h later: two lines.
}
@test "bots and my own login are never looked up" { ... no 'collaborators/me' or '[bot]' lines ... }
@test "a failed lookup records none" {
  # .fail file for bob, empty: run exits 0, and the cache's perms["o/r/bob"].permission == "none".
}
@test "a ghost author is looked up and treated as none without failing the run" { ... exit 0 ... }
@test "a rate-limited permission lookup exits 3 with empty stdout" {
  # .fail file holding "HTTP 403: API rate limit exceeded": status 3, output empty.
}
@test "normal mode never looks up permissions" { ... }
```

Write each `...` as concrete assertions in the style of `cache.bats`.

- [ ] **Step 2: Run them and confirm they fail**

Run: `bats tests/reassess/babysit.bats`
Expected: the new tests fail.

- [ ] **Step 3: Implement `fetch_perm`, `perms_all`, and the cache changes**, called from `main` only when `BABYSIT=1`, after `detail_all`.

- [ ] **Step 4: Run the tests**

Run: `just test`
Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): look up push permission for babysit comment authors`

---

### Task 3: Base branch check results

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates`
- Modify: `tests/reassess/helpers.bash`, `tests/reassess/babysit.bats`

**Interfaces:**

- Produces: `fetch_base <item-json>`, where the item is `{repo, base}`. It reads `gh api "repos/<repo>/commits/<base>/check-runs?per_page=100"` and `gh api "repos/<repo>/commits/<base>/status"`. It prints `{"key": "<repo lowercased>@<base>", "checks": {"<name>": "pass|fail|pending|skipping|cancel"}}`. The mapping matches `checks_of`: check run `status != completed` is pending, otherwise its conclusion maps like `checks_of`. Status context `state` maps `success` to pass, `failure` or `error` to fail, `pending` to pending. A name in both sources keeps the check run.
- Produces: `bases_all <details-json>`. It fetches only `(repo, base_ref)` pairs where some `bs` PR has a required check in `fail` or `cancel`, and prints the merged map. A rate limit returns 3. Any other failure gives `checks: {}` for that pair.
- Produces helper: `base_checks <repo-slug> <base> <check-runs-json> <statuses-json>` writes both fixtures under the stub's slugs.

- [ ] **Step 1: Write the failing tests**

```bash
@test "base checks are read only when a PR has a failing required check" { ... no 'commits/main' call when all pass ... }
@test "check runs and status contexts map to buckets" { ... }
@test "an empty base branch response gives an empty checks map without error" { ... }
@test "a rate-limited base lookup exits 3 with empty stdout" { ... }
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `bats tests/reassess/babysit.bats`

- [ ] **Step 3: Implement `fetch_base` and `bases_all`**, called from `main` in babysit mode after `perms_all`. Expose the map at top-level `bases` in the babysit output, for testing.

- [ ] **Step 4: Run the tests.** Run: `just test`. Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): read base branch checks for babysit`

---

### Task 4: Blockers, status, and draft eligibility

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates` (new `BABYSIT_JQ`, `babysit_all`)
- Modify: `tests/reassess/babysit.bats`

**Interfaces:**

- Consumes: `classify` (existing, for `bucket` and `raw.my_last_activity`), `trusted` (Task 2), the base map (Task 3), and the memo (only `pinged` here; attempts come in Task 5).
- Produces: `babysit_all <details-json> <now> <perms-json> <bases-json> <memo-json>`. It prints a sorted array of babysit rows, newest `updatedAt` first:

```json
{"repo": "", "number": 0, "title": "", "isDraft": false, "updatedAt": "",
 "head_sha": "", "head_ref": "", "head_repo": "", "base_ref": "",
 "status": "needs_work|blocked|waiting_on_ci|waiting_on_review|ready",
 "blockers": [{"name": "", "attempts": 0, "capped": false}],
 "failing_checks": [""], "untrusted": [{"id": 0, "who": "", "url": ""}],
 "trusted": [""], "in_progress": false, "auto": false, "reasons": []}
```

Rules, copied from the spec:

- **`comments`:** a trusted event (comment, non-trivial review, or unresolved thread comment) by someone else, newer than `raw.my_last_activity`, or any trusted unresolved thread.
- **`untrusted_comments`:** an untrusted event newer than `my_last_activity`, or in an unresolved thread, whose `databaseId` is not in the memo's `pinged`. `untrusted` lists them.
- **`conflict`:** `mergeable == "CONFLICTING"`. **`behind`:** `merge_state == "BEHIND"`.
- **CI:** for each required check in `fail` or `cancel`, look up its name in the base map. `fail` adds it to `ci_failing_on_main`. `pending` adds `ci_pending`. `pass`, `skipping`, `cancel`, or missing adds it to `ci_failing`. Any required check `pending` on the PR adds `ci_pending`. `failing_checks` lists the `ci_failing` names.
- **`awaiting_review`:** `review_decision` is `REVIEW_REQUIRED` or `CHANGES_REQUESTED`, and `comments` is absent. A null decision adds nothing.
- **Draft eligibility:** a draft row is kept only if it has `comments`, `untrusted_comments`, `ci_failing`, or `ci_failing_on_main`.
- **Status precedence:** `needs_work` if any of `conflict`, `behind`, `comments`, or an uncapped `ci_failing`. Else `blocked` if any of `ci_failing_on_main`, `untrusted_comments`, or a capped blocker. Else `waiting_on_ci` if `ci_pending`. Else `waiting_on_review` if `awaiting_review`. Else `ready`.
- `trusted` lists the trusted logins seen on the PR, which babysit passes to `pr-comments`.

- [ ] **Step 1: Write the failing tests.** Each builds one PR with `view`, `bsview`, `checks`, `threads`, perms fixtures, and base fixtures, then asserts `.prs[0].status` and `[.prs[0].blockers[].name]`.

```bash
@test "a clean approved PR is ready with no blockers"
@test "CONFLICTING is conflict and needs_work"
@test "BEHIND is behind and needs_work"
@test "a failing check that passes on base is ci_failing"
@test "a failing check that fails on base is ci_failing_on_main and blocked"
@test "a failing check missing on base is ci_failing"
@test "a failing check pending on base is ci_pending and waiting_on_ci"
@test "a trusted comment newer than my push is comments"
@test "a trusted unresolved thread older than my push is still comments"
@test "a read-only commenter is untrusted_comments and blocked, listed with id and url"
@test "a pinged untrusted comment no longer blocks"
@test "a bot inline comment is trusted"
@test "REVIEW_REQUIRED alone is waiting_on_review"
@test "CHANGES_REQUESTED with open trusted threads is comments, not awaiting_review"
@test "CHANGES_REQUESTED with every thread resolved is waiting_on_review"
@test "a null reviewDecision counts as approved"
@test "a draft with no feedback and green CI is left out"
@test "a draft with a failing check is kept"
@test "needs_work outranks blocked when both kinds are present"
@test "babysit emits no rows for other people's PRs"
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `bats tests/reassess/babysit.bats`

- [ ] **Step 3: Implement `BABYSIT_JQ` and `babysit_all`**, and wire them into `main` so babysit output `prs` holds these rows.

- [ ] **Step 4: Run the tests.** Run: `just test`. Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): compute babysit blockers and status`

---

### Task 5: Memo records, attempt cap, reset, in-progress, and auto

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates` (`RECORD_ACTIONS` validation, `record_action`, new `babysit_memo`)
- Modify: `tests/reassess/babysit.bats`

**Interfaces:**

- Produces memo entry at key `<repo lowercased>#<n>/babysit`: `{"attempts": {"<blocker>": n}, "in_progress_at": "<ts>|null", "rerun_head": "<sha>|null", "pinged": ["<token>"], "at": "<ts>"}`. It is pruned after 30 days by `at`, like other entries.
- Produces `--record` actions, validated by regex, so the existing fixed list grows:
  - `babysit:(conflict|behind|comments|ci_failing)`: increments that attempt count, and sets `in_progress_at=now`.
  - `babysit-done`: sets `in_progress_at=null`.
  - `rerun`: sets `rerun_head=<sha>`.
  - `pinged:<token>`, where the token matches `^[A-Za-z0-9_-]+$`: appends the token if absent, keeping the newest 200. Tokens are comment `databaseId`s, or `checkout-<sha>` for the dirty-checkout ping.
- Produces: `babysit_memo <rows-json> <memo-json> <now> <max-auto>`. It prints `{rows, memo, changed, deferred}`.
  - It fills each blocker's `attempts` and `capped` (`attempts >= 3`).
  - It recomputes `status` with capped blockers.
  - It sets `in_progress` when `in_progress_at` is under 1800 s old.
  - It adds `rerun_done: (rerun_head == head_sha)`.
  - It sets `auto: true` on the first `max-auto` rows that are `needs_work` and not `in_progress`.
  - It zeroes the attempt count of every blocker absent from a row, and reports `changed`.
- `main`, in babysit mode, writes the memo atomically (temp file plus `mv`, as `record_action` does) only when `changed`. `--max-auto` defaults to 3 when `--babysit` is set and the flag is absent.

- [ ] **Step 1: Write the failing tests**

```bash
@test "babysit records increment attempts per blocker across heads"
@test "three attempts cap the blocker and the row turns blocked"
@test "a blocker absent on a scan resets its count and the memo is rewritten"
@test "an unchanged scan does not rewrite the memo"   # compare mtime or content hash
@test "an attempt under 30 minutes old is in_progress and not auto"
@test "an attempt 31 minutes old is no longer in_progress"
@test "babysit-done clears in_progress"
@test "rerun at the current head sets rerun_done; a new head clears it"
@test "pinged tokens are kept unique and capped at 200"
@test "--record rejects an unknown babysit blocker or a bad token"
@test "babysit max-auto defaults to 3 and honors the flag"
@test "existing review, comments, and ci records behave as before"
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `bats tests/reassess/babysit.bats`

- [ ] **Step 3: Implement the record actions and `babysit_memo`**, and wire them into `main`.

- [ ] **Step 4: Run the tests.** Run: `just test`. Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): cap babysit attempts and track in-progress work`

---

### Task 6: Babysit cache rules, remotes, and closed PRs

**Files:**

- Modify: `jmeridth-skills/skills/reassess/scripts/reassess-candidates` (`detail_all`, `sync_row`, `sync_repo`, `main`)
- Modify: `tests/reassess/babysit.bats`, `tests/reassess/sync.bats`

**Interfaces:**

- Cache reuse in babysit mode, for my PRs:
  - Reuse needs `facts.bs == true`.
  - Reuse needs no required check `pending`, and `mergeable != "UNKNOWN"`.
  - Reuse needs an age under `BABYSIT_TTL=300`.
  - Normal mode keeps today's rules. A babysit-fetched entry stays usable there, since it is a superset.
- `sync_row` gains `remote` (the name `remote_for` found, or null). Normal-mode `sync` entries therefore gain one key. `sync.bats` assertions get updated only where they compare whole objects.
- Babysit rows gain:
  - `clone_path` and `remote` from the repo's sync entry.
  - `head_remote`: `remote` when `head_repo` equals `repo`, otherwise `remote_for <clone_path> <head_repo>`, or null.
- The babysit output `closed` lists my PRs that merged or closed in the window, from Task 1's closed author query, in the existing closed shape. Babysit uses them for worktree cleanup.

- [ ] **Step 1: Write the failing tests**

```bash
@test "babysit never reuses a cached PR with a pending check"
@test "babysit never reuses a cached PR with mergeable UNKNOWN"
@test "babysit reuses my PR inside 5 minutes and reads it again after"
@test "babysit does not reuse an entry fetched in normal mode"
@test "babysit rows carry clone_path, remote, and head_remote"
@test "a fork head with no matching remote has a null head_remote"
@test "babysit closed lists my recently merged PRs"
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `bats tests/reassess/babysit.bats tests/reassess/sync.bats`

- [ ] **Step 3: Implement the changes.**

- [ ] **Step 4: Run the tests.** Run: `just test`. Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): babysit cache rules, remotes, and closed PRs`

---

### Task 7: `babysit-worktree` script

**Files:**

- Create: `jmeridth-skills/skills/reassess/scripts/babysit-worktree`
- Create: `tests/reassess/worktree.bats`

**Interfaces:**

- `babysit-worktree prepare <clone> <remote> <head-remote> <owner/repo> <number> <head-ref>` prints one JSON object and exits 0, unless the arguments are bad (exit 1):

```json
{"status": "ready|busy|dirty_leftover|skipped", "path": "or null",
 "push_remote": "or null", "push_ref": "refs/heads/<head-ref>",
 "checkout": "path of my checkout of the branch, or null", "reason": ""}
```

- The worktree path is `${XDG_STATE_HOME:-$HOME/.local/state}/jmeridth-skills/babysit/<owner>/<repo>/<number>`.
- Order of checks:
  1. If `<head-remote>` is empty: `skipped`, reason `no remote for head repo`.
  2. Fetch `<head-ref>` from `<head-remote>` using the batch-mode ssh pattern from `fetch_batch`. On failure: `skipped`, reason `head fetch failed`.
  3. If the worktree exists and is dirty, or `HEAD` has commits not on `<head-remote>/<head-ref>`: `dirty_leftover`.
  4. Find any checkout of `refs/heads/<head-ref>` with `git worktree list --porcelain`, ignoring the babysit path. If it is dirty, or the local branch has commits not on the remote: `busy`, with `checkout` set.
  5. Otherwise, create the worktree, or reuse the clean one, detached at `<head-remote>/<head-ref>`: `ready`.
- `babysit-worktree remove <clone> <owner/repo> <number>` runs `git worktree remove` on a clean worktree and prints `{"status": "removed|dirty_leftover|absent"}`.
- It never runs `reset --hard`, `clean`, `stash`, or `branch -D`, and never switches the branch of any existing checkout.

- [ ] **Step 1: Write the failing tests** with real git repos in `$BATS_TEST_TMPDIR`: a bare "origin", a clone, and a pushed branch `feat`. Follow `sync.bats` setup.

```bash
@test "prepare creates a detached worktree at the remote head"
@test "prepare is ready when my checkout of the branch is clean and pushed"
@test "prepare is busy when my checkout is dirty"
@test "prepare is busy when my branch has unpushed commits"
@test "prepare reuses a clean leftover worktree and moves it to the new head"
@test "prepare reports dirty_leftover and leaves the files alone"
@test "prepare skips with no remote for head repo"
@test "prepare skips when the head branch no longer exists, leaving no worktree"
@test "remove deletes a clean worktree and leaves a dirty one"
@test "the clone's own branch and working tree are never changed"
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `bats tests/reassess/worktree.bats`

- [ ] **Step 3: Implement `babysit-worktree`** with `set -euo pipefail`, `usage`, and `--help`.

- [ ] **Step 4: Run the tests.** Run: `just test`. Expected: all pass.

- [ ] **Step 5: Commit** `feat(reassess): add babysit-worktree helper`

---

### Task 8: `pr-comments` unattended mode

**Files:**

- Modify: `jmeridth-skills/skills/pr-comments/SKILL.md`

**Interfaces:**

- Argument: `unattended`, along with `repo#number`, `worktree=<path>`, and `trusted=<login,login,...>`. Without `unattended`, every current step and rule applies unchanged.
- In unattended mode:
  - Skip step 3.
  - Act only on comments from `trusted` logins and leave the rest untouched.
  - Work in `worktree`. Commit with `--signoff` after tests and lint pass. Never push, reply, or resolve.
  - Return a fenced JSON block, `{"status": "ok|blocked", "commits": ["<sha>"], "replies": [{"kind": "thread|issue", "id": "<thread node id or comment id>", "body": "", "commit": "<sha or null>", "resolve": true}], "out_of_scope": [""], "skipped": [""], "reason": ""}`.
  - Declines and out-of-scope replies set `resolve: true` on threads.
  - Tests or lint that still fail after repair: discard nothing, commit nothing more, return `blocked` with the reason.
- The Rules section gains: "In unattended mode, the caller's approval to run unattended replaces the per-reply approval."

- [ ] **Step 1: Edit `SKILL.md`.** Add a section "Unattended mode", and point to it from steps 3, 4, and 5 and from the "Never post replies" rule.
- [ ] **Step 2: Verify.** Run `pre-commit run --files jmeridth-skills/skills/pr-comments/SKILL.md`. Expected: markdownlint passes. Run the `skill-authoring` skill's checks on the file. Expected: no frontmatter or structure findings.
- [ ] **Step 3: Commit** `feat(pr-comments): add unattended mode for babysit`

---

### Task 9: reassess `SKILL.md` babysit section, README, and version

**Files:**

- Modify: `jmeridth-skills/skills/reassess/SKILL.md`
- Modify: `README.md:47`
- Modify: `jmeridth-skills/.claude-plugin/plugin.json`

**Interfaces:**

- Consumes: the babysit row shape (Tasks 4 to 6), the `--record` actions (Task 5), `babysit-worktree` (Task 7), and `pr-comments unattended` (Task 8).
- Frontmatter:
  - The description adds: "`reassess babysit` drives my own open PRs to ready to merge unattended: merges the base on conflicts, fixes failing CI, and handles review comments."
  - The trigger phrases add "babysit my PRs".
  - `argument-hint: [babysit] [owner/repo | refresh]`.
- New section "Babysit mode" covers the spec's sections in order:
  - Running the script with `--babysit`.
  - The report table and its one-line form.
  - Per `auto` row, one background subagent, launched in one message. The subagent's steps (spec "What babysit does per PR" 1 to 6) map to exact commands:
    - `--record <pr> babysit:<blocker> <head>` per targeted blocker.
    - `babysit-worktree prepare ...`. On `busy`, ping once with `--record <pr> pinged:checkout-<head> <head>`.
    - `git merge --no-edit <head-remote>/<base>` for `conflict` and `behind`.
    - `pr-comments unattended`.
    - CI: `gh run view --log-failed`. One `gh run rerun --failed` per head, guarded by `rerun_done`, then `--record <pr> rerun <head>`.
    - `git push <push_remote> HEAD:<push_ref>`.
    - Replies posted after the push.
    - `--record <pr> babysit-done <head>`.
  - Untrusted pings, each followed by `--record <pr> pinged:<id> <head>`.
  - `babysit-worktree remove` for every `closed` PR.
  - The ping list.
  - The rules: never merge, approve, mark ready, dismiss, re-request, `--force`, or `--no-verify`, plus the same-login guard.
  - Loop pacing: about 5 minutes with any `waiting_on_ci` row or a push this run, otherwise about 30.
- The existing Rules line "Auto mode never ... resolves threads" gets: "except in babysit mode, through `pr-comments unattended`."
- README row 47 gains one sentence about `reassess babysit`.
- `plugin.json`: one patch above `origin/main`'s version, read after `git fetch`.

- [ ] **Step 1: Edit the three files.**
- [ ] **Step 2: Verify.**
  - Run `pre-commit run --all-files` and `just test`. Expected: both pass.
  - Run `--help` on both scripts. Expected: the flags and subcommands `SKILL.md` names all appear.
- [ ] **Step 3: Smoke test against a real repo, read-only.** Run `reassess-candidates --babysit --no-cache --state "$(mktemp -d)/m.json" jmeridth/skills`. Expected: exit 0, and JSON with `mode: "babysit"` and one row per open PR of mine.
- [ ] **Step 4: Commit** `feat(reassess): document babysit mode and bump version`
