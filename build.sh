#!/bin/bash
set -euo pipefail

SIGN_IDENTITY=""
NOTARY_PROFILE="AC_PASSWORD"

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacInfo"
SCHEME_NAME="MacInfo"
BUILD_DIR="$PROJECT_DIR/build_output"

if [ $# -eq 0 ] && [ -z "${MACSENSE_ARCH:-}" ]; then
    TARGETS=("arm64" "x86_64" "universal")
else
    TARGETS=("${1:-$MACINFO_ARCH}")
fi

mkdir -p "$BUILD_DIR"
BUILT_DMGS=()
LAST_VERSION="0.0.1"

build_target() {
    local MACSENSE_ARCH="$1"
    local ARCHS_FLAG

    if [ "$MACSENSE_ARCH" = "universal" ]; then
        ARCHS_FLAG="arm64 x86_64"
    else
        ARCHS_FLAG="$MACSENSE_ARCH"
    fi

    local ARCHIVE_PATH="$BUILD_DIR/${APP_NAME}-${MACSENSE_ARCH}.xcarchive"
    local EXPORT_DIR="$BUILD_DIR/${MACSENSE_ARCH}"
    local APP_BUNDLE="$EXPORT_DIR/${APP_NAME}.app"
    local BG_TIFF="$BUILD_DIR/dmg_background_${MACSENSE_ARCH}.tiff"

    rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$BG_TIFF"

    echo ""
    echo "=================================================================="
    echo "🚀 [1/3] Сборка архива $APP_NAME ($MACSENSE_ARCH -> [$ARCHS_FLAG])..."
    echo "=================================================================="
    xcodebuild archive \
      -project "$PROJECT_DIR/${APP_NAME}.xcodeproj" \
      -scheme "$SCHEME_NAME" \
      -configuration Release \
      -archivePath "$ARCHIVE_PATH" \
      ARCHS="$ARCHS_FLAG" \
      ONLY_ACTIVE_ARCH=NO \
      SKIP_INSTALL=NO \
      -quiet

    echo "📦 [2/3] Извлечение приложения и проверка параметров..."
    mkdir -p "$EXPORT_DIR"
    cp -R "$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app" "$APP_BUNDLE"

    local APP_VERSION
    APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "0.0.1")
    LAST_VERSION="$APP_VERSION"
    local DMG_PATH="$BUILD_DIR/${APP_NAME}-v${APP_VERSION}-${MACSENSE_ARCH}.dmg"

    rm -f "$BUILD_DIR/${APP_NAME}-"*"-${MACSENSE_ARCH}.dmg" "$BUILD_DIR/${APP_NAME}-${MACSENSE_ARCH}.dmg"

    echo "   • Версия:    v$APP_VERSION"
    echo -n "   • MacSense:  "
    lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

    local HELPER_PATH
    HELPER_PATH=$(find "$APP_BUNDLE/Contents" -type f -perm +111 -name "FanHelper" | head -n 1 || true)
    if [ -n "$HELPER_PATH" ]; then
        echo -n "   • FanHelper: "
        lipo -archs "$HELPER_PATH"
    fi

    if [ -n "$SIGN_IDENTITY" ]; then
        echo "🔐 Подпись компонентов приложения..."
        if [ -n "$HELPER_PATH" ]; then
            codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$HELPER_PATH"
        fi
        codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
        codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
    fi

    echo "📦 [3/3] Создание образа диска (.dmg)..."
    swift "$PROJECT_DIR/Scripts/generate_dmg_background.swift" \
      "$BG_TIFF" \
      "$APP_VERSION" \
      "$MACSENSE_ARCH" \
      "$APP_BUNDLE"

    dmgbuild \
      -s "$PROJECT_DIR/Scripts/dmg_settings.py" \
      -D app="$APP_BUNDLE" \
      -D background="$BG_TIFF" \
      -D volume_name="$APP_NAME" \
      "$APP_NAME" \
      "$DMG_PATH"

    if [ -n "$SIGN_IDENTITY" ]; then
        echo "🔏 Подпись образа диска (.dmg)..."
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"

        echo "☁️ Отправка на нотаризацию в Apple..."
        xcrun notarytool submit "$DMG_PATH" \
          --keychain-profile "$NOTARY_PROFILE" \
          --wait

        echo "📎 Прикрепление тикета нотаризации..."
        xcrun stapler staple "$DMG_PATH"

        echo "🛡 Проверка Gatekeeper..."
        spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
    fi

    rm -rf "$ARCHIVE_PATH" "$BG_TIFF"
    BUILT_DMGS+=("$DMG_PATH")
    echo "✅ Сборка ($MACSENSE_ARCH) завершена: $DMG_PATH"
}

for target in "${TARGETS[@]}"; do
    build_target "$target"
done

NOTES_FILE="$BUILD_DIR/RELEASE_NOTES.md"
cat << 'NOTES' > "$NOTES_FILE"
# MacSense v__VER__

## Что нового
* Добавлено / улучшено: *(опишите ключевые изменения этого релиза)*
* Исправлено: *(укажите исправленные ошибки)*

## Какой файл скачать
* **`MacSense-v__VER__-arm64.dmg`** — для Mac на чипах Apple Silicon (M1 / M2 / M3 / M4 и новее)
* **`MacSense-v__VER__-x86_64.dmg`** — для Mac на процессорах Intel
* **`MacSense-v__VER__-universal.dmg`** — универсальная версия (подходит для любых Mac)

## Установка
1. Откройте скачанный `.dmg` и перетащите **MacSense** в папку **Программы (Applications)**.
2. При первом запуске откройте **Системные настройки → Конфиденциальность и безопасность** и нажмите **«Всё равно открыть»** (либо выполните: `xattr -cr /Applications/MacInfo.app`).

## Контрольные суммы (SHA-256)
~~~text
NOTES

sed -i "" "s/__VER__/$LAST_VERSION/g" "$NOTES_FILE"

for dmg in "${BUILT_DMGS[@]}"; do
    if [ -f "$dmg" ]; then
        shasum -a 256 "$dmg" | awk -F/ '{print $1 " " $NF}' >> "$NOTES_FILE"
    fi
done

echo '~~~' >> "$NOTES_FILE"

echo ""
echo "🎉 Все запрошенные сборки успешно завершены!"
echo "   • Папка:        $BUILD_DIR"
echo "   • GitHub Notes: $NOTES_FILE"
