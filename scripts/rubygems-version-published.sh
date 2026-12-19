#!/usr/bin/env bash
# Usage: rubygems-version-published.sh <gem> <version> [--sha]
# Prints true when RubyGems.org lists the version, false when it does not.
# With --sha it prints the SHA-256 that RubyGems.org reports for the version's
# ruby-platform gem instead of true, and fails if the entry has none.
# An HTTP error, a failed request or a malformed response exits non-zero and
# prints nothing on stdout, so a caller never mistakes it for "unpublished".
# The one exception is 404, which RubyGems.org returns for a gem that has never
# been published: its versions are then all unpublished.
# A network failure of curl, a 429 or a 5xx is retried (RUBYGEMS_ATTEMPTS times,
# default 3, RUBYGEMS_RETRY_DELAY seconds apart, default 5) before the script
# fails. Any other curl failure, such as a missing curl, fails at once.
set -euo pipefail

mode=listed
if [ "$#" -eq 3 ] && [ "$3" = --sha ]; then
  mode=sha
elif [ "$#" -ne 2 ]; then
  echo "usage: $0 <gem> <version> [--sha]" >&2
  exit 2
fi
gem=$1
version=$2
if [[ ! $gem =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
  echo "::error::Invalid gem name" >&2
  exit 1
fi
version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if [[ ! $version =~ $version_pattern ]]; then
  echo "::error::Invalid version" >&2
  exit 1
fi

attempts=${RUBYGEMS_ATTEMPTS:-3}
delay=${RUBYGEMS_RETRY_DELAY:-5}
response=$(mktemp)
trap 'rm -f "$response"' EXIT
attempt=1
while :; do
  if status=$(curl --silent --show-error --location --fail --connect-timeout 5 --max-time 30 \
    --output "$response" --write-out '%{http_code}' \
    "https://rubygems.org/api/v1/versions/$gem.json"); then
    :
  else
    code=$?
    case "$code" in
      22) : ;; # HTTP error: classify the reported status below.
      5 | 6 | 7 | 18 | 28 | 35 | 52 | 55 | 56) status=unreachable ;; # network errors
      *)
        echo "::error::curl failed with exit code $code. Is curl installed?" >&2
        exit 1
        ;;
    esac
  fi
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
    MODE=$mode VERSION=$version ruby -rjson -e '
      begin
        versions = JSON.parse($stdin.read)
      rescue JSON::ParserError
        abort "::error::Malformed RubyGems.org versions response"
      end
      unless versions.is_a?(Array) && versions.all? { |entry| entry.is_a?(Hash) && entry["number"].is_a?(String) }
        abort "::error::Unexpected RubyGems.org versions response"
      end
      listed = versions.select { |entry| entry["number"] == ENV.fetch("VERSION") }
      if ENV.fetch("MODE") == "sha"
        entry = listed.find { |item| item["platform"].nil? || item["platform"] == "ruby" }
        sha = entry && entry["sha"]
        if entry && !(sha.is_a?(String) && sha.match?(/\A\h{64}\z/))
          abort "::error::RubyGems.org reports no SHA-256 for this version"
        end
        puts(entry ? sha : false)
      else
        puts !listed.empty?
      end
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
