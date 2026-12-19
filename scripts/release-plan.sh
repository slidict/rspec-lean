#!/usr/bin/env bash
# Decides what one release run does for the version in lib/rspec_lean/version.rb.
# Pure: the caller looks up the facts and passes them in the environment.
#
#   RELEASE_SHA                commit this run releases
#   TAG_COMMIT                 commit the tag v<VERSION> points to on origin, empty if absent
#   VERSION                    version of both gems
#   RSPEC_LEAN_PUBLISHED       true or false, from rubygems-version-published.sh
#   MINITEST_LEAN_PUBLISHED    true or false
#
# Prints key=value lines for $GITHUB_OUTPUT: needed, tag, tag_action (create,
# keep or none), publish_rspec_lean, publish_minitest_lean and blocked. A tag
# is never moved. When it points at another commit while a gem is unpublished,
# this run is not the release run of that version: it releases nothing, warns
# and reports blocked=true, so an unrelated push to main stays green. The
# caller decides whether blocked is fatal (release-check.sh --fail-if-blocked,
# used by the release job's recheck). The missing gem is published by
# re-running the original release run or, once GitHub no longer allows that,
# by bumping the version with a manual level (the missing gem then skips this
# version).
set -euo pipefail

: "${RELEASE_SHA:?}" "${VERSION:?}"
TAG_COMMIT=${TAG_COMMIT-}
for flag in RSPEC_LEAN_PUBLISHED MINITEST_LEAN_PUBLISHED; do
  case "${!flag-}" in
    true | false) ;;
    *)
      echo "::error::$flag must be true or false" >&2
      exit 1
      ;;
  esac
done

tag="v$VERSION"
publish() { [ "$1" = true ] && echo false || echo true; }
publish_rspec_lean=$(publish "$RSPEC_LEAN_PUBLISHED")
publish_minitest_lean=$(publish "$MINITEST_LEAN_PUBLISHED")

blocked=false
if [ "$publish_rspec_lean" = false ] && [ "$publish_minitest_lean" = false ]; then
  needed=false
  tag_action=none
elif [ -z "$TAG_COMMIT" ]; then
  needed=true
  tag_action=create
elif [ "$TAG_COMMIT" = "$RELEASE_SHA" ]; then
  # A re-run after a partial success: the tag is already in place.
  needed=true
  tag_action=keep
else
  echo "::warning::$tag points to $TAG_COMMIT, not $RELEASE_SHA, and a gem is not published. Releasing nothing from this commit. Re-run the release run of $TAG_COMMIT. If GitHub no longer allows that re-run, run Bump Version with a manual level; the gem that failed then skips $VERSION." >&2
  blocked=true
  needed=false
  tag_action=none
  publish_rspec_lean=false
  publish_minitest_lean=false
fi

printf '%s\n' "needed=$needed" "tag=$tag" "tag_action=$tag_action" \
  "publish_rspec_lean=$publish_rspec_lean" "publish_minitest_lean=$publish_minitest_lean" "blocked=$blocked"
