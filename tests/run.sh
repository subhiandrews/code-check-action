#!/usr/bin/env bash
# Tests for guard.sh and review.sh with stub `gh` and `code-check`. No network, no secrets, no model.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" RUNNER_TEMP="$tmp"
export GITHUB_OUTPUT="$tmp/out" GITHUB_STEP_SUMMARY="$tmp/summary" EVENT_PATH="$tmp/event.json" REPO=o/r

cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >>"$CALLS"
case "$*" in
*/permission*) [[ "$PERMISSION" != error ]] && echo "$PERMISSION" ;;
*/reactions*) [[ "${REACT_FAILS:-}" != 1 ]] ;;
*/pulls/*) printf '%s' "$PR_JSON" ;;
esac
STUB
cat >"$tmp/bin/code-check" <<'STUB'
#!/usr/bin/env bash
echo "code-check $*" >>"$CALLS"
if [[ "$1 $2" == "shadow export-public" ]]; then # writes a reduced copy of each run's records
  [[ "${EXPORT_FAILS:-}" == 1 ]] && { echo partial >"$4/x.jsonl"; exit 1; }
  for f in "$CODE_CHECK_SHADOW__STORE"/*.jsonl; do echo public >"$4/$(basename "$f")"; done
  exit 0
fi
echo "prompt=${CODE_CHECK_RUN_PR__REVIEW_PROMPT:-default}" >>"$CALLS"
echo "telemetry=${CODE_CHECK_TELEMETRY:-off} handoff=${CODE_CHECK_SHADOW__HANDOFF:-off}" >>"$CALLS"
echo "{\"ok\": $REVIEW_OK, \"summary\": \"done\", \"duration_s\": 1}"
STUB
chmod +x "$tmp/bin/"*

failed=0 count=0
check() { # name, file, expected fixed string (prefix with ! for "must not contain")
  count=$((count + 1))
  local want="$3" found=1
  grep -qF -- "${want#!}" "$2" && found=0
  if [[ "$want" == !* ]]; then found=$((1 - found)); fi
  [[ $found -eq 0 ]] || { failed=$((failed + 1)); echo "FAIL $1: wanted '$want' in:"; cat "$2"; }
}

pr_json() { # state draft head_repo
  jq -nc --arg s "$1" --argjson d "$2" --arg r "$3" '{number: 7, state: $s, draft: $d, head: {sha: "abc", repo: {full_name: $r}}}'
}
reset() {
  : >"$GITHUB_OUTPUT"; : >"$CALLS"; : >"$GITHUB_STEP_SUMMARY"
  export HAVE_KEY=true TRIGGER_PHRASE=@code-check PERMISSION=write REACT_FAILS="" EVENT_NAME=issue_comment
  PR_JSON=$(pr_json open false o/r); export PR_JSON
}
comment() { # body [user type] [on a PR: true/false]
  jq -n --arg b "$1" --arg t "${2:-User}" --argjson p "${3:-true}" \
    '{action: "created", issue: ({number: 7} + (if $p then {pull_request: {}} else {} end)),
      comment: {id: 99, body: $b, user: {login: "alice", type: $t}}}' >"$EVENT_PATH"
}
guard() { "$root/scripts/guard.sh" >"$tmp/log" 2>&1 || { failed=$((failed + 1)); echo "FAIL guard exited non-zero"; cat "$tmp/log"; }; }
runs() { reset; comment "$2"; guard; check "$1" "$GITHUB_OUTPUT" skip=false; }
skips() { reset; comment "$2"; guard; check "$1" "$GITHUB_OUTPUT" skip=true; check "$1" "$GITHUB_OUTPUT" '!skip=false'; }

runs "bare mention" "@code-check"
check "bare mention" "$GITHUB_OUTPUT" forced=true
check "bare mention" "$GITHUB_OUTPUT" full=false
check "acknowledged" "$CALLS" "comments/99/reactions -f content=eyes"
runs "keywords" "@Code-Check Review security performance full"
for k in security performance full; do check "keywords" "$GITHUB_OUTPUT" "$k=true"; done
runs "later line, CRLF" $'thanks!\r\n  @code-check review\r\nmore text'
runs "phrase in other case" "@CODE-CHECK"
reset; export TRIGGER_PHRASE=@My-Bot; comment "@my-bot review"; guard; check "custom phrase" "$GITHUB_OUTPUT" skip=false
skips "mid-sentence" "I think @code-check review is neat"
skips "quoted" "> @code-check review"
skips "longer name" "@code-checker review"
skips "unknown word" "@code-check deploy"
check "unknown word" "$CALLS" content=confused
# shellcheck disable=SC2016
skips "shell text is data" '@code-check $(touch '"$tmp"'/pwned)'
[[ ! -e "$tmp/pwned" ]] || { failed=$((failed + 1)); echo "FAIL comment text was executed"; }

for p in read none error; do
  reset; export PERMISSION=$p; comment "@code-check review"; guard
  check "permission $p" "$GITHUB_OUTPUT" skip=true
  check "permission $p gets no reaction" "$CALLS" '!reactions'
done
reset; comment "@code-check review" Bot; guard; check "bot" "$GITHUB_OUTPUT" skip=true
reset; comment "@code-check review" User false; guard; check "plain issue" "$GITHUB_OUTPUT" skip=true
reset; export HAVE_KEY=false; comment "@code-check"; guard; check "no key" "$GITHUB_OUTPUT" skip=true
reset; export TRIGGER_PHRASE=""; comment "hello"; guard; check "empty phrase" "$GITHUB_OUTPUT" skip=true
reset; export REACT_FAILS=1; comment "@code-check"; guard; check "reaction refused" "$GITHUB_OUTPUT" skip=false
for args in "open false x/r" "open true o/r" "closed false o/r"; do
  reset
  # shellcheck disable=SC2086
  PR_JSON=$(pr_json $args)
  comment "@code-check"; guard
  check "PR $args" "$GITHUB_OUTPUT" skip=true
  check "PR $args" "$CALLS" content=confused
done

push() { reset; export EVENT_NAME=pull_request; jq -n --argjson p "$(pr_json "$@")" '{pull_request: $p}' >"$EVENT_PATH"; guard; }
push open false o/r
check "push" "$GITHUB_OUTPUT" skip=false
check "push" "$GITHUB_OUTPUT" forced=false
check "push calls no API" "$CALLS" '!gh'
push open false x/r; check "fork push" "$GITHUB_OUTPUT" skip=true
check "refused push has no comment to react to" "$CALLS" '!gh'
push open true o/r; check "draft push" "$GITHUB_OUTPUT" skip=true
reset; export EVENT_NAME=push; guard; check "other event" "$GITHUB_OUTPUT" skip=true

review() { "$root/scripts/review.sh" >"$tmp/log" 2>&1; echo "exit=$?" >>"$tmp/log"; }
export PR=7 TELEMETRY=false FAIL_ON_ERROR=false
reset; export REVIEW_OK=true SECURITY=false PERFORMANCE=false FULL=false FORCED=false COMMENT_ID=""
review
check "plain review" "$CALLS" "code-check run-pr --mode review --pr o/r#7"
check "plain review" "$CALLS" prompt=default
check "plain review" "$CALLS" '!--security'
reset; export SECURITY=true PERFORMANCE=true FULL=true FORCED=true COMMENT_ID=99
review
check "asked review" "$CALLS" "--security --performance --full"
check "asked review" "$CALLS" "precheck with --force"
check "asked review" "$CALLS" "skill on {ref}."
check "asked review" "$CALLS" '!content=confused'
reset; export REVIEW_OK=false; review
check "failed review" "$CALLS" content=confused
check "failed review" "$tmp/log" exit=0
export FAIL_ON_ERROR=true; review; check "fail-on-error" "$tmp/log" exit=1
check "telemetry off by default" "$CALLS" "telemetry=off handoff=off"
reset; export REVIEW_OK=true FAIL_ON_ERROR=false TELEMETRY=true; review
check "telemetry records, never blind" "$CALLS" "telemetry=1 handoff=off"
export TELEMETRY=false

stage() { "$root/scripts/stage-telemetry.sh" >"$tmp/log" 2>&1 || { failed=$((failed + 1)); echo "FAIL stage exited non-zero"; cat "$tmp/log"; }; }
export SHADOW_DIR="$tmp/shadow"
reset; rm -rf "$SHADOW_DIR"; stage
check "no store" "$GITHUB_OUTPUT" has_data=false
mkdir -p "$SHADOW_DIR/abcdef012345.handoff/transcript"
for f in abcdef012345.jsonl abcdef012345.diff abcdef012345.raw.json abcdef012345.handoff/transcript/s.jsonl; do echo x >"$SHADOW_DIR/$f"; done
for vis in false ""; do
  reset; export PRIVATE="$vis"; stage; ls -R "$tmp/telemetry-artifact" >"$tmp/staged"
  check "public or unknown repo ($vis)" "$GITHUB_OUTPUT" scope=public
  check "public uses the export" "$CALLS" "code-check shadow export-public --out $tmp/telemetry-artifact"
  check "public keeps reduced records" "$tmp/staged" abcdef012345.jsonl
  check "public drops the diff" "$tmp/staged" '!.diff'
  check "public drops raw outputs" "$tmp/staged" '!raw.json'
  check "public drops transcripts" "$tmp/staged" '!handoff'
  grep -q public "$tmp/telemetry-artifact/abcdef012345.jsonl" || { failed=$((failed + 1)); echo "FAIL public copied the raw records"; }
done
reset; export PRIVATE=false EXPORT_FAILS=1; stage; ls -A "$tmp/telemetry-artifact" >"$tmp/staged"
check "failed export uploads nothing" "$GITHUB_OUTPUT" has_data=false
check "failed export leaves no partial file" "$tmp/staged" '!jsonl'
export EXPORT_FAILS=""
reset; export PRIVATE=true; stage; ls -R "$tmp/telemetry-artifact" >"$tmp/staged"
check "private repo" "$GITHUB_OUTPUT" scope=full
check "private keeps transcripts" "$tmp/staged" s.jsonl

echo "$count checks, $failed failed"
[[ $failed -eq 0 ]]
