#!/bin/bash
# 앱 번들을 만든다: 릴리스 빌드 → dist/Sweeply.app (Info.plist · 아이콘 · ad-hoc 서명)
# 번들 안에 MCP 서버 도우미(Contents/MacOS/sweeply-mcp)도 넣는다. 이름은 scripts/product.sh에서 읽는다.
#
# 사용: scripts/build-app.sh [--universal] [--out <폴더>]
#   --universal  arm64와 x86_64를 따로 빌드해 lipo로 합친다(Xcode 없이 Command Line Tools로 된다)
#   --out        앱을 만들 폴더(기본: 저장소의 dist)
# 버전은 저장소 루트의 VERSION 파일에서 읽는다.
# 저장소 위치와 상관없이 이 스크립트가 있는 곳을 기준으로 동작한다.
set -euo pipefail

UNIVERSAL=0
OUT=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal) UNIVERSAL=1; shift ;;
        --out) OUT="${2:?--out 뒤에 폴더를 주세요}"; shift 2 ;;
        *) echo "알 수 없는 옵션: $1" >&2; exit 2 ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

# 이름(APP_NAME · EXECUTABLE · HELPER · BUNDLE_ID). HELPER는 AI 앱이 띄우는 MCP 서버(명령줄 도우미)로, 앱과 같은 폴더에 둔다.
# shellcheck source=product.sh
source "$SCRIPT_DIR/product.sh"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"

DIST="${OUT:-$ROOT/dist}"
mkdir -p "$DIST"
DIST="$(cd "$DIST" && pwd)"
APP="$DIST/$APP_NAME.app"
# 지우는 대상은 저장소 안의 빌드 산출물 폴더뿐이다
WORK="$ROOT/.build/app-bundle"

BINARY="$WORK/$EXECUTABLE"
HELPER_BINARY="$WORK/$HELPER"
rm -rf "$WORK"
mkdir -p "$WORK"
if [[ $UNIVERSAL == 1 ]]; then
    SLICES=()
    HELPER_SLICES=()
    for arch in arm64 x86_64; do
        echo "▶ 릴리스 빌드($arch)"
        # 아키텍처마다 빌드 폴더를 따로 둔다(기본 .build와 섞이지 않게)
        scratch="$ROOT/.build/universal-$arch"
        swift build -c release --product "$EXECUTABLE" --triple "$arch-apple-macosx14.0" --scratch-path "$scratch"
        swift build -c release --product "$HELPER" --triple "$arch-apple-macosx14.0" --scratch-path "$scratch"
        bin="$(swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path "$scratch" --show-bin-path)"
        SLICES+=("$bin/$EXECUTABLE")
        HELPER_SLICES+=("$bin/$HELPER")
    done
    echo "▶ 범용 바이너리로 합치기"
    lipo -create -output "$BINARY" "${SLICES[@]}"
    lipo -create -output "$HELPER_BINARY" "${HELPER_SLICES[@]}"
else
    echo "▶ 릴리스 빌드"
    swift build -c release --product "$EXECUTABLE"
    swift build -c release --product "$HELPER"
    cp "$(swift build -c release --show-bin-path)/$EXECUTABLE" "$BINARY"
    cp "$(swift build -c release --show-bin-path)/$HELPER" "$HELPER_BINARY"
fi
echo "  아키텍처: 앱 $(lipo -archs "$BINARY") · 도우미 $(lipo -archs "$HELPER_BINARY")"

# 도우미 버전이 VERSION과 같은지(서버가 AI 앱에 알리는 버전)
HELPER_VERSION="$("$HELPER_BINARY" --version)"
if [[ "$HELPER_VERSION" != "$VERSION" ]]; then
    echo "✖ $HELPER 버전($HELPER_VERSION)이 VERSION($VERSION)과 다릅니다. sweeply-cli/Sources/SweeplyMCP/Environment.swift의 ServerInfo.version을 맞추세요." >&2
    exit 1
fi
# 릴리스 도우미에는 시험용 장치(가짜 홈 · 확인 창 건너뛰기)가 없어야 한다
if strings "$HELPER_BINARY" | grep -q "_MCP_DEBUG_"; then
    echo "✖ $HELPER 에 디버그용 시험 장치가 들어 있습니다(릴리스 빌드가 아님)." >&2
    exit 1
fi

echo "▶ 아이콘 만들기"
mkdir -p "$WORK/AppIcon.iconset"
swift "$ROOT/sweeply-mac/make-icon.swift" "$WORK/icon-1024.png"
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x 128:icon_128x128 \
            256:icon_128x128@2x 256:icon_256x256 512:icon_256x256@2x 512:icon_512x512 1024:icon_512x512@2x; do
    px="${spec%%:*}"; name="${spec##*:}"
    sips -z "$px" "$px" "$WORK/icon-1024.png" --out "$WORK/AppIcon.iconset/$name.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$WORK/AppIcon.icns"

echo "▶ 번들 만들기: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ko.lproj"
cp "$BINARY" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$HELPER_BINARY" "$APP/Contents/MacOS/$HELPER"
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
    <key>NSHumanReadableCopyright</key><string>© chonghg22 · MIT 라이선스 · 네트워크 통신 없음</string>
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
# 안쪽 실행 파일(도우미)을 먼저 서명하고 번들을 서명한다
codesign --force --sign - --identifier "$BUNDLE_ID.mcp" "$APP/Contents/MacOS/$HELPER"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"

echo "✔ 완료: $APP"
