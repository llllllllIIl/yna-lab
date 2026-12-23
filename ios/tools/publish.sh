#!/bin/bash
# publish.sh IPA: the release of this run on GitHub, then the source AltStore reads, on the branch "altstore".
set -euo pipefail
IPA=$(realpath "$1"); VERSION=2.0.$GITHUB_RUN_NUMBER; TAG=v$VERSION
TOOLS=$(cd "$(dirname "$0")" && pwd); WORK=$(mktemp -d)
# Only the news of this version: older ones come after a line of dashes.
sed '/^---$/,$d' "$TOOLS/../NOVITA.md" > "$WORK/notes.md"
gh release create "$TAG" "$IPA" --target "$GITHUB_SHA" --latest --title "YNA Lab $VERSION" --notes-file "$WORK/notes.md"

git init -q -b altstore "$WORK/site"; cd "$WORK/site"
git remote add origin "https://x-access-token:$GH_TOKEN@github.com/$GITHUB_REPOSITORY.git"
# Without the branch this is the first release; any other failure must not empty the list of versions.
if [ -n "$(git ls-remote origin refs/heads/altstore)" ]; then git fetch -q --depth 1 origin altstore; git reset -q --hard FETCH_HEAD; fi
python3 "$TOOLS/make_source.py" "$IPA" "$TAG" "$GITHUB_REPOSITORY" apps.json apps.json "$WORK/notes.md"
git add apps.json
git -c user.name="$GITHUB_ACTOR" -c user.email="$GITHUB_ACTOR_ID+$GITHUB_ACTOR@users.noreply.github.com" commit -q -m "AltStore source: $TAG"
git push -q origin altstore

# The versions apps.json does not list any more.
gh release list -R "$GITHUB_REPOSITORY" --limit 100 --json tagName --jq '.[].tagName' | grep '^v2\.' | tail -n +11 |
  while read -r old; do gh release delete "$old" -R "$GITHUB_REPOSITORY" -y --cleanup-tag; done
