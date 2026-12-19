#!/usr/bin/env bash
# Usage: push-gem.sh <gem> <version>
# Pushes <gem>-<version>.gem. If the push fails, asks RubyGems.org whether the
# version is listed now: a concurrent run, or a push whose reply was lost, may
# have published it, and then there is nothing left to do. Any other failure,
# including a listing that cannot be read, fails the step.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <gem> <version>" >&2
  exit 2
fi
gem=$1
version=$2
here=$(dirname "$0")

if gem push "$gem-$version.gem"; then
  exit 0
fi

# The version list can lag behind a publish, so look a few times.
attempts=${RUBYGEMS_ATTEMPTS:-3}
for ((attempt = 1; attempt <= attempts; attempt++)); do
  sleep "${RUBYGEMS_RETRY_DELAY:-5}"
  if [ "$(bash "$here/rubygems-version-published.sh" "$gem" "$version")" = true ]; then
    echo "::notice::$gem $version is already on RubyGems.org. Nothing left to push."
    exit 0
  fi
done
echo "::error::Could not push $gem $version" >&2
exit 1
