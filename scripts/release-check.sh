#!/usr/bin/env bash
# Usage: release-check.sh <release-sha>
# Looks up the facts for a release of the version in lib/rspec_lean/version.rb
# (whether each gem is published, and where the tag points on origin) and
# prints the plan from release-plan.sh plus version=<version>.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <release-sha>" >&2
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

RELEASE_SHA=$1 TAG_COMMIT=$tag_commit VERSION=$version \
  RSPEC_LEAN_PUBLISHED=$rspec_lean MINITEST_LEAN_PUBLISHED=$minitest_lean \
  bash "$here/release-plan.sh"
echo "version=$version"
