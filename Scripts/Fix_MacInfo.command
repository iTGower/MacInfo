#!/bin/bash
set -e

APP_PATH="/Applications/MacInfo.app"

if [ ! -d "$APP_PATH" ]; then
    echo "❌ Сначала перетащите MacInfo.app в папку Программы (Applications)."
    exit 1
fi

BUNDLE_ID=$(defaults read "$APP_PATH/Contents/Info" CFBundleIdentifier 2>/dev/null || echo "com.opusiT.MacInfo")
echo "▶ Настройка разрешений для: $APP_PATH ($BUNDLE_ID)"

killall MacInfo 2>/dev/null || true

xattr -cr "$APP_PATH"
codesign --force --deep --preserve-metadata=entitlements --sign - "$APP_PATH"
echo "✓ Карантин снят, локальная подпись с entitlements обновлена"

USER_TCC="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
sqlite3 "$USER_TCC" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceCamera', '$BUNDLE_ID', 0, 2, 4, 1, 0);" 2>/dev/null || true
sqlite3 "$USER_TCC" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceMicrophone', '$BUNDLE_ID', 0, 2, 4, 1, 0);" 2>/dev/null || true
echo "✓ Разрешения Камера и Микрофон обновлены"

SYS_TCC="/Library/Application Support/com.apple.TCC/TCC.db"
if sudo sqlite3 "$SYS_TCC" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceScreenCapture', '$BUNDLE_ID', 0, 2, 4, 1, 0); INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceSystemPolicyAppBundles', '$BUNDLE_ID', 0, 2, 4, 1, 0);" 2>/dev/null; then
    echo "✓ Разрешения Запись экрана и Управление программами прописаны"
else
    echo "⚠ Запись экрана и Управление программами: если SIP включён, включите тумблеры MacInfo в Системных настройках → Конфиденциальность и безопасность"
fi

killall tccd 2>/dev/null || true
sudo killall tccd 2>/dev/null || true
sleep 0.5
open "$APP_PATH"
echo "🎉 Готово! MacInfo запущен."
