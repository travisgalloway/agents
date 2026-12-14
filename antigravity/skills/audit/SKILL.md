---
name: audit
description: Run every audit lens against a repository under one confirmation gate. The lenses are closure (half-finished work and backlog grooming, as /closure-audit), design (conformance and architectural soundness), api (API surface and data model), requirements (shipped work against its acceptance criteria), and ux (static and live interface review). Shares stack detection and the capability set across lenses, runs the passes in two waves of parallel Hydrogen subagents, dedupes findings across lenses, then writes the reports, docs and issues after one gate. Never for exploratory use; it creates and edits issues in bulk.
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, `repo_root`, `current_branch`, `integration_branch`, and `release_branch`.

Run the selected audit lenses against the repository, under one gate.

## Role-Based Model Routing (`Hydrogen` Scan Waves + `Neon` Cross-Lens Synthesis, `--claude`, & Opt-In `--swarm`)

- **Cross-Lens Synthesis & Gate — Orchestrator (Step 4–8)**: **Gemini 4 Neon (Medium / High)** (`gemini-4-neon-medium` / `gemini-4-neon-high` default), or **Claude Opus 5.5 (High)** (`claude-opus-5-5-high` when `--claude` is passed). Owns architectural `decision` synthesis across lenses, the single confirmation gate, and GitHub writes. (Never switch to Gemini 4 Carbon without explicit user approval.)
- **Fast Scan Waves — Capability Derivation & All Audit Pass Workers (Waves 1 & 2 — Default Subagent Mode)**: **Gemini 4 Hydrogen (Medium)** (`gemini-4-hydrogen-medium` default, or `claude-sonnet-5-5-medium` when `--claude` is passed). Before dispatching Step 2 capability derivation and Waves 1 & 2, switch this session once via `swarm{action: "model", model: "gemini-4-hydrogen-medium"}` (or `"claude-sonnet-5-5-medium"` under `--claude`) and dispatch all parallel pass subagents with `TypeName: "self"`, `Model: "inherit"` so every pass worker inherits **Gemini 4 Hydrogen Medium**, then restore `gemini-4-neon-medium` (or `gemini-4-neon-high` / `claude-opus-5-5-high`) for Step 4–6 synthesis.
- **Opt-In Cross-Lens Swarm (`--swarm` or `swarm` flag ONLY — OFF by default)**: Native Agent Swarms consume tokens rapidly and are **never** used unless `--swarm` (or `swarm`) is explicitly passed. When explicitly passed, sharded Hydrogen pass workers (`gemini-4-hydrogen-medium` or `claude-sonnet-5-5-medium` under `--claude`) report to a **Neon** `@adjudicator` worker (`gemini-4-neon-medium` or `claude-opus-5-5-medium` under `--claude`) on a shared board per [`references/swarm-audit.md`](./references/swarm-audit.md).

## Operating context & gates

- **Read these before Step 2**, and only those for the selected lenses:
  - `~/.gemini/config/plugins/workflow-suite/skills/closure-audit/SKILL.md` and
    `~/.gemini/config/plugins/workflow-suite/skills/feature-closure/references/gap-detection.md` for the closure lens
  - `~/.gemini/config/plugins/workflow-suite/skills/audit/references/review-method.md` for any review lens
  - `~/.gemini/config/plugins/workflow-suite/skills/audit/references/{lens}.md` for each selected review lens

  This command runs their procedures. It does not restate them, and where this file is silent the lens procedure governs.
- **Everything before Step 6 is read-only.** Nothing is written to the repo or the backlog until the gate clears.
- **One user gate, at Step 6**, covering every lens. The lens commands each have their own gate. This command replaces those with one.
- **`dry-run` stops after Step 5.**
- **This command never branches, commits, opens a PR, or merges.** Hand the groomed backlog to `/backlog` afterwards.

## Step 0: Detect repository and stack

Follow `/closure-audit` Step 0: resolve repo context via `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh`, detect the stack from its manifests, and read `AGENTS.md` / `CLAUDE.md`. If you cannot identify the stack, **say so and stop.** Do not scan with guessed patterns.

Set `{run}` to `date '+%Y%m%d-%H%M%S'` and `{run_dir}` to `{repo_root}/.agents/audit/{run}`.
Check `git -C {repo_root} check-ignore -q .agents/audit`. When the path is not ignored, carry a `⚠` line to the gate. Never edit `.gitignore` yourself.

## Step 1: Parse scope

Strip these tokens from anywhere in the arguments, in any order. The remainder is an issue selector.

- `lenses=<a,b,…>`: any of `closure`, `design`, `api`, `requirements`, `ux`. The default is all five. At most one token.
- `area=<path>`, `milestone="<title>"`, `label=<a,b>`, `-label=<c>`, `include=…`: the `/closure-audit` Step 1.1 grammar. Each lens applies the tokens it understands, and the gate names any lens that ignored one.
- `since=<N>d` or `since=<YYYY-MM-DD>`: the requirements window.
- `live=off`: skip the UX live pass.
- `--claude` (or `claude`): use Claude credits across all stages (`claude-sonnet-5-5-medium` pass workers; `claude-opus-5-5-medium` adjudicator; `claude-opus-5-5-high` synthesis).
- `--swarm` (or `swarm`): opt-in flag (OFF by default) — execute Waves 1 & 2 on a native **Agent Swarm** with sharded **Hydrogen Medium** pass workers and a **Neon Medium** `@adjudicator` verifier per [`references/swarm-audit.md`](./references/swarm-audit.md).
- `dry-run`: stop after Step 5.
- Remainder: `#N`, `#A-B`, or `#1,#3,5`, per `/work` §0a.

**Anything else is a hard usage error**, and so is an unknown lens name. A fuzzy match produces a scope nobody chose, and this command writes to the backlog.

Print the selected lenses before scanning.

## Step 2: Shared setup

Run once, and hand the results to every lens:

1. **Backlog source**, per `/closure-audit` Step 1.2. A failed lookup is unknown, never empty.
2. **Capability set**, per `/closure-audit` Step 2, when `closure` or `requirements` is selected. Requirements reads the capability IDs and `docs/feature-matrix.md`.
3. **Backlog fetch**, once, with `--state all --limit 1000` and the truncation check. Every lens reconciles against this one snapshot. **A result exactly equal to `--limit` is truncation.**
4. **Labels**, once, with `gh label list --json name -q '.[].name'`.

## Step 3: Dispatch in two waves (Default Subagents; Opt-In `--swarm`)

> **Opt-In Swarm Path (`--swarm` / `swarm` explicitly passed ONLY)**: Follow [`references/swarm-audit.md`](./references/swarm-audit.md) to run Waves 1 & 2 via sharded `gemini-4-hydrogen-medium` swarm workers reporting to `@adjudicator` (`gemini-4-neon-medium`) on the shared board, then skip directly to Step 5 once `{run_dir}/reconciled.jsonl` is verified.

**Default Subagent Path (used whenever `--swarm` is omitted) — at most five parallel `invoke_subagent` calls per wave, each with `Model: "inherit"` (inheriting `gemini-4-hydrogen-medium` or `claude-sonnet-5-5-medium`)**. A deselected lens drops out of its wave, and an empty wave is skipped.

| Wave | Subagents | Why this order |
|---|---|---|
| **1** | closure passes A, B, C, D, E | requirements and design D1 read closure's results |
| **2** | design (D1 then D2), api (P1 then P2), requirements (R1), ux static (U1), ux live (U2) | one subagent per lens, except UX, whose live pass holds a browser and a server |

Each subagent gets the stack, the scope, its method section, the repo map path (`$(~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh path)`), and the absolute path of its output file under `{run_dir}`.
Every `invoke_subagent` call in both waves passes `Model: "inherit"` (while the session is set to `gemini-4-hydrogen-medium` or `claude-sonnet-5-5-medium`). Each returns **a path, a denominator, a count, and one line.** Never findings as text. A wave-2 subagent that runs two passes returns one line per pass.

When wave 1 ran, tell the design subagent that D1 skips `docs/contracts/`, because closure pass D owns that drift.

The UX live subagent follows `/ux-audit` Step 2 in full: `TypeName: "self"`, `Model: "inherit"`, the PID from `$!`, and **the server ended before it returns, on every path.** As each wave's subagents return their completion `<SYSTEM_MESSAGE>`, terminate them via `manage_subagents(Action: "kill", ConversationIds: [...])` before dispatching Wave 2 or Step 4. Once Wave 2 returns and its subagents are killed, restore the session to `gemini-4-neon-medium` (or `gemini-4-neon-high` / `claude-opus-5-5-high` under `--claude`) for Step 4–6 synthesis.

**A pass that cannot see its target reports BLIND, never clean.** Every zero is resolved to `n/a`, `BLIND` or `clean` per `gap-detection.md`. A BLIND pass halts and reaches the gate as UNAUDITED. The other passes and waves continue.

## Step 4: Verify, sort, dedupe, reconcile

1. Closure findings follow `/closure-audit` Steps 3 and 4. Review findings follow `review-method.md` Rules 2 to 5.
2. **Dedupe across lenses by `file` + `symbol`.** When two lenses report the same place, keep the higher-severity row and list the other lens's rule on it. A closure capability gap and a requirements `criterion-unmet` on the same capability are one issue, carrying both IDs.
3. Reconcile every finding against the Step 2 snapshot, by capability ID for closure and by finding ID for the review lenses.

## Step 5: Build the proposal (Story + Native Sub-Issues & Planning Validator)

Assemble without writing anything:

- the closure docs: `docs/feature-matrix.md`, `docs/test-plan.md`
- one report per review lens: `docs/reviews/{YYYY-MM-DD}-{lens}.md`
- issue upgrades, dependency-text fixes, comments, and creates structured per [`../work/references/e2e-delivery.md`](../work/references/e2e-delivery.md) & `feature-closure` `decomposition.md` §A4:
  - **Single Source of Truth & OpenSpec Delta Pairing**: Whenever `openspec/` exists in the repo (or workspace root), pair every new Story or standalone issue 1:1 with an OpenSpec delta (`openspec/changes/<change-id>/`, created in Step 7 before opening the issue; sub-issues share their parent Story's delta + `tasks.md` slice). Never copy full specs or audit reports into issue bodies — link `openspec/changes/<change-id>/`, `docs/reviews/{YYYY-MM-DD}-{lens}.md`, and `docs/feature-matrix.md` row IDs.
  - **Epic / Story + Native Sub-Issues**: Group multi-part capabilities or related findings under a **Story** issue (label: `story`, optionally under an `epic`) with concrete, logically ordered **native GitHub sub-issues**; single atomic vertical slices remain standalone `story` issues.
  - **Planning Validator**: Before Step 6, dispatch a fresh Planning Validator subagent (Neon Medium, `Model: "inherit"`) to verify proposed Stories + sub-issues cover 100% of confirmed findings/spec deltas, leave no broken/unintegrated state at Story completion, and explicitly account for UI states and tests (revise until `PASS`).
- the labels to create (including `story` / `epic` if missing)

If `dry-run`, write the reviewable artifact (`<artifact_dir>/audit-report.md` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: false, Summary: "..." }`), point the user to it, and stop.

## Step 6: The gate (Artifact Review Flow)

Write the **complete** audit report and proposed actions to `<artifact_dir>/audit-report.md` (in the conversation's Artifact Directory Path, keeping the repo and backlog read-only) via `write_file` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: true, Summary: "..." }`. **Do NOT call `ask_question` here** — end the turn with a brief pointer to the artifact and highlight only key decisions/blockers so the user can inspect every finding and approve or veto via the built-in artifact review flow. This is the only gate.

Include this overview at the top of the artifact, followed by the full ranked findings (ID, `file:line`, rule, severity, verdict, evidence, disposition), decisions needed, and UNAUDITED details:

```
/audit ({owner}/{repo})  lenses: closure,design,api,requirements,ux  scope: {scope}  —  {date}

backlog source: GitHub issues (gh), 212 fetched / limit 1000
stack: SvelteKit / vitest + playwright

wave 1  closure  A 412 producers/7  B 1,204 files/38  C 86 caps/12  D 9 docs/2  E 212 items/9
wave 2  design   D1 23 claims/4 (contracts → closure)   D2 7 checks/3
        api      P1 n/a (adapter-static, no server routes)   P2 n/a (no store declared)
        req      R1 57 criteria/19 issues/6
        ux       U1 64 components/12   U2 17/19 routes/9, server PID 48113 ended

docs to write (5)
  docs/feature-matrix.md               86 rows
  docs/test-plan.md                    86 rows
  docs/reviews/2026-09-22-design.md    9 findings, 2 decisions
  docs/reviews/2026-09-22-requirements.md   6 findings
  docs/reviews/2026-09-22-ux.md        21 findings

new labels (3)   review:design  review:requirements  review:ux

upgrade in place (3)   #14 #22 #31
comment (2)            #31 #38     criterion unmet, issue stays closed
create (9)
  closure  EXP-3        A user can configure which columns appear in an export   CONFIRMED
  design   DSN-3f9a01c2 POST /exports has no authorization check                 high  CONFIRMED
  …
deduped (4)   UX-c8f3d410 + DSN-19ab… on src/routes/settings/+page.svelte

⚠ ux U2: /admin, /billing UNAUDITED (auth redirect, no storageState)
```

Rules the gate honours, from `/closure-audit` Step 6:

- **Never a bare count.** Every number carries its denominator.
- **A blocked pass gets a `⚠` line saying UNAUDITED**, never omission.
- **`n/a` and UNAUDITED are different words and must never be swapped.**
- Print every exclusion and the token that re-includes it.
- If every finding in every lens is already covered, say so and stop.

## Step 7: Write

Only after the gate, in this order:

1. `docs/feature-matrix.md`, `docs/test-plan.md`. The matrix goes first because issue bodies cite its row IDs.
2. The review reports (`docs/reviews/{YYYY-MM-DD}-{lens}.md`).
3. Paired OpenSpec deltas (`openspec/changes/<change-id>/`) for each new Story / standalone issue **whenever `openspec/` exists in the repo or workspace root**.
4. Labels the user confirmed.
5. `gh issue edit` for upgrades and dependency-text fixes. **Re-fetch each body immediately before editing**, because `--body` overwrites the whole body.
6. `gh issue comment` on superseded and unmet-criterion issues.
7. Create new issues (closure first, then review lenses) as **Stories** (`story` label, linking the paired `openspec/changes/<change-id>/` delta when `openspec/` exists) + **native GitHub sub-issues** when a Story has multiple ordered work units:
   ```bash
   # Create sub-issue and capture its database ID, then link natively to parent Story
   SUB_ID=$(gh api repos/{owner}/{repo}/issues --method POST \
     -f title="<sub-issue title>" -f body="<scope, files, link to parent story / spec or review doc>" \
     --jq '.id')
   gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues --method POST -F sub_issue_id="$SUB_ID"
   ```

An issue exists only when `gh issue view {n}` returns it. After a partial write, record what landed and stop. **Do not retry the whole batch.**

## Step 8: Summary

Build every row from `gh` and the filesystem, not from what Step 7 intended:

```bash
# Filter locally: GitHub search tokenizes on the hyphen and would match unrelated titles.
gh issue list --repo {owner}/{repo} --state open --limit 1000 --json number,title \
  --jq '.[] | select(.title | test("^(DSN|API|REQ|UX)-[0-9a-f]{8} ")) | "#\(.number) \(.title)"'
git -C {repo_root} status --porcelain -- docs/
```

Read the exit status: `0` means the output is the answer, and anything else means the state is **unverified**, never `none`. Do not append `|| true`. Confirm the UX server PID is gone with `ps -p "$(cat {run_dir}/ux/server.pid)"`, and print it on the summary when `ps` still lists it.

End with `Next: review the created issues, then /backlog to drive them.`

## Error Handling

- **Stack not identified**: stop before scanning.
- **Unknown token or lens**: a usage error. Print the grammar and stop.
- **A BLIND pass**: UNAUDITED at the gate. The rest of the run continues.
- **Truncated backlog fetch**: raise the limit and re-fetch. Never gate on a truncated backlog.
- **The UX server did not end**: a blocker on the summary, with its PID.
- **Partial write**: record what landed, stop, and name the remaining work.

## Important Notes

- **Read-only until Step 6.**
- **Idempotent.** A second run on an unchanged repo must propose **zero creates**. Closure matches by capability ID and the review lenses by finding ID.
- **Never closes or reopens an issue.**
- **Never creates a label outside the gate.**
- **Never branches, commits, or merges.** Hand off to `/backlog`.
