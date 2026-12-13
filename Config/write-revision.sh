#!/bin/sh
# Writes into a development build which commit it was built from, for
# Settings → About (`AppBuild`). A build for TestFlight or the App Store is a
# Release build: there the build phase does not run this.
set -eu

file="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Revision.json"

# Not from a checkout: nothing to say, and nothing left from before.
if ! commit=$(git -C "$SRCROOT" rev-parse --short HEAD 2>/dev/null); then
  rm -f "$file"
  exit 0
fi

# Detached, there is no branch.
branch=$(git -C "$SRCROOT" symbolic-ref --short -q HEAD || true)
if [ -n "$(git -C "$SRCROOT" status --porcelain)" ]; then changed=true; else changed=false; fi

# A branch name may hold a quote; a backslash git refuses.
branch=$(printf '%s' "$branch" | sed 's/"/\\"/g')
printf '{"branch":"%s","commit":"%s","hasChanges":%s,"builtAt":%s}\n' \
  "$branch" "$commit" "$changed" "$(date +%s)" > "$file"
