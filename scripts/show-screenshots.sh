#!/usr/bin/env bash
# Puts the screenshots in one comment on the pull request, replaced on each run. CI only: needs
# GH_TOKEN, GITHUB_REPOSITORY, PR and SHA. show-screenshots.sh <folder of PNGs>
set -euo pipefail
shots=$(cd "$1" && pwd)

# A comment can only show images GitHub hosts, so they go on a branch of their own.
branch=ci-screenshots
work=$(mktemp -d)
cd "$work"
git init -q
git remote add origin "https://x-access-token:$GH_TOKEN@github.com/$GITHUB_REPOSITORY"
if git fetch -q --depth 1 origin "$branch"; then git checkout -q FETCH_HEAD; else git checkout -q --orphan "$branch"; fi
mkdir -p "$SHA"
cp "$shots"/*.png "$SHA/"
git add "$SHA"
if ! git diff --cached --quiet; then
  git -c user.name=github-actions -c user.email=github-actions@users.noreply.github.com commit -qm "screenshots $SHA"
  git push -q origin "HEAD:refs/heads/$branch"
fi

marker='<!-- get-to-work-screenshots -->'
image() { # <file> <width>
  echo "<img src=\"https://github.com/$GITHUB_REPOSITORY/blob/$branch/$SHA/$1?raw=true\" width=\"$2\" alt=\"${1%.png}\">"
}
{
  echo "$marker"
  echo "## Screenshots (${SHA:0:7})"
  echo
  echo "Taken by CI in simulators, with made-up delays."
  echo
  for file in "$shots"/*.png; do
    name=$(basename "$file")
    [[ $name == watch-* ]] || image "$name" 220
  done
  echo
  for file in "$shots"/watch-*.png; do
    [ -e "$file" ] && image "$(basename "$file")" 180
  done
} > comment.md

comment=$(gh api "repos/$GITHUB_REPOSITORY/issues/$PR/comments?per_page=100" --jq "[.[] | select(.body | startswith(\"$marker\")) | .id][0] // empty")
if [ -n "$comment" ]; then
  gh api -X PATCH "repos/$GITHUB_REPOSITORY/issues/comments/$comment" -F body=@comment.md --jq .html_url
else
  gh api -X POST "repos/$GITHUB_REPOSITORY/issues/$PR/comments" -F body=@comment.md --jq .html_url
fi
