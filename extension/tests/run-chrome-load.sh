#!/usr/bin/env bash
# End-to-end check that the unpacked extension loads in Chrome and that its options page reaches
# a live server through the service worker.
#
#   bash extension/tests/run-chrome-load.sh
#
# Needs port 8000 free (the extension's host permission only covers 127.0.0.1:8000), Chrome, and
# node (for scripts/cdp_capture.mjs). A glossary term is seeded over HTTP with a UTF-8 body, then
# the page must render it back — which also proves the request/response encoding survives.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/../.." && pwd)"
out="${here}/out"
mkdir -p "$out"

python="${root}/server/.venv/Scripts/python.exe"
[ -x "$python" ] || python="${root}/server/.venv/bin/python"
[ -x "$python" ] || python="$(command -v python)"

chrome=""
for candidate in \
  "/c/Program Files/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Google/Chrome/Application/chrome.exe" \
  "/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" \
  "$(command -v google-chrome || true)" \
  "$(command -v chromium || true)"
do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then chrome="$candidate"; break; fi
done
if [ -z "$chrome" ]; then echo "no Chrome found" >&2; exit 2; fi
if ! command -v node > /dev/null; then echo "node is required for scripts/cdp_capture.mjs" >&2; exit 2; fi
if command -v netstat > /dev/null 2>&1 && netstat -ano 2>/dev/null | grep -q "127.0.0.1:8000 .*LISTENING"; then
  echo "port 8000 is busy — stop the other server first" >&2
  exit 3
fi

fail=0
pass() { echo "PASS $1${2:+ :: $2}"; }
bad() { echo "FAIL $1${2:+ :: $2}"; fail=$((fail + 1)); }
count_gt() { if [ "${2:-0}" -gt 0 ]; then pass "$1" "${3:-${2}}"; else bad "$1" "${3:-got 0}"; fi; }
count_zero() { if [ "${2:-1}" -eq 0 ]; then pass "$1" "${3:-}"; else bad "$1" "${3:-got ${2}}"; fi; }

db="$(mktemp -u)__load.db"
PANELLINGO_DB_PATH="$db" "$python" -m uvicorn panellingo.entrypoints.api:app \
  --app-dir "${root}/server/src" --host 127.0.0.1 --port 8000 > "${out}/server.log" 2>&1 &
server_pid=$!
profile="$(mktemp -d)"

cleanup() {
  kill "$profile_pid" 2>/dev/null
  kill "$server_pid" 2>/dev/null
  sleep 1
  if command -v netstat > /dev/null 2>&1 && command -v taskkill > /dev/null 2>&1; then
    for pid in $(netstat -ano | grep "127.0.0.1:8000 .*LISTENING" | awk '{print $NF}' | sort -u); do
      taskkill //PID "$pid" //F > /dev/null 2>&1
    done
  fi
  rm -f "$db" "$db-wal" "$db-shm" "${out}/term.json" 2>/dev/null
  rm -rf "$profile" 2>/dev/null
}
profile_pid=""
trap cleanup EXIT

for _ in $(seq 1 40); do
  curl -s --max-time 1 http://127.0.0.1:8000/v1/ping > /dev/null 2>&1 && break
  sleep 0.5
done
count_gt "server answers on 8000" "$(curl -s --max-time 3 http://127.0.0.1:8000/v1/ping | grep -c '"ok":true')" "ping"

# Seed a CJK term from a UTF-8 file: inline -d from a Windows shell mangles the bytes.
"$python" - "${out}/term.json" <<'PY'
import json, sys
json.dump(
    {"source_term": "ルフィ", "target_term": "Luffy", "pos": "character", "series_id": "default"},
    open(sys.argv[1], "w", encoding="utf-8"),
    ensure_ascii=False,
)
PY
curl -s --max-time 5 -X POST http://127.0.0.1:8000/v1/terms \
  -H 'Content-Type: application/json; charset=utf-8' \
  --data-binary "@${out}/term.json" > /dev/null
count_gt "CJK term round-trips through the API" \
  "$(curl -s --max-time 3 http://127.0.0.1:8000/v1/terms | grep -c 'ルフィ')" "UTF-8 intact"

ext_win="$(cygpath -w "${root}/extension" 2>/dev/null || echo "${root}/extension")"
"$chrome" --headless=new --disable-gpu --no-sandbox --enable-unsafe-extension-debugging \
  --remote-allow-origins='*' \
  --user-data-dir="$profile" --remote-debugging-port=9223 --window-size=900,1240 about:blank \
  > "${out}/chrome.log" 2>&1 &
profile_pid=$!
# CI machines start Chrome slower than a warm desktop: wait for the debug port.
for _ in $(seq 1 40); do
  curl -s --max-time 1 http://127.0.0.1:9223/json/version > /dev/null 2>&1 && break
  sleep 0.5
done

ext_id="$(node "${root}/scripts/cdp_capture.mjs" --port 9223 --load-unpacked "$ext_win" 2>"${out}/load.err" | tail -1)"
count_gt "extension loads" "$([ -n "$ext_id" ] && echo 1 || echo 0)" \
  "id=${ext_id:-none} err=$(head -c 200 "${out}/load.err" 2>/dev/null | tr '\n' ' ')"
if grep -qiE "failed to load|invalid manifest" "${out}/chrome.log"; then
  bad "no manifest errors" "$(grep -iE 'failed to load|invalid manifest' "${out}/chrome.log" | head -1)"
else
  pass "no manifest errors" "chrome.log clean"
fi

sleep 2
found="$(node "${root}/scripts/cdp_capture.mjs" --port 9223 --find Panellingo 2>/dev/null | tail -1)"
count_gt "service worker runs and identifies itself" \
  "$([ -n "$ext_id" ] && [ "$found" = "$ext_id" ] && echo 1 || echo 0)" \
  "find=${found:-none}"

node "${root}/scripts/cdp_capture.mjs" --port 9223 --via-sw --name Panellingo \
  --html "${out}/options.html" --png "${out}/options.png" --wait 2500 > /dev/null 2>&1
count_gt "options page opened by its own worker" "$(grep -c 'Panellingo' "${out}/options.html")" \
  "$(wc -c < "${out}/options.html" | tr -d ' ') bytes"
count_gt "glossary row rendered from the server" "$(grep -c 'data-delete=' "${out}/options.html")" \
  "term row in table"
count_gt "CJK source rendered in that row" "$(grep -c 'ルフィ' "${out}/options.html")" "encoding"
count_gt "translation rendered in that row" "$(grep -c '>Luffy<' "${out}/options.html")" "row content"
count_zero "no glossary error banner" "$(grep -c 'Could not load terms' "${out}/options.html")"
count_gt "options screenshot written" "$([ -s "${out}/options.png" ] && echo 1 || echo 0)" "${out}/options.png"
count_gt "refine control rendered" "$(grep -c 'id="refine"' "${out}/options.html")" "AI post-edit button"

# The worker is the only context that can hold a cross-origin event stream, and /v1/ping reports
# how many clients are attached to /v1/events — which makes the connection observable from here.
eval_in_page() {
  node "${root}/scripts/cdp_capture.mjs" --port 9223 --via-sw --name Panellingo \n    --wait 900 --eval "$1" 2>/dev/null | grep -o 'EVAL .*' | tail -1
}
subscribers() {
  curl -s --max-time 2 http://127.0.0.1:8000/v1/ping | grep -o '"subscribers":[0-9]*' | cut -d: -f2
}

started="$(eval_in_page "chrome.runtime.sendMessage({type:'events:start'})")"
count_gt "worker starts the live-sync stream" "$(printf '%s' "${started}" | grep -c '"running":true')" "${started:-no answer}"

subs=0
for _ in $(seq 1 20); do
  subs="$(subscribers)"
  [ "${subs:-0}" -gt 0 ] && break
  sleep 0.5
done
count_gt "server sees the subscriber open" "${subs:-0}" "subscribers=${subs:-0}"

stopped="$(eval_in_page "chrome.runtime.sendMessage({type:'events:stop'})")"
count_gt "worker stops the stream on request" "$(printf '%s' "${stopped}" | grep -c '"running":false')" "${stopped:-no answer}"

after=""
for _ in $(seq 1 10); do
  after="$(subscribers)"
  [ "${after:-1}" = "0" ] && break
  sleep 0.3
done
count_zero "server drops the subscriber after stop" "${after:-1}" "subscribers=${after:-?}"

# Real clock. The harness run uses --virtual-time-budget, which freezes Date.now(), so the render
# budget for a dense page is measured here, in ordinary Chrome, against the same overlay code.
# Software-rendered hosts are slower: override with RENDER_BUDGET_MS=<ms>.
budget="${RENDER_BUDGET_MS:-50}"
harness_uri="file:///$(cygpath -m "${root}/extension/tests/harness.html" 2>/dev/null || echo "${root}/extension/tests/harness.html")"
perf="$(node "${root}/scripts/cdp_capture.mjs" --port 9223 --url "$harness_uri" --wait 1500 --eval "
(async () => {
  const render = window.PanellingoRender;
  if (!render) return { ok: false, reason: 'renderer missing' };
  const many = [];
  for (let i = 0; i < 60; i += 1) {
    many.push({ id: 2000 + i, source: 's' + i, translation: 'dong ' + i,
      box: { x: (i % 4) * 0.25, y: Math.floor(i / 4) * 0.06, w: 0.24, h: 0.05 } });
  }
  const passes = 20;
  render.show({ x: 0, y: 0, w: 400, h: 300 }, { regions: many });
  render.clear();
  const started = Date.now();
  for (let p = 0; p < passes; p += 1) {
    render.show({ x: 0, y: 0, w: 400, h: 300 }, { regions: many });
    render.clear();
  }
  const perPass = (Date.now() - started) / passes;
  return { ok: perPass < ${budget}, perPass: Math.round(perPass * 100) / 100 };
})()
" 2>/dev/null | grep -o 'EVAL .*' | tail -1)"
count_gt "60 regions render under ${budget}ms on a real clock" "$(printf '%s' "${perf}" | grep -c '"ok":true')" "${perf:-no answer}"

echo "--- requests the server saw ---"
grep -oE '"(GET|POST) /v1/[^"]*"' "${out}/server.log" | sort | uniq -c

if [ "$fail" -ne 0 ]; then echo "SUMMARY ${fail} failed"; exit 1; fi
echo "SUMMARY all checks passed"
