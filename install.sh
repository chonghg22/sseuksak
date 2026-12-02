#!/bin/bash
# Sweeply 설치 스크립트
#
#   설치 · 업데이트:  curl -fsSL https://raw.githubusercontent.com/chonghg22/sweeply/main/install.sh | bash
#   제거:             curl -fsSL https://raw.githubusercontent.com/chonghg22/sweeply/main/install.sh | bash -s -- --uninstall
#
# 하는 일: GitHub 최신 릴리스의 Sweeply.zip을 받아 sha256을 확인하고 /Applications에 설치한다.
# /Applications에 쓸 수 없으면 ~/Applications에 설치한다. sudo는 쓰지 않는다.
# AI 앱 연결용 MCP 도우미 링크 ~/.local/bin/sweeply-mcp 를 만든다(폴더가 없으면 만든다).
# 셸 설정 파일과 AI 앱의 설정 파일은 건드리지 않는다. 연결 방법은 설치가 끝나면 안내한다.
#
# 0.1.x(이름이 '쓱싹'이던 때)에서 올라오면
#   - 옛 앱(쓱싹.app, 번들 ID io.github.sseuksak인 것만)을 새 앱을 설치한 뒤 지운다.
#   - ~/.local/bin/sseuksak-mcp 링크가 옛 앱의 도우미를 가리키면 새 앱의 도우미로 돌려 둔다.
#     그래서 예전 이름으로 연결해 둔 AI 앱이 끊기지 않는다. 앱의 'AI 연결' 화면에서 '새 이름으로 바꾸기'를 누르면
#     AI 앱 설정을 새 이름으로 옮기고, 더 쓰지 않는 이 링크도 지운다.
#
# 환경변수
#   SWEEPLY_INSTALL_DIR       설치할 폴더(기본: /Applications, 쓸 수 없으면 ~/Applications).
#                             주면 옛 앱도 이 폴더에서만 찾는다.
#   SWEEPLY_RELEASE_BASE_URL  릴리스 파일을 받을 주소(시험용. https 또는 127.0.0.1 · localhost만)
#
# 스크립트 전체를 함수로 감싸 마지막 줄에서 부른다. 받는 도중 끊겨도 반쯤 실행되지 않는다.

sweeply_install_main() {
    set -euo pipefail

    # 이름(scripts/product.sh와 같게 둔다)
    local PRODUCT_NAME="Sweeply"
    local PRODUCT_SLUG="sweeply"
    local GITHUB_OWNER="chonghg22"
    local REPO="$GITHUB_OWNER/$PRODUCT_SLUG"
    local APP_NAME="$PRODUCT_NAME.app"
    local EXECUTABLE="$PRODUCT_NAME"
    local BUNDLE_ID="io.github.$GITHUB_OWNER.$PRODUCT_SLUG"
    local ASSET="$PRODUCT_NAME.zip"
    local HELPER="$PRODUCT_SLUG-mcp"
    local SERVER_NAME="$PRODUCT_SLUG"
    # 예전 이름. 한 줄에 "앱 번들 이름|번들 ID|앱 실행 파일|MCP 도우미". 올라온 맥의 흔적을 알아보고 치우는 데만 쓴다.
    local LEGACY=("쓱싹.app|io.github.sseuksak|Sseuksak|sseuksak-mcp")

    local INSTALL_DIR_ENV="${SWEEPLY_INSTALL_DIR:-}"
    local LINK_DIR="$HOME/.local/bin"
    local LINK="$LINK_DIR/$HELPER"
    local MIN_MACOS=14
    local BASE_URL="${SWEEPLY_RELEASE_BASE_URL:-https://github.com/$REPO/releases/latest/download}"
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
                say "  설치 폴더: SWEEPLY_INSTALL_DIR (기본 /Applications, 쓸 수 없으면 ~/Applications)"
                return 0 ;;
            *) die "알 수 없는 옵션: $arg" ;;
        esac
    done

    [[ "$(uname -s)" == "Darwin" ]] || die "$PRODUCT_NAME는 macOS 전용입니다."
    local macos major
    macos="$(sw_vers -productVersion)"
    major="${macos%%.*}"
    if ! [[ "$major" =~ ^[0-9]+$ ]] || (( major < MIN_MACOS )); then
        die "macOS $MIN_MACOS 이상이 필요합니다(지금: $macos)."
    fi

    # 앱 번들의 번들 ID. 같은 이름의 다른 앱을 지우지 않으려고 늘 이것으로 확인한다.
    bundle_id_of() {
        /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
    }
    is_ours() { [[ "$(bundle_id_of "$1")" == "$BUNDLE_ID" ]]; }
    # 그 위치의 앱이 실행 중인지: 그 실행 파일을 열고 있는 프로세스가 있는지 본다.
    # (ps 출력은 로캘에 따라 한글 경로가 깨져 나오므로 쓰지 않는다. lsof는 파일 자체로 찾는다.)
    # 사용: is_running <앱> <실행 파일 이름>
    is_running() {
        local exe="$1/Contents/MacOS/$2"
        [[ -e "$exe" ]] || return 1
        [[ -n "$(lsof -t -- "$exe" 2>/dev/null || true)" ]]
    }

    # 앱을 찾을 폴더: SWEEPLY_INSTALL_DIR를 주면 그곳만, 아니면 /Applications와 ~/Applications
    local search_dirs=()
    if [[ -n "$INSTALL_DIR_ENV" ]]; then
        search_dirs=("$INSTALL_DIR_ENV")
    else
        search_dirs=("/Applications" "$HOME/Applications")
    fi

    # 옛 이름의 앱 중 번들 ID까지 맞는 것. 한 줄에 "앱 경로|실행 파일|이름"
    find_legacy_apps() {
        local entry d app id exe
        for entry in "${LEGACY[@]}"; do
            IFS='|' read -r app id exe _ <<< "$entry"
            for d in "${search_dirs[@]}"; do
                [[ -e "$d/$app" ]] || continue
                if [[ "$(bundle_id_of "$d/$app")" == "$id" ]]; then
                    printf '%s|%s|%s\n' "$d/$app" "$exe" "${app%.app}"
                else
                    say "⚠ $d/$app 은(는) 번들 ID가 달라 예전 앱으로 보지 않고 그대로 둡니다." >&2
                fi
            done
        done
    }

    # MCP 도우미 링크를 만든다. 이미 있는 것이 우리 링크(이 이름의 앱 번들 안 도우미를 가리킴)가 아니면 건드리지 않는다.
    # 성공하면 0, 링크를 만들지 못하면 1
    link_helper() {
        local helper="$1/Contents/MacOS/$HELPER"
        [[ -x "$helper" ]] || return 1
        if [[ -L "$LINK" ]]; then
            local current
            current="$(readlink "$LINK")"
            [[ "$current" == "$helper" ]] && return 0
            if [[ "$current" == */"$APP_NAME"/Contents/MacOS/"$HELPER" ]]; then
                rm -f -- "$LINK"   # 예전 위치의 앱을 가리키던 우리 링크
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

    # 예전 이름의 링크(~/.local/bin/sseuksak-mcp)가 우리 것인지: 옛 앱이나 새 앱 번들 안의 도우미를 가리키는 링크
    legacy_link_is_ours() {
        local link="$1" app="$2" helper="$3" current
        [[ -L "$link" ]] || return 1
        current="$(readlink "$link")"
        [[ "$current" == */"$app"/Contents/MacOS/"$helper" || "$current" == */"$APP_NAME"/Contents/MacOS/"$HELPER" ]]
    }
    # 우리 것인 예전 링크를 새 앱의 도우미로 돌린다(있을 때만. 새로 만들지는 않는다). 돌렸으면 1을 출력한다.
    repoint_legacy_links() {
        local new_helper="$1/Contents/MacOS/$HELPER" entry app helper link
        for entry in "${LEGACY[@]}"; do
            IFS='|' read -r app _ _ helper <<< "$entry"
            link="$LINK_DIR/$helper"
            legacy_link_is_ours "$link" "$app" "$helper" || continue
            [[ "$(readlink "$link")" == "$new_helper" ]] && { echo 1; continue; }
            if rm -f -- "$link" && ln -s -- "$new_helper" "$link"; then
                say "✔ 예전 링크 $link 을(를) 새 앱의 도우미로 돌려 두었습니다." >&2
                echo 1
            else
                say "⚠ 예전 링크 $link 을(를) 바꾸지 못했습니다." >&2
            fi
        done
    }
    # 우리 것인 예전 링크를 지운다(제거할 때)
    remove_legacy_links() {
        local entry app helper link
        for entry in "${LEGACY[@]}"; do
            IFS='|' read -r app _ _ helper <<< "$entry"
            link="$LINK_DIR/$helper"
            if legacy_link_is_ours "$link" "$app" "$helper"; then
                rm -f -- "$link"
                say "✔ 지웠습니다: $link"
            fi
        done
    }

    # 설치 위치
    local dir
    if [[ -n "$INSTALL_DIR_ENV" ]]; then
        dir="$INSTALL_DIR_ENV"
    elif [[ -w "/Applications" ]]; then
        dir="/Applications"
    else
        dir="$HOME/Applications"
    fi

    local legacy_apps=() line
    while IFS= read -r line; do
        [[ -n "$line" ]] && legacy_apps+=("$line")
    done < <(find_legacy_apps)

    local old old_path old_exe old_name
    if [[ "$action" == "uninstall" ]]; then
        local found=0 app d
        for d in "${search_dirs[@]}"; do
            app="$d/$APP_NAME"
            if [[ ! -e "$app" ]]; then
                unlink_helper "$app"   # 앱은 이미 없고 링크만 남은 경우
                continue
            fi
            is_ours "$app" || die "$app 은(는) $PRODUCT_NAME가 아닙니다(번들 ID가 다름). 지우지 않았습니다."
            is_running "$app" "$EXECUTABLE" && die "$PRODUCT_NAME가 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."
            unlink_helper "$app"
            rm -rf -- "${app:?}"
            say "✔ 지웠습니다: $app"
            found=1
        done
        # 예전 이름(0.1.x)의 앱과 링크도 치운다
        for old in ${legacy_apps[@]+"${legacy_apps[@]}"}; do
            IFS='|' read -r old_path old_exe old_name <<< "$old"
            is_running "$old_path" "$old_exe" && die "$old_name 이(가) 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."
            rm -rf -- "${old_path:?}"
            say "✔ 지웠습니다(예전 이름): $old_path"
            found=1
        done
        remove_legacy_links
        (( found )) || say "설치된 $PRODUCT_NAME가 없습니다."
        say "AI 앱에 연결해 두었다면 그 앱의 MCP 설정에 '$SERVER_NAME' 항목이 남습니다(지우기 전에 앱의 'AI 연결'에서 연결 해제하면 함께 빠집니다)."
        local prefs="~/Library/Preferences/$BUNDLE_ID.plist" entry old_id
        for entry in "${LEGACY[@]}"; do
            IFS='|' read -r _ old_id _ _ <<< "$entry"
            prefs+=", ~/Library/Preferences/$old_id.plist"
        done
        say "설정 파일이 남아 있을 수 있습니다: $prefs"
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
        is_ours "$dest" || die "$dest 에 $PRODUCT_NAME가 아닌 앱이 있습니다. 직접 확인해 주세요."
        is_running "$dest" "$EXECUTABLE" && die "$PRODUCT_NAME가 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."
    fi
    # 옛 앱이 실행 중이면 아무것도 하기 전에 멈춘다
    for old in ${legacy_apps[@]+"${legacy_apps[@]}"}; do
        IFS='|' read -r old_path old_exe old_name <<< "$old"
        is_running "$old_path" "$old_exe" && die "$old_name 이(가) 실행 중입니다($old_path). 앱을 종료한 뒤 다시 실행해 주세요."
    done

    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/$PRODUCT_SLUG-install.XXXXXX")"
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
    is_ours "$new" || die "받은 앱의 번들 ID가 다릅니다."
    codesign --verify --strict "$new" 2>/dev/null || die "받은 앱의 서명을 확인하지 못했습니다."
    # curl로 받은 파일에는 격리 속성이 붙지 않지만, 혹시 있으면 뗀다(공증받지 않은 앱이라 열리지 않는다)
    xattr -dr com.apple.quarantine "$new" 2>/dev/null || true
    local version
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$new/Contents/Info.plist")"

    # 같은 폴더에 먼저 복사한 뒤 바꿔 끼운다
    local staging="$dir/.$PRODUCT_SLUG-install-$$"
    rm -rf -- "${staging:?}"
    ditto "$new" "$staging" || die "설치 폴더에 복사하지 못했습니다: $dir"
    if [[ -e "$dest" ]]; then
        is_running "$dest" "$EXECUTABLE" && { rm -rf -- "${staging:?}"; die "$PRODUCT_NAME가 실행 중입니다. 앱을 종료한 뒤 다시 실행해 주세요."; }
        rm -rf -- "${dest:?}"
    fi
    mv -- "$staging" "$dest"

    say "✔ $PRODUCT_NAME $version 을(를) 설치했습니다: $dest"
    say "  열기: open \"$dest\""

    # 0.1.x에서 올라온 맥: 예전 링크를 새 앱으로 돌린 뒤 옛 앱을 지운다(그 사이에도 AI 연결이 끊기지 않게)
    local legacy_linked
    legacy_linked="$(repoint_legacy_links "$dest")"
    for old in ${legacy_apps[@]+"${legacy_apps[@]}"}; do
        IFS='|' read -r old_path old_exe old_name <<< "$old"
        [[ "$old_path" == "$dest" ]] && continue
        if is_running "$old_path" "$old_exe"; then
            say "⚠ $old_name 이(가) 실행 중이라 옛 앱을 지우지 않았습니다: $old_path"
            continue
        fi
        rm -rf -- "${old_path:?}"
        say "✔ 예전 이름의 앱을 지웠습니다: $old_path"
    done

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
    if [[ -n "$legacy_linked" ]]; then
        say "예전 이름으로 연결해 둔 AI 앱은 그대로 동작합니다. $PRODUCT_NAME 앱의 'AI 연결' 화면에서 '새 이름으로 바꾸기'를 누르면 새 이름($SERVER_NAME)으로 옮깁니다."
    fi
    say "AI 앱에 연결하려면(MCP) $PRODUCT_NAME 앱의 'AI 연결' 화면에서 앱마다 '연결'을 누르세요. 이 스크립트는 AI 앱 설정을 바꾸지 않습니다."
    say "직접 등록하려면:"
    say "  Claude Code:    claude mcp add --scope user $SERVER_NAME -- \"$command_path\""
    say "  Claude Desktop: ~/Library/Application Support/Claude/claude_desktop_config.json"
    say "  Cursor:         ~/.cursor/mcp.json"
    say "                  {\"mcpServers\": {\"$SERVER_NAME\": {\"command\": \"$command_path\"}}}"
    say "  자세한 설명: $PRODUCT_NAME 앱의 'AI 연결' 화면 › 직접 설정하기"
}

sweeply_install_main "$@"
