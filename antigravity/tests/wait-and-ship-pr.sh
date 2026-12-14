#!/usr/bin/env bash
# wait-and-ship-pr.sh — Tests for wait-pr-checks.sh (stuck IN_PROGRESS webhook, fail-fast CI,
# unresolved review threads, --checks-only) and ship-branch.sh (stacked --onto rebase, PR creation,
# squash-merge, and branch teardown).
set -u
cd "$(dirname "$0")" || exit 1
. ./lib.sh

AGY_ROOT=$(cd .. && pwd)
WAIT_SCRIPT="$AGY_ROOT/scripts/wait-pr-checks.sh"
SHIP_SCRIPT="$AGY_ROOT/scripts/ship-branch.sh"
RESOLVE_SCRIPT="$AGY_ROOT/scripts/resolve-review-thread.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agy-wait-ship-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
export PATH="$TMP/bin:$PATH"

section "1. wait-pr-checks.sh — stuck IN_PROGRESS CheckRun webhook with conclusion=SUCCESS (PR #576 bug)"

cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "api graphql")
    if [ "${MOCK_MODE:-}" = "stuck_webhook_with_conclusion" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":576,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/576-test","headRefOid":"abc1234",
  "reviewThreads":{"nodes":[]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"TypeScript-Only Check","status":"IN_PROGRESS","conclusion":"SUCCESS","completedAt":"2026-04-16T23:22:37Z","detailsUrl":"https://github.com/o/r/actions/runs/100/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":100,"workflow":{"name":"CI"}}}},
    {"__typename":"CheckRun","name":"CI Success","status":"COMPLETED","conclusion":"SUCCESS","completedAt":"2026-04-16T23:24:42Z","detailsUrl":"https://github.com/o/r/actions/runs/100/job/2","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":100,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif [ "${MOCK_MODE:-}" = "stuck_webhook_null_conclusion" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":577,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/577-test","headRefOid":"def5678",
  "reviewThreads":{"nodes":[]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Lint","status":"IN_PROGRESS","conclusion":null,"completedAt":null,"detailsUrl":"https://github.com/o/r/actions/runs/999/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":999,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif [ "${MOCK_MODE:-}" = "fail_fast" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":578,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED",
  "headRefName":"feat/578-test","headRefOid":"9999999",
  "reviewThreads":{"nodes":[]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Lint","status":"COMPLETED","conclusion":"FAILURE","completedAt":"2026-04-16T23:22:37Z","detailsUrl":"https://github.com/o/r/actions/runs/777/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":777,"workflow":{"name":"CI"}}}},
    {"__typename":"CheckRun","name":"Slow E2E","status":"IN_PROGRESS","conclusion":null,"completedAt":null,"detailsUrl":"https://github.com/o/r/actions/runs/777/job/2","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":777,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif printf '%s ' "$@" | grep -q 'resolveReviewThread'; then
      echo '{"data":{"resolveReviewThread":{"thread":{"id":"PRRT_RESOLVED","isResolved":true}}}}'
      exit 0
    elif [ "${MOCK_MODE:-}" = "copilot_reviews" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":580,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/580-copilot","headRefOid":"aaabbbc",
  "reviewThreads":{"nodes":[
    {"id":"PRRT_CP_1","isResolved":false,"isOutdated":false,"path":"src/f201.ts","line":1,"comments":{"nodes":[{"databaseId":901,"body":"Nit: consider renaming variable","author":{"login":"copilot-pull-request-reviewer"}}]}},
    {"id":"PRRT_CP_2","isResolved":false,"isOutdated":false,"path":"src/f201.ts","line":10,"comments":{"nodes":[{"databaseId":902,"body":"Missing null guard before dereferencing response.data","author":{"login":"copilot-pull-request-reviewer"}}]}}
  ]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Test","status":"COMPLETED","conclusion":"SUCCESS","completedAt":"2026-04-16T23:22:37Z","detailsUrl":"https://github.com/o/r/actions/runs/889/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":889,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif [ "${MOCK_MODE:-}" = "ci_failed_and_reviews" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":581,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/581-both","headRefOid":"4445556",
  "reviewThreads":{"nodes":[
    {"id":"PRRT_BOTH_1","isResolved":false,"isOutdated":false,"path":"src/handler.ts","line":18,"comments":{"nodes":[{"databaseId":21,"body":"Handle empty payload","author":{"login":"reviewer1"}}]}}
  ]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Lint","status":"COMPLETED","conclusion":"FAILURE","completedAt":"2026-04-16T23:22:37Z","detailsUrl":"https://github.com/o/r/actions/runs/911/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":911,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif [ "${MOCK_MODE:-}" = "pending_ci_and_reviews" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":582,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/582-pending","headRefOid":"7778889",
  "reviewThreads":{"nodes":[
    {"id":"PRRT_PEND_1","isResolved":false,"isOutdated":false,"path":"src/view.swift","line":9,"comments":{"nodes":[{"databaseId":22,"body":"Avoid force unwrap","author":{"login":"reviewer2"}}]}}
  ]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Slow E2E","status":"IN_PROGRESS","conclusion":null,"completedAt":null,"detailsUrl":"https://github.com/o/r/actions/runs/912/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":912,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    elif [ "${MOCK_MODE:-}" = "unresolved_reviews" ]; then
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{
  "number":579,"state":"OPEN","merged":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
  "headRefName":"feat/579-test","headRefOid":"1112223",
  "reviewThreads":{"nodes":[
    {"id":"PRRT_1","isResolved":false,"isOutdated":false,"path":"src/api.ts","line":42,"comments":{"nodes":[{"databaseId":10,"body":"Please validate null input here","author":{"login":"reviewer1"}}]}}
  ]},
  "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS","contexts":{"nodes":[
    {"__typename":"CheckRun","name":"Test","status":"COMPLETED","conclusion":"SUCCESS","completedAt":"2026-04-16T23:22:37Z","detailsUrl":"https://github.com/o/r/actions/runs/888/job/1","checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":888,"workflow":{"name":"CI"}}}}
  ]}}}}]}
}}}}
JSON
      exit 0
    fi
    ;;
  "run view")
    echo '{"status":"completed","conclusion":"success"}'
    exit 0
    ;;
  "pr list")
    echo ''
    exit 0
    ;;
  "pr create")
    # Record base and head passed to gh pr create (one line per call)
    mock_root="$(cd "$(dirname "$0")/.." && pwd)"
    echo "create" >> "$mock_root/gh_pr_creates.log"
    count=$(wc -l < "$mock_root/gh_pr_creates.log" | tr -d ' ')
    echo "https://github.com/test/repo/pull/$((200 + count))"
    exit 0
    ;;
  "pr edit")
    mock_root="$(cd "$(dirname "$0")/.." && pwd)"
    echo "PR_EDIT_ARGS: $*" >> "$mock_root/gh_pr_edits.log"
    exit 0
    ;;
  "pr merge")
    exit 0
    ;;
  "api -X")
    mock_root="$(cd "$(dirname "$0")/.." && pwd)"
    echo "API_POST: $*" >> "$mock_root/gh_replies.log"
    exit 0
    ;;
  "pr comment")
    mock_root="$(cd "$(dirname "$0")/.." && pwd)"
    echo "PR_COMMENT: $*" >> "$mock_root/gh_pr_comments.log"
    exit 0
    ;;
  "pr view")
    if printf '%s ' "$@" | grep -q 'state'; then
      echo "MERGED"
    else
      echo '{"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN"}'
    fi
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$TMP/bin/gh"

out=$(MOCK_MODE=stuck_webhook_with_conclusion bash "$WAIT_SCRIPT" 576 --repo test/repo --timeout 5)
assert_eq "exits 0 immediately when stuck IN_PROGRESS CheckRun has conclusion=SUCCESS" "0" "$?"
assert_contains "reports all checks passing (2/2)" "$out" "READY: PR #576 — all checks passing (2/2)"

section "2. wait-pr-checks.sh — stuck IN_PROGRESS CheckRun with null conclusion resolved via gh run view"

out=$(MOCK_MODE=stuck_webhook_null_conclusion bash "$WAIT_SCRIPT" 577 --repo test/repo --timeout 5)
assert_eq "exits 0 when parent workflow run 999 is completed/success" "0" "$?"
assert_contains "reports READY for PR #577" "$out" "READY: PR #577"

section "3. wait-pr-checks.sh — fail-fast on first failing job while Slow E2E is still IN_PROGRESS"

out=$(MOCK_MODE=fail_fast bash "$WAIT_SCRIPT" 578 --repo test/repo --timeout 5 2>&1)
assert_eq "exits 2 immediately on first failing job" "2" "$?"
assert_contains "prints failing check name and run_id=777" "$out" "run_id=777"

section "4. wait-pr-checks.sh — unresolved review threads (exit 3 vs --checks-only exit 0)"

out=$(MOCK_MODE=unresolved_reviews bash "$WAIT_SCRIPT" 579 --repo test/repo --timeout 5 2>&1)
assert_eq "exits 3 when unresolved review thread exists" "3" "$?"
assert_contains "prints unresolved thread path and line" "$out" "src/api.ts:42 (@reviewer1)"

out=$(MOCK_MODE=unresolved_reviews bash "$WAIT_SCRIPT" 579 --repo test/repo --checks-only --timeout 5 2>&1)
assert_eq "exits 0 when --checks-only is passed" "0" "$?"

section "4b. wait-pr-checks.sh — combined CI_FAILED + REVIEWS_PENDING and fail-fast reviews during pending CI"

out=$(MOCK_MODE=ci_failed_and_reviews bash "$WAIT_SCRIPT" 581 --repo test/repo --timeout 5 2>&1)
assert_eq "exits 2 when both CI_FAILED and REVIEWS_PENDING exist" "2" "$?"
assert_contains "prints CI_FAILED run_id=911" "$out" "run_id=911"
assert_contains "also prints REVIEWS_PENDING so both are batched in one push" "$out" "REVIEWS_PENDING: PR #581"
assert_contains "includes unresolved thread path src/handler.ts:18" "$out" "src/handler.ts:18 (@reviewer1)"

out=$(MOCK_MODE=pending_ci_and_reviews bash "$WAIT_SCRIPT" 582 --repo test/repo --timeout 5 2>&1)
assert_eq "exits 3 immediately on unresolved reviews even while CI is still pending" "3" "$?"
assert_contains "prints unresolved thread src/view.swift:9 without waiting for pending CI" "$out" "src/view.swift:9 (@reviewer2)"

section "5. ship-branch.sh — stacked --onto rebase after squash-merge + PR creation + automerge"

git init -q --bare "$TMP/origin.git"
git init -q "$TMP/repo"
cd "$TMP/repo" || exit 1
git config user.email "test@example.com"
git config user.name "Test User"
git checkout -q -b main
mkdir -p docs src .agents/plans
printf '| F1 | Planned |\n| F2 | Planned |\n' > docs/feature-matrix.md
echo "v0" > src/app.ts
git add -A && git commit -q -m "initial"
git remote add origin "$TMP/origin.git"
git push -q -u origin main
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

# Branch 101 makes 2 commits editing docs/feature-matrix.md row 1
git checkout -q -b feat/101-first main
printf '| F1 | Step 1 |\n| F2 | Planned |\n' > docs/feature-matrix.md
git add -A && git commit -q -m "feat: 101 part 1"
printf '| F1 | Shipped |\n| F2 | Planned |\n' > docs/feature-matrix.md
echo "v1" > src/app.ts
git add -A && git commit -q -m "feat: 101 part 2"
tip_101=$(git rev-parse HEAD)

# Branch 102 stacks on top of feat/101-first (base_tip = tip_101) and edits row 2 of docs/feature-matrix.md
git checkout -q -b feat/102-second feat/101-first
printf '{"issue":102,"title":"Add second feature","base_tip":"%s"}\n' "$tip_101" > .agents/plans/issue-102.preflight.json
printf '| F1 | Shipped |\n| F2 | Shipped |\n' > docs/feature-matrix.md
echo "v2" > src/app2.ts
git add docs/feature-matrix.md src/app2.ts && git commit -q -m "feat: 102 implementation"

# Now simulate GitHub squash-merging PR #101 into origin/main as a single new commit!
git checkout -q main
printf '| F1 | Shipped |\n| F2 | Planned |\n' > docs/feature-matrix.md
echo "v1" > src/app.ts
git add -A && git commit -q -m "feat: 101 squash merged (#101)"
git push -q origin main

# Write .agents/act-verified so pre-push.sh is satisfied
printf '{"ts":%s,"sha":"%s"}\n' "$(date +%s)" "$tip_101" > .agents/act-verified

# Run ship-branch.sh for issue 102 with --automerge!
out=$(MOCK_MODE=stuck_webhook_with_conclusion bash "$SHIP_SCRIPT" 102 \
  --branch feat/102-second --integration main --repo test/repo --automerge 2>&1)
rc=$?
assert_eq "ship-branch.sh --automerge exits 0 after stacked rebase + merge" "0" "$rc"
assert_contains "ship-branch.sh opens PR #201" "$out" "PR_OPEN: #201"
assert_contains "ship-branch.sh completes SHIPPED_AND_MERGED" "$out" "SHIPPED_AND_MERGED: issue=#102 pr=#201"
assert_eq "merged local branch feat/102-second was deleted" "" "$(git branch --list feat/102-second)"

section "6. ship-branch.sh — single run branch with multiple issue commits (--issues 201,202,203) opens ONE PR and merges"
rm -f "$TMP/gh_pr_creates.log" "$TMP/gh_pr_edits.log"

git checkout -q main
git branch -D feat/101-first 2>/dev/null || true

# Build a single run branch with 3 commits (1 per issue: #201, #202, #203)
base_run=$(git rev-parse main)
git checkout -q -b feat/backlog-201-203 main
echo "201" > src/f201.ts && git add src/f201.ts && git commit -q -m "feat: implement 201 (#201)"
printf '{"issue":201,"title":"Feature 201","base_tip":"%s"}\n' "$base_run" > .agents/plans/issue-201.preflight.json

echo "202" > src/f202.ts && git add src/f202.ts && git commit -q -m "feat: implement 202 (#202)"
printf '{"issue":202,"title":"Feature 202","base_tip":"%s"}\n' "$(git rev-parse HEAD~1)" > .agents/plans/issue-202.preflight.json

echo "203" > src/f203.ts && git add src/f203.ts && git commit -q -m "feat: implement 203 (#203)"
printf '{"issue":203,"title":"Feature 203","base_tip":"%s"}\n' "$(git rev-parse HEAD~1)" > .agents/plans/issue-203.preflight.json

out_single=$(MOCK_MODE=stuck_webhook_with_conclusion bash "$SHIP_SCRIPT" \
  --branch feat/backlog-201-203 --issues 201,202,203 \
  --integration main --repo test/repo --automerge 2>&1)
assert_eq "ship-branch.sh --branch feat/backlog-201-203 --issues 201,202,203 exits 0" "0" "$?"
assert_eq "opened exactly 1 PR for the entire 3-issue run" "1" "$(wc -l < "$TMP/gh_pr_creates.log" | tr -d ' ')"
assert_contains "single PR opened with base=main head=feat/backlog-201-203" "$out_single" "base=main head=feat/backlog-201-203"
assert_contains "reports SHIPPED_AND_MERGED for issue #201" "$out_single" "SHIPPED_AND_MERGED: issue=#201"
assert_contains "reports SHIPPED_AND_MERGED for issue #202" "$out_single" "SHIPPED_AND_MERGED: issue=#202"
assert_contains "reports SHIPPED_AND_MERGED for issue #203" "$out_single" "SHIPPED_AND_MERGED: issue=#203"
assert_eq "local run branch feat/backlog-201-203 deleted after merge" "" "$(git branch --list 'feat/backlog-201-203')"

section "7. Copilot review judging, thread resolution (resolve-review-thread.sh), and follow-up PR automerging"
rm -f "$TMP/gh_replies.log" "$TMP/gh_pr_comments.log" .agents/copilot-followups.jsonl .agents/reviews-pending-*.json

# 7a. wait-pr-checks.sh detects Copilot review threads, saves .agents/reviews-pending-580.json, and flags copilot=true
out_cp=$(MOCK_MODE=copilot_reviews bash "$WAIT_SCRIPT" 580 --repo test/repo --timeout 5 2>&1)
assert_eq "wait-pr-checks.sh exits 3 on unresolved Copilot review threads" "3" "$?"
assert_contains "wait-pr-checks.sh reports copilot=2" "$out_cp" "copilot=2"
assert_contains "wait-pr-checks.sh prints thread_id=PRRT_CP_1 and copilot=true" "$out_cp" "thread_id=PRRT_CP_1 comment_id=901 copilot=true"
assert_eq "saves .agents/reviews-pending-580.json with 2 threads" "2" "$(jq 'length' .agents/reviews-pending-580.json)"

# 7b. Judge thread 1 as skipped (invalid nit) and thread 2 as valid-followup via resolve-review-thread.sh
out_res1=$(bash "$RESOLVE_SCRIPT" \
  --pr 580 --repo test/repo --thread-id PRRT_CP_1 \
  --disposition skipped --reason "Variable name matches existing domain model" 2>&1)
assert_eq "resolve-review-thread.sh --disposition skipped exits 0" "0" "$?"
assert_contains "reports THREAD_RESOLVED disposition=skipped" "$out_res1" "THREAD_RESOLVED: pr=#580 thread=PRRT_CP_1 disposition=skipped"
assert_eq "1 thread remains in .agents/reviews-pending-580.json" "1" "$(jq 'length' .agents/reviews-pending-580.json)"

out_res2=$(bash "$RESOLVE_SCRIPT" \
  --pr 580 --repo test/repo --thread-id PRRT_CP_2 \
  --disposition valid-followup --reason "Add null guard before reading response.data" 2>&1)
assert_eq "resolve-review-thread.sh --disposition valid-followup exits 0" "0" "$?"
assert_contains "reports THREAD_RESOLVED disposition=valid-followup" "$out_res2" "disposition=valid-followup queued=.agents/copilot-followups.jsonl"
assert_eq ".agents/reviews-pending-580.json removed when all threads resolved" "0" "$([ -f .agents/reviews-pending-580.json ] && echo 1 || echo 0)"
assert_eq ".agents/copilot-followups.jsonl has 1 valid finding" "1" "$(wc -l < .agents/copilot-followups.jsonl | tr -d ' ')"
assert_eq "queued finding auto-populated path from reviews-pending JSON" "src/f201.ts" "$(jq -r '.path' .agents/copilot-followups.jsonl)"
assert_contains "posted reply for both comments via gh api" "$(cat "$TMP/gh_replies.log")" "comments/902/replies"

# 7c. Shipping primary branch when .agents/copilot-followups.jsonl is non-empty merges the primary PR and exits 5 (COPILOT_FOLLOWUP_REQUIRED)
git checkout -q -b feat/580-copilot main
echo "580" > src/f580.ts && git add src/f580.ts && git commit -q -m "feat: 580"
out_primary=$(MOCK_MODE=stuck_webhook_with_conclusion bash "$SHIP_SCRIPT" 580 \
  --branch feat/580-copilot --integration main --repo test/repo --automerge 2>&1)
rc_primary=$?
assert_eq "ship-branch.sh exits 5 (COPILOT_FOLLOWUP_REQUIRED) after merging primary PR" "5" "$rc_primary"
assert_contains "primary PR merged before signaling follow-up required" "$out_primary" "SHIPPED_AND_MERGED: issue=#580"
assert_contains "signals COPILOT_FOLLOWUP_REQUIRED with finding details" "$out_primary" "COPILOT_FOLLOWUP_REQUIRED: 1 valid Copilot review finding(s)"

# 7d. Create and ship the follow-up PR (fix/copilot-review-followup-580) via ship-branch.sh --followup-file
git checkout -q -b fix/copilot-review-followup-580 main
echo "580-fixed-null-guard" > src/f580.ts && git add src/f580.ts && git commit -q -m "fix: address Copilot review findings from #580"
out_followup=$(MOCK_MODE=stuck_webhook_with_conclusion bash "$SHIP_SCRIPT" \
  --branch fix/copilot-review-followup-580 --integration main --repo test/repo \
  --followup-file .agents/copilot-followups.jsonl --automerge 2>&1)
rc_followup=$?
assert_eq "ship-branch.sh --followup-file exits 0 after merging follow-up PR" "0" "$rc_followup"
assert_contains "reports COPILOT_FOLLOWUP_MERGED" "$out_followup" "COPILOT_FOLLOWUP_MERGED:"
assert_eq ".agents/copilot-followups.jsonl deleted after follow-up PR merges" "0" "$([ -f .agents/copilot-followups.jsonl ] && echo 1 || echo 0)"
assert_contains "posts linking comment back onto original PR #580" "$(cat "$TMP/gh_pr_comments.log")" "PR_COMMENT: pr comment 580"

summary
