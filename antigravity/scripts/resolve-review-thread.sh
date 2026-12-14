#!/usr/bin/env bash
# resolve-review-thread.sh — Reply to a PR review comment, resolve its GraphQL review thread,
# and (when --disposition valid-followup is used for large refactors outside the current PR's scope)
# record the item in .agents/copilot-followups.jsonl. Relevant/localized fixes should be applied
# in the same branch/PR and resolved with --disposition fixed.
#
# Usage:
#   resolve-review-thread.sh --pr <pr_number> --repo <owner>/<repo> \
#     --thread-id <PRRT_...> [--comment-id <databaseId>] \
#     --disposition <valid-followup|skipped|fixed|addressed> \
#     --reason "<explanation or fix plan>" \
#     [--file <path>] [--line <line>] [--issue <issue_number>] [--author <login>]

set -uo pipefail

PR_NUM=""
REPO=""
THREAD_ID=""
COMMENT_ID=""
DISPOSITION=""
REASON=""
FILE_PATH=""
LINE_NUM=""
ISSUE_NUM=""
AUTHOR=""

while [ $# -gt 0 ]; do
  case "$1" in
    --pr|-p)
      PR_NUM="${2:-}"
      shift 2
      ;;
    --pr=*)
      PR_NUM="${1#*=}"
      shift
      ;;
    --repo|-R)
      REPO="${2:-}"
      shift 2
      ;;
    --repo=*)
      REPO="${1#*=}"
      shift
      ;;
    --thread-id|-t)
      THREAD_ID="${2:-}"
      shift 2
      ;;
    --thread-id=*)
      THREAD_ID="${1#*=}"
      shift
      ;;
    --comment-id|-c)
      COMMENT_ID="${2:-}"
      shift 2
      ;;
    --comment-id=*)
      COMMENT_ID="${1#*=}"
      shift
      ;;
    --disposition|-d)
      DISPOSITION="${2:-}"
      shift 2
      ;;
    --disposition=*)
      DISPOSITION="${1#*=}"
      shift
      ;;
    --reason|-r|--body)
      REASON="${2:-}"
      shift 2
      ;;
    --reason=*|--body=*)
      REASON="${1#*=}"
      shift
      ;;
    --file|-f|--path)
      FILE_PATH="${2:-}"
      shift 2
      ;;
    --file=*|--path=*)
      FILE_PATH="${1#*=}"
      shift
      ;;
    --line|-l)
      LINE_NUM="${2:-}"
      shift 2
      ;;
    --line=*)
      LINE_NUM="${1#*=}"
      shift
      ;;
    --issue|-i)
      ISSUE_NUM="${2:-}"
      shift 2
      ;;
    --issue=*)
      ISSUE_NUM="${1#*=}"
      shift
      ;;
    --author|-a)
      AUTHOR="${2:-}"
      shift 2
      ;;
    --author=*)
      AUTHOR="${1#*=}"
      shift
      ;;
    *)
      shift
      ;;
  esac
done

PR_NUM="${PR_NUM#\#}"
ISSUE_NUM="${ISSUE_NUM#\#}"

if [ -z "$REPO" ]; then
  REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
fi

if [ -z "$PR_NUM" ] || [ -z "$REPO" ] || [ -z "$THREAD_ID" ] || [ -z "$DISPOSITION" ] || [ -z "$REASON" ]; then
  echo "Usage: resolve-review-thread.sh --pr <num> --repo <owner/repo> --thread-id <PRRT_...> [--comment-id <id>] --disposition <valid-followup|skipped|fixed|addressed> --reason \"...\"" >&2
  exit 1
fi

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
GIT_COMMON=$(git rev-parse --git-common-dir 2>/dev/null || echo "$REPO_ROOT/.git")
mkdir -p "$REPO_ROOT/.agents" "$GIT_COMMON/info" 2>/dev/null || true

# Ensure runtime review artifacts are excluded from git status
EXCLUDE_FILE="$GIT_COMMON/info/exclude"
[ -f "$EXCLUDE_FILE" ] || : > "$EXCLUDE_FILE" 2>/dev/null || true
for pat in '.agents/copilot-followups.jsonl' '.agents/reviews-pending*'; do
  if [ -f "$EXCLUDE_FILE" ] && ! grep -qxF "$pat" "$EXCLUDE_FILE" 2>/dev/null; then
    printf '%s\n' "$pat" >> "$EXCLUDE_FILE" 2>/dev/null || true
  fi
done

PENDING_FILE="$REPO_ROOT/.agents/reviews-pending-${PR_NUM}.json"
ORIG_BODY=""

# Auto-populate missing metadata from .agents/reviews-pending-<pr>.json if available
if [ -f "$PENDING_FILE" ]; then
  entry=$(jq -c --arg tid "$THREAD_ID" '.[] | select(.id == $tid or .thread_id == $tid)' "$PENDING_FILE" 2>/dev/null | head -n 1 || true)
  if [ -n "$entry" ]; then
    [ -n "$COMMENT_ID" ] || COMMENT_ID=$(printf '%s' "$entry" | jq -r '.comment_id // empty' 2>/dev/null || true)
    [ -n "$FILE_PATH" ] || FILE_PATH=$(printf '%s' "$entry" | jq -r '.path // empty' 2>/dev/null || true)
    [ -n "$LINE_NUM" ] || LINE_NUM=$(printf '%s' "$entry" | jq -r '.line // 0' 2>/dev/null || true)
    [ -n "$AUTHOR" ] || AUTHOR=$(printf '%s' "$entry" | jq -r '.author // empty' 2>/dev/null || true)
    ORIG_BODY=$(printf '%s' "$entry" | jq -r '.full_body // .body // empty' 2>/dev/null || true)
  fi
fi

case "$DISPOSITION" in
  valid-followup|followup|defer)
    DISPOSITION="valid-followup"
    REPLY_BODY="📌 Valid finding — queued for remediation in a follow-up PR (${REASON}) so PR #${PR_NUM} can merge cleanly without re-running CI."
    ;;
  skipped|invalid|skip)
    DISPOSITION="skipped"
    REPLY_BODY="⏭️ Skipped — ${REASON}"
    ;;
  fixed|fix)
    DISPOSITION="fixed"
    REPLY_BODY="✅ Fixed — ${REASON}"
    ;;
  addressed|questionable|discussed)
    DISPOSITION="addressed"
    REPLY_BODY="💬 Addressed — ${REASON}"
    ;;
  *)
    echo "resolve-review-thread: unknown --disposition '$DISPOSITION' (expected valid-followup, skipped, fixed, or addressed)" >&2
    exit 1
    ;;
esac

# 1. Post reply to the line comment if comment_id is available
if [ -n "$COMMENT_ID" ] && [ "$COMMENT_ID" != "null" ]; then
  if ! gh api -X POST "repos/${REPO}/pulls/${PR_NUM}/comments/${COMMENT_ID}/replies" \
    -f body="$REPLY_BODY" >/dev/null 2>&1; then
    echo "REPLY_FAILED: could not post reply to comment ${COMMENT_ID} on PR #${PR_NUM}" >&2
    exit 1
  fi
fi

# 2. Resolve the GraphQL review thread
res_out=$(gh api graphql \
  -f query='mutation($tid: ID!) { resolveReviewThread(input: { threadId: $tid }) { thread { id isResolved } } }' \
  -F tid="$THREAD_ID" 2>/dev/null || true)

is_resolved=$(printf '%s' "$res_out" | jq -r '.data.resolveReviewThread.thread.isResolved // false' 2>/dev/null || echo "false")
if [ "$is_resolved" != "true" ]; then
  echo "RESOLVE_FAILED: GraphQL resolveReviewThread failed for thread ${THREAD_ID} on PR #${PR_NUM}: ${res_out}" >&2
  exit 1
fi

# 3. If valid-followup, append to .agents/copilot-followups.jsonl (deduplicated by thread_id)
FOLLOWUP_FILE="$REPO_ROOT/.agents/copilot-followups.jsonl"
if [ "$DISPOSITION" = "valid-followup" ]; then
  existing=""
  if [ -f "$FOLLOWUP_FILE" ]; then
    existing=$(jq -r --arg tid "$THREAD_ID" 'select(.thread_id == $tid) | .thread_id' "$FOLLOWUP_FILE" 2>/dev/null || true)
  fi
  if [ -z "$existing" ]; then
    ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    jq -cn \
      --argjson pr "$PR_NUM" \
      --arg issue "${ISSUE_NUM:-}" \
      --arg repo "$REPO" \
      --arg thread_id "$THREAD_ID" \
      --arg comment_id "${COMMENT_ID:-}" \
      --arg author "${AUTHOR:-copilot-pull-request-reviewer}" \
      --arg path "${FILE_PATH:-}" \
      --argjson line "${LINE_NUM:-0}" \
      --arg body "${ORIG_BODY:-}" \
      --arg reason "$REASON" \
      --arg created_at "$ts" \
      '{
        pr: $pr,
        issue: $issue,
        repo: $repo,
        thread_id: $thread_id,
        comment_id: $comment_id,
        author: $author,
        path: $path,
        line: $line,
        body: $body,
        reason: $reason,
        created_at: $created_at
      }' >> "$FOLLOWUP_FILE"
  fi
fi

# 4. Remove the resolved thread from .agents/reviews-pending-<pr>.json if present
if [ -f "$PENDING_FILE" ]; then
  remaining=$(jq -c --arg tid "$THREAD_ID" 'map(select(.id != $tid and .thread_id != $tid))' "$PENDING_FILE" 2>/dev/null || echo "[]")
  rem_len=$(printf '%s' "$remaining" | jq 'length' 2>/dev/null || echo 0)
  if [ "${rem_len:-0}" -le 0 ]; then
    rm -f "$PENDING_FILE" 2>/dev/null || true
  else
    printf '%s\n' "$remaining" > "$PENDING_FILE" 2>/dev/null || true
  fi
fi

if [ "$DISPOSITION" = "valid-followup" ]; then
  echo "THREAD_RESOLVED: pr=#${PR_NUM} thread=${THREAD_ID} disposition=${DISPOSITION} queued=.agents/copilot-followups.jsonl"
else
  echo "THREAD_RESOLVED: pr=#${PR_NUM} thread=${THREAD_ID} disposition=${DISPOSITION}"
fi
exit 0
