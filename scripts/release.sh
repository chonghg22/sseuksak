#!/bin/bash
# 릴리스 파일을 만든다: 범용(arm64 + x86_64) 앱 번들(MCP 도우미 포함) → ad-hoc 서명 → zip → sha256
#
# 사용: scripts/release.sh <버전> [--upload]
#   <버전>    VERSION 파일과 같아야 한다(예: 0.1.0). 앱의 CFBundleShortVersionString, git 태그 v<버전>과 맞춘다.
#   --upload  만든 파일로 GitHub 릴리스 v<버전>을 만든다(gh 필요, 태그는 지금 커밋에 만든다).
#             릴리스 노트는 docs/release-notes/v<버전>.md를 쓴다.
#
# 결과: .build/release/<버전>/Sweeply.zip, Sweeply.zip.sha256 (이름은 scripts/product.sh)
#   파일 이름에 버전을 넣지 않는다 — install.sh가 releases/latest/download/Sweeply.zip로 받는다.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"
# shellcheck source=product.sh
source "$SCRIPT_DIR/product.sh"

die() { echo "✖ $*" >&2; exit 1; }

VERSION_ARG="${1:-}"
UPLOAD=0
[[ "${2:-}" == "--upload" ]] && UPLOAD=1
[[ -n "${2:-}" && $UPLOAD == 0 ]] && die "알 수 없는 옵션: $2"
[[ "$VERSION_ARG" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "사용: scripts/release.sh <버전 x.y.z> [--upload]"

FILE_VERSION="$(tr -d '[:space:]' < VERSION)"
[[ "$VERSION_ARG" == "$FILE_VERSION" ]] || die "버전이 VERSION 파일($FILE_VERSION)과 다릅니다: $VERSION_ARG"
TAG="v$VERSION_ARG"

# 커밋되지 않은 변경이 있으면 태그와 내용이 어긋나므로 멈춘다
[[ -z "$(git status --porcelain)" ]] || die "커밋하지 않은 변경이 있습니다"
HEAD_SHA="$(git rev-parse HEAD)"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    [[ "$(git rev-parse "$TAG^{commit}")" == "$HEAD_SHA" ]] || die "태그 $TAG가 지금 커밋을 가리키지 않습니다"
fi

OUT="$ROOT/.build/release/$VERSION_ARG"
rm -rf "$OUT"
mkdir -p "$OUT"

"$SCRIPT_DIR/build-app.sh" --universal --out "$OUT"
APP="$OUT/$APP_NAME.app"

echo "▶ 확인"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$PLIST_VERSION" == "$VERSION_ARG" ]] || die "Info.plist 버전($PLIST_VERSION)이 $VERSION_ARG와 다릅니다"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/$EXECUTABLE")"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || die "범용 바이너리가 아닙니다: $ARCHS"
HELPER_PATH="$APP/Contents/MacOS/$HELPER"
[[ -x "$HELPER_PATH" ]] || die "MCP 도우미가 없습니다: $HELPER_PATH"
HELPER_ARCHS="$(lipo -archs "$HELPER_PATH")"
[[ "$HELPER_ARCHS" == *arm64* && "$HELPER_ARCHS" == *x86_64* ]] || die "도우미가 범용 바이너리가 아닙니다: $HELPER_ARCHS"
[[ "$("$HELPER_PATH" --version)" == "$VERSION_ARG" ]] || die "도우미 버전이 $VERSION_ARG와 다릅니다"
codesign --verify --strict "$HELPER_PATH"
codesign --verify --strict "$APP"
echo "  버전 $PLIST_VERSION · 아키텍처 앱 $ARCHS · 도우미 $HELPER_ARCHS · 서명 확인"

echo "▶ zip · sha256"
(cd "$OUT" && ditto -c -k --keepParent "$APP_NAME.app" "$ASSET")
(cd "$OUT" && shasum -a 256 "$ASSET" > "$ASSET.sha256")
cat "$OUT/$ASSET.sha256"
echo "✔ 만들었습니다: $OUT/$ASSET"

if [[ $UPLOAD == 1 ]]; then
    NOTES="$ROOT/docs/release-notes/$TAG.md"
    [[ -f "$NOTES" ]] || die "릴리스 노트가 없습니다: $NOTES"
    echo "▶ GitHub 릴리스 $TAG 만들기"
    gh release create "$TAG" "$OUT/$ASSET" "$OUT/$ASSET.sha256" --repo "$GITHUB_REPO" \
        --target "$HEAD_SHA" --title "$PRODUCT_NAME $VERSION_ARG" --notes-file "$NOTES"
fi
