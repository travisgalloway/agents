---
name: deslop
description: Rewrite prose, comments, and docstrings in a file against active style and mechanics rules.
---

# Deslop Skill

Audit and rewrite prose, comments, and docstrings in a target file to align with the active style, mechanics, and clarity rules defined in `rules/prose-style.md` and `rules/AGENTS.md`.
- **Model & Effort**: Runs on **Fast Scan & Rewrite — Gemini 4 Hydrogen (Medium)** (`gemini-4-hydrogen-medium` by default; when `--claude` is passed, switches to `claude-sonnet-5-5-medium` via `swarm{action: "model", model: "claude-sonnet-5-5-medium"}`).

## Arguments
Takes optional `--claude` flag and a target file path:
```
/deslop [--claude] [file path]
```

## Rules of Engagement
1. **Preserve Code & Data Integrity**:
   - In code files, rewrite **only** comments, docstrings, and prose blocks.
   - Never alter identifiers, variable names, types, string literals, or values.
   - Never change numbers inside code, datasets, tables, or quoted source materials.
2. **Apply Active Rules from `rules/prose-style.md` and `rules/AGENTS.md`**:
   - Rename headings that set up reveals to directly state their content.
   - Rewrite antithesis constructions into two plain sentences or delete the weaker half.
   - Replace borrowed idioms or metaphors used as jargon with the literal claim.
   - Eliminate withheld-information openers, emphasis particles, scare quotes, and dramatic sentence fragments.
   - Replace em dashes, mid-sentence colons, and colon-then-reveal patterns with commas, parentheses, "because", or new sentences.
   - Delete paragraph-final sentences that only restate or dramatize preceding points.
   - Replace copy arguing for the quality of the work with a description of what it does.
   - Expand informal contractions in technical prose.
   - Split sentences longer than 20 words where clarity improves.
   - Remove filler words, abstract hedges, and redundancies.
   - Ensure every sentence opening with "it" or "this" has its referent explicitly named.

## Execution Procedure
1. Read the target file using `read_file`.
2. Draft revisions following the rules above.
3. Show a clear diff to the user before writing.
4. Apply the approved changes using `edit_file` or `write_file`.
