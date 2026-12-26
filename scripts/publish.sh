#!/bin/bash
# 把构建结果（status.txt / build.log / IPA）推到 artifacts 分支，便于本机读取最新结果
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="$ROOT/build/artifacts"
rm -rf "$OUT"
mkdir -p "$OUT"

{
  if [ -f "dist/TripBook-unsigned.ipa" ]; then
    echo "result=ok"
    echo "commit=${GITHUB_SHA:-unknown}"
    echo "size=$(wc -c < dist/TripBook-unsigned.ipa | tr -d ' ')"
    echo "sha256=$(shasum -a 256 dist/TripBook-unsigned.ipa | awk '{print $1}')"
  else
    echo "result=fail"
    echo "commit=${GITHUB_SHA:-unknown}"
  fi
  echo "--- build.log tail ---"
  if [ -f build.log ]; then tail -n 60 build.log; fi
} > "$OUT/status.txt"

if [ -f "dist/TripBook-unsigned.ipa" ]; then
  cp "dist/TripBook-unsigned.ipa" "$OUT/TripBook-unsigned.ipa"
fi
if [ -f build.log ]; then cp build.log "$OUT/build.log"; fi

cd "$OUT"
git init -q -b artifacts
git config user.email "actions@users.noreply.github.com"
git config user.name "github-actions"
git add -A
git commit -q -m "ios build ${GITHUB_SHA:-local}" || true
git push -f "https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" artifacts:artifacts
echo "published to artifacts branch"
