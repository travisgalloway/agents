# Part B. Executing an issue

Load this when implementing an issue, fixing a bug, or making any code change. For breaking a
design into issues, read `decomposition.md` instead.

## B1. Establish the done contract before writing code

Do this **first**, before opening implementation files.

Find the authoritative source of scope, in this order:

1. The parent GitHub Story and current sub-issue (referenced in the user's message, branch name, or `.preflight.json`)
2. `openspec/changes/<feature-slug>/` (`proposal.md`, delta `specs/`, `design.md`) or a spec/ADR in the repository
3. `.planning/CONTEXT.md` (locked implementation/UI decisions), `.planning/STATE.md` (running ledger), `docs/architecture.md`, and `docs/ui-norms.md`
4. An acceptance list already committed alongside the feature

**If the issue was written under Part A**, its definition of done is the contract. Restate it back
as a numbered list and start.

**If the issue predates this skill or is thin, upgrade it in place.** Rewrite its body to the Part
A template, fill in the edge cases and verification steps, and confirm with the user before
implementing. An issue that says only "add CSV export" is not a contract, and starting from it
guarantees the exact drift this skill prevents.

**If no issue exists at all**, say so plainly, draft the acceptance list from the user's request
using the Part A template, and get a yes before proceeding.

**Write the confirmed contract somewhere durable** so it survives context compaction and session
restarts. Under `/work` and `/backlog` that place is the plan file's `## Definition of done`
section — already the handoff artifact, already excluded from commits.

If the spec is genuinely ambiguous on a point that **changes the implementation**, ask about that
one point before starting. Ask **once, batched**, not repeatedly through the task.

## B2. Implement the contract and dispose of discoveries cleanly

While working, classify anything you encounter into one of three buckets (no markdown parking lots):

- **Does this change make a criterion pass, or is it a reasonably small or tangential fix in the area you are touching?** → fix it directly in the current work branch and cover it with tests.
- **Is this a large remediation or refactor outside the scope of the current change?** → open a GitHub issue (`gh issue create`) with `file:line` context and acceptance criteria.
- **Does this require a product or architectural decision?** → open a GitHub issue (`gh issue create`) clearly stating the decision required and the options.

**Note what is *not* out of scope.** Tests, edge cases, error states, and wiring the change through
to something a person can reach are all **inside** the contract. Deferring them is not discipline,
it is the layer-slicing failure showing up inside a single issue.

## B2a. A statement your change falsified is in scope

If your change makes an existing statement wrong — a contract that describes the old response
shape, a comment naming a function you renamed, a matrix row, a README step, a reference to a file
you moved — **correcting it is part of the change**. It was true before you started and it is
false because of you.

Fix it **in place**. Do not append "(now returns 400)" beside the old line, do not leave a
`NOTE: superseded` marker, and do not leave a reference pointing at a thing that no longer exists.
The next reader should not have to reconstruct current truth from a changelog.

This does not extend the contract. It is the same criterion Part A already states — *"contracts
reflect what actually shipped; the feature matrix row and the test plan row are updated in the same
change as the code"* — applied to every other statement your change touched.

## B3. Opening follow-up issues for decisions or large refactors

When you encounter a large remediation/refactor outside the scope of the current change, or an item
requiring a product/architectural decision, open a GitHub issue (`gh issue create`) with:
- Concrete `file:line` references and what you observed
- Either the decision required and options, or the capability / acceptance criteria per `decomposition.md` §A2

Do **not** open issues for small or tangential fixes you can cleanly make in the current work branch,
and never write findings to a markdown parking file.

## B4. Close out

**You are done when every criterion passes.** Walk the list explicitly and confirm each one against
the actual diff and an actual run of the tests.

A criterion is closed by an **observation**, never by a claim. `git log -1` for committed, `gh pr
view --json state` reading `MERGED` for merged, a `stat` newer than the run that wrote it for a
file written, a green run you actually saw for tests passing. A subagent's report and a command's
exit code are both claims.

Then produce the closing summary:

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

## Under /work and /backlog specifically

The exec stage does not do B1 — the plan stage already did, and the contract is sitting in the
plan file's `## Definition of done`. So:

- **Read the plan file first and implement that section.** Do not re-derive it.
  If the contract no longer matches reality, that is a **blocker to surface**, not a licence to
  substitute your own judgement — the same rule the exec agent already follows for the design.
- **Run the Definition of done and make it pass before opening the PR.** A PR opened against an
  unrun contract is the `⚠ merged, verification partial` row in `/backlog`'s summary — merged
  legitimately, never proven.
- **Fix small or tangential findings in the current branch; open GitHub issues (`gh issue create`) for decisions or large out-of-scope refactors.** Never write findings to a markdown parking file.
- **Docs ride along in the same commits as the code**, never a documentation pass and never a
  follow-up issue. See `living-docs.md`.
- Report the follow-up issue count (`{k} follow-up issues`) in the stage's one-line return.
