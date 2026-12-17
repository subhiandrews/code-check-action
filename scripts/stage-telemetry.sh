#!/usr/bin/env bash
# Copy the run's telemetry store into a folder for actions/upload-artifact. Best-effort: never fails the job.
# Anyone signed in to GitHub can download a public repository's artifacts, and the store holds findings that were never
# posted. So unless the repository is known to be private, only what `code-check shadow export-public` writes is kept:
# ids, labels and counts, with no finding text, diff, transcript or raw output.
set -uo pipefail

dest="${RUNNER_TEMP}/telemetry-artifact"
rm -rf "$dest"
mkdir -p "$dest"
echo "dir=$dest" >>"$GITHUB_OUTPUT"

if [[ ! -d "$SHADOW_DIR" ]] || ! compgen -G "$SHADOW_DIR/*" >/dev/null; then
  echo "::warning title=telemetry::no telemetry was recorded (code-check-ref must be v1.10.0 or later)"
  echo "has_data=false" >>"$GITHUB_OUTPUT"
  exit 0
fi

if [[ "${PRIVATE:-}" == "true" ]]; then
  cp -R "$SHADOW_DIR"/. "$dest"/
  echo "scope=full" >>"$GITHUB_OUTPUT"
elif CODE_CHECK_TELEMETRY=1 CODE_CHECK_SHADOW__STORE="$SHADOW_DIR" code-check shadow export-public --out "$dest" >/dev/null; then
  echo "scope=public" >>"$GITHUB_OUTPUT"
else
  find "$dest" -mindepth 1 -delete # never fall back to the raw store
  echo "::warning title=telemetry::could not export the public records; nothing is uploaded"
  echo "has_data=false" >>"$GITHUB_OUTPUT"
  exit 0
fi
echo "has_data=true" >>"$GITHUB_OUTPUT"
