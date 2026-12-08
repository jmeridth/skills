---
name: pr
description: Create a good pull request. Gathers branch context, drafts a short human-readable description with the right issue reference, copyedits it, then opens the PR as a draft with the right assignee and any configured labels. Use when asked to open a PR, draft a PR description, or write up a branch for review.
---

## Creating a pull request

### Process rules

- **Never credit AI as an author or co-author.** No `Co-Authored-By` trailers for Claude in commits, no AI attribution in the PR title or the What/Why. The only place AI involvement appears is the `## AI role` section, where it is disclosed plainly.
- Ensure the pull request title follows the [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/#summary) specification.
- **Always create PRs as draft** unless I explicitly say otherwise
- **Always assign me (`jmeridth`) as the assignee** when opening PRs - this helps me track work in progress and follow up
- Always check a PR's status (open/merged/closed) before pushing commits to it
- **Always use the repo's PR template**: Before opening a PR, check for a pull request template (e.g., `.github/pull_request_template.md` or `.github/PULL_REQUEST_TEMPLATE.md`) in the target repository and use it as the structure for the PR description. Do not write a PR body from scratch when a template exists.
- **Labels from config**: If `~/.config/jmeridth-skills/config.yaml` exists and has a `pr-labels` list, add each listed label that exists on the target repository at creation time (`--label <name>`).
  - Read the list with `yq -r '."pr-labels"[]?' ~/.config/jmeridth-skills/config.yaml`.
  - Read the repository's labels with `gh label list --repo <owner>/<repo> --limit 1000 --json name -q '.[].name'`, and match names exactly.
  - Skip a listed label the repository doesn't have, and say which ones you skipped. Never create a label.
  - No file, no `pr-labels` key, or an empty list means no labels.
  - If the file isn't valid YAML or `pr-labels` isn't a list of strings, say so and open the PR without labels.
- **Public vs private repo**: Before writing the PR description, check whether the target repository is public or private (`gh repo view <owner>/<repo> --json visibility -q .visibility`). If the repo is **public**, keep the PR description generic and do not include any proprietary or internal information. Specifically:
  - Do not link to internal trackers (Linear, internal Jira, internal Confluence)
  - Do not reference internal project names, environments, customer names, infra hostnames, internal IPs, internal SA emails, or internal repo names
  - Do not reference companion PRs in private repositories
  - Phrase the "Why" in generic terms (e.g., "reach addresses on a private network" instead of "reach the PSC endpoint at 10.10.0.108")
  - Avoid mentioning specific GCP/AWS/Azure resources, project IDs, or internal team names
  - If the change was driven by an internal incident or initiative, describe the technical problem without naming it
  - Generic open-source framing is fine; the technical content of the change should still be accurate and complete
  - If unsure whether something is sensitive, omit it or ask before posting

### 1. Gather context

```bash
git log main..HEAD --oneline
git diff main...HEAD --stat
```

Read the changed files to understand the full scope of the changes. Do not describe the PR from commit messages alone.

### 2. Identify the issue

Check the branch name and commit messages for a GitHub issue number (`#123`) or a Linear key (e.g., `ENG-123`, `PROJ-45`). If found, fetch the issue (`gh issue view <n>` or the Linear MCP tool) to confirm the title and scope.

If nothing is found, ask which issue the PR relates to, or confirm there is none.

### 3. Draft the description

**Issue references go at the very top of the body, above the `## What/Why` heading.** One reference per line.

- **Deduce the right keyword yourself** - do not ask which keyword to use. Read the issue, compare it against the PR's full diff, and decide:
  - The diff fully implements or resolves what the issue asks for -> use `Fixes` (bugs) or `Closes` (features/tasks) so the issue auto-closes on merge.
  - The diff is partial progress, or only touches the issue's topic -> use `Relates to` for GitHub issues or `Part of` for Linear issues.
- **`Relates to` / `Part of` is not the safe default** - picking it "to be safe" when the PR actually resolves the issue leaves the issue open after merge, which is worse than the reverse mistake. When the diff covers everything the issue describes, commit to `Fixes`/`Closes`.
- GitHub issues in another repository use the full form (`Fixes owner/repo#<n>`).
- Linear issues are referenced by bare key after the magic word (`Fixes ENG-123`, `Closes ENG-123`, `Part of ENG-123`). Never as a markdown link or full URL. Never in the PR title.

Then the body, using the PR contract headings:

- **## What/Why** -- Intent in 1-2 sentences. Combine the what and why into a single concise statement.
- **## Proof it works** -- Tests passed, manual verification steps, screenshots, or logs. Do not list linting results here -- linting is a given. Focus on meaningful tests: unit tests, integration tests, manual verification, etc.
- **## Risk** -- Risk tier (low/medium/high) and the reason (e.g., "high -- touches payments").
- **## AI role** -- Which parts were AI-generated and which were human-written or human-reviewed, plus the AI model and version used (e.g., "Claude Opus 4.6"). If no AI was involved, say so.
- **## Review focus** -- 1-2 specific areas where human reviewer input matters most (e.g., architecture, security, edge cases).

Rules:

- **Small PRs get a small description.** If the PR is a single small change, the whole body can be 3-4 lines total. Drop any heading that would only hold padding, except `## AI role`, which always appears.
- Keep it concise. The diff speaks for itself.
- Don't list every file changed.
- Don't repeat the commit messages.
- **No closing keywords in prose**: Never write GitHub closing keywords (`fix`/`fixes`/`fixed`, `close`/`closes`/`closed`, `resolve`/`resolves`/`resolved`, with or without a colon) directly before an issue number inside a paragraph or heading. GitHub treats `fixes #123` anywhere in the body as a close-on-merge link, so prose like "the failure this fixes: #123" will silently close #123 when the PR merges. Keep all such keywords confined to the dedicated reference lines at the top. When only mentioning an issue in prose, use a neutral phrasing such as "see #123" or "example: #123".
- PR descriptions should be kept up to date with the actual changes -- verify before finalizing.
- Don't present the draft for review. Open the PR after the copyedit pass. I review the description on GitHub.

Style:

- Write short, human-readable prose. Complete sentences a teammate can skim, not dense spec language.
- Never use em dashes. Use a period, comma, colon, or parentheses instead.
- Bullets are a handful at most. Each bullet is one plain sentence, maybe two. No sub-bullets, no bold lead-ins, no severity labels.
- Say what the reviewer needs to know and stop. Cut mechanism detail the diff already shows, validation war stories, and anything that reads like a changelog.
- Don't be prescriptive about product or process decisions (no "should", "must be a flag", "needs a release note"). State the fact and leave the call to the reader.

### 4. Copyedit the draft

Before opening the PR, apply this pass every time:

- Use active voice and positive statements.
- Prefer specific nouns and verbs over vague abstractions.
- Remove needless words, repeated context, and implementation detail the diff already shows.
- Remove AI-writing tells: puffery, promotional adjectives, empty `-ing` phrases, and stock words such as "delve," "leverage," and "robust."
- Preserve technical meaning and the exact issue reference lines.

The edited draft must be shorter or clearer than the first pass. If an edit only changes tone without improving clarity, omit it.
