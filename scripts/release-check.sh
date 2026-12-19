#!/usr/bin/env bash
# Usage: release-check.sh <release-sha> [--fail-if-blocked]
# Looks up the facts for a release of the version in lib/rspec_lean/version.rb
# (whether each gem is published, and where the tag points on origin) and
# prints the plan from release-plan.sh plus version=<version>.
# When the plan is blocked (the tag is on another commit and a gem is
# unpublished), it adds a note to $GITHUB_STEP_SUMMARY if that is set. With
# --fail-if-blocked it then exits 1: the release job's recheck uses it, because
# a run that a human approved must not end green with nothing published.
set -euo pipefail

fail_if_blocked=false
if [ "$#" -eq 2 ] && [ "$2" = --fail-if-blocked ]; then
  fail_if_blocked=true
elif [ "$#" -ne 1 ]; then
  echo "usage: $0 <release-sha> [--fail-if-blocked]" >&2
  exit 2
fi
here=$(dirname "$0")
version_file=lib/rspec_lean/version.rb
version=$(sed -nE 's/^[[:space:]]*VERSION = "([^"]*)".*/\1/p' "$version_file")
if [[ ! $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "::error::Could not find VERSION = \"x.y.z\" in $version_file" >&2
  exit 1
fi

rspec_lean=$(bash "$here/rubygems-version-published.sh" rspec-lean "$version")
minitest_lean=$(bash "$here/rubygems-version-published.sh" minitest-lean "$version")

# An annotated tag also lists its commit on the ^{} line. Prefer that line
# whatever the order of the listing.
ref="refs/tags/v$version"
listing=$(git ls-remote origin "$ref" "$ref^{}")
tag_commit=$(awk -v peeled="$ref^{}" 'NF { if ($2 == peeled) commit = $1; else if (commit == "") plain = $1 } END { print (commit != "" ? commit : plain) }' <<< "$listing")

plan=$(RELEASE_SHA=$1 TAG_COMMIT=$tag_commit VERSION=$version \
  RSPEC_LEAN_PUBLISHED=$rspec_lean MINITEST_LEAN_PUBLISHED=$minitest_lean \
  bash "$here/release-plan.sh")
printf '%s\nversion=%s\n' "$plan" "$version"

if grep -qx 'blocked=true' <<< "$plan"; then
  note="v$version points to $tag_commit, not $1, and a gem is not published. Nothing is released from this commit. Re-run the release run of $tag_commit. If GitHub no longer allows that re-run, run Bump Version with a manual level (see README, Releasing)."
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '**Release blocked.** %s\n' "$note" >> "$GITHUB_STEP_SUMMARY"
  fi
  if [ "$fail_if_blocked" = true ]; then
    echo "::error::$note" >&2
    exit 1
  fi
fi
