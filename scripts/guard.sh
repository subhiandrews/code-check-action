#!/usr/bin/env bash
# Decide whether to review. Writes skip, pr, head_sha, forced, comment_id and the reviewer keywords to $GITHUB_OUTPUT.
# Everything from the event payload is read with jq and never interpolated into shell code.
set -euo pipefail

skip() {
  echo "skip=true" >>"$GITHUB_OUTPUT"
  echo "::notice title=code-check skipped::$1"
  exit 0
}

# Best effort: a token that may not react must not stop a review.
react() {
  gh api --silent --method POST "repos/$REPO/issues/comments/$comment_id/reactions" -f content="$1" 2>/dev/null ||
    echo "::notice::could not add a reaction to the comment"
}

# The comment got as far as a real request from someone allowed to make one, so show them it was refused.
refuse() {
  react confused
  skip "$1"
}

lower() { tr '[:upper:]' '[:lower:]'; }

# Print what follows the trigger phrase on the first line that starts with it; fail when no line does.
# A quoted (`> @code-check`) or mid-sentence mention is not a request.
request() {
  local phrase line rest
  phrase=$(printf '%s' "$TRIGGER_PHRASE" | lower)
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=$(printf '%s' "$line" | tr -d '\r' | lower)
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == "$phrase"* ]] || continue
    rest="${line#"$phrase"}"
    [[ -z "$rest" || "$rest" == [[:space:]]* ]] || continue # @code-checker is someone else
    printf '%s\n' "$rest"
    return 0
  done < <(jq -r '.comment.body // ""' "$EVENT_PATH")
  return 1
}

[[ "$HAVE_KEY" == "true" ]] || skip "no anthropic-api-key or claude-code-oauth-token, or no GitHub token (fork PRs and Dependabot get no secrets)"

forced=false security=false performance=false full=false comment_id=""

case "$EVENT_NAME" in
pull_request)
  pr_json=$(jq -c '.pull_request' "$EVENT_PATH")
  refuse() { skip "$1"; }
  ;;
issue_comment)
  [[ "$(jq -r '.action' "$EVENT_PATH")" == "created" ]] || skip "only new comments can ask for a review"
  [[ "$(jq -r '.issue.pull_request != null' "$EVENT_PATH")" == "true" ]] || skip "the comment is on an issue, not a pull request"
  [[ "$(jq -r '.comment.user.type' "$EVENT_PATH")" != "Bot" ]] || skip "comments by bots are ignored"
  [[ -n "${TRIGGER_PHRASE//[[:space:]]/}" ]] || skip "trigger-phrase is empty"
  words=$(request) || skip "no line of the comment starts with the trigger phrase"

  number=$(jq -r '.issue.number' "$EVENT_PATH")
  comment_id=$(jq -r '.comment.id' "$EVENT_PATH")
  login=$(jq -r '.comment.user.login' "$EVENT_PATH")
  [[ "$number" =~ ^[0-9]+$ && "$comment_id" =~ ^[0-9]+$ ]] || skip "malformed event"
  [[ "$login" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || skip "malformed commenter login"

  # issue_comment runs with the repository's secrets whoever comments, so this check is what stops a stranger from
  # spending the model budget. `permission` is admin, write, read or none (maintain reads as write, triage as read).
  # A failed lookup counts as no permission.
  permission=$(gh api "repos/$REPO/collaborators/$login/permission" --jq .permission 2>/dev/null) || permission=unknown
  [[ "$permission" == "admin" || "$permission" == "write" ]] ||
    skip "$login needs write access to ask for a review (has: $permission)"

  read -r -a asked <<<"$words" || true
  for word in ${asked[@]+"${asked[@]}"}; do
    case "$word" in
    review) ;;
    full) full=true ;;
    security) security=true ;;
    performance) performance=true ;;
    *) refuse "unknown request; use: $TRIGGER_PHRASE review [full] [security] [performance]" ;;
    esac
  done
  forced=true
  pr_json=$(gh api "repos/$REPO/pulls/$number") || refuse "cannot read pull request $number"
  ;;
*) skip "only pull_request and issue_comment events are supported (got $EVENT_NAME)" ;;
esac

pr=$(jq -r '.number' <<<"$pr_json")
state=$(jq -r '.state' <<<"$pr_json")
draft=$(jq -r '.draft' <<<"$pr_json")
head_repo=$(jq -r '.head.repo.full_name // ""' <<<"$pr_json")
head_sha=$(jq -r '.head.sha' <<<"$pr_json")

[[ "$pr" =~ ^[0-9]+$ ]] || refuse "no pull request number in the event"
[[ "$state" == "open" ]] || refuse "the PR is not open"
[[ "$draft" != "true" ]] || refuse "draft PR"
# Also for a comment by a maintainer: the review process holds secrets while it reads the PR.
[[ "$head_repo" == "$REPO" ]] || refuse "PR comes from a fork ($head_repo)"

[[ -z "$comment_id" ]] || react eyes

{
  echo "skip=false"
  echo "pr=$pr"
  echo "head_sha=$head_sha"
  echo "forced=$forced"
  echo "comment_id=$comment_id"
  echo "security=$security"
  echo "performance=$performance"
  echo "full=$full"
} >>"$GITHUB_OUTPUT"
