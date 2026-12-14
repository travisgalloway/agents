---
name: feature-closure
description: Keeps coding work converging on a fixed, agreed scope while handling discoveries cleanly without markdown parking lots. Covers four things. First, breaking a design into backlog issues that are vertical, independently shippable slices with explicit completion criteria. Second, executing an issue against a done contract taken from the ticket, fixing reasonably small or tangential discoveries in the current work branch and opening GitHub issues for items requiring decisions or large refactors outside the scope of the current change. Third, keeping the repository's AGENTS.md / CLAUDE.md stocked with the stack's coding norms and the shared definition of done. Fourth, maintaining living documentation in docs/, covering design notes, API and interface contracts, a feature matrix tracking implementation status, and a test plan tracking coverage by test type. Use this on every coding task by default, including bug fixes, refactors, backlog grooming, and design breakdown.
---

> **This skill owns no turn.** It carries no pre-resolved `scripts/branches.sh` repo-context block — it is loaded *into* another command's turn, touches no branches, and never reports on its own. Nor does it pin a model: the role-based plan/exec split is enforced at the worker boundary (`agents/work-plan.md` on **Neon Medium**; `agents/work-exec.md` on **Hydrogen High / XHigh**; `agents/work-exec-neon.md` on **Neon Medium / High** for complex tasks; `agents/work-exec-carbon.md` only with explicit user approval).

# Feature Closure

## Why this exists

The default failure mode of an agent working in a real codebase is **divergence**. Every file you
open contains something that could be better. Each of those observations is individually correct,
and acting on large, unscoped refactors means the original task never closes — while dumping
observations into a dead markdown parking file guarantees they rot forever and cause merge
conflicts across branches.

The same failure has a second form, one issue upstream. When a design gets broken into a backlog,
the easy decomposition is **by layer** — build the API, then the UI, then wire them together, then
add tests. Each of those tickets is closeable on its own terms, and none of them delivers anything
a person can use. The backlog grows, the burndown looks healthy, and the feature stays unusable
until the last card in the stack lands.

The fix in both cases is the same. **Fix what done means before work starts, make done mean
usable, fix small tangential findings in the current branch, and open GitHub issues for decisions
or large out-of-scope refactors.**

## The core rule

**Scope is anchored by the done contract. Zero partial merges: done means a person can use the complete vertical slice end-to-end, not that a layer of it exists. Never create a markdown parking file for findings.**

**Single Source of Truth (No Triple-Tracking — see `../work/references/e2e-delivery.md`):**
- **Behavioral Spec:** `openspec/` (`openspec/specs/` and `openspec/changes/<feature-slug>/` with `proposal.md`, delta `specs/`, `design.md`) and `docs/contracts/`. Never copy full specs into GitHub issues — link the path.
- **Execution Decisions & Memory:** `.planning/CONTEXT.md` (locked technical/UI decisions) and `.planning/STATE.md` (running session ledger).
- **Task Tracking:** GitHub **Epics** (`epic`), **Stories** (`story`, 1:1 with an OpenSpec change or complete E2E feature), and **native GitHub sub-issues** (`gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues --method POST -F sub_issue_id="$SUB_ID"`), audited by a **Planning Validator** subagent before coding.
- **Repo Guardrails:** `AGENTS.md` (or `GEMINI.md`/`CLAUDE.md`), `docs/architecture.md`, and `docs/ui-norms.md`.

When you discover something outside the immediate contract while working:
1. **Reasonably small or tangential finding** → fix it directly in the current work branch and cover it with tests.
2. **Large remediation or refactor outside the scope of the current change** → open a GitHub issue (`gh issue create`) with `file:line` context and acceptance criteria.
3. **Requires a product or architectural decision** → open a GitHub issue (`gh issue create`) stating the decision needed and trade-offs.

## Which part applies

Read the one that matches. Do not read them all — that is the cost this split exists to avoid.

| If you are… | Read |
|---|---|
| Breaking a design, spec or feature request into backlog issues, or grooming an existing backlog | `references/decomposition.md` |
| Implementing an issue, fixing a bug, or making any code change | `references/execution.md` |
| In a repository whose `AGENTS.md` / `CLAUDE.md` has no norms section, or a stale one — **once per repo** | `references/norms.md` |
| Auditing an existing repo for work that is already half-finished, or grooming a backlog that predates any of this | `references/gap-detection.md` |
| Reviewing shipped work for design correctness, API and data-model consistency, requirements fit, or UX | `~/.gemini/config/plugins/workflow-suite/skills/audit/references/review-method.md`, then that lens's file beside it |
| Any task at all. Contracts are read before implementing; the feature matrix and test plan are updated in the same change as the code | `references/living-docs.md` |

The paths are relative to this file: `~/.gemini/config/plugins/workflow-suite/skills/feature-closure/references/`.

## The three moves, in short

You can apply these without loading anything. The references are for when you need the templates.

1. **Fix the contract first.** Before opening implementation files, find the authoritative scope —
   the issue, a spec/ADR in the repo, or an acceptance list committed alongside the feature.
   Restate it as a numbered list. If the issue is thin ("add CSV export"), **upgrade it in place**
   to the full template and confirm before implementing; starting from a one-liner guarantees the
   exact drift this skill prevents. If no issue exists, say so, draft the criteria, get a yes.
2. **Fix small findings in-branch; ticket decisions and large refactors.** While working:
   - *Does this make a criterion pass, or is it a reasonably small/tangential fix in the area you are touching?* → fix it in the current work branch.
   - *Does this require a product/architectural decision, or is it a large refactor/remediation outside the scope of the current change?* → open a GitHub issue (`gh issue create`).
3. **Close on the criteria, not on running out of improvements.** Walk the list explicitly against
   the actual diff and an actual run of the tests.

**Not scope drift, and not deferrable:** tests, edge cases, error states, and wiring the change
through to something a person can reach. Deferring those is not discipline — it is the
layer-slicing failure showing up inside a single issue.

## Changing something that already exists

**When a change makes an existing statement wrong, fix that statement in place.** Do not append an
annotation next to it, and never leave a reference pointing at something that no longer exists. A
reader should get current truth from reading the document, not from reconstructing it out of a
changelog.

The line that bounds this — and it is not optional, because applying the rule to the right-hand
column destroys the record it exists to keep:

| Edit in place — asserts current truth | Append — a dated log of events |
|---|---|
| issue bodies | `docs/design/adr/` — supersede, never rewrite |
| `docs/contracts/*` | a run ledger |
| `docs/feature-matrix.md` and `docs/test-plan.md` rows | a dated audit or findings report |
| `AGENTS.md` / `CLAUDE.md` norms | |

Renaming a thing means updating what points at it, in the same change. A dangling reference is the
same failure as a wrong document: it misleads every future task, and it is cheaper to fix now than
for the next reader to discover the target is gone.

## The Repo map section in AGENTS.md / CLAUDE.md

The `AGENTS.md` / `CLAUDE.md` norms carry a **Repo map** subsection. It lists the layout, the entry points, the
build and test commands, and where each concern lives, in 40 lines or fewer. The scout stage and
every later stage read it before searching. Keep it current: a change that adds or moves a
top-level directory or an entry point updates it in the same commit.

## The closing summary

```markdown
## Done
1. [criterion], [where it landed, e.g. file or test name]
2. ...

## Verification run
- [command], [result]

## Docs updated
- [contract files changed, and how]
- Feature matrix, [row ID] moved to [status]
- Test plan, [row ID] coverage now [unit / integration / e2e state]

## Blockers & tangential fixes handled
- [any blocker or small tangential fix included in the branch, with file reference]

## Follow-up issues opened
- [#N — title (for decisions or large out-of-scope refactors)]
```

## How this interacts with /work and /backlog

Both commands carry the contract in the **plan file** (`.agents/plans/issue-{N}.md`), which is the
only artifact the plan stage and the exec stage both see:

- The **plan stage** (`work-plan`, running on **Gemini 4 Neon Medium**) writes a `## Definition of done` section into the plan — the
  numbered criteria, the enumerated edge cases, and the commands that prove them — and writes `## Exec model` choosing `hydrogen` (**Default**), `hydrogen-xhigh`, `neon` / `neon-high` (**Complex**), or `carbon` (**User Approval Required**). It upgrades a
  thin issue in place first.
- The orchestrator **gates on it**: a plan file with no non-empty `## Definition of done` is the
  blocker `plan stage returned without a done contract`, not something to approve. Without that
  gate the contract is only text in a dispatch prompt, and nothing observes whether it was
  honored — a claim, not an observation.
- The **exec stage** (`work-exec` on **Hydrogen High / XHigh**, `work-exec-neon` on **Neon Medium / High** for complex tasks, or `work-exec-carbon` only with explicit user approval) implements that section after reading `openspec/changes/<slug>/`, `.planning/CONTEXT.md`, `.planning/STATE.md`, `docs/architecture.md`, and `docs/ui-norms.md`, fixes reasonably small or tangential discoveries in the current work branch, opens GitHub issues (`gh issue create`, or native sub-issues under a Story) for decisions or large out-of-scope refactors, runs **changed-file-scoped tests** (skip on docs-only; API + UI on API changes; no mandatory `act`), updates `.planning/STATE.md`, and updates contracts, the feature-matrix row and the test-plan row **in the same commits as the code** — never in a documentation pass, never as a follow-up issue.
- Before merging, `/work` and `/backlog` run the **Hard Pre-Merge Critique Gate** (deterministic changed-file checks + **5 parallel critique subagents** A–E per `../work/references/e2e-delivery.md`), then archive `openspec/changes/<slug>/` and reset `.planning/STATE.md` / `.planning/CONTEXT.md` after merge.
- The **closing summary** in `/work` and `/backlog` carries `Docs updated`, `Blockers
  handled`, and `Follow-up issues opened`, built from ground truth (`git diff --name-only` over `docs/` and `gh pr view`).
