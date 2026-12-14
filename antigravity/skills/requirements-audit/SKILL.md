---
name: requirements-audit
description: Verify that work the backlog calls done satisfies the criteria it was closed against. Pass R1 extracts every acceptance criterion from issues closed as completed in scope, and every Shipped row in docs/feature-matrix.md, then checks each against code and tests. Writes a dated report under docs/reviews/, comments on closed issues with unmet criteria, and creates follow-up issues behind one confirmation gate. Never reopens an issue. Never for exploratory use; it creates issues in bulk.
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, and `repo_root`.

Verify that shipped work satisfies the acceptance criteria it was closed against.

## Model & Effort Routing (Role-Based Gemini 4 & `--claude`)

- **Architectural Synthesis & Gate — Orchestrator (this session)**: **Gemini 4 Neon (Medium / High)** (`gemini-4-neon-medium` / `gemini-4-neon-high` default), or **Claude Opus 5.5** (`claude-opus-5-5-medium` / `claude-opus-5-5-high` when `--claude` is passed).
- **Fast Scan — Pass subagent (R1)**: **Gemini 4 Hydrogen Medium** (`gemini-4-hydrogen-medium` default) — switch session to `gemini-4-hydrogen-medium` via `swarm{action: "model", model: "gemini-4-hydrogen-medium"}` and dispatch R1 with `Model: "inherit"`, then restore `gemini-4-neon-medium` for Step 3+; when `--claude` is passed, switch session to `claude-sonnet-5-5-medium` via `swarm{action: "model"}` and dispatch `TypeName: "self"`, `Model: "inherit"`, then switch back to `claude-opus-5-5-medium` for Step 3+.

## Operating context & gates

- **Read `~/.gemini/config/plugins/workflow-suite/skills/audit/references/review-method.md` and
  `~/.gemini/config/plugins/workflow-suite/skills/audit/references/requirements.md` first.** Also read
  `~/.gemini/config/plugins/workflow-suite/skills/feature-closure/references/gap-detection.md`, which owns the denominator rule.
  The method files hold the passes, the finding ID, severity, sorting, and the report format. This
  command is their procedure and does not restate them.
- **Everything before Step 6 is read-only.** Nothing is written to the repo or the backlog until
  the gate clears.
- **`dry-run` stops after Step 5.** It prints the proposal and exits.
- **This command never branches, commits, opens a PR, or merges.**

## Step 0: Detect repository and stack

Follow `/closure-audit` Step 0: resolve `{owner}`, `{repo}` and `{repo_root}` via `scripts/branches.sh`, detect the stack from its manifests, and read `AGENTS.md` / `CLAUDE.md`. If you cannot identify the stack, **say so and stop.** Do not scan with guessed patterns.

Set `{run}` to `date '+%Y%m%d-%H%M%S'` and `{run_dir}` to `{repo_root}/.agents/audit/{run}`.
Check `git -C {repo_root} check-ignore -q .agents/audit`. When the path is not ignored, carry a `⚠` line to the gate. Never edit `.gitignore` yourself.

## Step 1: Parse scope

Strip these tokens from anywhere in the arguments, in any order. The remainder is an issue selector.

- `since=<N>d` or `since=<YYYY-MM-DD>`: the closed-date window. The default is `since=90d`.
- `milestone="<title>"`, `label=<a,b>`, `-label=<c>`: identical grammar to `/backlog` Step 2.
- `--claude` (or `claude`): use Claude Sonnet 5.5 (Fast Scan) & Claude Opus 5.5 (Orchestrator/Synthesis).
- `dry-run`: stop after Step 5.
- Remainder: `#N`, `#A-B` inclusive, or `#1,#3,5`, per `/work` §0a. An explicit selector replaces the `since=` window.

**Anything else is a hard usage error.** A fuzzy match produces a scope nobody chose, and this command writes to the backlog.

## Step 2: Run the pass

Switch the session to `gemini-4-hydrogen-medium` (`claude-sonnet-5-5-medium` under `--claude`) via `swarm{action: "model"}` and run R1 in **one subagent** (`invoke_subagent` tool) with `Model: "inherit"` (Gemini 4 Hydrogen Medium; restore `gemini-4-neon-medium` / `claude-opus-5-5-medium` for Step 3+). Give it the stack, the scope, the R1 section of `requirements.md`, the path to `review-method.md`, the repo map path (`$(~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh path)`), and the absolute path of its output file, `{run_dir}/requirements-R1.jsonl`.

The fetch and its truncation check live in `requirements.md`. **A result exactly equal to `--limit` is truncation**, and the pass re-fetches before it counts anything. The filter to `COMPLETED` and to the date window runs after the fetch.

The pass returns **a path, a denominator, a count, and one line.** Never findings as text. Once R1 returns its completion `<SYSTEM_MESSAGE>`, terminate it via `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` before proceeding to Step 3.

**A pass that cannot see its target reports BLIND, never clean.** Resolve a zero to `n/a`, `BLIND` or `clean` per `gap-detection.md` before it reaches the gate. Zero criteria over a nonzero issue count is BLIND until three bodies checked by hand prove the issues are thin.

## Step 3: Verify and sort

Read the JSONL rows. Drop REFUTED rows. Assign severity per `review-method.md` Rule 3 and `proposed` per Rule 4. Compute every finding ID per Rule 2.

## Step 4: Reconcile against the backlog

Follow `review-method.md` Rule 5: one full fetch, the truncation check, and a match on finding ID. Fetch the labels and mark `review:requirements` as proposed when it is absent.

## Step 5: Build the proposal

Assemble without writing anything to the repo or backlog: the report `docs/reviews/{YYYY-MM-DD}-requirements.md`, the issues to create, the comments to post, and the labels to create. If `dry-run`, write the reviewable artifact (`<artifact_dir>/requirements-audit-report.md` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: false, Summary: "..." }`), point the user to it, and stop.

## Step 6: The gate (Artifact Review Flow)

Write the **complete** requirements audit report and proposed actions to `<artifact_dir>/requirements-audit-report.md` (in the conversation's Artifact Directory Path, keeping the repo and backlog read-only) via `write_file` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: true, Summary: "..." }` per `review-method.md`. **Do NOT call `ask_question` here** — end the turn with a brief pointer to the artifact and highlight only key decisions/blockers so the user can inspect every finding before approving. This is the only gate.

Include this overview at the top of the artifact, followed by the full ranked findings, decisions needed, and UNAUDITED details:

```
/requirements-audit ({owner}/{repo})  scope: since=90d  —  {date}

stack: Django / pytest
coverage:  R1 57 criteria / 19 issues / 6      4 issues no-criteria (thin, not findings)
              matrix: 12 Shipped rows / 1

report     docs/reviews/2026-09-22-requirements.md   7 findings

new labels (1)    review:requirements   — decline and these issues land unlabelled

comment (2)   #31 #38     closed as completed, criterion unmet → evidence + new issue number
create (2)
  REQ-2d7c11f0  CSV export omits archived rows (#31 criterion 3)     high    CONFIRMED
  REQ-e40b9a6c  Password reset link expiry untested (#38)            medium  PLAUSIBLE

⚠ #31 and #38 stay closed. Reopen them yourself if you agree
```

Every number carries its denominator. A BLIND pass appears as `⚠ … UNAUDITED`, never by omission. `n/a` and UNAUDITED are different words and are never swapped.

## Step 7: Write

Only after the gate, in the order `review-method.md` gives under "The gate and the write". An issue exists only when `gh issue view {n}` returns it. After a partial write, record what landed and stop. **Do not retry the whole batch.**

## Step 8: Summary

Build every row from `gh` and the filesystem:

```bash
# Filter locally: GitHub search tokenizes on the hyphen and would match unrelated titles.
gh issue list --repo {owner}/{repo} --state open --limit 1000 --json number,title \
  --jq '.[] | select(.title | startswith("REQ-")) | "#\(.number) \(.title)"'
git -C {repo_root} status --porcelain -- docs/
```

Read the exit status: `0` means the output is the answer, and anything else means the state is **unverified**, never `none`. Do not append `|| true`.

## Important Notes

- **Read-only until Step 6.** Everything before the gate can be re-run freely.
- **Idempotent by finding ID.** A second run on an unchanged repo must propose **zero creates**.
- **Never closes or reopens an issue.** A closed issue with an unmet criterion gets a comment and a new issue.
- **Never creates a label outside the gate.**
- **Never branches, commits, or merges.**
