#!/bin/bash
NODE="$(command -v node || echo /usr/local/bin/node)"
LT="$HOME/Library/Application Support/XiaoLongMusic/lt-mac/node_modules/localtunnel/bin/lt.js"
while true; do
  TMP="/tmp/ncr-lt-$$-$RANDOM.log"
  "$NODE" "$LT" --port 8000 --subdomain wmm2233-mac-2026 > "$TMP" 2>&1 &
  PID=$!
  sleep 6
  if grep -q 'https://wmm2233-mac-2026.loca.lt' "$TMP"; then
    cat "$TMP"
    wait "$PID"
  else
    cat "$TMP"
    kill "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    rm -f "$TMP"
    sleep 4
  fi
done
