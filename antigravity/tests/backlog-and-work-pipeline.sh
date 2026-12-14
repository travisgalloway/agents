#!/usr/bin/env bash
# backlog-and-work-pipeline.sh — End-to-end tests for backlog-preflight.sh, linear branch stacking,
# local parent resolution, backlog-teardown.sh, pre-commit.sh tree caching, and pre-push.sh act stamp.
set -u
cd "$(dirname "$0")" || exit 1
. ./lib.sh

AGY_ROOT=$(cd .. && pwd)
PREFLIGHT="$AGY_ROOT/scripts/backlog-preflight.sh"
TEARDOWN="$AGY_ROOT/scripts/backlog-teardown.sh"
STAGE_PROCS="$AGY_ROOT/scripts/stage-processes.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agy-pipeline-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
export PATH="$TMP/bin:$PATH"

# Mock gh CLI for issue view
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "issue" ] && [ "${2:-}" = "view" ]; then
  num="${3:-101}"
  if [ "$num" = "101" ]; then
    printf '{"number":101,"title":"Add user export endpoint","body":"Modify src/export.ts and tests/export.test.ts","url":"https://github.com/test/repo/issues/101"}\n'
  elif [ "$num" = "102" ]; then
    printf '{"number":102,"title":"Add CSV formatter to export","body":"Extend src/export.ts","url":"https://github.com/test/repo/issues/102"}\n'
  else
    printf 'OPEN \n'
  fi
  exit 0
fi
exit 0
EOF
chmod +x "$TMP/bin/gh"

# Set up origin + working repo
git init -q --bare "$TMP/origin.git"
git init -q "$TMP/repo"
cd "$TMP/repo" || exit 1
git config user.email "test@example.com"
git config user.name "Test User"
git checkout -q -b main
mkdir -p docs src
cat > docs/feature-matrix.md <<'EOF'
| ID | Feature | Status | Issue |
|---|---|---|---|
| F1 | Export | Planned | #101 |
| F2 | CSV | Planned | #102 |
EOF
cat > docs/test-plan.md <<'EOF'
| ID | Test | Issue |
|---|---|---|
| T1 | Export test | #101 |
| T2 | CSV test | #102 |
EOF
echo "export const v = 1;" > src/export.ts
git add -A && git commit -q -m "chore: initial commit"
git remote add origin "$TMP/origin.git"
git push -q -u origin main
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

section "1. Whole-run preflight (--run-start) & info/exclude installation"
out=$(bash "$PREFLIGHT" 0 --run-start --integration main --tree "$TMP/repo")
assert_eq "run-start preflight exits 0" "0" "$?"
assert_contains "run-start output confirms preflight OK" "$out" "preflight OK (run start)"
assert_rc ".worktrees/ is in .git/info/exclude" 0 grep -qxF '.worktrees/' "$TMP/repo/.git/info/exclude"
assert_rc ".agents/ci-verified is in .git/info/exclude" 0 grep -qxF '.agents/ci-verified' "$TMP/repo/.git/info/exclude"
assert_rc ".agents/act-verified is in .git/info/exclude" 0 grep -qxF '.agents/act-verified' "$TMP/repo/.git/info/exclude"
assert_rc ".planning/ is auto-excluded when untracked" 0 grep -qxF '.planning/' "$TMP/repo/.git/info/exclude"
assert_rc ".agents/swarm-active* is in .git/info/exclude" 0 grep -qxF '.agents/swarm-active*' "$TMP/repo/.git/info/exclude"
assert_rc ".agents/claude-active is in .git/info/exclude" 0 grep -qxF '.agents/claude-active' "$TMP/repo/.git/info/exclude"

section "2. Issue #101 preflight on single run branch (feat/backlog-101-102), preflight.json, and skip_scout"
# Create a warm repo-map cache so skip_scout=1 triggers
map_path=$(cd "$TMP/repo" && bash "$AGY_ROOT/scripts/repo-map.sh" path)
mkdir -p "$(dirname "$map_path")"
printf '<!-- sha: %s -->\n<!-- lsp: tsserver -->\n# Repo Map\n' "$(git -C "$TMP/repo" rev-parse HEAD)" > "$map_path"

out=$(bash "$PREFLIGHT" 101 --integration main --repo test/repo --tree "$TMP/repo" --branch feat/backlog-101-102)
assert_eq "issue 101 preflight exits 0" "0" "$?"
assert_contains "issue 101 preflight sets skip_scout=1" "$out" "skip_scout=1"
assert_eq "HEAD is checked out on feat/backlog-101-102" "feat/backlog-101-102" "$(git -C "$TMP/repo" symbolic-ref --short HEAD)"

pf_101="$TMP/repo/.agents/plans/issue-101.preflight.json"
assert_eq "preflight.json records issue title" "Add user export endpoint" "$(jq -r '.title' "$pf_101")"
assert_eq "preflight.json records feature_matrix line for #101" "3" "$(jq -r '.doc_lines.feature_matrix' "$pf_101")"
assert_contains "preflight.json pre-slices feature_matrix row text for #101" "$(jq -r '.doc_rows.feature_matrix[0]' "$pf_101")" "| F1 | Export | Planned | #101 |"
assert_eq "preflight.json extracts candidate_files" "src/export.ts" "$(jq -r '.candidate_files[0]' "$pf_101")"
assert_eq "preflight.json extracts candidate_tests" "tests/export.test.ts" "$(jq -r '.candidate_tests[0]' "$pf_101")"
assert_eq "preflight.json records base_tip matching main" "$(git -C "$TMP/repo" rev-parse main)" "$(jq -r '.base_tip' "$pf_101")"

# Snapshot processes, make issue #101's commit on feat/backlog-101-102, and tear down with --keep-branch
bash "$STAGE_PROCS" snapshot 101 >/dev/null
sed -i.bak 's/| F1 | Export | Planned | #101 |/| F1 | Export | Shipped | #101 |/' docs/feature-matrix.md && rm -f docs/feature-matrix.md.bak
echo "export const v = 2;" > src/export.ts
git add -A && git commit -q -m "feat(export): add user export endpoint (#101)"
tip_101=$(git rev-parse HEAD)

assert_rc "teardown 101 with --keep-branch stays on feat/backlog-101-102" 0 \
  bash "$TEARDOWN" 101 --integration main --root "$TMP/repo" --branch feat/backlog-101-102 --keep-branch
assert_eq "HEAD stays on feat/backlog-101-102 after --keep-branch teardown" "feat/backlog-101-102" "$(git -C "$TMP/repo" symbolic-ref --short HEAD)"

section "3. Issue #102 on the same single run branch (feat/backlog-101-102) & parent commit guard"
out=$(bash "$PREFLIGHT" 102 --parents 101 --integration main --repo test/repo --tree "$TMP/repo" \
  --branch feat/backlog-101-102)
assert_eq "issue 102 preflight on same run branch with parent 101 committed exits 0" "0" "$?"
assert_contains "guard 8 satisfied via run branch commit" "$out" "guard 8: parents (101) all satisfied"

pf_102="$TMP/repo/.agents/plans/issue-102.preflight.json"
assert_eq "issue 102 base_tip equals issue 101 commit tip on feat/backlog-101-102" "$tip_101" "$(jq -r '.base_tip' "$pf_102")"
assert_contains "issue 102 preflight.json includes recent_run_files from #101" "$(jq -r '.recent_run_files | join(",")' "$pf_102")" "src/export.ts"
assert_contains "issue 102 preflight.json includes recent_run_commits from #101" "$(jq -r '.recent_run_commits[0]' "$pf_102")" "(#101)"
assert_contains "issue 102 already has #101's feature-matrix update on the shared branch" "$(cat docs/feature-matrix.md)" "| F1 | Export | Shipped | #101 |"

# Edit adjacent line F2 in docs/feature-matrix.md on feat/backlog-101-102 as second commit
sed -i.bak 's/| F2 | CSV | Planned | #102 |/| F2 | CSV | Shipped | #102 |/' docs/feature-matrix.md && rm -f docs/feature-matrix.md.bak
echo "export const csv = true;" >> src/export.ts
git add -A && git commit -q -m "feat(export): add CSV formatter (#102)"

bash "$STAGE_PROCS" snapshot 102 >/dev/null
assert_rc "teardown 102 with --keep-branch stays on feat/backlog-101-102" 0 \
  bash "$TEARDOWN" 102 --integration main --root "$TMP/repo" --branch feat/backlog-101-102 --keep-branch
assert_eq "2 commits on feat/backlog-101-102 (1 per issue)" "2" "$(git -C "$TMP/repo" rev-list --count main..feat/backlog-101-102)"

section "4. pre-commit.sh — docs-only skip, rebase-in-progress skip, and last-reviewed-tree hash cache"
PRECOMMIT="$AGY_ROOT/scripts/pre-commit.sh"

# Mock agy CLI that records exact arguments (single line per call) when invoked
cat > "$TMP/bin/agy" <<EOF
#!/usr/bin/env bash
printf 'AGY_CALLED %s\n' "\$(printf '%s' "\$*" | tr '\n' ' ')" >> "$TMP/agy_calls.log"
printf '{"reviewed":true,"summary":"LGTM","findings":[]}\n'
EOF
chmod +x "$TMP/bin/agy"
rm -f "$TMP/agy_calls.log"

git checkout -q feat/backlog-101-102
echo "doc update" >> docs/test-plan.md
git add docs/test-plan.md
out=$(bash "$PRECOMMIT" 2>&1)
assert_eq "pre-commit exits 0 on documentation-only staged change" "0" "$?"
assert_contains "pre-commit logs documentation-only skip" "$out" "documentation-only change; skipping code review"
assert_eq "agy -p was NOT invoked for docs-only change" "0" "$([ -f "$TMP/agy_calls.log" ] && wc -l < "$TMP/agy_calls.log" | tr -d ' ' || echo 0)"
git reset -q HEAD docs/test-plan.md && git checkout -q -- docs/test-plan.md

# Code change: first run calls agy -p and populates .git/info/last-reviewed-tree; second run hits cache!
echo "export const cached = 1;" >> src/export.ts
git add src/export.ts
out1=$(bash "$PRECOMMIT" 2>&1)
assert_eq "first pre-commit on code change exits 0" "0" "$?"
assert_eq "first pre-commit invoked agy -p once" "1" "$(wc -l < "$TMP/agy_calls.log" | tr -d ' ')"
assert_contains "first pre-commit invoked agy -p with default gemini-4-hydrogen-low" "$(head -n 1 "$TMP/agy_calls.log")" "--model gemini-4-hydrogen-low"

out2=$(bash "$PRECOMMIT" 2>&1)
assert_eq "second pre-commit on identical staged tree exits 0" "0" "$?"
assert_contains "second pre-commit hits last-reviewed-tree cache" "$out2" "staged tree already reviewed"
assert_eq "second pre-commit did NOT invoke agy -p again" "1" "$(wc -l < "$TMP/agy_calls.log" | tr -d ' ')"

# Rebase-in-progress skip
mkdir -p "$TMP/repo/.git/rebase-merge"
echo "export const rebase_edit = 2;" >> src/export.ts
git add src/export.ts
out3=$(bash "$PRECOMMIT" 2>&1)
assert_eq "pre-commit during rebase-merge exits 0" "0" "$?"
assert_contains "pre-commit skips review during rebase" "$out3" "rebase in progress; skipping duplicate code review"
rmdir "$TMP/repo/.git/rebase-merge"

# --claude mode (.agents/claude-active): switches pre-commit review to claude-sonnet-5-5-low!
mkdir -p "$TMP/repo/.agents"
printf 'claude\n' > "$TMP/repo/.agents/claude-active"
echo "export const claude_edit = 3;" >> src/export.ts
git add src/export.ts
out4=$(bash "$PRECOMMIT" 2>&1)
assert_eq "pre-commit under .agents/claude-active exits 0" "0" "$?"
assert_contains "pre-commit logs claude-sonnet-5-5-low under --claude" "$out4" "claude-sonnet-5-5-low"
assert_contains "agy -p received --model claude-sonnet-5-5-low" "$(tail -n 1 "$TMP/agy_calls.log")" "--model claude-sonnet-5-5-low"
git reset -q HEAD src/export.ts && git checkout -q -- src/export.ts
bash "$TEARDOWN" 102 --integration main --root "$TMP/repo" --clear-claude >/dev/null
assert_rc "teardown --clear-claude removes .agents/claude-active" 1 test -f "$TMP/repo/.agents/claude-active"
git checkout -q feat/backlog-101-102

section "5. pre-push.sh & run-local-ci.sh — changed-file-scoped CI (docs-only skip, UI-only, API+UI) and no act requirement"
PREPUSH="$AGY_ROOT/scripts/pre-push.sh"
LOCAL_CI="$AGY_ROOT/scripts/run-local-ci.sh"
mkdir -p "$TMP/repo/.agents"
printf '{"ts":%s,"sha":"%s","scope":"api+ui"}\n' "$(date +%s)" "$(git rev-parse HEAD)" > "$TMP/repo/.agents/ci-verified"
out_push=$(printf 'refs/heads/feat/backlog-101-102 %s refs/heads/feat/backlog-101-102 0000000000000000000000000000000000000000\n' "$(git rev-parse HEAD)" | bash "$PREPUSH" 2>&1)
assert_eq "pre-push exits 0 when .agents/ci-verified is fresh for HEAD" "0" "$?"
assert_contains "pre-push logs .agents/ci-verified skip" "$out_push" "local CI already verified for HEAD (.agents/ci-verified)"

# Stale SHA in .agents/ci-verified must NOT count as verified for HEAD
printf '{"ts":%s,"sha":"0000000000000000000000000000000000000000","scope":"api+ui"}\n' "$(date +%s)" > "$TMP/repo/.agents/ci-verified"
out_push_stale=$(printf 'refs/heads/feat/backlog-101-102 %s refs/heads/feat/backlog-101-102 0000000000000000000000000000000000000000\n' "$(git rev-parse HEAD)" | bash "$PREPUSH" 2>&1)
assert_rc "pre-push ignores .agents/ci-verified when SHA does not match HEAD" 1 grep -qF "local CI already verified for HEAD" <<<"$out_push_stale"
rm -f "$TMP/repo/.agents/ci-verified"

# Docs-only branch -> SKIP_CI=1, CI_SCOPE=docs-only
git checkout -q -b docs/test-scope main
mkdir -p openspec/changes/test-feat
echo "# Proposal" > openspec/changes/test-feat/proposal.md
git add -A && git commit -q -m "docs: add proposal"
scope_docs=$(bash "$LOCAL_CI" --base main --list-scope)
assert_contains "docs-only change sets CI_SCOPE=docs-only" "$scope_docs" "CI_SCOPE=docs-only"
assert_contains "docs-only change sets SKIP_CI=1" "$scope_docs" "SKIP_CI=1"

# UI-only branch -> CI_SCOPE=ui, RUN_UI=1, RUN_API=0
git checkout -q -b feat/ui-scope main
mkdir -p ui
echo "export const Btn = () => null;" > ui/Button.tsx
git add -A && git commit -q -m "feat(ui): add button"
scope_ui=$(bash "$LOCAL_CI" --base main --list-scope)
assert_contains "UI-only change sets CI_SCOPE=ui" "$scope_ui" "CI_SCOPE=ui"
assert_contains "UI-only change sets RUN_UI=1" "$scope_ui" "RUN_UI=1"
assert_contains "UI-only change sets RUN_API=0" "$scope_ui" "RUN_API=0"

# API branch on pure backend repo (no ui/ dir) -> CI_SCOPE=api, RUN_API=1, RUN_UI=0; does NOT prematurely stamp .agents/ci-verified
git checkout -q -b feat/api-scope main
mkdir -p api
echo "def handler(): return 200" > api/users.py
git add -A && git commit -q -m "feat(api): add users endpoint"
rm -f "$TMP/repo/.agents/ci-verified"
scope_api=$(bash "$LOCAL_CI" --base main)
assert_contains "API change on backend-only repo sets CI_SCOPE=api" "$scope_api" "CI_SCOPE=api"
assert_contains "API change sets RUN_API=1" "$scope_api" "RUN_API=1"
assert_contains "API change on backend-only repo sets RUN_UI=0" "$scope_api" "RUN_UI=0"
assert_rc "run-local-ci.sh does NOT stamp .agents/ci-verified when no built-in runner ran" 1 test -f "$TMP/repo/.agents/ci-verified"

# When repo has a ui/ directory, API change sets CI_SCOPE=api+ui, RUN_API=1, RUN_UI=1
mkdir -p ui
scope_api_ui=$(bash "$LOCAL_CI" --base main --list-scope)
assert_contains "API change on repo with UI sets CI_SCOPE=api+ui" "$scope_api_ui" "CI_SCOPE=api+ui"
assert_contains "API change on repo with UI sets RUN_UI=1" "$scope_api_ui" "RUN_UI=1"
rmdir ui

bash "$LOCAL_CI" --base main --mark-verified >/dev/null
assert_rc "run-local-ci.sh --mark-verified writes .agents/ci-verified" 0 test -f "$TMP/repo/.agents/ci-verified"

# Next.js pages/api/* classifies as API (RUN_API=1), NOT UI-only; --list-scope does NOT switch HEAD
git checkout -q -b feat/nextjs-api main
mkdir -p pages/api
echo "export default function handler() {}" > pages/api/auth.ts
git add -A && git commit -q -m "feat(api): add nextjs auth route"
git checkout -q main
scope_next=$(bash "$LOCAL_CI" --branch feat/nextjs-api --base main --list-scope)
assert_contains "pages/api/auth.ts sets RUN_API=1" "$scope_next" "RUN_API=1"
assert_eq "--list-scope with --branch does not mutate HEAD" "main" "$(git symbolic-ref --short HEAD)"

# Test fixture *.txt under tests/fixtures/ is NOT classified as docs-only
git checkout -q -b test/fixture-txt main
mkdir -p tests/fixtures
echo "expected" > tests/fixtures/expected.txt
git add -A && git commit -q -m "test: add fixture"
scope_fix=$(bash "$LOCAL_CI" --base main --list-scope)
assert_contains "tests/fixtures/expected.txt sets SKIP_CI=0" "$scope_fix" "SKIP_CI=0"

summary
