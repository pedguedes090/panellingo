#!/usr/bin/env bash
# Render site/deck.html to a 1280x720 PDF via headless Chrome.
# Usage: ./build-pdf.sh [output.pdf]
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${1:-$here/panellingo-deck.pdf}"

chrome=""
for candidate in \
  "/c/Program Files/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" \
  "/c/Program Files/Microsoft/Edge/Application/msedge.exe"
do
  if [ -x "$candidate" ]; then chrome="$candidate"; break; fi
done

if [ -z "$chrome" ]; then
  echo "no Chrome or Edge found" >&2
  exit 1
fi

# Chrome needs Windows paths, not MSYS paths.
uri="file:///$(cygpath -m "$here/deck.html")"
target="$(cygpath -w "$out")"

"$chrome" \
  --headless=new \
  --disable-gpu \
  --no-pdf-header-footer \
  --run-all-compositor-stages-before-draw \
  --virtual-time-budget=8000 \
  --print-to-pdf="$target" \
  "$uri" 2>/dev/null

echo "$out"
