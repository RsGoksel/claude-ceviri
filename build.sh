#!/bin/bash
# Derler, ~/Applications'a kurar ve girişte açılacak şekilde başlatır.
# Not: imza ad-hoc olduğu için her yeni derlemeden sonra Erişilebilirlik izni yeniden verilmelidir.
set -euo pipefail
cd "$(dirname "$0")"
ID=com.rsgoksel.claude-ceviri
APP="$HOME/Applications/Claude Çeviri.app"
CONF="$HOME/.config/claude-ceviri"
AGENT="$HOME/Library/LaunchAgents/$ID.plist"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Swift derleyicisi yok. Önce şunu çalıştır: xcode-select --install" >&2; exit 1
fi
CLAUDE=""
for c in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
  [ -x "$c" ] && CLAUDE="$c" && break
done
if [ -z "$CLAUDE" ]; then
  echo "Claude Code bulunamadı. Kur ve 'claude auth login' ile giriş yap: https://claude.com/claude-code" >&2; exit 1
fi

mkdir -p build
swiftc -O -swift-version 5 main.swift -o build/ClaudeCeviri
[ "${1:-}" = "--only-build" ] && exit 0

launchctl bootout "gui/$UID/$ID" 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$CONF" "$(dirname "$AGENT")"
cp build/ClaudeCeviri "$APP/Contents/MacOS/ClaudeCeviri"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>Claude Çeviri</string>
<key>CFBundleExecutable</key><string>ClaudeCeviri</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "$APP"
# Eski derlemeye ait izin kaydı artık geçersiz; silinmezse ayarda açık görünür ama çalışmaz.
tccutil reset Accessibility "$ID" >/dev/null || true
# Var olan prompt ve ayarların üstüne yazma.
[ -f "$CONF/prompt.md" ] || cp prompt.default.md "$CONF/prompt.md"
[ -f "$CONF/config.json" ] || echo '{"effort":"low","mode":"replace","model":"sonnet"}' > "$CONF/config.json"
cat > "$AGENT" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$ID</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/ClaudeCeviri</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
P
launchctl bootstrap "gui/$UID" "$AGENT"
echo "Kuruldu: $APP"
echo "Son adım: Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik → Claude Çeviri'yi aç."
