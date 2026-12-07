#!/usr/bin/env bash
# Tests for scripts/release-check.sh and scripts/cut-release.sh against a
# throwaway git repo and a local bare "origin". `gh` is stubbed.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# CI runners have no git identity; tags and release commits need one.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
fail=0

check() { # name expected actual
  if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fail=1; fi
}
status() { HEAD_REF=${HEAD_REF:-HEAD} GITHUB_OUTPUT=/dev/stdout "$ROOT/scripts/release-check.sh" 2>/dev/null | sed -n 's/^status=//p'; }
commit() { # author-email subject [body] [file]
  local file=${4:-src.txt}
  mkdir -p "$(dirname "$file")"; echo "$RANDOM" >> "$file"; git add -A
  git -c user.name=t -c user.email="$1" commit -qm "$2" ${3:+-m "$3"}
}

git init -q -b main "$WORK/origin.git" --bare
git init -q -b main "$WORK/repo"
cd "$WORK/repo"
git remote add origin "$WORK/origin.git"
mkdir -p .github chart
cat > .github/release.env <<'ENV'
RELEASE_CHARTS="chart/Chart.yaml"
RELEASE_GITHUB_RELEASE=true
RELEASE_PUBLISH_WORKFLOWS="publish.yml"
ENV
printf 'name: x\nversion: 1.2.3\nappVersion: "1.2.3"\n' > chart/Chart.yaml
commit me@example.com "initial"
git tag -a v1.2.3 -m v1.2.3
base=$(git rev-parse HEAD)

check "no commits since tag" none "$(status)"

commit me@example.com "CI tweak" "" .github/workflows/ci.yml
check "CI-only commit is neutral" none "$(status)"

commit 49699333+dependabot[bot]@users.noreply.github.com "Bump x"
check "dependabot commit releases" patch-only "$(status)"

commit me@example.com "Update deps" "Auto-Release: patch"
check "trailer commit releases" patch-only "$(status)"

commit me@example.com "Squashed (#9)" "* Update y

* Auto-Release: patch"
check "trailer inside a squash body releases" patch-only "$(status)"

before=$(git rev-parse HEAD)
commit me@example.com "docs" "" README.md
check "push without dependency update skips" skip "$(PUSH_BEFORE=$before status)"
check "push with dependency update evaluates" patch-only "$(PUSH_BEFORE=$base status)"

git checkout -q -b feature
commit me@example.com "feature work"
git checkout -q main
git -c user.name=t -c user.email=me@example.com merge -q --no-ff feature -m "Merge pull request #10 from x/feature"
check "feature commit blocks release" needs-manual "$(status)"
git reset -q --hard HEAD~1

# cut-release.sh, with gh stubbed.
mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "gh $*" >> "%s/gh.log"\n' "$WORK" > "$WORK/bin/gh"; chmod +x "$WORK/bin/gh"
git push -q origin main
GITHUB_OUTPUT="$WORK/out" COMMITS_FILE="$WORK/commits.md" "$ROOT/scripts/release-check.sh" >/dev/null
PATH="$WORK/bin:$PATH" RUNNER_TEMP="$WORK" VERSION=1.2.4 LAST_TAG=v1.2.3 COMMITS_FILE="$WORK/commits.md" \
  DRY_RUN=true "$ROOT/scripts/cut-release.sh" >/dev/null
check "dry run leaves chart alone" "version: 1.2.3" "$(grep '^version' chart/Chart.yaml)"
check "dry run creates no tag" "" "$(git tag -l v1.2.4)"

PATH="$WORK/bin:$PATH" RUNNER_TEMP="$WORK" VERSION=1.2.4 LAST_TAG=v1.2.3 COMMITS_FILE="$WORK/commits.md" \
  RELEASE_KIND="automated patch release" "$ROOT/scripts/cut-release.sh" >/dev/null 2>&1
check "chart version bumped" "version: 1.2.4" "$(git -C "$WORK/origin.git" show main:chart/Chart.yaml | grep '^version')"
check "chart appVersion bumped" 'appVersion: "1.2.4"' "$(git -C "$WORK/origin.git" show main:chart/Chart.yaml | grep '^appVersion')"
check "tag pushed" v1.2.4 "$(git -C "$WORK/origin.git" tag -l v1.2.4)"
check "GitHub release created" yes "$(grep -q 'gh release create v1.2.4' "$WORK/gh.log" && echo yes)"
check "publish workflow dispatched" yes "$(grep -q 'gh workflow run publish.yml --ref v1.2.4' "$WORK/gh.log" && echo yes)"
check "release commit doesn't trigger another release" skip "$(PUSH_BEFORE=$(git rev-parse HEAD~1) status)"
check "existing tag refused" 1 "$(PATH="$WORK/bin:$PATH" VERSION=1.2.4 "$ROOT/scripts/cut-release.sh" >/dev/null 2>&1; echo $?)"

# No charts, no GitHub Release, no commit list: still tags and dispatches.
printf 'RELEASE_CHARTS=""\nRELEASE_GITHUB_RELEASE=false\nRELEASE_PUBLISH_WORKFLOWS="ci.yml other.yml"\n' > .github/release.env
git -c user.name=t -c user.email=me@example.com commit -qam "settings"
: > "$WORK/gh.log"; : > "$WORK/empty.md"
PATH="$WORK/bin:$PATH" RUNNER_TEMP="$WORK" GITHUB_STEP_SUMMARY="$WORK/summary.md" VERSION=1.3.0 LAST_TAG=v1.2.4 \
  COMMITS_FILE="$WORK/empty.md" "$ROOT/scripts/cut-release.sh" >/dev/null 2>&1 && rc=0 || rc=$?
check "release without charts or commit list succeeds" 0 "$rc"
check "tag pushed without chart change" v1.3.0 "$(git -C "$WORK/origin.git" tag -l v1.3.0)"
check "no GitHub release when disabled" no "$(grep -q 'release create' "$WORK/gh.log" && echo yes || echo no)"
check "every publish workflow dispatched" 2 "$(grep -c 'workflow run' "$WORK/gh.log")"
check "no dispatch with a bot token" 0 "$(: > "$WORK/gh.log"; PATH="$WORK/bin:$PATH" RUNNER_TEMP="$WORK" HAS_BOT_TOKEN=true VERSION=1.3.1 \
  COMMITS_FILE="$WORK/empty.md" "$ROOT/scripts/cut-release.sh" >/dev/null 2>&1; grep -c 'workflow run' "$WORK/gh.log" || true)"

exit $fail
