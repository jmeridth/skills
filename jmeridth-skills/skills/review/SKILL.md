---
name: review
description: Review a PR (by link or from current context) or the current feature branch using a multi-model, verification-first workflow.
argument-hint: [pr-url | pr-number | branch]
---

## Code Review Workflow

When asked to review a PR (by link or from current context) or the current feature branch, follow this workflow automatically:

### Run each review in an orchestrator subagent

Delegate every review to its own orchestrator subagent so the main context stays small and I can ask for more reviews in the same session. The main context never reads the diff, existing threads, or source files for a review it delegated.

- **One orchestrator per PR or branch.** Spawn it with the Agent tool (`general-purpose`, `model: opus`). When I ask for several reviews, spawn the orchestrators in a single message so they run concurrently.
- **Brief it as a peer.** Pass the PR URL or branch, this skill's file path, and an instruction to run every section below except "Tone and voice", "AI attribution", "Writing style", "Drafting comments", and "Line-level targeting". Those stay in the main context.
- **The orchestrator runs the workflow end to end:** sync to the head SHA, read existing threads, answer "should we do this?", size the diff, pick the tier, spawn one reviewer subagent per model in that tier (in parallel), verify and deduplicate their findings, and return the report.
- **The orchestrator cannot ask me questions.** At each gate below, it stops and returns `status: needs-decision` with its proposed answer. The main context relays the question, then continues the same orchestrator with `SendMessage`.
  - "Should we do this?" answered "no" or "unclear".
  - Another maintainer is waiting on the author (see "Wait on the author when another maintainer is engaged").
- **Return a structured report, not prose.** Fields: `status` (`done` or `needs-decision`), head SHA, tier and exact model IDs that ran, the "should we do this?" answer, other reviewers and their mode (complement, defer, coordinate), and findings. Each finding carries file, new-side line derived from the diff, severity, `Verified` or `Observation`, claim, and evidence. Couldn't-confirm items go in their own list. Re-check PR state, head SHA, and reviews right before returning, and put any change (merged, closed, new head, new approval) at the top of the report.
- **Fallback.** If the orchestrator has no Agent tool and cannot spawn reviewers, it says so in the report and runs the passes itself in sequence. Tell me the review had less model diversity than the tier calls for.
- **Main context keeps the rest.** It humanizes comments and posts them. Subagents never draft in my voice, post, approve, or resolve threads.

### Pull latest first (mandatory)

Before assessing anything or launching agents, sync to the PR's current state. A stale checkout produces findings against code the author has already changed, wasting a full multi-model pass and risking re-opening things that are already fixed.

- Check the PR's state first (`gh pr view <pr> --json state,reviewDecision,autoMergeRequest`). If it is merged or closed, stop and report that instead of reviewing. If it already has an approval or automerge enabled, say so before launching agents, since it may merge before the review finishes.
- Fetch the PR's current head SHA (`gh pr view <pr> --json headRefOid`) and review against that exact SHA — never whatever a local branch or existing worktree happens to point at.
- If you build a worktree, create it at that head SHA. If a worktree already exists, update it to the current head before reading any code, and re-confirm the head has not moved since.
- Read existing review threads and review submission bodies first (`gh api repos/{owner}/{repo}/pulls/{n}/comments`, `.../pulls/{n}/reviews`, and the GraphQL review threads). Note which findings are already raised, or already fixed in a newer commit, and do not re-report them.
- For any cross-repo dependency, fetch it at its own current ref too, never trust a stale local copy.

### First question: should we do this?

Before assessing the diff or launching any review agents, answer "should we do this?" - is the change itself worth making, regardless of how well it is implemented?

- Read the PR description, linked issues, and enough context to understand the intent
- Consider: does this solve a real problem? Is this the right layer/repo for it? Does it duplicate existing functionality? Does it conflict with the project's direction or an existing approach?
- State your answer explicitly in the review output before any findings
- If the answer is "no" or "unclear", stop and raise that with me before doing the line-by-line review - a well-implemented change we should not make is still a change we should not make
- **Never answer "yes" on your own for new scope.** A PR that adds a user-facing command, flag, public package, or exported API, and whose linked issue has no maintainer agreement, is "unclear" by definition. Stop before launching reviewers, return `needs-decision`, and propose an answer with reasons. Fixes, tests, docs, dependency bumps, and changes a maintainer already asked for may be answered "yes" without asking.
- Why: a reviewer once answered "yes" to a new command on its own. A full security-tier review ran and the PR merged before the maintainer weighed in on scope.

### Wait on the author when another maintainer is engaged

Before launching any reviewer models on someone else's PR, check whether another maintainer is already waiting on the author. Another maintainer is a non-bot human with `MEMBER`, `OWNER`, or `COLLABORATOR` association who is neither me nor the author. Their comments, reviews, and inline comments count. Approvals and resolved threads do not, since nobody is waiting on the author.

- If another maintainer has engaged, and their last engagement or the author's last activity (comment, review reply, or commit) is less than 3 days old, stop. The orchestrator returns `status: needs-decision` proposing to wait, and names the maintainer and the timestamps
- Skip this gate when I explicitly asked for this PR's review: the PR requests my review and a maintainer @-mentioned me, or I gave a direct instruction to review it anyway
- The 3-day rule matches `reassess`, whose script flags such rows with `maintainer_wait`
- Why: a full two-model review once ran on a PR where a maintainer's request to the author was still unanswered. Every finding was moot once the author responded

**Audit:** Before launching reviewer models, list other maintainers who engaged, their last engagement, and the author's last activity. If any falls within 3 days and no explicit request is cited, stop and return `needs-decision`.

### Delta-only re-review

When I or another reviewer already reviewed an earlier head, review only what changed since: the author's own commits after that head, plus the conflict resolutions in any merge of main (`git show --remerge-diff <merge>`). Never diff across a merge of main with the compare view; it pulls in every main commit. Earlier findings that the new commits fixed are not re-reported; ones they left open are referenced, not restated. Size the tier below on the delta, not the whole PR.

### Multi-model review

Scale the number of review agents to the risk of the change. One strong reviewer finds nearly every correctness bug a panel finds; a second model earns its time on security, where an independent read matters.

**First, assess the diff.** Count the changed lines (additions + deletions, **excluding** generated code, vendored deps, and lockfiles such as `go.sum`/`package-lock.json`), and identify what the change touches. Then pick the tier below and **state which tier and models you are using and why**.

| Tier | When | Agents (models) |
|------|------|-----------------|
| **Light** | Docs, comments, or config only | 1 agent: **Sonnet** |
| **Standard** | Any code change without a security-sensitive path, any size | 1 agent: **Opus** |
| **Security** | Any security-sensitive path, any size | 2 agents: **Opus + Fable** |

- **Security-sensitive paths** decide the tier, not line count: auth, crypto/signing, token or secret handling, HTTP handlers, `exec`, SQL, access control, workflow permissions, dependency and lockfile changes, and release or publishing pipelines. When unsure, treat it as security-sensitive.
- **Opus is the default reviewer.** Sonnet takes docs-only changes, and Fable runs only in the Security tier, as the independent second read.
- **Proceed with the tier you pick.** Never stop to confirm the tier, whatever the PR size. State the changed-line count, tier, and models in the report.
- **Select models by family alias, not version.** Pass `opus`, `sonnet`, `haiku`, or `fable` as the agent's `model`. Each alias resolves to the latest model in that family (`opus` is Opus 5.5 or later), so new releases apply without editing this skill.
- In the Security tier, the orchestrator launches both reviewer subagents in parallel. Instruct each agent to state its exact model ID at the top of its output. **Always display the exact model IDs that ran**, not just the family names.
- Synthesize findings across models: surface only issues that both flag or that you independently verify. Present a unified, deduplicated report organized by severity.

### What earns a finding

Report a finding when the author needs to know something the diff doesn't tell them.

**Severity floor.** Report critical, high, and medium findings, and security findings at every severity. Drop low findings and nits, and do not spend tool calls verifying them. When I ask for nits (for example `/review <pr> --nits`), include lows as a collapsed "Optional" list in the summary, never as line comments.

Ask three questions of every candidate that clears the floor before it goes in the report:

1. **Is it true?** Verify it by reading the source, checking call sites, tracing data flow, or running a test. When it involves runtime behavior, write or run a test rather than speculating.
2. **Has anyone already said it?** Check existing threads, review bodies, other reviewers, and review bots (CodeRabbit, Copilot, and the like). If so, drop it or reference theirs. A bot's approval or silence is never evidence that the code is correct.
3. **Would the author ship something wrong without it?** If not, drop it.

Label each reported finding **Verified** (confirmed by code or test) or **Observation** (plausible, but depends on context outside the diff). Anything you could not confirm is not a finding. List it under "Couldn't confirm" in the summary with your reasoning.

### Convention rulings need merged precedent

Never rule on a repository convention (version bump size, changelog kind, value style, file placement) from general principles or documented policy alone. Sample 3-5 recently merged PRs of the same change class first and follow demonstrated practice. When documented convention and merged practice conflict, surface the conflict as a question to the maintainers instead of ruling.

Correct:

```
gh pr list --state merged --search "new value" -L 5   # then read how they bumped
"The last four merged PRs adding values shipped as patches, so patch here too."
```

Wrong:

```
"A new value is a feature, so semver says minor."   # instinct, no precedent check
```

**Audit:** Any review comment that dictates a bump size, changelog kind, or structural convention must cite at least one merged PR as precedent. Flag rulings that cite only CONTRIBUTING or semver reasoning.

### Version-target coordination

Before requesting a version change on a chart or package, list every open PR against the same chart, assign explicit non-colliding targets in queue order (first to claim a number keeps it), and state the assignment in each PR. Re-verify the mainline's current version at posting time; never reuse a version read earlier in the session.

Correct:

```
"Main is at 2.0.7 as of this comment. #4061 takes 2.0.8 (claimed first), this PR takes 2.0.9."
```

Wrong:

```
"Bump to 2.1.0."   # two other open PRs already target 2.1.0; churn for all three authors
```

**Audit:** When a review asks for a re-bump, check it names the current mainline version and accounts for sibling open PRs on the same chart.

### Route around other reviewers

If another maintainer has an unresolved thread or a standing changes-requested review on the PR, decide the relationship before writing anything, and say which mode applies:

- **Complement**: cover only what their threads do not; reference theirs instead of restating.
- **Defer**: they are actively driving (recent replies, iterating with the author); stay out unless asked.
- **Coordinate**: your position conflicts with theirs; raise it with the maintainer directly, never as competing review verdicts on the PR.

Never duplicate a concern another reviewer already raised, and never post a verdict that contradicts another maintainer's standing review without talking to them first.

**Audit:** Before posting, list reviewers with unresolved threads or standing reviews. If the list is non-empty and the draft does not reference them, stop and re-check for overlap.

### What to focus on

- **Correctness over style** - report bugs, logic errors, security issues, race conditions, type mismatches, and missing edge cases. Do not flag style, formatting, naming conventions, or subjective preferences.
- **Backward compatibility** - every review states whether the change is backward compatible for its users: exported API (removed or changed signatures, types, fields), CLI flags and output, config keys and values, file formats, and exit codes. A config, command, or caller that worked before and fails or behaves differently after is a break. Report a break at medium, labeled as a major version bump, unless the PR already declares it (`!` in the title or a `BREAKING CHANGE` footer). When the break fixes a silent wrong result (for example a run that passed with zero checks), say so, and check how merged PRs of the same class were versioned before ruling (see "Convention rulings need merged precedent").
- **Parity with the path it overlaps** - when the change adds a command, flag, mode, endpoint, or output that overlaps an existing one (same inputs, same gate, same exit codes), name the existing one and compare the two: default values, exit codes, which results count as failing, and error handling. Report a difference at medium unless the PR or its linked issue says it is intended, and suggest a test that ties the new path to the old one's source of truth so the two cannot drift. If you cannot name an overlapping path, this check does not apply.
  - Correct: "`report` defaults to failing only on `error`, but `run` also fails on `warning` for the same results. A CI job gating on `report` passes a run that `run` failed. Default to the same set, and add a test that compares `report`'s exit code with the function `run` uses."
  - Wrong: reviewing `report`'s exit codes only against its own help text, which both describe the new default and miss that `run` disagrees.
  - Why: a new results command shipped with a softer default gate than the run command it summarized. Reviews checked the exit codes the PR described and never compared them with the existing command, and a contributor found the gap after merge.
- **No hacks** - the code must stay clean, understandable, and in line with good practice. Report, at medium severity, workarounds that lean on undocumented or internal behavior (for example `unsafe` reads of runtime layouts, reflection on private fields, string-matching error messages), copies of logic or schemas that another layer owns, special cases bolted on instead of fixing the cause, and code a reader cannot follow without the PR description. Name the cleaner approach when one exists. This is a maintainability finding, not a style nit.
- **Check whether the author has addressed existing review feedback** - read through all review threads and comments before reporting. Note unresolved threads.
- **Check for unintended behavioral changes** - compare new code against the existing patterns in the same file or module
- **Check template checklists with both marker styles** - PR checklist boxes appear as `- [x]` or `* [x]`; any scan matching only one style produces false "checklist missing" findings.
- **Check docstring/comment accuracy** - verify that docstrings, comments, and commit messages describe what the code actually does. Comment findings fall into two classes:
  - **Wrong, stale, or misleading** is a correctness defect. Give it a real severity. People and agents trust comments over code, so a false one is how the next bug gets past review.
  - **Redundant, padded, or restating the code** is style, below the severity floor. Raise it only when I ask for nits, and then once, never per occurrence.
  - A comment that predates the change is out of scope unless this diff made it false.

### Tone and voice

- For **first-time contributors**, lead with what was done well, be warm and specific about how to fix issues, and provide step-by-step guidance rather than terse criticism
- For established contributors or teammates, be concise and direct
- **Ask directly.** As a maintainer or approver reviewing a contributor's PR, I hold the decision, so each ask is a direct request ("Fail fast here: ..."), not a question ("would failing fast be better?"). Ask a question only for a fact I can't get from the code, the PR, or the linked issue, when the answer changes the request. Tone (warmth, "please", a short reason) is separate from directness, and the first-time-contributor rule above still applies.
- **Tone down superlatives**: "a good move" over "the right move".
- **Be precise with references**: make it obvious what "this" refers to, e.g. "this suggestion above" not just "this".

### AI attribution

- **Every summary and every PR comment** produced by this skill must start with `:robot:` on the first line so the PR author knows it is an AI-generated review.
- **The overall review summary or verdict comment** (for example the body posted with an approval, or a top-level recap of the whole review) uses `:robot: (summary)`. It is a summary, not a finding, so it carries no severity tag. Individual findings still carry their own severities in their own line comments.
- **Every line-level finding comment** adds, immediately after the `:robot:` emoji, a parenthetical severity tag, with `non-blocking` only when it applies: `:robot: (critical)`, `:robot: (high)`, `:robot: (medium)`, `:robot: (low, non-blocking)`. Severity reflects correctness impact (critical/high/medium/low). **`critical`, `high`, and `medium` are always merge blockers and never get `non-blocking`.** Only `low` (or an other/informational tag) may be marked `non-blocking`, for reporting-fidelity gaps, style-adjacent notes, or anything that need not gate the merge.

### Writing style

Apply these to every summary and every comment. This is load-bearing: a review that ignores it reads as bot noise regardless of how good the findings are.

- **Run the `humanize-comments` skill on every drafted comment body.** Its three passes (shorten, make it sound human, match the ask to who decides) are the prose rules for this skill. They are not restated here; load that skill and apply it.
- **The `:robot:` attribution prefix is exempt from humanize.** It is a disclosure marker, not prose. Apply humanize to everything after it. Severity lives in the prefix tag only; never repeat severity language ("must fix", "blocker", "nit") in the body.
- **Structure every comment body as claim, then evidence, then ask.** The claim states what goes wrong and its impact. The evidence is the mechanism, not the verification story (no "I traced X" or "I ran Y"; state the conclusion). The ask states the change I want, as a direct request, or a suggestion block when the fix is mechanical. Reserve question-form asks for PRs where the author holds the decision (see humanize-comments Pass 3).
- **Keep the top-level summary short.** Lead with the verdict and any blockers. Positives are optional for established contributors; when included, cap them at 2-3 bullet points, never paragraphs.
- For more prose guidance, see [Refactoring English](https://refactoringenglish.com/contents/) - especially "Get to the Point", "Respect the Reader's Mental Bandwidth", "Verbs Drive the Sentence", "Passive Voice Considered Harmful", "Delete Aggressively", and "Eliminate Ambiguity".

### Drafting comments

- If findings warrant PR comments, draft them in my voice, apply the Writing style rules above and the attribution prefix, then **post them without asking**. Post each PR's comments as one `COMMENT` review with a short `:robot: (summary)` body. Afterwards, list what was posted with links to each review.
- Ask before posting only when a comment would contradict another maintainer's standing review, or when the "should we do this?" answer is no or unclear.
- When specific code changes are needed, use GitHub suggestion blocks
- When a suggestion adds or edits a code comment, write it for a reader who never saw the diff. No "now", "instead of", "for now", or "new". Phrase hazards counterfactually ("a mutex here would reintroduce the race", not "reintroduces").
- **Always confirm before approving PRs** unless explicitly told to approve. Asking to see the approval message is not the same as giving the go-ahead.
- **Only request changes for security issues.** Post every other review with the `COMMENT` event, even when it has blocking findings. A change request makes me the blocker. A comment lets the author push updates and lets other maintainers approve and merge.

### Line-level targeting (mandatory)

- **Every PR comment MUST target a specific line in the diff.** Do not post top-level PR comments for code findings.
- **Re-check state immediately before posting.** Run `gh pr view <pr> --json state,headRefOid` as its own command, never chained with the post. If the state is anything but `OPEN`, or the head moved since the drafts, do not post. Show the result and ask.
- Before posting, parse the diff to get the exact file path and line number for each finding. Use `gh api` or `gh pr diff` to get the current diff and extract line numbers.
- Use the GitHub pull request review comments API (`POST /repos/{owner}/{repo}/pulls/{pull_number}/comments`) with these required fields:
  - `path` - relative file path (e.g. `src/handler.go`)
  - `line` - the line number in the diff's new file side
  - `side` - use `RIGHT` for lines in the new version of the file
  - `body` - the comment text (starting with `:robot:`)
  - `commit_id` - the HEAD commit SHA of the PR
- For multi-line comments, also include `start_line` and `start_side` to highlight a range
- When suggesting a concrete fix, use a GitHub suggestion block in the body:

  ````
  :robot: This could be simplified.
  ```suggestion
  replacementCodeHere()
  ```
  ````

- **Never guess line numbers.** Always derive them from the actual diff output. If you cannot determine the exact line, do not post the comment -- surface it in the summary instead.
