# Reviewing an implementation for correctness

Load this before running any of the four review lenses: `/design-audit`, `/api-audit`,
`/requirements-audit`, `/ux-audit`, or `/audit`, which runs them together. Each lens also has its
own method file beside this one: `design.md`, `api.md`, `requirements.md`, `ux.md`.

## What this is

`/closure-audit` asks whether finished work is reachable. These lenses ask whether it is correct.
A lens finding is a defect in something that shipped, measured against a design document, an
architectural rule, an acceptance criterion, an API convention, or a usability standard.

## What this file inherits

`feature-closure/references/gap-detection.md` owns five rules, and every lens applies them
unchanged. This file does not restate them.

- A pass that cannot see its target reports BLIND, never clean.
- The denominator is stated before the count.
- A zero denominator has three meanings: `n/a`, `BLIND` and `clean`. A second independent signal
  tells them apart.
- A positive control runs before any zero count is reported.
- Every finding is verified as CONFIRMED, PLAUSIBLE or REFUTED. REFUTED is dropped, and PLAUSIBLE
  is the default when evidence is absent.

Every pass subagent is dispatched on **Gemini 4 Hydrogen (Medium)** (`Model: "inherit"`, or `claude-sonnet-5-5-medium` under `--claude`) and follows two reading rules:

- The repo map is read first. Run `~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh path`, read that file if it exists, then
  run `~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh stale-paths`. The output `FULL` means no valid cache, so read every
  relevant area. Otherwise re-read only the listed paths and trust the cached entries for the rest.
  The orchestrator passes the map path in each pass prompt.
- Use the language server before grep. Identify the stack from the files the pass reads. Use whichever
  installed LSP server covers that language for definitions, references, and symbol search. Fall back
  to grep and glob for a language no installed server covers. Read the header of the repo map for
  servers that answered earlier, and skip detection for those.

## Rule 1: the finding row

Each pass subagent writes one JSON object per line to
`{repo_root}/.agents/audit/{run}/{lens}-{pass}.jsonl`. The `{run}` value is the run's start time,
`date '+%Y%m%d-%H%M%S'`. Every row carries these fields:

```
id · lens · pass · file:line · symbol · rule · severity · verdict · evidence · proposed
```

- `symbol` is the function, component, route, table or document heading the finding sits in.
- `rule` is a short stable slug from the lens method file, such as `layering-violation` or
  `missing-error-state`.
- `evidence` quotes the line or names the file that proves the finding.
- `proposed` is one of `ticket`, `decision`, or `report`, per Rule 4.

The pass returns four things to its orchestrator: a path, a denominator, a count, and one line.
It never returns findings as text. `/closure-audit` Step 3 uses the same contract, for the same
reason: the orchestrator's context pays for a verbose pass.

## Rule 2: the stable finding ID

The ID is the lens prefix plus the first eight hex digits of a SHA-1 hash:

```bash
# Line numbers are deliberately absent: an edit above the finding must not change its ID.
id_input="${rule}|${file}|${symbol}"
id="${prefix}-$(printf '%s' "$id_input" | shasum -a 1 | cut -c1-8)"
```

| Lens | Prefix |
|---|---|
| design | `DSN` |
| api | `API` |
| requirements | `REQ` |
| ux | `UX` |

**The finding ID is what makes a rerun idempotent.** Every created issue carries the ID at the
start of its title, and Rule 5 matches on it. The hash input excludes the line number, so an
unrelated edit elsewhere in the file leaves the ID unchanged. A hash that includes the line number
creates a duplicate issue on every run after any edit.

## Rule 3: severity

| Severity | Meaning |
|---|---|
| **high** | data loss, a broken security boundary, a user blocked from a task, or an unmet acceptance criterion |
| **medium** | an inconsistency a user or a caller can observe, or a WCAG (Web Content Accessibility Guidelines) 2.2 level A or AA failure |
| **low** | anything else, such as naming, style, or a pattern deviation with no observable effect |

Rank the report by severity, then by verdict (CONFIRMED before PLAUSIBLE).

## Rule 4: ticket, decision, or report (no markdown parking lots)

**The ticket test asks whether the finding is a remediation/refactor with an observable acceptance
check or requires a product/architectural decision.** A test, a reviewer, or a person using the
product must be able to see the check pass. "POST /exports returns 409 on a duplicate key" passes.

| The finding is | `proposed` | Goes to |
|---|---|---|
| high or medium, and it passes the ticket test | `ticket` | a new issue, with a done contract |
| a pattern that needs a human or architectural decision, such as a layering rule broken in 14 places | `decision` | a decision issue or the report's "Decisions needed" section |
| a document that contradicts the code, or a low/informational finding | `report` | the dated report `docs/reviews/{YYYY-MM-DD}-{lens}.md` |

A fix issue is naturally one behavior, so the vertical-slice rule in `decomposition.md` §A1 holds
without extra work. Write its body to the `decomposition.md` §A2 template.

## Rule 5: reconcile against the backlog

Fetch the backlog once per run, in full:

```bash
# `gh issue list` DEFAULTS TO --limit 30. `--state all`, because a closed issue carrying a finding
# ID is how a rerun knows the finding was already ticketed.
gh issue list --repo "$owner/$repo" --state all --limit 1000 \
  --json number,title,state,stateReason,labels
```

**A result exactly equal to `--limit` is truncation.** Raise the limit, re-fetch, and say that you
did. A failed fetch is unknown, never an empty backlog.

| Match on the finding ID | Gate shows | Action |
|---|---|---|
| an open issue | `[covered by #N]` | none |
| a closed issue | `[previously #N, closed]` | none. The finding is never recreated |
| no issue | the proposed issue | create after the gate |

A closed match that the lens still reproduces is a regression candidate. Show it at the gate with
the evidence. The lenses **never close an issue and never reopen one.** Changing an issue's
disposition is the user's call.

**Labels.** Match existing labels with `gh label list --json name -q '.[].name'`. The lens labels
are `review:design`, `review:api`, `review:requirements` and `review:ux`. A missing label is
proposed at the gate as its own vetoable block. The lenses never create a label outside the gate.

## Rule 6: the report

Each lens writes `docs/reviews/{YYYY-MM-DD}-{lens}.md` after the gate. The report has four
sections, in this order:

1. **Scope.** The date, the repository, the scope tokens, and the coverage line for every pass,
   with its denominator.
2. **Findings.** Ranked per Rule 3. Each entry carries its ID, `file:line`, rule, severity,
   verdict, evidence, and a disposition line: `ticketed as #N`, `covered by #N`, or `reported`.
3. **Decisions needed.** Every `decision` item, with the count of places it applies.
4. **Not audited.** Every BLIND or UNAUDITED pass, with the probe that failed.

The disposition sits on each finding, at the point of reading. A status table elsewhere in the
file is the failure `gap-detection.md` describes for `COMMAND-AUDIT.md`.

**A dated report is append-only.** A later run writes a new file on its own date. It never edits an
earlier report. When two runs share a date, the second file takes a `-2` suffix.

## The gate and the write

Every lens uses Antigravity's **built-in artifact review flow** as its single confirmation gate (never `ask_question`, which prompts accept/reject before the user can read the full report):

1. **Write the reviewable artifact:** Call `write_file` at `<artifact_dir>/{lens}-audit-report.md` (or `<artifact_dir>/audit-report.md` for `/audit`) inside the conversation's Artifact Directory Path (`<appDataDir>/brain/<conversation-id>/`) with:
   - `Overwrite: true`
   - `ArtifactMetadata: { UserFacing: true, RequestFeedback: true, Summary: "<scope, denominators, finding/issue counts, and UNAUDITED warnings>" }` (`RequestFeedback: false` on `dry-run`, then stop).
2. **Artifact contents:** Include the gate overview block (scope, stack, denominators, proposed `docs/` files, vetoable new labels, upgrades/comments/creates/dedupes, and `⚠` warnings) **plus** the complete ranked Findings (`file:line`, rule, severity, verdict, evidence, proposed disposition), Decisions needed, and Not audited sections so the user can inspect every item before approving.
3. **Pause for review:** End the turn with **zero further tool calls** (do **not** call `ask_question`). Point the user to the artifact with a clickable link and highlight only key decisions/blockers; wait for approval, edits, or per-item vetoes via the artifact review flow. Because the artifact lives outside the repository, the repo and GitHub backlog remain strictly read-only until approval.

Only after approval, execute Step 7 in this order:

1. the report files (`docs/reviews/{YYYY-MM-DD}-{lens}.md`)
2. paired OpenSpec deltas (`openspec/changes/<change-id>/` with `proposal.md`, delta `specs/`, `design.md`, `tasks.md`) for each new Story / standalone issue **whenever `openspec/` exists in the repo or workspace root**
3. labels the user confirmed
4. comments on existing issues
5. Create new issues as **Stories** (`story` label, linking the paired `openspec/changes/<change-id>/` delta when `openspec/` exists and the review report rather than copying full specs or reports) and link multi-unit work as **native GitHub sub-issues** via `gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues --method POST -F sub_issue_id="$SUB_ID"`, after validating proposed Stories + sub-issues with a Planning Validator subagent (`PASS`).

An issue exists only when `gh issue view {n}` returns it. After a partial write, record what
landed and stop. Never retry the whole batch.
