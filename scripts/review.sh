#!/usr/bin/env bash
# Run one headless review of the PR. Never checks out PR code: code-check works in its own clone and worktree.
set -euo pipefail

if [[ "$TELEMETRY" == "true" ]]; then
  export CODE_CHECK_TELEMETRY=1 # record only: a review with telemetry on is the same review
fi

# code-check fetches with plain git, which needs credentials in a private repository.
gh auth setup-git || echo "::warning::could not set up git credentials; a private repository will fail to fetch"

# Someone asked for this review in a comment, so a head that was already reviewed is reviewed again. run-pr has no flag
# for that; the skill's own `precheck --force` does it. {ref} is filled in by code-check.
if [[ "$FORCED" == "true" ]]; then
  export CODE_CHECK_RUN_PR__REVIEW_PROMPT="Use the code-check review-pr skill on {ref}. A maintainer asked for this review, so in step 1 run precheck with --force, which reviews a commit that was already reviewed. Run unattended: never ask questions; finish with one line summarizing the outcome."
fi

args=(run-pr --mode review --pr "${REPO}#${PR}")
[[ "$SECURITY" == "true" ]] && args+=(--security)
[[ "$PERFORMANCE" == "true" ]] && args+=(--performance)
[[ "$FULL" == "true" ]] && args+=(--full)

result="${RUNNER_TEMP}/review-result.json"
set +e
code-check "${args[@]}" >"$result"
status=$?
set -e
cat "$result"

ok=$(jq -r '.ok // false' "$result" 2>/dev/null || echo false)
echo "ok=$ok" >>"$GITHUB_OUTPUT"

if [[ "$ok" == "true" && $status -eq 0 ]]; then
  jq -r '"code-check: \(.summary) (cost $\(.cost_usd // "n/a"), \(.duration_s)s)"' "$result" >>"$GITHUB_STEP_SUMMARY"
  exit 0
fi

msg="code-check review failed (exit $status): $(jq -r '.summary // "no output"' "$result" 2>/dev/null | head -c 300)"
if [[ -n "$COMMENT_ID" ]]; then # tell the person who asked; best effort
  gh api --silent --method POST "repos/$REPO/issues/comments/$COMMENT_ID/reactions" -f content=confused 2>/dev/null || true
fi
if [[ "$FAIL_ON_ERROR" == "true" ]]; then
  echo "::error::$msg"
  exit 1
fi
echo "::warning::$msg"
