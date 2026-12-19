#!/usr/bin/env bash
# Usage: push-gem.sh <gem> <version>
# Pushes <gem>-<version>.gem. If the push fails, asks RubyGems.org whether that
# version is listed now: a concurrent run, or a push whose reply was lost, may
# have published it. The push counts as done only when the SHA-256 RubyGems.org
# reports for the version equals the SHA-256 of the built file. A different
# checksum, a listing without one, or a listing that cannot be read fails the
# step. The listing is read a few times, because it can lag behind a publish;
# errors of attempts before the last one stay out of the log.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <gem> <version>" >&2
  exit 2
fi
gem=$1
version=$2
here=$(dirname "$0")
file="$gem-$version.gem"

if gem push "$file"; then
  exit 0
fi

if [ ! -f "$file" ]; then
  echo "::error::Could not push $gem $version: $file does not exist" >&2
  exit 1
fi
built=$(ruby -rdigest -e 'puts Digest::SHA256.file(ARGV.fetch(0)).hexdigest' "$file")

errors=$(mktemp)
trap 'rm -f "$errors"' EXIT
attempts=${RUBYGEMS_ATTEMPTS:-3}
for ((attempt = 1; attempt <= attempts; attempt++)); do
  sleep "${RUBYGEMS_RETRY_DELAY:-5}"
  if listed=$(bash "$here/rubygems-version-published.sh" "$gem" "$version" --sha 2> "$errors"); then
    if [ "$listed" = "$built" ]; then
      echo "::notice::$gem $version is already on RubyGems.org with the same checksum. Nothing left to push."
      exit 0
    elif [ "$listed" != false ]; then
      echo "::error::$gem $version is on RubyGems.org with a different checksum than the gem built here ($listed, not $built)" >&2
      exit 1
    fi
  fi
done
cat "$errors" >&2
echo "::error::Could not push $gem $version" >&2
exit 1
