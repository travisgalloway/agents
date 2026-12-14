# Part A. Breaking a design into backlog issues

Load this when breaking a design, spec or feature request into issues, or grooming an existing
backlog. For executing one of the resulting issues, read `execution.md` instead.

## A1. Slice vertically, never by layer

An issue is a **thin, complete path through every layer the capability touches**. Narrow the
capability as much as you need to keep an issue small. Never narrow it by removing depth.

**Wrong, sliced by layer**

1. Add case export API endpoint
2. Add export button and modal to case list UI
3. Wire the modal to the endpoint
4. Add tests for export

Nothing is usable until issue 3 lands, and issue 4 is a placeholder that will be dropped when the
sprint gets tight.

**Right, sliced by capability**

1. A user can export a single case to CSV with the default column set, from the case detail page
2. A user can select a date range on the case list and export the matching cases
3. An admin can configure which columns appear in exports

Each of those ships end to end. Each is demonstrable. If only the first one lands, the feature is
smaller than planned but **real**.

If a capability genuinely cannot be sliced thin enough to fit one issue, one preparatory issue is
acceptable — a schema migration, a shared client wrapper. Mark it explicitly as an **enabler** in
the issue title, keep it to **one**, and make it a hard prerequisite of the very next issue so it
cannot sit in the backlog as orphaned infrastructure.

## A2. Every issue carries a definition of done

Write the criteria **into the issue body**. Do not link to a general standard and assume it will
be read. Tailor each item to the actual capability, and **delete** any layer the issue truly does
not touch rather than leaving a hollow checkbox.

```markdown
## Capability
One sentence, phrased as something a person can do when this is finished.

## OpenSpec Delta *(required when `openspec/` exists in the repo or workspace)*
Link `openspec/changes/<change-id>/` (and the specific `tasks.md` slice for sub-issues). Never copy full specs into the issue body.

## Scope
In scope, as bullets. Then, explicitly, out of scope, as bullets.

## Definition of done
- [ ] End to end, every layer this touches. UI renders and is reachable through
      real navigation, API endpoint is registered and documented, persistence
      layer migrated and applied.
- [ ] Happy path proven to work against a running system, not just in unit tests.
- [ ] Edge cases enumerated below are handled and covered by tests.
- [ ] Unit tests for the logic. Integration tests for the API contract, including
      status codes and error shapes. Playwright test for the user-visible flow.
- [ ] No form validation errors, no unhandled API errors, no console errors or
      warnings in the exercised paths.
- [ ] Typecheck, lint, and build all clean.
- [ ] Full existing test suite still green. No unrelated or tangential behavior
      changed.
- [ ] No dead code paths left behind. No unreferenced components, routes, flags,
      exports, fixtures, or feature toggles introduced and abandoned.
- [ ] Usable on its own. No follow-up issue is required for a person to get value
      from this.
- [ ] Contracts in `docs/contracts/` reflect what actually shipped. The feature
      matrix row and the test plan row are updated in the same change as the code.

## Edge cases
Enumerate them here rather than gesturing at them. Empty result set,
permission denied, expired session, concurrent edit, oversized payload,
network failure mid-request, and whatever else the capability actually
exposes.

## Verification
The exact commands or steps that prove the above. Test file paths, the
Playwright spec name, the manual check if one is unavoidable.
```

**The verification section is what turns the checklist from a wish into a contract.** An item
nobody can check is not a criterion.

## A3. Sizing and ordering

Order issues so value lands early and each one leaves the product **shippable**. After any issue
in the sequence merges, the branch should be releasable — not feature complete, but not broken and
not half wired.

If an issue's definition of done cannot fit in a reviewable change, split it by **narrowing the
capability further**: by user-facing scenario, by entity, by permission tier, by input type. Never
split by layer, and never split by leaving the tests for later.

Do not create vague issues with no acceptance criteria ("improve error handling", "clean up the
export module"). Open issues should represent concrete capabilities, decisions required, or
remediations/refactors outside the scope of the current change with clear acceptance criteria;
reasonably small or tangential fixes should simply be fixed directly in the current work branch.

## A4. Epics, Stories, Native GitHub Sub-Issues & Planning Validator

Follow the Single Source of Truth hierarchy (see `../../work/references/e2e-delivery.md`):

- **Epic (optional, label `epic`):** Parent tracking issue for multi-story initiatives.
- **OpenSpec Delta Pairing (Mandatory When `openspec/` Exists):** Whenever `openspec/` exists in the repository (or parent multi-repo workspace), **every new Story or standalone capability/remediation issue must be paired 1:1 with an OpenSpec delta** at `openspec/changes/<change-id>/` (`proposal.md`, delta `specs/<domain>/spec.md` with `ADDED`/`MODIFIED`/`REMOVED`, `design.md`, and `tasks.md` — creating it if it does not yet exist) and link that exact path in the issue body. Sub-issues under a Story share the parent Story's `openspec/changes/<change-id>/` path and reference their `tasks.md` slice rather than creating separate changes. **Never copy full specs into GitHub issues.**
- **Story (label `story`):** Maps 1:1 to an OpenSpec change (`openspec/changes/<change-id>/`) or a complete, shippable E2E feature. Link `openspec/changes/<change-id>/` (plus `docs/feature-matrix.md` row IDs), and state E2E acceptance criteria, UI states, and verification commands.
- **Native GitHub Sub-Issues:** Concrete, logically ordered units of work linked natively to the parent Story via `gh api`:
  ```bash
  # Create sub-issue and capture its database ID
  SUB_ID=$(gh api repos/{owner}/{repo}/issues --method POST \
    -f title="<sub-issue title>" \
    -f body="<scope, files, and link to parent story / openspec path>" \
    --jq '.id')

  # Link as native sub-issue to the parent Story
  gh api repos/{owner}/{repo}/issues/<STORY_NUMBER>/sub_issues \
    --method POST -F sub_issue_id="$SUB_ID"
  ```
- **The Story's end state must be fully functional on its own (Zero Partial Merges).** All sub-issues for a Story execute on one feature branch and merge together after the 5-subagent Pre-Merge Critique Gate passes. If the last sub-issue is "wire everything together" or "add missing tests", re-slice per A1.
- **Planning Validator Subagent (Mandatory Before Coding):** After drafting/creating a Story and its native sub-issues, spawn a fresh Antigravity subagent (Neon Medium) to audit them against `openspec/changes/<feature-slug>/` (or the done contract):
  - Together, the sub-issues deliver 100% of the OpenSpec delta / acceptance criteria with no gaps.
  - No sub-issue leaves the system in a broken or unintegrated state at Story completion.
  - UI states (loading, empty, error, edge cases) and tests are explicitly accounted for.
  - Revise issues until the Planning Validator returns `PASS`.

## A5. Before writing anything to the backlog

**Check the repository's existing issue conventions first.** Look for issue templates in
`.github/`, an existing backlog file, or the format of recent issues. Match what is there rather
than imposing this template wholesale — keeping the definition-of-done and verification sections.

Then **show the user the proposed decomposition** as a list of capabilities with a one-line
rationale for the ordering, before creating the issues. Getting the slicing wrong is much more
expensive than getting an implementation detail wrong, and it is the thing worth a round trip.

## Under /backlog specifically

`/backlog` enumerates and topologically sorts an existing backlog; it does not re-slice one. So
the decomposition above has to be right **before** a `/backlog` run, not during it — an unattended
run across a layer-sliced backlog merges every layer issue and produces nothing usable, and every
row reads `✓`. If you are grooming in preparation for `/backlog`, that is the moment this part
applies. Note also that `/backlog` excludes `epic`-labelled issues by default, which only works if
the epic's constituent issues each stand alone per A4.
