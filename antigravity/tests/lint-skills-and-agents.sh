#!/usr/bin/env bash
# lint-skills-and-agents.sh — Static validation of Antigravity skills, agents, rules, scripts, and plugin.
set -u
cd "$(dirname "$0")" || exit 1
. ./lib.sh

AGY_ROOT=$(cd .. && pwd)

SKILL_KEYS="name description"
AGENT_KEYS="name description subagent mainAgent model commandExecutionPolicy tools skills"
RULE_KEYS="trigger description globs"

fm_keys() {
  awk '
    NR==1 && $0!="---" { exit }
    NR==1 { infm=1; next }
    infm && $0=="---" { exit }
    infm && /^[[:space:]]*#/ { next }
    infm && /^[[:space:]]*$/ { next }
    infm && /^[^[:space:]#][^:]*:/ { sub(/:.*/,""); print }
  ' "$1"
}

body_bytes() {
  awk '
    NR==1 && $0=="---" { infm=1; next }
    infm && $0=="---" { infm=0; next }
    !infm { print }
  ' "$1" | wc -c | tr -d ' '
}

section "1. Skills frontmatter & 24,000-byte body limit"
skill_count=0
for f in "$AGY_ROOT"/skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  skill_count=$((skill_count + 1))
  sname=$(basename "$(dirname "$f")")
  keys=$(fm_keys "$f")
  if [ -z "$keys" ]; then
    bad "skills/$sname/SKILL.md: missing YAML frontmatter"
    continue
  fi
  bad_k=""
  for k in $keys; do
    case " $SKILL_KEYS " in *" $k "*) ;; *) bad_k="$bad_k $k" ;; esac
  done
  if [ -n "$bad_k" ]; then
    bad "skills/$sname/SKILL.md: undocumented frontmatter key(s):$bad_k"
  else
    ok "skills/$sname/SKILL.md frontmatter valid"
  fi

  bbytes=$(body_bytes "$f")
  if [ "$bbytes" -le 24000 ]; then
    ok "skills/$sname/SKILL.md body size ($bbytes <= 24000 bytes)"
  else
    bad "skills/$sname/SKILL.md body exceeds 24000-byte Antigravity limit ($bbytes bytes)"
  fi
done
assert_eq "all 24 skills present and checked" "24" "$skill_count"
assert_rc "skills/qa/SKILL.md exists and enforces adversarial verification + honest verdicts" 0 grep -qF "BLIND" "$AGY_ROOT/skills/qa/SKILL.md"
assert_rc "skills/qa/references/repo-archetypes.md exists" 0 test -f "$AGY_ROOT/skills/qa/references/repo-archetypes.md"
assert_rc "skills/qa/references/adversarial-and-formal.md exists" 0 test -f "$AGY_ROOT/skills/qa/references/adversarial-and-formal.md"
assert_rc "skills/qa/references/workflow-docs-oracle.md exists" 0 test -f "$AGY_ROOT/skills/qa/references/workflow-docs-oracle.md"
assert_rc "skills/work-spec/SKILL.md exists and covers propose -> apply -> code-review -> archive+sync" 0 grep -qF "openspec validate --specs" "$AGY_ROOT/skills/work-spec/SKILL.md"
assert_rc "skills/work-spec/references/docs-and-adversarial-verification.md exists" 0 test -f "$AGY_ROOT/skills/work-spec/references/docs-and-adversarial-verification.md"
assert_rc "skills/work-spec/SKILL.md includes adversarial flow verification and workflow docs" 0 grep -qF "docs-and-adversarial-verification.md" "$AGY_ROOT/skills/work-spec/SKILL.md"
assert_rc "skills/backlog-spec/SKILL.md exists and enforces worktrees + ledger + swarm opt-in" 0 grep -qF "_spec-backlog-ledger.jsonl" "$AGY_ROOT/skills/backlog-spec/SKILL.md"
assert_rc "skills/backlog-spec/SKILL.md includes adversarial flow verification and workflow docs" 0 grep -qF "docs-and-adversarial-verification.md" "$AGY_ROOT/skills/backlog-spec/SKILL.md"

section "2. Agents frontmatter, model tiers, no send_message, and skill references"
agent_count=0
for f in "$AGY_ROOT"/agents/*.md; do
  [ -f "$f" ] || continue
  agent_count=$((agent_count + 1))
  aname=$(basename "$f")
  keys=$(fm_keys "$f")
  if [ -z "$keys" ]; then
    bad "agents/$aname: missing YAML frontmatter"
    continue
  fi
  bad_k=""
  for k in $keys; do
    case " $AGENT_KEYS " in *" $k "*) ;; *) bad_k="$bad_k $k" ;; esac
  done
  if [ -n "$bad_k" ]; then
    bad "agents/$aname: undocumented frontmatter key(s):$bad_k"
  else
    ok "agents/$aname frontmatter keys valid"
  fi

  model=$(awk 'NR==1{next} /^---$/{exit} /^model:/{sub(/^model:[[:space:]]*/,""); print; exit}' "$f")
  case "$model" in
    flash|pro|flash_lite|inherit) ok "agents/$aname model '$model' is valid" ;;
    *) bad "agents/$aname invalid model '$model'" ;;
  esac

  if awk 'NR==1{next} /^---$/{exit} /^[[:space:]]*-[[:space:]]*send_message([[:space:]]|$)/{found=1} END{exit !found}' "$f"; then
    bad "agents/$aname includes send_message in tools (causes duplicate <SYSTEM_MESSAGE> wakeups)"
  else
    ok "agents/$aname omits send_message from tools"
  fi

  # Verify referenced skills exist
  for sref in $(awk 'NR==1{next} /^---$/{exit} /^skills:/{ins=1;next} ins && /^[^[:space:]]/{ins=0} ins && /^[[:space:]]*-/{sub(/^[[:space:]]*-[[:space:]]*/,""); print}' "$f"); do
    if [ -f "$AGY_ROOT/$sref/SKILL.md" ]; then
      ok "agents/$aname skill ref '$sref/SKILL.md' exists"
    else
      bad "agents/$aname references missing skill '$sref/SKILL.md'"
    fi
  done
done
assert_eq "all 8 agents present and checked (including work-exec-neon and work-exec-carbon)" "8" "$agent_count"
assert_rc "agents/work-exec-neon.md exists for Neon complex/architectural tier" 0 test -f "$AGY_ROOT/agents/work-exec-neon.md"
assert_rc "agents/work-exec-carbon.md exists for user-approved Carbon tier" 0 test -f "$AGY_ROOT/agents/work-exec-carbon.md"
assert_rc "skills/work/references/swarm-execution.md exists" 0 test -f "$AGY_ROOT/skills/work/references/swarm-execution.md"
assert_rc "skills/work/references/e2e-delivery.md exists" 0 test -f "$AGY_ROOT/skills/work/references/e2e-delivery.md"
assert_rc "skills/audit/references/swarm-audit.md exists" 0 test -f "$AGY_ROOT/skills/audit/references/swarm-audit.md"
assert_rc "scripts/pre-commit.sh omits phase_act (act pre-commit removed)" 1 grep -qF "phase_act" "$AGY_ROOT/scripts/pre-commit.sh"
assert_rc "commit/SKILL.md runs /code-review and remediates findings" 0 grep -qF "Run \`/code-review\` & Remediate All Findings" "$AGY_ROOT/skills/commit/SKILL.md"
assert_rc "pr/SKILL.md runs /code-review and remediates findings" 0 grep -qF "\`/code-review\`, & Remediate All Findings" "$AGY_ROOT/skills/pr/SKILL.md"
assert_rc "audit/SKILL.md creates native GitHub sub-issues" 0 grep -qF "sub_issues" "$AGY_ROOT/skills/audit/SKILL.md"
assert_rc "closure-audit/SKILL.md creates native GitHub sub-issues" 0 grep -qF "sub_issues" "$AGY_ROOT/skills/closure-audit/SKILL.md"
for as in audit closure-audit api-audit design-audit requirements-audit ux-audit; do
  assert_rc "skills/$as/SKILL.md uses artifact review gate (RequestFeedback: true)" 0 grep -qF "RequestFeedback: true" "$AGY_ROOT/skills/$as/SKILL.md"
  assert_rc "skills/$as/SKILL.md explicitly prohibits ask_question at Step 6" 0 grep -qF "Do NOT call \`ask_question\`" "$AGY_ROOT/skills/$as/SKILL.md"
  assert_rc "skills/$as/SKILL.md omits old print-and-ask_question gate" 1 grep -qF "Print the proposal and call \`ask_question\`" "$AGY_ROOT/skills/$as/SKILL.md"
done
assert_rc "decomposition.md pairs new issues/stories with OpenSpec delta when openspec/ exists" 0 grep -qF "OpenSpec Delta Pairing" "$AGY_ROOT/skills/feature-closure/references/decomposition.md"
assert_rc "e2e-delivery.md pairs new issues/stories with OpenSpec delta when openspec/ exists" 0 grep -qF "Mandatory OpenSpec Delta Pairing" "$AGY_ROOT/skills/work/references/e2e-delivery.md"
assert_rc "AGENTS.md enforces Swarm as strictly opt-in via --swarm" 0 grep -qF "Strictly opt-in via \`--swarm\`" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "AGENTS.md enforces mandatory subagent teardown on completion" 0 grep -qF "Mandatory subagent teardown" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "AGENTS.md enforces creating git worktrees in <repo>/.worktrees/" 0 grep -qF "<repo>/.worktrees/" "$AGY_ROOT/rules/AGENTS.md"
for sf in "$AGY_ROOT"/skills/*/SKILL.md; do
  [ -f "$sf" ] || continue
  if grep -qF "invoke_subagent" "$sf"; then
    sname=$(basename "$(dirname "$sf")")
    assert_rc "skills/$sname/SKILL.md pairs invoke_subagent with manage_subagents teardown" 0 grep -qF "manage_subagents" "$sf"
  fi
done
assert_rc "work/SKILL.md supports --swarm opt-in flag and never auto-enables from parallel=N" 0 grep -qF "**never** sets \`{use_swarm}\` on its own" "$AGY_ROOT/skills/work/SKILL.md"
assert_rc "backlog/SKILL.md supports --swarm opt-in flag and never auto-enables from parallel=N" 0 grep -qF "**never** sets \`{use_swarm}\` on its own" "$AGY_ROOT/skills/backlog/SKILL.md"
assert_rc "ci/SKILL.md does not auto-spawn swarm on >=3 failing jobs" 1 grep -qF "≥3 distinct failing jobs" "$AGY_ROOT/skills/ci/SKILL.md"
assert_rc "AGENTS.md documents --claude Sonnet 5.5 and Opus 5.5 routing" 0 grep -qF "claude-opus-5-5-medium" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "AGENTS.md enforces single-branch execution (no PR stacks)" 0 grep -qF "Do NOT use PR stacks" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "work/SKILL.md ships single PR via ship-branch.sh --branch (no --stack)" 1 grep -qF "ship-branch.sh --stack" "$AGY_ROOT/skills/work/SKILL.md"
assert_rc "backlog/SKILL.md ships single PR via ship-branch.sh --branch (no --stack)" 1 grep -qF "ship-branch.sh --stack" "$AGY_ROOT/skills/backlog/SKILL.md"
assert_rc "work-exec.md defaults to model: inherit (Gemini 4 Hydrogen High)" 0 grep -qxF "model: inherit" "$AGY_ROOT/agents/work-exec.md"
assert_rc "work-exec-neon.md defaults to model: inherit (Gemini 4 Neon Medium / High)" 0 grep -qxF "model: inherit" "$AGY_ROOT/agents/work-exec-neon.md"
assert_rc "AGENTS.md documents Gemini 4 Neon default & Hydrogen delegation" 0 grep -qF "gemini-4-neon-medium" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "AGENTS.md documents Gemini 4 Hydrogen delegation" 0 grep -qF "gemini-4-hydrogen-high" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "AGENTS.md gates Gemini 4 Carbon behind explicit user approval" 0 grep -qF "Mandatory User Approval Gate for Gemini 4 Carbon" "$AGY_ROOT/rules/AGENTS.md"
assert_rc "scripts/pre-commit.sh defaults to gemini-4-hydrogen-low with gemini-4-neon-medium fallback" 0 grep -qF "gemini-4-neon-medium" "$AGY_ROOT/scripts/pre-commit.sh"
assert_rc "work-exec*.md does not preload unused skills/pr" 1 grep -qF "skills/pr" "$AGY_ROOT/agents/work-exec.md" "$AGY_ROOT/agents/work-exec-neon.md" "$AGY_ROOT/agents/work-exec-carbon.md"
assert_rc "work/SKILL.md supports --claude flag" 0 grep -qF "Strip \`--claude\` or \`claude\`" "$AGY_ROOT/skills/work/SKILL.md"
assert_rc "backlog/SKILL.md supports --claude flag" 0 grep -qF "\`--claude\` or \`claude\`" "$AGY_ROOT/skills/backlog/SKILL.md"
for ia in work-scout.md work-plan.md work-exec.md work-exec-neon.md work-exec-carbon.md remediator.md code-reviewer.md debugger.md; do
  assert_rc "agents/$ia uses model: inherit for Neon/Hydrogen/Carbon/--claude session model inheritance" 0 grep -qxF "model: inherit" "$AGY_ROOT/agents/$ia"
done

section "3. Rules frontmatter"
rule_count=0
for f in "$AGY_ROOT"/rules/*.md; do
  [ -f "$f" ] || continue
  rule_count=$((rule_count + 1))
  rname=$(basename "$f")
  keys=$(fm_keys "$f")
  bad_k=""
  for k in $keys; do
    case " $RULE_KEYS " in *" $k "*) ;; *) bad_k="$bad_k $k" ;; esac
  done
  if [ -n "$keys" ] && [ -z "$bad_k" ]; then
    ok "rules/$rname frontmatter valid"
  else
    bad "rules/$rname invalid frontmatter:$bad_k"
  fi
done
assert_eq "all 7 rules present and checked" "7" "$rule_count"
assert_rc "rules/qa.md exists and enforces evidence-over-assertion + anti-rubber-stamp" 0 grep -qF "Evidence-Over-Assertion" "$AGY_ROOT/rules/qa.md"

section "4. Scripts syntax (bash -n), executable bits, and reference integrity"
script_count=0
for s in "$AGY_ROOT"/scripts/*.sh "$AGY_ROOT"/scripts/hooks/*.sh "$AGY_ROOT"/scripts/lib/*.sh; do
  [ -f "$s" ] || continue
  script_count=$((script_count + 1))
  rel="${s#"$AGY_ROOT"/}"
  if [ -x "$s" ]; then
    ok "$rel is executable"
  else
    bad "$rel is NOT executable (chmod +x missing)"
  fi
  assert_rc "$rel passes bash -n" 0 bash -n "$s"
done

# Verify every script path referenced in skills/, agents/, rules/, and hooks.json exists in scripts/
for ref in $(grep -rhoE 'workflow-suite/scripts/[A-Za-z0-9_./-]+\.sh' "$AGY_ROOT"/skills "$AGY_ROOT"/agents "$AGY_ROOT"/rules "$AGY_ROOT"/hooks.json 2>/dev/null | sort -u); do
  sub="${ref#workflow-suite/}"
  if [ -f "$AGY_ROOT/$sub" ]; then
    ok "referenced script '$sub' exists on disk"
  else
    bad "referenced script '$sub' is MISSING on disk"
  fi
done

# Ensure docs/parked-findings.md has been completely eliminated from skills, agents, rules, scripts, and templates
parked_hits=$(grep -rn "parked-findings" "$AGY_ROOT"/skills "$AGY_ROOT"/agents "$AGY_ROOT"/rules "$AGY_ROOT"/scripts "$AGY_ROOT"/templates 2>/dev/null | wc -l | tr -d ' ')
assert_eq "zero references to eliminated docs/parked-findings.md across skills/agents/rules/scripts/templates" "0" "$parked_hits"

section "5. agy plugin validate --strict"
if command -v agy >/dev/null 2>&1; then
  assert_rc "agy plugin validate --strict passes" 0 agy plugin validate "$AGY_ROOT" --strict
else
  bad "agy CLI not found on PATH"
fi

summary
