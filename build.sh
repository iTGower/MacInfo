#!/bin/bash
set -euo pipefail

SIGN_IDENTITY=""
NOTARY_PROFILE="AC_PASSWORD"

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacInfo"
SCHEME_NAME="MacInfo"
BUILD_DIR="$PROJECT_DIR/build_output"

if [ $# -eq 0 ] && [ -z "${MACINFO_ARCH:-}" ]; then
    TARGETS=("arm64" "x86_64" "universal")
else
    TARGETS=("${1:-${MACINFO_ARCH:-}}")
fi

mkdir -p "$BUILD_DIR"
BUILT_DMGS=()
LAST_VERSION="0.0.1"

build_target() {
    local TARGET_ARCH="$1"
    local ARCHS_FLAG

    if [ "$TARGET_ARCH" = "universal" ]; then
        ARCHS_FLAG="arm64 x86_64"
    else
        ARCHS_FLAG="$TARGET_ARCH"
    fi

    local ARCHIVE_PATH="$BUILD_DIR/${APP_NAME}-${TARGET_ARCH}.xcarchive"
    local EXPORT_DIR="$BUILD_DIR/${TARGET_ARCH}"
    local APP_BUNDLE="$EXPORT_DIR/${APP_NAME}.app"
    local BG_TIFF="$BUILD_DIR/dmg_background_${TARGET_ARCH}.tiff"

    rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$BG_TIFF"

    echo ""
    echo "=================================================================="
    echo "🚀 [1/3] Сборка архива $APP_NAME ($TARGET_ARCH -> [$ARCHS_FLAG])..."
    echo "=================================================================="
    xcodebuild archive \
      -project "$PROJECT_DIR/${APP_NAME}.xcodeproj" \
      -scheme "$SCHEME_NAME" \
      -configuration Release \
      -destination "generic/platform=macOS" \
      -archivePath "$ARCHIVE_PATH" \
      ARCHS="$ARCHS_FLAG" \
      ONLY_ACTIVE_ARCH=NO \
      SKIP_INSTALL=NO \
      SWIFT_COMPILATION_MODE=incremental \
      SWIFT_OPTIMIZATION_LEVEL=-Onone \
      -quiet

    echo "📦 [2/3] Извлечение приложения и проверка параметров..."
    mkdir -p "$EXPORT_DIR"
    cp -R "$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app" "$APP_BUNDLE"

    local APP_VERSION
    APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "0.0.1")
    LAST_VERSION="$APP_VERSION"
    local DMG_PATH="$BUILD_DIR/${APP_NAME}-v${APP_VERSION}-${TARGET_ARCH}.dmg"

    rm -f "$BUILD_DIR/${APP_NAME}-"*"-${TARGET_ARCH}.dmg" "$BUILD_DIR/${APP_NAME}-${TARGET_ARCH}.dmg"

    echo "   • Версия:    v$APP_VERSION"
    echo -n "   • MacInfo:   "
    lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

    local HELPER_PATH
    HELPER_PATH=$(find "$APP_BUNDLE/Contents" -type f -perm +111 -name "*FanHelper" | head -n 1 || true)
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
      "$TARGET_ARCH" \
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
    echo "✅ Сборка ($TARGET_ARCH) завершена: $DMG_PATH"
}

for target in "${TARGETS[@]}"; do
    build_target "$target"
done

build_changelog() {
    local prev_tag range
    prev_tag="$(git -C "$PROJECT_DIR" describe --tags --abbrev=0 HEAD^ 2>/dev/null || true)"
    range="${prev_tag:+${prev_tag}..}HEAD"

    local commits
    commits="$(git -C "$PROJECT_DIR" log "$range" --no-merges --pretty=format:"%s" 2>/dev/null || true)"
    if [ -z "$commits" ]; then
        echo "* Maintenance release"
        return
    fi

    local printed=0
    emit_section() {
        local title="$1" pattern="$2" lines
        lines="$(printf '%s\n' "$commits" | grep -E "$pattern" | sed 's/^/* /' || true)"
        if [ -n "$lines" ]; then
            printf "### %s\n%s\n\n" "$title" "$lines"
            printed=1
        fi
    }

    emit_section "Features" "^feat(\(.+\))?:"
    emit_section "Fixes" "^fix(\(.+\))?:"
    emit_section "Other Changes" "^(refactor|perf|docs|chore|ci)(\(.+\))?:"

    if [ "$printed" -eq 0 ]; then
        printf '%s\n' "$commits" | sed 's/^/* /'
    fi
}

NOTES_FILE="$BUILD_DIR/RELEASE_NOTES.md"
{
    printf "# MacInfo v%s\n\n" "$LAST_VERSION"
    printf "## Что нового\n\n"
    build_changelog
    cat <<NOTES

## Какой файл скачать
* **\`MacInfo-v${LAST_VERSION}-arm64.dmg\`** — для Mac на чипах Apple Silicon (M1 / M2 / M3 / M4 и новее)
* **\`MacInfo-v${LAST_VERSION}-x86_64.dmg\`** — для Mac на процессорах Intel
* **\`MacInfo-v${LAST_VERSION}-universal.dmg\`** — универсальная версия (подходит для любых Mac)

## Установка
1. Откройте скачанный `.dmg` и перетащите **MacInfo** в папку **Программы (Applications)**.
2. При первом запуске откройте **Системные настройки → Конфиденциальность и безопасность** и нажмите **«Всё равно открыть»** (либо выполните: `xattr -cr "/Applications/MacInfo.app"`).

## Контрольные суммы (SHA-256)
~~~text
NOTES
    for dmg in "${BUILT_DMGS[@]}"; do
        if [ -f "$dmg" ]; then
            shasum -a 256 "$dmg" | awk -F/ '{print $1 " " $NF}'
        fi
    done
    echo '~~~'
} > "$NOTES_FILE"

echo ""
echo "🎉 Все запрошенные сборки успешно завершены!"
echo "   • Папка:        $BUILD_DIR"
echo "   • GitHub Notes: $NOTES_FILE"