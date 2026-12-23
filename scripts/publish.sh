#!/bin/bash
# A release in one command: the download for the website and the build for the App Store, from the same commit.
#
#   scripts/publish.sh 1.0.0          raises the version, dates the changelog, commits and pushes main, waits for CI,
#                                     then starts the release workflow on GitHub, which makes both
#   scripts/publish.sh 1.0.0 --here   the same, but builds, signs and uploads both on this Mac (release.env)
#
# What stays with a person: approving the workflow run on GitHub (not with --here), reading and publishing the draft
# release, and submitting the build for review in App Store Connect. docs/RELEASING.md has the details.
set -euo pipefail
cd "$(dirname "$0")/.."
say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

new=${1:-}; here=false
case "${2:-}" in --here) here=true ;; "") ;; *) die "unknown option $2" ;; esac
[[ $new =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: scripts/publish.sh x.y.z [--here]"
old=$(sed -n 's/^ *MARKETING_VERSION: "\([0-9.]*\)".*/\1/p' project.yml)
number() { IFS=. read -r a b c <<<"$1"; echo $((a * 10000 + b * 100 + c)); }
[ "$(number "$new")" -gt "$(number "$old")" ] || die "$new isn't above the current $old"

[ "$(git branch --show-current)" = main ] || die "not on main"
[ -z "$(git status --porcelain)" ] || die "there are uncommitted changes"
git fetch -q origin
git merge-base --is-ancestor origin/main HEAD || die "GitHub has commits that aren't here: pull first"
# Everything since the last release goes into its notes, so there has to be something.
awk '/^## Unreleased/ {on=1; next} /^## / {on=0} on && /^- / {found=1} END {exit !found}' CHANGELOG.md || die "the Unreleased part of CHANGELOG.md is empty"
$here || [ -n "$(gh secret list --env release)" ] || die "GitHub has no release keys yet: run scripts/github-secrets.sh, or use --here"

say "Version $old → $new"
sed -i '' "s/MARKETING_VERSION: \"$old\"/MARKETING_VERSION: \"$new\"/" project.yml
sed -i '' "s/^let appVersion = \"$old\"/let appVersion = \"$new\"/" Server/Here.swift       # Linux and Windows
perl -0pi -e "s/^## Unreleased\n/## Unreleased\n\n## [$new] - $(date +%F)\n/m" CHANGELOG.md
perl -0pi -e "s|^(\[[0-9]+\.[0-9]+\.[0-9]+\]: )|[$new]: https://github.com/lgibelli/rabbitsdr-app/releases/tag/v$new\n\$1|m" CHANGELOG.md
grep -q "MARKETING_VERSION: \"$new\"" project.yml && grep -q "^let appVersion = \"$new\"" Server/Here.swift && grep -q "^## \[$new\]" CHANGELOG.md || die "could not raise the version"
git commit -q -am "Version $new"
git push -q origin main

say "Waiting for CI on $(git rev-parse --short HEAD)"
head=$(git rev-parse HEAD); run=""
for _ in $(seq 30); do
  run=$(gh run list --workflow ci.yml --commit "$head" --json databaseId --jq '.[0].databaseId // empty')
  [ -n "$run" ] && break; sleep 10
done
[ -n "$run" ] || die "CI didn't start for $head"
gh run watch "$run" --exit-status > /dev/null || die "CI failed: gh run view $run --log-failed. Nothing was released; fix it and run scripts/release.sh and scripts/app-store.sh by hand, or start the workflow"

if $here; then
  say "The download"; scripts/release.sh; scripts/release.sh --upload
  say "The App Store build"; scripts/app-store.sh --upload
else
  gh workflow run release.yml --ref main
  say "Started. Approve it under Review deployments: $(gh repo view --json url --jq .url)/actions/workflows/release.yml"
fi

cat <<EOF

Still to do:
  1. Read the draft release on GitHub and publish it. rabbitsdr.com's download button then gives $new.
  2. In the website's project, set version to '$new' in src/data/site.ts and run npm run deploy.
     Its README says what else describes the version, under "Keeping it in step with the app".
  3. In App Store Connect, give the version the number $new, pick the build there, and submit it for review.
EOF
