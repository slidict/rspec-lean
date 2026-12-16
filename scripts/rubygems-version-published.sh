#!/usr/bin/env bash
set -euo pipefail
: "${VERSION:?Set VERSION to the gem version to check}"
GEM=${GEM-rspec-lean}
if [[ ! $GEM =~ ^[a-z0-9-]+$ ]]; then
  echo "::error::Invalid gem name" >&2
  exit 1
fi

response=$(mktemp)
trap 'rm -f "$response"' EXIT
status=$(curl --silent --show-error --location --max-time 30 \
  --output "$response" --write-out '%{http_code}' \
  "https://rubygems.org/api/v1/versions/$GEM.json")

case "$status" in
  200)
    ruby -rjson -e '
      versions = JSON.parse(STDIN.read)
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
