#!/bin/bash
set -u
RES="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Application Support/XiaoLongMusic"
LA="$HOME/Library/LaunchAgents"
LOG="$HOME/Library/Logs/XiaoLongMusic-install.log"
mkdir -p "$DEST" "$LA" "$HOME/Library/Logs"
exec >> "$LOG" 2>&1
echo "[$(date)] install start; resources=$RES dest=$DEST"

NODE_BIN="$(command -v node || true)"; [ -z "$NODE_BIN" ] && NODE_BIN=/usr/local/bin/node
PY_BIN="$(command -v python3 || true)"; [ -z "$PY_BIN" ] && PY_BIN=/usr/bin/python3
echo "node=$NODE_BIN python=$PY_BIN"

/usr/bin/ditto "$RES/server" "$DEST/server"
/usr/bin/ditto "$RES/lt-mac" "$DEST/lt-mac"
cp "$RES/run-tunnel.sh" "$DEST/run-tunnel.sh"
chmod +x "$DEST/run-tunnel.sh"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/潇潇乐控制台.app"
/usr/bin/ditto "$RES/XiaoLongMenu.app" "$HOME/Applications/潇潇乐控制台.app"
if [ ! -f "$DEST/server/config.json" ]; then cp "$RES/server/config.json" "$DEST/server/config.json"; fi
if [ ! -f "$DEST/server/access_token.txt" ]; then cp "$RES/server/access_token.txt" "$DEST/server/access_token.txt"; fi
printf '%s\n' 'https://wmm2233-mac-2026.loca.lt/?t=E4S2_8w2JBke' > "$DEST/address.txt"
cp "$RES/README-Mac公网.md" "$DEST/README-Mac公网.md" 2>/dev/null || true

mkdir -p "$DEST/lt-mac"
cat > "$DEST/start.command" <<CMD
#!/bin/bash
open -a /Applications/NeteaseMusic.app --args --enable-angle-features=disableBlendFuncExtended --use-angle=global --remote-debugging-port=9222
launchctl kickstart -k gui/\$(id -u)/com.wmm.ncremote.server 2>/dev/null || true
launchctl kickstart -k gui/\$(id -u)/com.wmm.ncremote.tunnel 2>/dev/null || true
sleep 3
echo "公网地址: https://wmm2233-mac-2026.loca.lt/?t=E4S2_8w2JBke"
open "https://wmm2233-mac-2026.loca.lt/?t=E4S2_8w2JBke"
CMD
chmod +x "$DEST/start.command"
cp "$DEST/start.command" "$HOME/Desktop/启动Mac公网遥控.command"
chmod +x "$HOME/Desktop/启动Mac公网遥控.command"

cat > "$LA/com.wmm.ncremote.server.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.wmm.ncremote.server</string>
<key>ProgramArguments</key><array><string>$PY_BIN</string><string>$DEST/server/server.py</string></array>
<key>WorkingDirectory</key><string>$DEST/server</string>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$HOME/Library/Logs/XiaoLongMusic-server.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/XiaoLongMusic-server.err</string>
</dict></plist>
PLIST

cat > "$LA/com.wmm.ncremote.tunnel.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.wmm.ncremote.tunnel</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$DEST/run-tunnel.sh</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$HOME/Library/Logs/XiaoLongMusic-tunnel.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/XiaoLongMusic-tunnel.err</string>
</dict></plist>
PLIST

cat > "$LA/com.wmm.ncremote.netease.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.wmm.ncremote.netease</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>/Applications/NeteaseMusic.app</string><string>--args</string><string>--enable-angle-features=disableBlendFuncExtended</string><string>--use-angle=global</string><string>--remote-debugging-port=9222</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST

cat > "$LA/com.wmm.ncremote.menubar.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.wmm.ncremote.menubar</string>
<key>ProgramArguments</key><array><string>$HOME/Applications/潇潇乐控制台.app/Contents/MacOS/XiaoLongMenu</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST

# best effort deps
"$PY_BIN" -m pip install --user --quiet psutil requests websocket-client 2>/dev/null || true
pkill -x NeteaseMusic 2>/dev/null || true
for label in com.wmm.ncremote.server com.wmm.ncremote.tunnel com.wmm.ncremote.netease com.wmm.ncremote.menubar; do
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$LA/$label.plist" 2>/dev/null || true
  launchctl enable "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl kickstart -k "gui/$(id -u)/$label" 2>/dev/null || true
done

ok=0
for i in $(seq 1 20); do
  if curl -fsS --max-time 2 http://127.0.0.1:8000/api/health >/dev/null 2>&1; then ok=1; break; fi
  sleep 1
done
URL="https://wmm2233-mac-2026.loca.lt/?t=E4S2_8w2JBke"
if [ "$ok" = 1 ]; then
  /usr/bin/osascript -e "display dialog \"潇潇乐 Mac 服务已安装并启动。\\n\\n客户端地址：\\n$URL\\n\\n首次连接可能需要等待 5-10 秒。\" buttons {\"好\"} default button 1" >/dev/null 2>&1 &
else
  /usr/bin/osascript -e "display dialog \"服务启动超时，请打开日志查看：\\n$HOME/Library/Logs/XiaoLongMusic-server.err\" buttons {\"好\"} default button 1" >/dev/null 2>&1 &
fi
echo "[$(date)] install done ok=$ok"
