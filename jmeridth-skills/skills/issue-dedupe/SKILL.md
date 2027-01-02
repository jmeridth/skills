---
name: issue-dedupe
description: Sweep a repository's open GitHub issues for duplicates, close the newer duplicate in favor of the older issue, and move a good pull request from the closed duplicate onto the kept issue. Checks linked and mentioned PRs, claims, and maintainer authorship before closing anything, and batches the judgment calls into one ping. Use when the user says "dedupe issues", "check for duplicate issues", "close duplicate issues", "issue sweep", or runs `reassess dedupe`.
argument-hint: owner/repo [--also owner/other-repo]
---

## Issue Dedupe Workflow

Run this unattended. It closes clear duplicates and asks PR authors to retarget on its own, and pings the operator only for the cases listed under "Ask first".

A script does the gathering: every open issue, its linked and mentioned PRs, its claims, the first claim still waiting on a maintainer, and which issues are new since the last sweep. Judging whether two issues ask for the same thing stays with you. Never recompute what the script reports.

### 1. Run the script (mandatory, always first)

```bash
SCRIPT=<skill base directory>/scripts/issue-candidates
"$SCRIPT" owner/repo                          # one repo
"$SCRIPT" --also owner/sibling owner/repo     # also list a sibling repo's issues for cross-repo duplicates
```

- Pass `--also` when the repo has a sibling that issues often belong in, for example a CLI and the SDK it wraps.
- Exit codes: `1` generic (show stderr and stop), `3` rate limit (report and stop, do not retry), `4` not authenticated (tell the user to run `gh auth login`).
- Run it fresh on every invocation. Never reuse an earlier run's output.

### 2. Compare only what is new

Compare each issue in `new` against every older open issue in `issues`, and against `related` when present. Do not re-compare two issues that were both open at the last sweep.

An issue is a duplicate only when it asks for the same change or reports the same defect. The same area is not enough.

Duplicate:

```
#550 "Unpinned first install trusts any valid keyless signer"
sdk#357 "spike: decide what require-signed-plugins guarantees on first install"
```

Not a duplicate:

```
#484 "install --from-config exits 0 when --config cannot be read"
#495 "require-signed-plugins is ignored for installs when the config fails to load"
```

Both involve a config that fails to load, but they break different install paths, and each needs its own fix.

### 3. Pick the issue to keep

- **Keep the older issue.** It holds the discussion and earlier work.
- **Swap only when the newer issue is clearly better scoped.** For example, the older one is vague or bundles several requests. A swap is an ask-first case.

### 4. Check the pull requests before closing

Read `linked_prs` and `mentioned_prs` on both issues.

| Situation | Do this |
| --- | --- |
| Neither issue has an open PR | Close the newer issue as a duplicate |
| Only the kept issue has a PR | Close the newer issue as a duplicate |
| Only the duplicate has a PR, and it passes the gates below | Ask the PR author to change its closing reference to the kept issue, then close the duplicate |
| Only the duplicate has a PR, and it fails a gate | Ask first |
| Both issues have PRs | Ask first. Keep the older PR (first come, first served) unless the newer one is clearly better |

A PR passes the gates when all of these hold:

- It is open, not a draft, and its required checks are not failing
- Every commit is signed and verified: `gh api repos/O/R/pulls/N/commits -q '.[].commit.verification.verified'`
- It belongs in this repo's layer, not a sibling's
- It adds no new command, flag, config key or exported API, unless a maintainer agreed to it on the kept issue

### 5. Respect claims

Read `claims` on the kept issue.

- A claim is an assignee, a comment that reads like "I'd like to work on this", or an offer to fix it in the issue author's own body (`via: body`, such as "Happy to open a PR"). Read the claim's `text` to confirm it is a real claim.
- The script scans the whole body for an offer, but returns only the head and tail of a body over 3000 characters. Fetch the issue when the middle matters for a duplicate judgment.
- When the kept issue was claimed less than 7 days ago and the claimant has no PR, do not retarget another author's PR onto it. Ask first.
- When the claim is 7 or more days old with no PR, the claim has lapsed. Treat the issue as unclaimed.

### 6. Flag claims waiting on a maintainer

First come, first served. Whoever claims an issue first gets first chance at the PR, and our silence never makes that claim lapse. Each issue's `offer` is its first live claim, with a `kind`:

- `author`: the issue author offered to fix their own issue
- `request`: someone else who is not a maintainer asked to take it in a comment ("can I take this", "assign me")

An assignment ends the queue: the script tracks no claim on an issue with any assignee, the issue author's own offer included. It also drops requests from maintainers and requests made after another author's PR for the issue opened. When several people asked, `offer` is the earliest claim that has not lapsed, and `queued` lists the rest in order. An issue author's offer usually comes first, since it sits in the body.

Read `offers` and `offers_new`:

- `waiting`: no maintainer has replied since the claim. Check the bug is still real on the default branch, then propose a go-ahead comment to the claimant, or a pointer to the PR or commit that already fixed it. Name anyone in `queued` in the ping, not in the comment
- `taken`: no reply, and someone else's PR (`other_prs`) is open for the issue. Propose a comment asking the claimant whether they still want it, with a 3-day reply window. `reassess` holds that PR until then
- Ping only the numbers in `offers_new`. After pinging, record them so later sweeps stay quiet:

  ```bash
  "$SCRIPT" --mark-offers owner/repo 12,40
  ```

  The memo records each issue with its current claimant. When that claim lapses and the next person in line moves up, the issue shows in `offers_new` again. Ping for the new claimant

- A maintainer reply moves a claim to `replied`, and 7 days after the reply to `lapsed`. Neither is listed in `offers`. One maintainer reply counts for every claim in the queue made before it, so the whole queue can lapse at once. Once the first claim lapses, the next one in line becomes `offer`
- A feature claim, offer or request, that adds a command, flag, config key or exported API needs the operator's scope decision before any go-ahead. Say so in the ping

Correct, for a request:

```
:robot: Thanks for offering. It's yours, go ahead and open a PR that links this issue.
```

Wrong, a go-ahead on a new flag before the operator decided scope:

```
:robot: Go ahead and add the --force flag.
```

### 7. Act

Close a duplicate with the older issue's number or URL:

```bash
gh issue close NEW -R owner/repo --duplicate-of KEPT --comment ":robot: ..."
```

Use `--duplicate-of https://github.com/owner/sibling/issues/N` for a cross-repo duplicate, but only after the operator says yes.

Write every comment in the `humanize-comments` voice, starting with `:robot:`. Name the kept issue and invite the author to add anything it is missing there.

Correct:

```
:robot: Closing this as a duplicate of #357, which asks for the same decision and already has the discussion. If this issue covers something #357 doesn't, please add it there.
```

Wrong:

```
Duplicate.
```

Ask a PR author to retarget with one PR comment:

```
:robot: #612 was closed as a duplicate of #598. Could you change "Fixes #612" in the description to "Fixes #598" so this PR closes the issue we kept?
```

### 8. Record the sweep

After acting, record the run's `now` so the next sweep compares only issues created after it:

```bash
"$SCRIPT" --mark-swept owner/repo <now from the run's output>
```

Always pass the run's `now`, never the current time. An issue opened while you were acting would otherwise never be compared.

Record the sweep even when an ask-first case is pending. The ping carries that case forward.

### Ask first

Batch all of these from one sweep into a single message to the operator, one line each with the proposed answer:

- The newer issue was written by a maintainer (`maintainer: true`)
- The overlap is partial
- The older issue lives in a sibling repo (from `related`)
- Swapping which issue to keep
- A duplicate's PR that fails a gate, or a PR on each issue
- A recent claim on the kept issue that conflicts with another author's PR
- Each issue in `offers_new`, with its claimant, `kind`, anyone `queued`, and the proposed comment

Everything else is not a ping. Report closes and retarget requests in one short log line.

### Rules

- Never close an issue that is not a duplicate. Closing for scope, staleness or quality is the operator's call.
- Never close a PR. Retargeting asks the author to edit their own description.
- Never edit the memo by hand. Use `--mark-swept`.
- Never compare against closed issues. Only open issues are candidates.
- `reassess dedupe` delegates to this skill after its own step 5, and folds the ask-first cases into its single ping. Run on its own, this skill pings by itself.
