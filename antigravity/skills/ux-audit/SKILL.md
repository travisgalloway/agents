---
name: ux-audit
description: Review a user interface statically and in a running browser. Pass U1 reads component source for missing labels and alt text, focus handling, missing loading/error/empty states, destructive actions without confirmation, hardcoded colors and inconsistent copy. Pass U2 starts the app, drives it with browser automation at three widths, and records screenshots, axe violations, keyboard focus problems, overflow and console errors. Writes a dated report under docs/reviews/ and creates issues for actionable findings behind one confirmation gate. Never for exploratory use; it creates issues in bulk and starts the dev server.
---

Repo context: run `~/.gemini/config/plugins/workflow-suite/scripts/branches.sh` first to resolve `owner`, `repo`, and `repo_root`.

Review the user interface from its source, and in a running browser.

## Model & Effort Routing (Role-Based Gemini 4 & `--claude`)

- **Architectural Synthesis & Gate — Orchestrator (this session)**: **Gemini 4 Neon (Medium / High)** (`gemini-4-neon-medium` / `gemini-4-neon-high` default), or **Claude Opus 5.5** (`claude-opus-5-5-medium` / `claude-opus-5-5-high` when `--claude` is passed).
- **Fast Scan & Browser Verification — Pass subagents (U1 & U2)**: **Gemini 4 Hydrogen Medium** (`gemini-4-hydrogen-medium` default) — switch session to `gemini-4-hydrogen-medium` via `swarm{action: "model", model: "gemini-4-hydrogen-medium"}` and dispatch U1 & U2 with `Model: "inherit"`, then restore `gemini-4-neon-medium` for Step 3+; when `--claude` is passed, switch session to `claude-sonnet-5-5-medium` via `swarm{action: "model"}` and dispatch `TypeName: "self"`, `Model: "inherit"`, then switch back to `claude-opus-5-5-medium` for Step 3+.

## Operating context & gates

- **Read `~/.gemini/config/plugins/workflow-suite/skills/audit/references/review-method.md` and
  `~/.gemini/config/plugins/workflow-suite/skills/audit/references/ux.md` first.** Also read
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

- `area=<path>`: restrict U1, and the routes U2 visits, to a subtree. At most one. Repo-relative.
- `live=off`: skip U2. The gate prints `U2 skipped (live=off)`, which is neither `n/a` nor BLIND.
- `--claude` (or `claude`): use Claude Sonnet 5.5 (Fast Scan) & Claude Opus 5.5 (Orchestrator/Synthesis).
- `dry-run`: stop after Step 5. U2 still runs, because it only reads the app.

**Anything else is a hard usage error.** A fuzzy match produces a scope nobody chose, and this command writes to the backlog.

## Step 2: Run the passes

Switch the session to `gemini-4-hydrogen-medium` (`claude-sonnet-5-5-medium` under `--claude`) via `swarm{action: "model"}` and dispatch U1 and U2 as **two parallel subagents** (`invoke_subagent` tool) with `Model: "inherit"` (Gemini 4 Hydrogen Medium; restore `gemini-4-neon-medium` / `claude-opus-5-5-medium` for Step 3+). Give each the stack, the scope, the pass section of `ux.md`, the path to `review-method.md`, the repo map path (`$(~/.gemini/config/plugins/workflow-suite/scripts/repo-map.sh path)`), and the absolute path of its output file: `{run_dir}/ux-U1.jsonl` or `{run_dir}/ux-U2.jsonl`.

Each pass returns **a path, a denominator, a count, and one line.** Never findings as text. Once U1 and U2 return their completion `<SYSTEM_MESSAGE>`, terminate both via `manage_subagents(Action: "kill", ConversationIds: [...])` before proceeding to Step 3.

**U2 holds a browser and a dev server**, so give its subagent these extra instructions:

- Use `TypeName: "self"`, `Model: "inherit"`.
- Start the server and end it exactly as `ux.md` "Starting the app" shows. The PID comes from `$!` on the starting line.
- **End the server before returning, on every path.** The one-line return names the PID and whether `ps` still lists it. A PID still listed is a blocker at the gate.
- Write screenshots under `{run_dir}/ux/`, never into the repository's tracked tree.

**A pass that cannot see its target reports BLIND, never clean.** Resolve every zero to `n/a`, `BLIND` or `clean` per `gap-detection.md` before it reaches the gate. A BLIND pass halts and goes to the gate as UNAUDITED. The other pass continues.

## Step 3: Verify and sort

Read the JSONL rows. Drop REFUTED rows. Assign severity per `review-method.md` Rule 3 and `proposed` per Rule 4. Compute every finding ID per Rule 2.

## Step 4: Reconcile against the backlog

Follow `review-method.md` Rule 5: one full fetch, the truncation check, and a match on finding ID. Fetch the labels and mark `review:ux` as proposed when it is absent.

## Step 5: Build the proposal

Assemble without writing anything to the repo or backlog: the report `docs/reviews/{YYYY-MM-DD}-ux.md`, the issues to create, the comments to post, and the labels to create. If `dry-run`, write the reviewable artifact (`<artifact_dir>/ux-audit-report.md` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: false, Summary: "..." }`), point the user to it, and stop.

## Step 6: The gate (Artifact Review Flow)

Write the **complete** UX audit report and proposed actions to `<artifact_dir>/ux-audit-report.md` (in the conversation's Artifact Directory Path, keeping the repo and backlog read-only) via `write_file` with `ArtifactMetadata: { UserFacing: true, RequestFeedback: true, Summary: "..." }` per `review-method.md`. **Do NOT call `ask_question` here** — end the turn with a brief pointer to the artifact and highlight only key decisions/blockers so the user can inspect every finding before approving. This is the only gate.

Include this overview at the top of the artifact, followed by the full ranked findings, decisions needed, and UNAUDITED details:

```
/ux-audit ({owner}/{repo})  scope: {scope}  —  {date}

stack: SvelteKit / vitest + playwright      server: npm run dev, PID 48113, ended
coverage:  U1 64 components, 19 routes / 12   control: 64 `<script` hits
           U2 17/19 routes visited / 9        2 routes UNAUDITED (auth, no storageState)
              axe: node_modules/axe-core     screenshots: .agents/audit/20260922-101500/ux/

report     docs/reviews/2026-09-22-ux.md   21 findings, 1 decision needed

new labels (1)    review:ux         — decline and these issues land unlabelled

create (4)
  UX-5a1e02bb  Delete project has no confirmation or undo             high    CONFIRMED
  UX-c8f3d410  /settings overflows horizontally at 375 px             medium  CONFIRMED
  …

⚠ /admin and /billing UNAUDITED: redirect to /login, no storageState in .agents/ux-audit.json
```

Every number carries its denominator. A BLIND pass appears as `⚠ … UNAUDITED`, never by omission. `n/a` and UNAUDITED are different words and are never swapped.

## Step 7: Write

Only after the gate, in the order `review-method.md` gives under "The gate and the write". An issue exists only when `gh issue view {n}` returns it. After a partial write, record what landed and stop. **Do not retry the whole batch.**

## Step 8: Summary

Build every row from `gh` and the filesystem:

```bash
# Filter locally: GitHub search tokenizes on the hyphen and would match unrelated titles.
gh issue list --repo {owner}/{repo} --state open --limit 1000 --json number,title \
  --jq '.[] | select(.title | startswith("UX-")) | "#\(.number) \(.title)"'
git -C {repo_root} status --porcelain -- docs/
```

Read the exit status: `0` means the output is the answer, and anything else means the state is **unverified**, never `none`. Do not append `|| true`. Confirm the U2 server is gone with `ps -p "$(cat {run_dir}/ux/server.pid)"`, and print its PID on the summary when `ps` still lists it.

## Important Notes

- **Read-only until Step 6.** Everything before the gate can be re-run freely.
- **Idempotent by finding ID.** A second run on an unchanged repo must propose **zero creates**.
- **Never closes or reopens an issue.**
- **Never creates a label outside the gate.**
- **Never branches, commits, or merges.**
- **Never leaves the dev server running.** U2 ends it before returning, and Step 8 checks.
