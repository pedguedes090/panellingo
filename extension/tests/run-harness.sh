#!/usr/bin/env bash
# Run the renderer harness in headless Chrome: asserts overlay geometry, edit flow,
# hide/show and Esc, then writes a screenshot next to this script.
# Usage: ./run-harness.sh [--keep]
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out_dir="${here}/out"
mkdir -p "$out_dir"

chrome=""
for candidate in \
  "/c/Program Files/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" \
  "/c/Program Files/Microsoft/Edge/Application/msedge.exe" \
  "$(command -v google-chrome || true)" \
  "$(command -v chromium || true)"
do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then chrome="$candidate"; break; fi
done

if [ -z "$chrome" ]; then
  echo "no Chrome or Edge found" >&2
  exit 2
fi

uri="file:///$(cygpath -m "${here}/harness.html" 2>/dev/null || echo "${here}/harness.html")"
profile="$(mktemp -d)"

"$chrome" --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
  --window-size=900,620 --virtual-time-budget=9000 \
  --user-data-dir="$profile" \
  --dump-dom "$uri" > "${out_dir}/dom.html" 2>/dev/null

"$chrome" --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
  --window-size=900,620 --virtual-time-budget=9000 \
  --user-data-dir="$profile" \
  --screenshot="$(cygpath -w "${out_dir}/overlay.png" 2>/dev/null || echo "${out_dir}/overlay.png")" \
  --window-size=900,620 "$uri" > /dev/null 2>&1

rm -rf "$profile"

echo "--- results ---"
grep -E '^(PASS|FAIL|SUMMARY)' "${out_dir}/dom.html" | sed -e 's/<[^>]*>//g'
echo "--- screenshot: ${out_dir}/overlay.png"

if grep -q 'FAIL' "${out_dir}/dom.html"; then
  exit 1
fi
