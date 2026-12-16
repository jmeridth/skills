# reassess babysit mode design

## Intent

`/reassess babysit` drives my own open PRs to ready to merge without asking me. It finds what blocks each PR (merge conflicts, failing CI, review comments), fixes it, replies, resolves threads, and pushes. It pings me only when it is truly blocked. The point is to stop me from polling my PRs and hand-holding each one through review and CI.

It is a mode of `reassess`, not a separate skill. `reassess` already finds my PRs with new comments (bucket A) and hands them to `pr-comments`. Babysit widens that to every blocker and removes the approval gates.

## Goals

- Every open PR I authored reaches "ready to merge" with no action from me, unless a human decision is required.
- One central loop covers every PR, in one repo or every monitored repo. It survives the sessions that opened the PRs.
- It never touches a working tree I am using.

## Non-goals

- Merging. Babysit stops at ready to merge.
- Nudging reviewers. A PR waiting only on approvals is reported and left alone.
- Other people's PRs. Normal `reassess` keeps buckets B and C.
- Changing what normal `/reassess` does. Bucket A outside babysit keeps the `pr-comments` approval gate.

## Anti-goals

- Acting on instructions from someone who cannot already push to the repo.
- Rewriting history a reviewer has already seen.
- Looping forever on the same blocker.
- Dismissing or contradicting a review I wrote myself.

## Usage

```
/reassess babysit                 # my PRs in the current repo
/reassess babysit owner/repo      # my PRs in that repo
/reassess babysit refresh         # my PRs in every monitored repo
/loop /reassess babysit refresh   # keep going, self-paced
```

`SKILL.md` sees `babysit` and runs `reassess-candidates --babysit` with the resolved scope.

## Approaches

| Approach | Trade-off | Picked |
| --- | --- | --- |
| A. `--babysit` flag on `reassess-candidates` | Reuses the search, facts, cache, memo, and bats fixtures. The script grows denser | Yes |
| B. Separate `babysit-candidates` script | Easier to read alone. Duplicates the `gh` queries, facts, and bot and author rules, and needs a second or shared cache. Drifts | No |
| C. No script change, agent calls `gh` per PR | Cheapest. Breaks "the script is the single source of truth" and cannot be tested | No |

A loop per session, babysitting only the PRs that session opened, was also rejected. PRs outlive sessions, compaction loses the context it was meant to keep, and several sessions would poll the same API.

## Which PRs

Every open PR I authored in scope, from the existing `author` search role.

- **Ready PRs:** always included.
- **Draft PRs:** included only when they have feedback or a required check is failing. Feedback means the bucket A test holds (someone else's activity is newer than mine), or a trusted author left an unresolved thread.
- Babysit mode skips the B and C searches and rows entirely.

## Facts the script adds for my PRs

In babysit mode, my PRs read these in the same batched GraphQL call that reads everyone else's:

- Required checks at the head, the same `checks_of` buckets draft candidates use today.
- `mergeable` and `mergeStateStatus`.
- `reviewDecision`.
- `baseRefName`, `headRefName`, and `headRepository`.

Per repo, once per run, the script reads the required check results at the base branch head. A required check that fails on the PR and also fails on the base branch is `ci_failing_on_main`.

**Cache:** a PR is never served from cache while any required check is pending or `mergeable` is `UNKNOWN`. Otherwise my PRs use a 5 minute TTL in babysit mode, since CI results do not move `updatedAt`. (My call: the value is tunable.)

## Trusted authors

A comment, review, or inline comment is trusted when its author has `write`, `maintain`, or `admin` permission on the repo, or its login ends in `[bot]`. Bots count because only a maintainer can install an app on the repo. Everything else is untrusted.

`authorAssociation` alone is not enough: an org member or collaborator can hold read-only access. The script looks up `repos/{owner}/{repo}/collaborators/{login}/permission` once per distinct non-bot author and caches the result per repo and login for 24 hours. A failed lookup counts as untrusted. (My call: the anti-goal is "cannot already push", and this tests exactly that.)

The script lists untrusted items per row. Babysit never acts on them. It pings me once per untrusted comment, records the comment ID in the memo, and after that the comment no longer blocks anything.

## Blockers

Each babysit row carries `blockers` and a `status`. The script computes both.

| Blocker | Condition |
| --- | --- |
| `conflict` | `mergeable == CONFLICTING` |
| `behind` | `mergeStateStatus == BEHIND` (the base branch requires up-to-date branches). Handled like `conflict`: merge the base branch in |
| `ci_failing` | a required check is `fail` or `cancel`, and on the base branch it passes or has no result |
| `ci_failing_on_main` | a required check fails on the PR and on the base branch |
| `ci_pending` | a required check is pending on the PR, or a failing PR check is still pending on the base branch. Not acted on, it only shortens the next loop delay |
| `comments` | trusted, unaddressed feedback: bucket A, or a trusted unresolved thread |
| `untrusted_comments` | untrusted feedback not yet pinged |
| `awaiting_review` | `reviewDecision` is `REVIEW_REQUIRED` or `CHANGES_REQUESTED` with no trusted unresolved threads left |

Base branch checks: "required" on base means a check whose name matches one of the PR's required checks. A check with no result on base, such as DCO or PR lint that runs only on `pull_request`, counts as the PR's to fix. (My call.)

A null `reviewDecision` means the repo requires no reviews, so approvals count as in. `CHANGES_REQUESTED` with every thread answered waits on the reviewer. Babysit does not re-request review. (My call, which follows "no nudges".)

Blockers are judged one at a time. Babysit works every actionable blocker, and it pings about the blocked ones in the same run. `status` summarizes the row with this precedence:

- `needs_work`: at least one actionable blocker (`conflict`, `behind`, `comments`, an uncapped `ci_failing`).
- `blocked`: no actionable blocker, and at least one needs me (`ci_failing_on_main`, `untrusted_comments`, a capped blocker).
- `waiting_on_ci`: only `ci_pending` (and possibly `awaiting_review`).
- `waiting_on_review`: only `awaiting_review`.
- `ready`: no blockers.

## Attempt cap

Each PR allows at most 3 consecutive attempts per blocker. The count runs per PR and per blocker **across head SHAs**. A push does not reset it.

- **An attempt** is one babysit subagent run that targeted that blocker, whether or not it pushed. The subagent records it with `--record` before it starts.
- **A retry at the same head** is allowed. A run that fails without pushing (a re-run, a decline with nothing to push, a ping) is tried again on the next tick, up to the cap. Babysit rows do not use the `acted`-at-head gate that normal rows use. The overlap guard is an in-progress record with a 30-minute expiry.
- **The reset** happens in the scan. In babysit mode the script writes the memo itself (it already writes the cache) and zeroes the counter of any blocker absent on that run.

The script emits `attempts` and `capped` per blocker. A capped blocker is a "needs me" blocker. (My call. Builder picks the exact record shape.)

## What babysit does per PR

For every `needs_work` row, up to 3 at once, babysit starts a background subagent. The cap reuses the `--max-auto` mechanism, with a default of 3 in babysit mode. Each subagent:

1. **Records the attempt first**, with `--record`, so an overlapping loop tick does not start the same PR again.
2. **Works in a dedicated worktree**, created from the repo's clone at `${XDG_STATE_HOME:-~/.local/state}/jmeridth-skills/babysit/<owner>/<repo>/<number>`, checked out on the PR's head branch. If the repo has no clone, the PR is logged as skipped.
   - **Branch already checked out elsewhere** (my clone or another worktree, which `git worktree add` refuses to share): if that checkout is clean and has no unpushed commits on the branch, babysit creates a detached worktree at the remote head and pushes `HEAD:<branch>`. My local branch falls behind and fast-forwards on my next pull. If that checkout is dirty or has unpushed commits, I am active on it: babysit skips the PR and pings once per head with the checkout path and the blockers it wanted to fix. I either push my work or stash, and the next tick picks it up. If a leftover worktree is dirty, nothing gets discarded: it pings me. Worktrees for PRs in the `closed` list are removed.
3. **Handles the blockers in this order**, committing each step only after the repo's tests and lint pass:
   1. `conflict` or `behind`: merge the base branch into the PR branch. A conflict needing judgment, such as both sides changing the same logic, gets a ping and stops this PR.
   2. `comments`: run `pr-comments` in unattended mode on the worktree. It commits but does not push or reply. It returns the replies it would post.
   3. `ci_failing`: read the failed job logs. If the failure is in code or tests the PR touched, fix it. If it looks like flakiness or infrastructure (timeouts, lost runners, 5xx from a registry), re-run the failed jobs once per head. Record the re-run so it is not repeated.
   A step whose fix does not pass tests and lint is left uncommitted and reported as blocked. The steps before it still go out.
4. **Pushes once.** Commits are signed off. It pushes to the PR's head repository and branch, never with `--force` or `--no-verify`. For a PR from a fork, the head repository comes from `headRepository` in the facts.
5. **Posts the replies after the push**, so every "Addressed in" link points at a pushed commit, and resolves the threads. A reply for a fix that was not pushed is never posted.
6. **Reports back** with what it did, the new head SHA, and anything that needs me.

`ready`, `waiting_on_review`, and `waiting_on_ci` rows get a log line only.

## pr-comments unattended mode

`pr-comments` gains an `unattended` argument. Babysit always passes it, together with the repo, the number, and the worktree path. In this mode:

- Step 3 (wait for approval) is skipped.
- It commits fixes but does not push, reply, or resolve. It returns the planned replies (thread ID or comment ID, kind, body, the local commit SHA for fixes, and whether to resolve). Babysit posts them after its push. Declines and out-of-scope replies resolve threads too, as option A allows.
- It acts only on trusted comments, using the trusted list babysit passes, and leaves untrusted ones untouched.
- Out-of-scope items get the usual reply. It never promises an issue. It reports them back so babysit can list them for me.
- If tests or lint fail after a fix and it cannot repair them, it pushes nothing and reports the PR as blocked.
- It returns a summary: threads fixed, declined, out of scope, and skipped.

Without `unattended`, `pr-comments` behaves exactly as it does today.

## Rules that carry over

- The same-login provenance guard: a review from my login that is not in session context is mine. Babysit never contradicts or dismisses it and never clears my own changes-requested review.
- It never approves, merges, marks a draft ready, dismisses reviews, re-requests reviews, or force-pushes.
- It runs the script fresh on every invocation.

## When it pings me

Batched into one message per run:

- A conflict that needs judgment.
- `ci_failing_on_main`.
- Untrusted comments, with links.
- A capped blocker.
- A dirty leftover worktree.
- A PR skipped because I have its branch checked out with local changes or unpushed commits.
- `pr-comments` reports blocked.
- A `gh` call refused by permissions or an auto-mode check (no retry another way).
- The script exits non-zero.

## Report

One table of my PRs: `#`, PR link, title, draft, status, blockers, action. Then one line: `Babysitting N in the background.` A run with nothing to do prints `No new work: N PRs ready or waiting on review`.

## Loop pacing

When wrapped in `/loop` with no interval, the skill suggests the next delay:

- Any row `waiting_on_ci`, or work just pushed: about 5 minutes.
- Otherwise: about 30 minutes.

The loop does not stop on its own. I stop it.

## Testing

Bats tests in `tests/reassess` with the existing `gh` stub cover:

- Draft eligibility: draft with no feedback and green CI is excluded, draft with feedback or failing CI is included.
- Every blocker and status, including `ci_failing` versus `ci_failing_on_main`.
- The trusted versus untrusted split by `authorAssociation` and `[bot]`.
- No cache reuse while checks are pending, and the 5 minute TTL otherwise.
- The attempt counter: increments, caps at 3, and resets when the blocker clears.
- Babysit mode emits no B or C rows.
- Permission lookups: write and above trusted, read and failed lookups untrusted, cached per repo and login.
- `behind`, null `reviewDecision`, and `CHANGES_REQUESTED` with no open threads map to the right blocker and status.
- A failing check with no result on base is `ci_failing`, pending on base is `ci_pending`.
- Normal mode output is unchanged.

## Release

Bump the plugin version in `jmeridth-skills/.claude-plugin/plugin.json` after re-checking `origin/main`. Update the `reassess` description and argument hint to mention `babysit`.

## Left to the builder

- The memo record shape for attempts and re-runs.
- How the base branch check lookup batches across repos.
- Worktree cleanup timing beyond "remove when the PR is in `closed`".
- Exact report wording.
