#!/usr/bin/env bash
# The copies of the code-check version agree, and review.yml runs the action as it is in HEAD. Needs full git history.
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
fail() { echo "FAIL $1"; status=1; }

want=$(sed -n '/^  code-check-ref:/,/default:/s/.*default: //p' action.yml)
[[ "$want" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "no code-check-ref default in action.yml (got '$want')"
collect=templates/telemetry-repo/.github/workflows/collect.yml
for file in .github/workflows/review.yml .github/workflows/smoke.yml README.md "$collect"; do
  found=$(grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "$file" | sort -u | tr '\n' ' ')
  [[ "$found" == "$want " ]] || fail "$file names ${found:-no version }but action.yml installs $want"
done

pins=$(sed -nE 's/.*uses: subhiandrews\/code-check-action@([^ ]+).*/\1/p' .github/workflows/review.yml | sort -u)
if ! [[ "$pins" =~ ^[0-9a-f]{40}$ ]]; then
  fail "review.yml must use the action at one full commit SHA (got: $pins)"
elif ! git merge-base --is-ancestor "$pins" HEAD; then
  fail "the commit pinned in review.yml is not in the history of HEAD"
elif ! git diff --quiet "$pins" HEAD -- action.yml scripts; then
  fail "review.yml pins $pins, but action.yml or scripts/ changed since"
fi
[[ $status -eq 0 ]] && echo "pins ok"
exit "$status"
