# release-actions

Shared release automation for akarnani's hobby repos (avweather_cache,
webcal_sync, mealie-backup). Merging a dependency update releases the next
patch version on its own; anything else waits for a manual release.

## Actions

| Action | Use |
| --- | --- |
| `akarnani/release-actions/auto-release` | On push to `main`: release the next patch if everything since the last tag is a dependency update, CI/docs-only, or a merge; otherwise open a `release-needed` issue |
| `akarnani/release-actions/release` | Manual release (patch / minor / major / exact version) |
| `akarnani/release-actions/issue` | Open or close the `release-failed` issue from a publish workflow |

Pin them to a full commit SHA with the tag in a comment, like every other action:
`uses: akarnani/release-actions/auto-release@<sha>  # v1.0.0`.

### What counts as what

Every commit since the latest `vX.Y.Z` tag is classified by
`scripts/release-check.sh`:

| Commit | Counts as |
| --- | --- |
| Authored by Dependabot or Renovate | dependency update |
| Message has an `Auto-Release: patch` line (the weekly patching PRs add it; it survives squash merges) | dependency update |
| Changes only `.github/` or `*.md` files | neutral |
| Merge commit | neutral (its commits are judged one by one) |
| Anything else | needs a human |

At least one dependency update and nothing that needs a human → automatic
patch release. A push that contains no dependency update is skipped, so feature
work and the release commit itself never open an issue.

Don't bump the chart version in a dependency PR; the release does that.

### What a release does (`scripts/cut-release.sh`)

1. Sets `version` and `appVersion` in each chart listed in `RELEASE_CHARTS`.
2. Commits that to `main` as `github-actions[bot]`, tags `vX.Y.Z`, pushes both atomically.
3. Creates a GitHub Release if `RELEASE_GITHUB_RELEASE=true`.
4. With the default `GITHUB_TOKEN` (whose tags don't trigger workflows),
   dispatches each workflow in `RELEASE_PUBLISH_WORKFLOWS` on the tag.

It closes any open `release-needed` / `release-failed` issue; a failure opens
`release-failed`.

## Using it in a repo

`.github/release.env`:

```sh
RELEASE_CHARTS="helm/my-app/Chart.yaml"   # space-separated, may be empty
RELEASE_GITHUB_RELEASE=false              # true to create a GitHub Release
RELEASE_PUBLISH_WORKFLOWS="publish.yml"   # must accept workflow_dispatch on a tag
```

`.github/workflows/auto-release.yml`:

```yaml
name: Auto Release
on:
  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      dry_run:
        description: Only report what would happen
        type: boolean
        default: false
permissions:
  contents: write
  issues: write
  actions: write
concurrency:
  group: release
  cancel-in-progress: false
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - uses: akarnani/release-actions/auto-release@<sha>  # v1.0.0
        with:
          token: ${{ secrets.RELEASE_BOT_TOKEN || secrets.GITHUB_TOKEN }}
          has-bot-token: ${{ secrets.RELEASE_BOT_TOKEN != '' }}
          push-before: ${{ github.event_name == 'push' && github.event.before || '' }}
          dry-run: ${{ inputs.dry_run == true }}
```

`.github/workflows/release.yml` is the same shape with `workflow_dispatch`
inputs `bump`, `version` and `dry_run` passed to `release`.

### Optional `RELEASE_BOT_TOKEN`

Everything works with `GITHUB_TOKEN`. A fine-grained token (Contents, Issues,
Actions, Pull requests, Workflows: read/write) saved as the `RELEASE_BOT_TOKEN`
secret makes the tag push trigger the publish workflows directly. Branch
protection on `main` must let GitHub Actions (or that token) push the release
commit.

## Development

`test/test.sh` runs the scripts against a throwaway repo with `gh` stubbed.
CI runs it plus ShellCheck. After changing anything, tag a new `vX.Y.Z` and
bump the pinned SHA in each consuming repo.
