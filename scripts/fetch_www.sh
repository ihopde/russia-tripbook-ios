#!/bin/bash
# 从已发布的行程书站点拉取 index.html 与全部图片/视频到 ./www（打包进 App 的资源）
# 站点需要 sharecode 才能访问（?sharecode=...），资源逐个带上同一 sharecode。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WWW="$ROOT/www"
BASE="${BASE_URL:-https://russia-2027-tripbook.app.workbuddy.host}"
SC="${SHARECODE:-G4PCD5Q3ET}"

rm -rf "$WWW"
mkdir -p "$WWW"

curl -fsSL --retry 3 "$BASE/index.html?sharecode=$SC" -o "$WWW/index.html"
echo "index.html: $(wc -c < "$WWW/index.html" | tr -d ' ') bytes"

LIST="$ROOT/.assets.txt"
grep -oE '(img|video)/[A-Za-z0-9._-]+' "$WWW/index.html" | sort -u > "$LIST"
TOTAL=$(wc -l < "$LIST" | tr -d ' ')
echo "assets referenced: $TOTAL"

fetch_one() {
  f="$1"; base="$2"; sc="$3"; out="$4"
  mkdir -p "$out/$(dirname "$f")"
  curl -fsSL --retry 3 --retry-delay 1 "$base/$f?sharecode=$sc" -o "$out/$f"
}
export -f fetch_one

if ! xargs -P 6 -I{} bash -c 'fetch_one "$@"' _ {} "$BASE" "$SC" "$WWW" < "$LIST"; then
  echo "WARN: some asset download failed, will verify below" >&2
fi

MISSING=0
COUNT=0
while IFS= read -r f; do
  if [ -s "$WWW/$f" ]; then
    COUNT=$((COUNT + 1))
  else
    echo "MISSING $f"
    MISSING=1
  fi
done < "$LIST"
echo "downloaded $COUNT / $TOTAL, missing=$MISSING"
du -sh "$WWW"
if [ "$MISSING" != "0" ]; then exit 1; fi
