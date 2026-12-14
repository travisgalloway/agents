---
name: api-audit
description: Review an implementation's API surface and data model. Pass P1 checks endpoint naming, status codes, the error envelope, pagination, versioning, idempotency of mutating calls and boundary validation against the repository's own majority convention. Pass P2 checks migration safety, missing indexes, enum and nullability drift between schema and code, and duplicated sources of truth. Writes a dated report under docs/reviews/ and creates issues for actionable findings behind one confirmation gate. Never for exploratory use; it creates issues in bulk.
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, and `repo_root`.

Review the API surface and the data model for consistency and safe change.

## Model & Effort Routing (Role-Based Gemini 4 & `--claude`)

- **Architectural Synthesis & Gate — Orchestrator (this session)**: **Gemini 4 Neon (Medium / High)** (`gemini-4-neon-medium` / `gemini-4-neon-high` default), or **Claude Opus 5.5** (`claude-opus-5-5-medium` / `claude-opus-5-5-high` when `--claude` is passed).
- **Fast Scan — Pass subagents (P1 & P2)**: **Gemini 4 Hydrogen Medium** (`gemini-4-hydrogen-medium` default) — switch session to `gemini-4-hydrogen-medium` via `swarm{action: "model", model: "gemini-4-hydrogen-medium"}` and dispatch P1 & P2 with `Model: "inherit"`, then restore `gemini-4-neon-medium` for Step 3+; when `--claude` is passed, switch session to `claude-sonnet-5-5-medium` via `swarm{action: "model"}` and dispatch `TypeName: "self"`, `Model: "inherit"`, then switch back to `claude-opus-5-5-medium` for Step 3+.

## Operating context & gates

- **Read `~/.gemini/config/plugins/workflow-suite/skills/audit/references/review-method.md` and
  `~/.gemini/config/plugins/workflow-suite/skills/audit/references/api.md` first.** Also read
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

Strip these tokens from anywhere in the arguments, in any order:

- `area=<path>`: restrict both passes to a subtree. At most one. Repo-relative.
- `--claude` (or `claude`): use Claude Sonnet 5.5 (Fast Scan) & Claude Opus 5.5 (Orchestrator/Synthesis).
- `dry-run`: stop after Step 5.

**Anything else is a hard usage error.** A fuzzy match produces a scope nobody chose, and this command writes to the backlog.

## Step 2: Run the passes

Switch the session to `gemini-4-hydrogen-medium` (`claude-sonnet-5-5-medium` under `--claude`) via `swarm{action: "model"}` and dispatch P1 and P2 as **two parallel subagents** (`invoke_subagent` tool) with `Model: "inherit"` (Gemini 4 Hydrogen Medium; restore `gemini-4-neon-medium` / `claude-opus-5-5-medium` for Step 3+). Give each the stack, the scope, the pass section of `api.md`, the path to `review-method.md`, the repo map path (`$(~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh path)`), and the absolute path of its output file: `{run_dir}/api-P1.jsonl` or `{run_dir}/api-P2.jsonl`.

Each pass returns **a path, a denominator, a count, and one line.** Never findings as text. Once P1 and P2 return their completion `<SYSTEM_MESSAGE>`, terminate both via `manage_subagents(Action: "kill", ConversationIds: [...])` before proceeding to Step 3.

**A pass that cannot see its target reports BLIND, never clean.** Resolve every zero to `n/a`, `BLIND` or `clean` per `gap-detection.md` before it reaches the gate. A BLIND pass halts and goes to the gate as UNAUDITED. The other pass continues.

## Step 3: Verify and sort

Read the JSONL rows. Drop REFUTED rows. Assign severity per `review-method.md` Rule 3 and `proposed` per Rule 4. Compute every finding ID per Rule 2.

## Step 4: Reconcile against the backlog

Follow `review-method.md` Rule 5: one full fetch, the truncation check, and a match on finding ID. Fetch the labels and mark `review:api` as proposed when it is absent.

## Step 5: Build the proposal

Assemble without writing anything to the repo or backlog: the report `docs/reviews/{YYYY-MM-DD}-api.md`, the issues to create, the comments to post, and the labels to create. If `dry-run`, write the reviewable artifact (`<artifact_dir>/api-audit-report.md` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: false, Summary: "..." }`), point the user to it, and stop.

## Step 6: The gate (Artifact Review Flow)

Write the **complete** API audit report and proposed actions to `<artifact_dir>/api-audit-report.md` (in the conversation's Artifact Directory Path, keeping the repo and backlog read-only) via `write_file` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: true, Summary: "..." }` per `review-method.md`. **Do NOT call `ask_question` here** — end the turn with a brief pointer to the artifact and highlight only key decisions/blockers so the user can inspect every finding before approving. This is the only gate.

Include this overview at the top of the artifact, followed by the full ranked findings, decisions needed, and UNAUDITED details:

```
/api-audit ({owner}/{repo})  scope: {scope}  —  {date}

stack: Fastify + Prisma / vitest
coverage:  P1 38 endpoints / 5               convention: kebab paths 35/38, cursor pages 6/7
           P2 24 migrations, 17 tables / 3   control: prisma migrate status lists 24

report     docs/reviews/2026-09-22-api.md   8 findings, 1 decision needed

new labels (1)    review:api        — decline and these issues land unlabelled

create (2)
  API-0c4d9b17  POST /payments accepts retries with no idempotency key   high    CONFIRMED
  API-7e02f5a3  orders.customer_id has no index                          medium  CONFIRMED
covered (1)      API-a91f3c08  [covered by #61]

⚠ migration 0023 applied state unknown; destructive-drop finding held as report
```

Every number carries its denominator. A BLIND pass appears as `⚠ … UNAUDITED`, never by omission. `n/a` and UNAUDITED are different words and are never swapped.

## Step 7: Write

Only after the gate, in the order `review-method.md` gives under "The gate and the write". An issue exists only when `gh issue view {n}` returns it. After a partial write, record what landed and stop. **Do not retry the whole batch.**

## Step 8: Summary

Build every row from `gh` and the filesystem:

```bash
# Filter locally: GitHub search tokenizes on the hyphen and would match unrelated titles.
gh issue list --repo {owner}/{repo} --state open --limit 1000 --json number,title \
  --jq '.[] | select(.title | startswith("API-")) | "#\(.number) \(.title)"'
git -C {repo_root} status --porcelain -- docs/
```

Read the exit status: `0` means the output is the answer, and anything else means the state is **unverified**, never `none`. Do not append `|| true`.

## Important Notes

- **Read-only until Step 6.** Everything before the gate can be re-run freely.
- **Idempotent by finding ID.** A second run on an unchanged repo must propose **zero creates**.
- **Never closes or reopens an issue.**
- **Never creates a label outside the gate.**
- **Never branches, commits, or merges.**
