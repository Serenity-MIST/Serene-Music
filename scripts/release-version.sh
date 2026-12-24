#!/usr/bin/env bash
# Works out what the Release workflow should do. Run from the repo root, on a
# checkout of the commit being released.
#
#   release-version.sh <pubspec> <event> <tag-or-empty>
#
#   event          github.event_name (push or workflow_dispatch)
#   tag-or-empty   the tag when the run was started by a tag push or by
#                  workflow_dispatch; empty for a push to main
#
# Prints name=, build=, tag=, should_release= lines (append them to $GITHUB_OUTPUT).
# Exits 1 with an ::error:: line when the tag's version differs from the pubspec.
# On a push to main, should_release is false when the tag v<name> is already on
# the remote (a normal "nothing to do", not a failure).
set -euo pipefail
pubspec="${1:?pubspec path}"; event="${2:?event name}"; given_tag="${3:-}"

line=$(grep -m1 -E '^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?(\+[0-9]+)?[[:space:]]*$' "$pubspec" || true)
if [ -z "$line" ]; then echo "::error::no 'version: x.y.z+N' or 'x.y.z-beta.1+N' line found in $pubspec" >&2; exit 1; fi
full=$(echo "$line" | sed -E 's/^version:[[:space:]]*//; s/[[:space:]]+$//')
name="${full%%+*}"
build="${full#*+}"
if [ "$build" = "$full" ]; then echo "::error::$pubspec version '$full' has no +N build number" >&2; exit 1; fi

if [ -n "$given_tag" ]; then
  if [ "${given_tag#v}" != "$name" ]; then
    echo "::error::tag $given_tag does not match app/pubspec.yaml version $name (change the pubspec or tag v$name)" >&2
    exit 1
  fi
  tag="$given_tag"; should=true
else
  tag="v$name"
  if git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1; then
    echo "Tag $tag already exists: nothing to release" >&2
    should=false
  else
    should=true
  fi
fi
echo "name=$name"
echo "build=$build"
echo "tag=$tag"
echo "should_release=$should"
