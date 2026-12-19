#!/usr/bin/env bash
# Usage: rubygems-version-published.sh <gem> <version>
# Prints true when RubyGems.org lists the version, false when it does not.
# An HTTP error, a failed request or a malformed response exits non-zero and
# prints nothing on stdout, so a caller never mistakes it for "unpublished".
# The one exception is 404, which RubyGems.org returns for a gem that has never
# been published: its versions are then all unpublished.
# A failed request, a 429 or a 5xx is retried (RUBYGEMS_ATTEMPTS times, default
# 3, RUBYGEMS_RETRY_DELAY seconds apart, default 5) before the script fails.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <gem> <version>" >&2
  exit 2
fi
gem=$1
version=$2
if [[ ! $gem =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
  echo "::error::Invalid gem name" >&2
  exit 1
fi
if [[ ! $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "::error::Invalid version" >&2
  exit 1
fi

attempts=${RUBYGEMS_ATTEMPTS:-3}
delay=${RUBYGEMS_RETRY_DELAY:-5}
response=$(mktemp)
trap 'rm -f "$response"' EXIT
attempt=1
while :; do
  status=$(curl --silent --show-error --location --max-time 30 \
    --output "$response" --write-out '%{http_code}' \
    "https://rubygems.org/api/v1/versions/$gem.json") || status=unreachable
  case "$status" in
    unreachable | 429 | 5??)
      if [ "$attempt" -lt "$attempts" ]; then
        attempt=$((attempt + 1))
        sleep "$delay"
        continue
      fi
      ;;
  esac
  break
done
if [ "$status" = unreachable ]; then
  echo "::error::Could not reach RubyGems.org" >&2
  exit 1
fi

case "$status" in
  200)
    VERSION=$version ruby -rjson -e '
      begin
        versions = JSON.parse($stdin.read)
      rescue JSON::ParserError
        abort "::error::Malformed RubyGems.org versions response"
      end
      unless versions.is_a?(Array) && versions.all? { |entry| entry.is_a?(Hash) && entry["number"].is_a?(String) }
        abort "::error::Unexpected RubyGems.org versions response"
      end
      puts versions.any? { |entry| entry["number"] == ENV.fetch("VERSION") }
    ' < "$response"
    ;;
  404)
    echo false
    ;;
  *)
    echo "::error::Could not list versions on RubyGems.org (HTTP $status)" >&2
    exit 1
    ;;
esac
