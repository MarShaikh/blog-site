#!/bin/zsh
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

VAULT="/Users/mrfshk/Documents/Everything"
SRC="$VAULT/Blog stuff/Posts/"
REPO="/Users/mrfshk/Documents/blog-site"
DST="$REPO/content/"
ATTACH_DIR="attachments"
LOCK="/tmp/blog-sync.lock"

if ! mkdir "$LOCK" 2>/dev/null; then
  exit 0
fi
STAGE="$(mktemp -d)"
chmod 755 "$STAGE"
trap 'rm -rf "$STAGE"; rmdir "$LOCK"' EXIT

cd "$REPO"

# Only publish from main. On any other branch, sync files into the working
# tree but leave committing to the person working on that branch.
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$BRANCH" == "main" ]]; then
  # Pick up merged PRs first, so the push below is not rejected.
  git pull --ff-only --quiet origin main
fi

# 1. Posts. The attachments folder is excluded so --delete leaves it alone;
#    step 2 manages it.
rsync -a --delete \
  --exclude '.DS_Store' --exclude '.obsidian' --exclude '.trash' \
  --exclude "/$ATTACH_DIR/" \
  "$SRC" "$DST"

# 2. Images and other files embedded with ![[name.ext]]. Obsidian keeps them
#    elsewhere in the vault, so find each one by name and copy it into
#    content/attachments/, where Quartz's shortest-path link resolution finds it.
embeds=("${(@f)$(grep -rhoE '!\[\[[^]]+\]\]' --include='*.md' "$SRC" 2>/dev/null | sort -u || true)}")
for embed in "${embeds[@]}"; do
  [[ -z "$embed" ]] && continue
  name="${embed#'![['}"
  name="${name%']]'}"
  name="${name%%|*}" # drop |300 size suffix
  name="${name%%#*}" # drop #heading / #^block suffix
  base="${name:t}"
  # Note embeds (no extension, or .md) are rendered by Quartz from content itself.
  [[ "$base" != *.* || "$base" == *.md ]] && continue

  found=""
  if [[ "$name" == */* && -f "$VAULT/$name" ]]; then
    found="$VAULT/$name"
  else
    found="$(find "$VAULT" -type f -name "$base" \
      -not -path '*/.obsidian/*' -not -path '*/.trash/*' -print -quit 2>/dev/null)"
  fi

  if [[ -n "$found" ]]; then
    cp -p "$found" "$STAGE/$base"
  else
    echo "sync-posts: embedded file not found in vault: $name" >&2
  fi
done
mkdir -p "$DST$ATTACH_DIR"
rsync -a --delete "$STAGE/" "$DST$ATTACH_DIR/"

# 3. Commit and publish.
if [[ "$BRANCH" != "main" ]]; then
  echo "sync-posts: on branch '$BRANCH', synced files but skipped commit and push" >&2
  exit 0
fi

if [[ -n "$(git status --porcelain content/)" ]]; then
  git add content/
  git commit -m "Sync posts from Obsidian vault"
  git push origin main
fi
