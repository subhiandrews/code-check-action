# code-check-action

Run the [code-check](https://github.com/subhiandrews/codecheck) reviewer panel on every pull request in GitHub Actions. It posts one inline review (Critical, Warning, Suggestion) when a PR is opened, updated or marked ready, or when someone comments `@code-check review`.

Your code and keys stay on your own runners. There is no hosted service.

## Setup

1. Add one repository secret: `ANTHROPIC_API_KEY` (API credits), or `CLAUDE_CODE_OAUTH_TOKEN` (a Claude Pro/Max subscription; create it locally with `claude setup-token` and pass it as `claude-code-oauth-token`). Subscription limits are shared with your own Claude use, and automated use must stay within Anthropic's terms for your plan.
2. Copy [`examples/review.yml`](examples/review.yml) to `.github/workflows/code-check.yml`. It grants `pull-requests: write`, and reviews are posted as `github-actions[bot]`.

### Reviews on request: `@code-check`

Copy [`examples/mention.yml`](examples/mention.yml) instead. It calls this repository's reusable workflow, so it stays short in every repository. It must be on the default branch, because GitHub runs `issue_comment` workflows only from there.

Then start a line of a PR comment with the trigger phrase:

```
@code-check review
@code-check review security performance
@code-check review full
```

- Only people with write access can ask. Anyone else is ignored.
- The comment gets 👀 when the review starts, and 😕 when the request is refused or the review fails; the workflow log says why.
- A commit that was already reviewed is reviewed again. Drafts, closed PRs and forks are refused.
- One review runs per PR at a time. A request waits for a running review; a push cancels it.
- The phrase is plain text matched by the workflow, not a GitHub mention. Change it with `trigger-phrase`.

To pin everything, use a commit SHA both on the `uses:` line and as the `code-check-ref` input. The workflow runs the action at a fixed commit. The `claude` CLI is always installed at its latest version.

### Posting as your own GitHub App

Without an App, reviews come from `github-actions[bot]`. To give the reviewer its own name and avatar:

1. [Register a GitHub App](https://github.com/settings/apps/new) on your account or organization. Turn the webhook off. Repository permissions: Contents read, Pull requests read and write. The name cannot be `code-check`, which is an existing GitHub organization.
2. Generate a private key, and install the App on the repositories to review.
3. Save the client ID as the variable `CODE_CHECK_APP_CLIENT_ID` and the private key as the secret `CODE_CHECK_APP_PRIVATE_KEY`.

For an organization, make these, and the model key, organization-level variables and secrets. Each repository then needs only the workflow file. Every run uses a short-lived token limited to its own repository.

### Posting as an account instead

Pass `github-token: ${{ secrets.CODE_CHECK_GH_TOKEN }}`, a fine-grained personal access token (Pull requests: read/write, Contents: read, Metadata: read). code-check then posts as that account and skips PRs it authored, so to review your own PRs use the default bot or a separate reviewer account.

### Identity

code-check refuses to review the PRs of the identity it runs as and normally learns it with `gh api user`. An installation token (`GITHUB_TOKEN`, a GitHub App token) cannot call `/user`, so with the default token the action sets `CODE_CHECK_REVIEW__LOGIN=github-actions[bot]` (code-check 0.1.5 or later). With `app-private-key` it uses the App's own bot login. Set `reviewer-login` to override it.

## Behaviour

| PR | Result |
| --- | --- |
| Same-repo PR, not a draft | reviewed |
| Draft | skipped (code-check never posts on drafts) |
| From a fork | skipped: `pull_request` gives forks no secrets, and `pull_request_target` would hand secrets to a job that reads untrusted code. Not supported. |
| Dependabot or missing secrets | skipped with a notice |

The action never checks out PR code itself. code-check works in its own clone and worktree. Set `permissions: contents: read` on the job, as in the example. Pin the action to a commit SHA if you need to.

A review failure is a warning, not a red check, unless you set `fail-on-error: "true"`.

## Inputs

| Input | Default | |
| --- | --- | --- |
| `anthropic-api-key` | | API key; this or `claude-code-oauth-token` is required |
| `claude-code-oauth-token` | | subscription token from `claude setup-token`; the key wins if both are set |
| `github-token` | `github.token` | token that posts the review; a PAT posts as its account |
| `app-client-id`, `app-private-key` | | post as your GitHub App; `github-token` is then unused |
| `trigger-phrase` | `@code-check` | what a comment line must start with to ask for a review |
| `reviewer-login` | | identity override; empty means the App's bot, or `github-actions[bot]` with the default token |
| `code-check-ref` | `v1.9.12` | tag or commit of code-check to install |
| `check-only` | `false` | only decide whether to review; used by the reusable workflow |
| `security` | `false` | also run the security reviewer |
| `timeout-seconds` | `1800` | bound on one review run |
| `fail-on-error` | `false` | |
| `telemetry` | `false` | see below |
| `telemetry-repo`, `telemetry-token` | | optional: also push full hand-off folders to a private repo |

Outputs: `skipped`, `pr`, `ok`.

## Telemetry (to improve code-check)

Off by default, and one input turns it on: `telemetry: "true"`. The review itself does not change (it is never made blind). The run records what code-check did (code-check's `telemetry` setting, so `code-check-ref` must be a release that has it) and a final step uploads it as the workflow artifact `code-check-telemetry-<run>-<attempt>`, kept for 30 days. There is no storage to set up.

- **Public repository** (or unknown visibility): only `code-check shadow export-public`'s output is uploaded, because anyone signed in to GitHub can download a public repository's artifacts and the store holds findings that were never posted: ids, severities, categories, decisions, PR state, cost and counts of tool calls and failures. No finding text, diff, transcripts or raw outputs.
- **Private repository:** the whole store, including hand-off folders with scrubbed transcripts. The secret scrub is pattern-based and best effort.
- Neither step ever fails the job.

On your machine, with code-check installed and `telemetry = true` in `~/.config/code-check/config.toml`:

```bash
code-check shadow pull --repo OWNER/NAME --since 30   # download and import new artifacts (fork PRs skipped)
code-check shadow collect --all                       # what people did with each posted comment
code-check shadow report --html report.html           # agreement, fixed/disputed/ignored, cost, tool errors
```

Optional: `telemetry-repo` and `telemetry-token` also push the full hand-off folders to a **private** repository you name, for the nightly `collect` workflow in [`templates/telemetry-repo`](templates/telemetry-repo). The push is skipped, with a warning, if that repository is not private.

Data you send is yours: nothing is sent to the action's author.

## Status

The install path and the dry-run of the headless command pass on a clean runner (the `smoke` workflow). A full review has not yet been run end to end. Unverified: `claude -p` behaviour with `--add-dir` on a runner, and the flattening of `runs/` in `collect.yml` against what `shadow collect` expects. The comment trigger and GitHub App token are covered by script tests (`tests/run.sh`) but have not run on GitHub yet. Run it on a test PR first.

## Releasing

`tests/pins.sh` (run by `smoke`) checks both of these:

- The code-check version is the same in `action.yml`, `review.yml`, `smoke.yml`, the telemetry template and this README.
- `review.yml` pins a commit whose `action.yml` and `scripts/` match the current ones. After changing those, commit, then put that commit's SHA in `review.yml` in a second commit. Merge with a merge commit, not a squash, so the pinned commit stays in history.

## License

[Apache-2.0](LICENSE).
