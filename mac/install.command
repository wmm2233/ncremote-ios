#!/bin/bash
# 潇潇乐单 App 安装器：只安装本机服务、隧道和网易云启动项，不创建第二个 App
set -u
RES="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Application Support/XiaoLongMusic"
LA="$HOME/Library/LaunchAgents"
LOG="$HOME/Library/Logs/XiaoLongMusic-install.log"
mkdir -p "$DEST" "$LA" "$HOME/Library/Logs"
exec >> "$LOG" 2>&1
echo "[$(date)] install start; resources=$RES"

NODE_BIN="$(command -v node || true)"; [ -z "$NODE_BIN" ] && NODE_BIN=/usr/local/bin/node
PY_BIN="$(command -v python3 || true)"; [ -z "$PY_BIN" ] && PY_BIN=/usr/bin/python3

/usr/bin/ditto "$RES/server" "$DEST/server"
/usr/bin/ditto "$RES/lt-mac" "$DEST/lt-mac"
cp "$RES/run-tunnel.sh" "$DEST/run-tunnel.sh"
chmod +x "$DEST/run-tunnel.sh"
if [ ! -f "$DEST/server/config.json" ]; then cp "$RES/server/config.json" "$DEST/server/config.json"; fi
if [ ! -f "$DEST/server/access_token.txt" ]; then cp "$RES/server/access_token.txt" "$DEST/server/access_token.txt"; fi
cp "$RES/README-Mac公网.md" "$DEST/README-Mac公网.md" 2>/dev/null || true
rm -f "$LA/com.wmm.ncremote.menubar.plist"
launchctl bootout "gui/$(id -u)/com.wmm.ncremote.menubar" 2>/dev/null || true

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
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-n</string><string>-a</string><string>/Applications/NeteaseMusic.app</string><string>--args</string><string>--remote-debugging-port=9222</string><string>--enable-angle-features=disableBlendFuncExtended</string><string>--use-angle=global</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST

"$PY_BIN" -m pip install --user --quiet psutil requests websocket-client 2>/dev/null || true
for label in com.wmm.ncremote.server com.wmm.ncremote.tunnel com.wmm.ncremote.netease; do
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$LA/$label.plist" 2>/dev/null || true
  launchctl enable "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl kickstart -k "gui/$(id -u)/$label" 2>/dev/null || true
done
echo "[$(date)] install done"
