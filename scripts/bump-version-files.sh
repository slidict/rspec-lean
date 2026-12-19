#!/usr/bin/env bash
# Usage: bump-version-files.sh <current> <next>
# Moves both gems from <current> to <next>: the single version source
# lib/rspec_lean/version.rb and every lockfile entry for the two local gems.
# Run from the repository root. Fails if anything still names <current>.
# Tolerates CRLF line endings (a Windows checkout with core.autocrlf) and keeps
# each file's line endings as they are.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <current> <next>" >&2
  exit 2
fi
current=$1
next=$2
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if [[ ! $current =~ $semver ]] || [[ ! $next =~ $semver ]]; then
  echo "::error::Versions must be x.y.z" >&2
  exit 1
fi
current_re=${current//./\\.}

file=lib/rspec_lean/version.rb
sed -i "s/VERSION = \"${current_re}\"/VERSION = \"${next}\"/" "$file"
if ! grep -qF "VERSION = \"${next}\"" "$file"; then
  echo "::error::$file does not hold VERSION = \"${current}\"" >&2
  exit 1
fi

# Gemfile.lock records each local gem under PATH and, with checksums, under
# CHECKSUMS. CI and the release install with a frozen lockfile.
for gem in rspec-lean minitest-lean; do
  sed -i "s/^\( *${gem} (\)${current_re})/\1${next})/" Gemfile.lock
  if ! tr -d '\r' < Gemfile.lock | grep -qxF "    ${gem} (${next})"; then
    echo "::error::Gemfile.lock has no ${gem} (${next}) entry" >&2
    exit 1
  fi
  if grep -F "${gem} (${current})" Gemfile.lock; then
    echo "::error::Gemfile.lock still contains ${gem} ${current}" >&2
    exit 1
  fi
done
