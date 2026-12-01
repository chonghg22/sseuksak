#!/bin/bash
# 쓱싹 앱 번들을 만든다: 릴리스 빌드 → dist/쓱싹.app (Info.plist · 아이콘 · ad-hoc 서명)
#
# 사용: scripts/build-app.sh
# 저장소 위치와 상관없이 이 스크립트가 있는 곳을 기준으로 동작한다.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

APP_NAME="쓱싹"
EXECUTABLE="Sseuksak"
BUNDLE_ID="io.github.sseuksak"
VERSION="0.1.0"
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"

DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
WORK="$ROOT/.build/app-bundle"

echo "▶ 릴리스 빌드"
swift build -c release --product "$EXECUTABLE"
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "▶ 아이콘 만들기"
# 지우는 대상은 저장소 안의 빌드 산출물 폴더뿐이다
rm -rf "$WORK"
mkdir -p "$WORK/AppIcon.iconset"
swift "$SCRIPT_DIR/make-icon.swift" "$WORK/icon-1024.png"
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x 128:icon_128x128 \
            256:icon_128x128@2x 256:icon_256x256 512:icon_256x256@2x 512:icon_512x512 1024:icon_512x512@2x; do
    px="${spec%%:*}"; name="${spec##*:}"
    sips -z "$px" "$px" "$WORK/icon-1024.png" --out "$WORK/AppIcon.iconset/$name.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$WORK/AppIcon.icns"

echo "▶ 번들 만들기: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ko.lproj"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$WORK/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>ko</string>
    <key>CFBundleLocalizations</key><array><string>ko</string></array>
    <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>개인용 · 네트워크 통신 없음</string>
    <key>NSDesktopFolderUsageDescription</key><string>큰 파일을 찾으려고 데스크탑 폴더를 읽습니다.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>큰 파일을 찾으려고 문서 폴더를 읽습니다.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>큰 파일을 찾으려고 다운로드 폴더를 읽습니다.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"
cat > "$APP/Contents/Resources/ko.lproj/InfoPlist.strings" <<STRINGS
"CFBundleName" = "$APP_NAME";
"CFBundleDisplayName" = "$APP_NAME";
STRINGS

echo "▶ ad-hoc 서명"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"

echo "✔ 완료: $APP"
