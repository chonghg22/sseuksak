#!/bin/bash
# 쓱싹 설치 스크립트
#
#   설치 · 업데이트:  curl -fsSL https://raw.githubusercontent.com/chonghg22/sseuksak/main/install.sh | bash
#   제거:             curl -fsSL https://raw.githubusercontent.com/chonghg22/sseuksak/main/install.sh | bash -s -- --uninstall
#
# 하는 일: GitHub 최신 릴리스의 Sseuksak.zip을 받아 sha256을 확인하고 /Applications에 설치한다.
# /Applications에 쓸 수 없으면 ~/Applications에 설치한다. sudo는 쓰지 않는다.
# AI 앱 연결용 MCP 도우미 링크 ~/.local/bin/sseuksak-mcp 를 만든다(폴더가 없으면 만든다).
# 셸 설정 파일과 AI 앱의 설정 파일은 건드리지 않는다. 연결 방법은 설치가 끝나면 안내한다.
#
# 환경변수
#   SSEUKSAK_INSTALL_DIR       설치할 폴더(기본: /Applications, 쓸 수 없으면 ~/Applications)
#   SSEUKSAK_RELEASE_BASE_URL  릴리스 파일을 받을 주소(시험용. https 또는 127.0.0.1 · localhost만)
#
# 스크립트 전체를 함수로 감싸 마지막 줄에서 부른다. 받는 도중 끊겨도 반쯤 실행되지 않는다.

sseuksak_install_main() {
    set -euo pipefail

    local REPO="chonghg22/sseuksak"
    local APP_NAME="쓱싹.app"
    local EXECUTABLE="Sseuksak"
    local BUNDLE_ID="io.github.sseuksak"
    local ASSET="Sseuksak.zip"
    local HELPER="sseuksak-mcp"
    local LINK_DIR="$HOME/.local/bin"
    local LINK="$LINK_DIR/$HELPER"
    local MIN_MACOS=14
    local BASE_URL="${SSEUKSAK_RELEASE_BASE_URL:-https://github.com/$REPO/releases/latest/download}"
    BASE_URL="${BASE_URL%/}"

    say() { printf '%s\n' "$*"; }
    die() { printf '✖ %s\n' "$*" >&2; exit 1; }

    local action="install"
    local arg
    for arg in "$@"; do
        case "$arg" in
            --uninstall) action="uninstall" ;;
            -h|--help)
                say "사용: install.sh [--uninstall]"
                say "  설치 폴더: SSEUKSAK_INSTALL_DIR (기본 /Applications, 쓸 수 없으면 ~/Applications)"
                return 0 ;;
            *) die "알 수 없는 옵션: $arg" ;;
        esac
    done

    [[ "$(uname -s)" == "Darwin" ]] || die "쓱싹은 macOS 전용입니다."
    local macos major
    macos="$(sw_vers -productVersion)"
    major="${macos%%.*}"
    if ! [[ "$major" =~ ^[0-9]+$ ]] || (( major < MIN_MACOS )); then
        die "macOS $MIN_MACOS 이상이 필요합니다(지금: $macos)."
    fi

    # 앱 번들이 쓱싹인지(번들 ID로) 확인한다. 같은 이름의 다른 앱을 지우지 않으려고.
    is_sseuksak() {
        local id
        id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true)"
        [[ "$id" == "$BUNDLE_ID" ]]
    }
    # 그 위치의 앱이 실행 중인지: 그 실행 파일을 열고 있는 프로세스가 있는지 본다.
    # (ps 출력은 로캘에 따라 한글 경로가 깨져 나오므로 쓰지 않는다. lsof는 파일 자체로 찾는다.)
    is_running() {
        local exe="$1/Contents/MacOS/$EXECUTABLE"
        [[ -e "$exe" ]] || return 1
        [[ -n "$(lsof -t -- "$exe" 2>/dev/null || true)" ]]
    }

    # MCP 도우미 링크를 만든다. 이미 있는 것이 우리 링크(쓱싹 앱의 도우미를 가리킴)가 아니면 건드리지 않는다.
    # 성공하면 0, 링크를 만들지 못하면 1
    link_helper() {
        local helper="$1/Contents/MacOS/$HELPER"
        [[ -x "$helper" ]] || return 1
        if [[ -L "$LINK" ]]; then
            local current
            current="$(readlink "$LINK")"
            [[ "$current" == "$helper" ]] && return 0
            if [[ "$current" == */"$APP_NAME"/Contents/MacOS/"$HELPER" ]]; then
                rm -f -- "$LINK"   # 예전 위치의 쓱싹을 가리키던 우리 링크
            else
                say "⚠ $LINK 이(가) 다른 곳($current)을 가리켜 그대로 두었습니다."
                return 1
            fi
        elif [[ -e "$LINK" ]]; then
            say "⚠ $LINK 에 다른 파일이 있어 링크를 만들지 않았습니다."
            return 1
        fi
        mkdir -p -- "$LINK_DIR" 2>/dev/null || { say "⚠ $LINK_DIR 을(를) 만들 수 없어 링크를 만들지 않았습니다."; return 1; }
        ln -s -- "$helper" "$LINK" 2>/dev/null || { say "⚠ $LINK 링크를 만들지 못했습니다."; return 1; }
        return 0
    }
    # 링크가 이 앱의 도우미를 가리킬 때만 지운다
    unlink_helper() {
        local helper="$1/Contents/MacOS/$HELPER"
        if [[ -L "$LINK" && "$(readlink "$LINK")" == "$helper" ]]; then
            rm -f -- "$LINK"
            say "✔ 지웠습니다: $LINK"
        fi
    }

    # 설치 위치
    local dir
    if [[ -n "${SSEUKSAK_INSTALL_DIR:-}" ]]; then
        dir="$SSEUKSAK_INSTALL_DIR"
    elif [[ -w "/Applications" ]]; then
        dir="/Applications"
    else
        dir="$HOME/Applications"
    fi

    if [[ "$action" == "uninstall" ]]; then
        local candidates=()
        if [[ -n "${SSEUKSAK_INSTALL_DIR:-}" ]]; then
            candidates=("$SSEUKSAK_INSTALL_DIR/$APP_NAME")
        else
            candidates=("/Applications/$APP_NAME" "$HOME/Applications/$APP_NAME")
        fi
        local found=0 app
        for app in "${candidates[@]}"; do
            if [[ ! -e "$app" ]]; then
                unlink_helper "$app"   # 앱은 이미 없고 링크만 남은 경우
                continue
            fi
            is_sseuksak "$app" || die "$app 은(는) 쓱싹이 아닙니다(번들 ID가 다름). 지우지 않았습니다."
            is_running "$app" && die "쓱싹이 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."
            unlink_helper "$app"
            rm -rf -- "${app:?}"
            say "✔ 지웠습니다: $app"
            found=1
        done
        (( found )) || say "설치된 쓱싹이 없습니다."
        say "설정 파일이 남아 있을 수 있습니다: ~/Library/Preferences/$BUNDLE_ID.plist"
        return 0
    fi

    # 받을 주소 확인: https만. 시험용으로 이 컴퓨터(127.0.0.1 · localhost)의 http는 허용.
    case "$BASE_URL" in
        https://*) ;;
        http://127.0.0.1:*|http://127.0.0.1/*|http://localhost:*|http://localhost/*) ;;
        *) die "받을 주소는 https여야 합니다: $BASE_URL" ;;
    esac

    mkdir -p -- "$dir" || die "설치 폴더를 만들 수 없습니다: $dir"
    [[ -w "$dir" ]] || die "설치 폴더에 쓸 수 없습니다: $dir"
    dir="$(cd "$dir" && pwd)"   # 링크가 절대 경로를 가리키게
    local dest="$dir/$APP_NAME"
    if [[ -e "$dest" ]]; then
        is_sseuksak "$dest" || die "$dest 에 쓱싹이 아닌 앱이 있습니다. 직접 확인해 주세요."
        is_running "$dest" && die "쓱싹이 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."
    fi

    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/sseuksak-install.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '$tmp'" EXIT

    say "▶ 내려받는 중: $BASE_URL/$ASSET"
    curl -fsSL --retry 2 -o "$tmp/$ASSET" "$BASE_URL/$ASSET" || die "내려받지 못했습니다: $BASE_URL/$ASSET"
    curl -fsSL --retry 2 -o "$tmp/$ASSET.sha256" "$BASE_URL/$ASSET.sha256" || die "sha256 파일을 받지 못했습니다."

    local expected actual
    expected="$(awk 'NR==1 {print $1}' "$tmp/$ASSET.sha256")"
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || die "sha256 파일 형식이 잘못됐습니다."
    actual="$(shasum -a 256 "$tmp/$ASSET" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || die "sha256이 맞지 않습니다. 받은 파일이 손상됐거나 바뀌었습니다."
    say "  sha256 확인: $actual"

    mkdir "$tmp/x"
    ditto -x -k "$tmp/$ASSET" "$tmp/x" || die "압축을 풀지 못했습니다."
    local new="$tmp/x/$APP_NAME"
    [[ -d "$new" ]] || die "받은 파일에 $APP_NAME 이 없습니다."
    is_sseuksak "$new" || die "받은 앱의 번들 ID가 다릅니다."
    codesign --verify --strict "$new" 2>/dev/null || die "받은 앱의 서명을 확인하지 못했습니다."
    # curl로 받은 파일에는 격리 속성이 붙지 않지만, 혹시 있으면 뗀다(공증받지 않은 앱이라 열리지 않는다)
    xattr -dr com.apple.quarantine "$new" 2>/dev/null || true
    local version
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$new/Contents/Info.plist")"

    # 같은 폴더에 먼저 복사한 뒤 바꿔 끼운다
    local staging="$dir/.sseuksak-install-$$"
    rm -rf -- "${staging:?}"
    ditto "$new" "$staging" || die "설치 폴더에 복사하지 못했습니다: $dir"
    if [[ -e "$dest" ]]; then
        is_running "$dest" && { rm -rf -- "${staging:?}"; die "쓱싹이 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."; }
        rm -rf -- "${dest:?}"
    fi
    mv -- "$staging" "$dest"

    say "✔ 쓱싹 $version 을(를) 설치했습니다: $dest"
    say "  열기: open \"$dest\""

    # AI 앱 연결(MCP)
    local command_path
    if link_helper "$dest"; then
        command_path="$LINK"
        say "✔ MCP 도우미 링크: $LINK"
    elif [[ -x "$dest/Contents/MacOS/$HELPER" ]]; then
        command_path="$dest/Contents/MacOS/$HELPER"
    else
        return 0
    fi
    say ""
    say "AI 앱에 연결하려면(MCP) 쓱싹 앱의 'AI 연결' 화면에서 앱마다 '연결'을 누르세요. 이 스크립트는 AI 앱 설정을 바꾸지 않습니다."
    say "직접 등록하려면:"
    say "  Claude Code:    claude mcp add --scope user sseuksak -- \"$command_path\""
    say "  Claude Desktop: ~/Library/Application Support/Claude/claude_desktop_config.json"
    say "  Cursor:         ~/.cursor/mcp.json"
    say "                  {\"mcpServers\": {\"sseuksak\": {\"command\": \"$command_path\"}}}"
    say "  자세한 설명: 쓱싹 앱의 'AI 연결' 화면 › 직접 설정하기"
}

sseuksak_install_main "$@"
