---
name: ui-polish
description: Run a 3-stage sequential subagent frontend pipeline — (1) demolab:gemini-frontend-design for visual craft and implementation, (2) ui-ux-pro-max for UX/accessibility/stack polish, and (3) code-review for senior quality and security review.
---

# UI Polish Pipeline (`/ui-polish`)

Orchestrate three focused subagents in sequence against a frontend brief, page, component, or current UI diff:

```text
Stage 1 (subagent: self)          Stage 2 (subagent: self)        Stage 3 (subagent: code-reviewer)
demolab:gemini-frontend-design ─▶ ui-ux-pro-max                ─▶ code-review
(visual direction & build)        (UX, a11y & stack polish)       (quality, security & regressions)
```

## Usage

- `/ui-polish <brief, page, or component>` — Run all 3 stages on the given frontend task or target files.
- `/ui-polish` — Run all 3 stages on the active frontend task in this conversation (or current UI diff).
- Optional `--no-fix`: Stop after Stage 3 and present code-review findings without automatically applying review fixes.

## Standing Orchestration Invariants

- **Sequential execution**: Run Stage 1 → wait → Stage 2 → wait → Stage 3 → wait. Do not run Stages 1 and 2 in parallel; Stage 2 polishes what Stage 1 built, and Stage 3 reviews the combined diff.
- **Reactive wakeup (zero tool calls while waiting)**: After each `invoke_subagent` call returns `Created the following subagent`, output a 1-sentence status update with **zero tool calls** and wait for `<SYSTEM_MESSAGE>`.
- **Mandatory subagent teardown**: As soon as a stage's completion `<SYSTEM_MESSAGE>` arrives, immediately call `manage_subagents(Action: "kill", ConversationIds: ["<conversation_id>"])` in the same turn before starting the next stage.
- **Model routing**: Use `Model: "inherit"` on every subagent (`Workspace: "inherit"`).

## Stage 1: Frontend Design (`demolab:gemini-frontend-design`)

1. Launch a subagent via `invoke_subagent`:
   - `TypeName: "self"`
   - `Role: "Frontend Designer"`
   - `Model: "inherit"`
   - `Workspace: "inherit"`
   - `Prompt`: Include the user's brief / target files and instruct the subagent to:
     1. Read and follow `~/.gemini/config/plugins/demolab/skills/gemini-frontend-design/SKILL.md`.
     2. Design and implement the requested UI with strong visual direction, typography, color, layout rhythm, imagery, and motion while respecting existing repo conventions and design tokens.
     3. Run the project's typecheck/build (and visual verification if a dev server/browser tool is available) to confirm zero errors.
     4. Return a concise summary listing all created/modified files, design decisions, and verification output.
2. End your turn with zero tool calls and wait for `<SYSTEM_MESSAGE>`.
3. On completion, kill the Stage 1 subagent via `manage_subagents(Action: "kill", ConversationIds: ["<stage1_id>"])`.

## Stage 2: UI/UX & Accessibility Polish (`ui-ux-pro-max`)

1. Launch a subagent via `invoke_subagent`:
   - `TypeName: "self"`
   - `Role: "UI/UX Specialist"`
   - `Model: "inherit"`
   - `Workspace: "inherit"`
   - `Prompt`: Pass the user's brief plus Stage 1's modified file list and summary, and instruct the subagent to:
     1. Read and follow `~/.gemini/config/skills/ui-ux-pro-max/SKILL.md` and run targeted `python3 ~/.gemini/config/skills/ui-ux-pro-max/scripts/search.py` lookups for the relevant UX/a11y outcomes and detected stack.
     2. Audit and refine Stage 1's implementation for 5-state completeness (loading, empty, error, filtered, populated), WCAG contrast (`>= 4.5:1`), touch targets (`>= 44x44px`), keyboard navigation/focus rings, responsive reflow (`375px`–`1440px`), and `prefers-reduced-motion`.
     3. Re-run the project's typecheck/build/lint checks to ensure zero regressions.
     4. Return a concise summary of UX/a11y refinements made and verification output.
2. End your turn with zero tool calls and wait for `<SYSTEM_MESSAGE>`.
3. On completion, kill the Stage 2 subagent via `manage_subagents(Action: "kill", ConversationIds: ["<stage2_id>"])`.

## Stage 3: Senior Code Review (`code-review`)

1. Launch a subagent via `invoke_subagent`:
   - `TypeName: "code-reviewer"`
   - `Role: "Senior Code Reviewer"`
   - `Model: "inherit"`
   - `Workspace: "inherit"`
   - `Prompt`: Instruct the reviewer to run `/code-review` on the full working-tree and staged diff produced by Stages 1 and 2, checking correctness, security, accessibility/contract regressions, performance, and test coverage, and return structured `high` / `medium` / `low` findings with `file:line` references.
2. End your turn with zero tool calls and wait for `<SYSTEM_MESSAGE>`.
3. On completion, kill the Stage 3 subagent via `manage_subagents(Action: "kill", ConversationIds: ["<stage3_id>"])`.

## Stage 4: Resolve Findings & Report

1. Unless `--no-fix` was passed, fix any `high` and actionable `medium` findings reported by Stage 3 and re-run typecheck/build/tests to confirm everything passes.
2. Present a concise final report summarizing:
   - **Stage 1 (`gemini-frontend-design`)**: Files changed and visual direction applied.
   - **Stage 2 (`ui-ux-pro-max`)**: UX, accessibility, and responsive refinements applied.
   - **Stage 3 (`code-review`)**: Findings by severity and how each was resolved (or deferred if `--no-fix`).
