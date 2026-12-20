#!/bin/sh
#=====================================================
#  SillyTavern 酒馆 一键部署 / 启动
#  支持环境：Termux、Debian/Ubuntu 等 Linux 容器
#  操作：输入数字 + 回车，不需要记命令
#  首次：sh 酒馆.sh         （进菜单选 1，初始化+安装+启动一步到位）
#        sh 酒馆.sh setup   （效果相同，直接开跑不用进菜单）
#  以后：终端输入 酒馆 即可（也支持 酒馆 start|stop|status|env）
#  版本：内置 6 个预设版本（官方 3 个 + 中文社区 3 个）+ 自定义仓库
#  等待：下载/安装/解压/启动都会提示"预计要等多久"并显示进度条
#  其他：菜单 8 备份/恢复数据；设置里可开关后台保活(wakelock)与开机自启(Termux:Boot)
#=====================================================

VERSION="3.3.0"

if [ -t 1 ]; then
    C_R="$(printf '\033[0m')"; C_B="$(printf '\033[1m')"
    C_G="$(printf '\033[32m')"; C_Y="$(printf '\033[33m')"
    C_C="$(printf '\033[36m')"; C_D="$(printf '\033[2m')"
else
    C_R=""; C_B=""; C_G=""; C_Y=""; C_C=""; C_D=""
fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✔%s %s\n' "$C_G" "$C_R" "$*"; }
info() { printf '%s·%s %s\n' "$C_C" "$C_R" "$*"; }
warn() { printf '%s!%s %s\n' "$C_Y" "$C_R" "$*"; }
err()  { printf '%s✘%s %s\n' "$C_Y" "$C_R" "$*"; }
title(){ printf '\n%s%s%s\n' "$C_B$C_C" "$*" "$C_R"; }
hr()   { printf '%s\n' "------------------------------------------------------"; }

ENV_KIND="unknown"
BASE=""
SCRIPT_DIR=""
ST_DIR=""
LOG=""
PIDF=""
PORT="8000"
LAN="0"
PICK=""
REPO_HOST="github"
REPO_OWNER=""
REPO_NAME=""
REPO_REF="heads"
REPO_REFNAME=""
PRESET_NAME=""
GH_BASE=""
NPM_REGISTRY="https://registry.npmmirror.com"
TERMUX_MIRROR=""
NODE_BASE=""
ARCH_DIR=""
ZH_TIP="0"

#---------------- 环境识别 ----------------
detect_env() {
    if [ -n "$PREFIX" ] && [ -d "$PREFIX" ] && printf '%s' "$PREFIX" | grep -q "com.termux"; then
        ENV_KIND="termux"
    elif [ -f /etc/debian_version ]; then
        ENV_KIND="debian"
    elif [ -n "$PREFIX" ] && [ -d "$PREFIX" ]; then
        ENV_KIND="prefix"
    else
        ENV_KIND="unknown"
    fi
    _self="$0"
    if command -v readlink >/dev/null 2>&1; then
        _r=$(readlink -f "$0" 2>/dev/null)
        [ -n "$_r" ] && _self="$_r"
    fi
    _s=$(cd "$(dirname "$_self")" 2>/dev/null && pwd)
    [ -n "$_s" ] || _s="$PWD"
    SCRIPT_DIR="$_s"
    BASE="$_s"
    case "$BASE" in
        /sdcard*|/storage/*) BASE="$HOME" ;;
    esac
    [ -n "$BASE" ] || BASE="$HOME"
    LOG="$BASE/tavern.log"
    PIDF="$BASE/tavern.pid"
}

env_name() {
    case "$ENV_KIND" in
        termux) printf 'Termux' ;;
        debian) printf 'Debian 容器' ;;
        prefix) printf 'Linux' ;;
        *)      printf '未知环境' ;;
    esac
}

#---------------- 等待提示与虚拟进度条 ----------------
# spin_run "标题" "预计耗时说明" 命令...
# 执行期间显示来回滚动的进度条 + 已等待时间；失败时打印日志末尾
spin_run() {
    _stitle="$1"
    _seta="$2"
    shift 2
    title "$_stitle"
    info "等待提示：预计 $_seta（具体看当前网速和手机性能）"
    _wlog="$BASE/.wait.log"
    : > "$_wlog" 2>/dev/null
    "$@" > "$_wlog" 2>&1 &
    _wp=$!
    _sec=0
    _width=24
    _blk=4
    while kill -0 "$_wp" 2>/dev/null; do
        _step=$((_sec % (_width * 2)))
        if [ $_step -gt $_width ]; then
            _pos=$((_width * 2 - _step))
        else
            _pos=$_step
        fi
        _bar=""
        _i=0
        while [ $_i -lt $_width ]; do
            if [ $_i -ge $_pos ] && [ $_i -lt $((_pos + _blk)) ]; then
                _bar="${_bar}█"
            else
                _bar="${_bar}░"
            fi
            _i=$((_i + 1))
        done
        _mm=$(printf '%02d' $((_sec / 60)))
        _ss=$(printf '%02d' $((_sec % 60)))
        printf '\r  %s[%s]%s  已等待 %s:%s  ·  预计 %s  ' "$C_C" "$_bar" "$C_R" "$_mm" "$_ss" "$_seta"
        sleep 1
        _sec=$((_sec + 1))
    done
    wait "$_wp"
    _rc=$?
    printf '\r%58s\r' ''
    if [ $_rc -eq 0 ]; then
        ok "完成（用了 ${_sec} 秒）"
        return 0
    fi
    warn "这一步失败（退出码 $_rc），最后 12 行输出："
    tail -n 12 "$_wlog" 2>/dev/null
    return $_rc
}

#---------------- 源测速与选择 ----------------
fmt_speed() {
    awk -v b="$1" 'BEGIN{
        if (b < 0) b = 0
        if (b >= 1048576) printf "%.1f MB/s", b / 1048576
        else if (b >= 1024) printf "%d KB/s", b / 1024
        else printf "%d B/s", b
    }'
}

PROBE_BPS=0
PROBE_TEXT="不可用"

probe_speed() {
    _u="$1"
    PROBE_BPS=0
    PROBE_TEXT="不可用"
    if command -v curl >/dev/null 2>&1; then
        _w=$(curl -L -s -o /dev/null --connect-timeout 8 -m 5 -w '%{http_code} %{speed_download}' "$_u" 2>/dev/null)
        _code=$(printf '%s' "$_w" | awk '{print $1}')
        _spd=$(printf '%s' "$_w" | awk '{print $2}')
        case "$_code" in
            2*|3*) ;;
            *) return 1 ;;
        esac
        case "$_spd" in
            ''|*[!0-9.]*) return 1 ;;
        esac
        PROBE_BPS=$(printf '%s' "$_spd" | awk '{printf "%d", $1 + 0}')
        PROBE_TEXT=$(fmt_speed "$PROBE_BPS")
        return 0
    fi
    if command -v wget >/dev/null 2>&1; then
        _f="$BASE/.speed.$$"
        rm -f "$_f"
        wget -q -O "$_f" "$_u" >/dev/null 2>&1 &
        _wp=$!
        _sec=0
        while [ $_sec -lt 5 ]; do
            sleep 1
            _sec=$((_sec + 1))
            kill -0 "$_wp" 2>/dev/null || break
        done
        kill "$_wp" 2>/dev/null
        kill -9 "$_wp" 2>/dev/null
        _sz=$(wc -c < "$_f" 2>/dev/null | tr -d ' \t\r')
        rm -f "$_f"
        case "$_sz" in
            ''|*[!0-9]*) _sz=0 ;;
        esac
        [ "$_sz" -gt 0 ] || return 1
        [ "$_sec" -gt 0 ] || _sec=1
        PROBE_BPS=$((_sz / _sec))
        PROBE_TEXT=$(fmt_speed "$PROBE_BPS")
        return 0
    fi
    return 1
}

CHOSEN_BASE=""

choose_from_list() {
    _title="$1"
    _cands="$2"
    _suffix="$3"
    CHOSEN_BASE=""
    title "$_title"
    info "正在测速（每个源最多 5 秒），请稍等..."
    _n=0
    _best_i=0
    _best_bps=-1
    while IFS='|' read -r _name _base; do
        [ -n "$_name" ] || continue
        [ -n "$_base" ] || continue
        _n=$((_n + 1))
        eval "_cname_$_n=\$_name"
        eval "_cbase_$_n=\$_base"
        printf '%s·%s %s ... ' "$C_C" "$C_R" "$_name"
        probe_speed "$_base$_suffix"
        printf '%s\n' "$PROBE_TEXT"
        eval "_cspd_$_n=\$PROBE_TEXT"
        eval "_cbps_$_n=\$PROBE_BPS"
        if [ "$PROBE_BPS" -gt "$_best_bps" ]; then
            _best_bps="$PROBE_BPS"
            _best_i="$_n"
        fi
    done <<EOF
$_cands
EOF

    if [ "$_n" -eq 0 ]; then
        err "没有可用的源"
        return 1
    fi

    while :; do
        clear 2>/dev/null || true
        printf '%s%s%s\n' "$C_B$C_C" "$_title" "$C_R"
        hr
        _i=1
        while [ $_i -le $_n ]; do
            eval "_cn=\$_cname_$_i"
            eval "_cs=\$_cspd_$_i"
            if [ "$_i" -eq "$_best_i" ] && [ "$_best_bps" -gt 0 ]; then
                printf '   %d) %s —— %s%s（最快）%s\n' "$_i" "$_cn" "$C_G" "$_cs" "$C_R"
            else
                printf '   %d) %s —— %s\n' "$_i" "$_cn" "$_cs"
            fi
            _i=$((_i + 1))
        done
        hr
        printf '%s请输入序号选择要用的源（直接回车=自动选最快，q=取消）：%s' "$C_C" "$C_R"
        _k=""
        if ! read -r _k 2>/dev/null; then
            printf '\n'
            err "读不到键盘输入"
            return 1
        fi
        _k=$(printf '%s' "$_k" | tr -d ' \t\r')
        case "$_k" in
            q|Q) return 1 ;;
        esac
        if [ -z "$_k" ]; then
            if [ "$_best_bps" -le 0 ]; then
                warn "没有测到可用的源，请输入序号手动选择"
                sleep 1
                continue
            fi
            _k="$_best_i"
        fi
        case "$_k" in
            *[!0-9]*)
                warn "请输入 1-$_n 之间的数字"
                sleep 1
                continue
                ;;
        esac
        if [ "$_k" -lt 1 ] || [ "$_k" -gt "$_n" ]; then
            warn "请输入 1-$_n 之间的数字"
            sleep 1
            continue
        fi
        eval "_sel_name=\$_cname_$_k"
        eval "_sel_base=\$_cbase_$_k"
        eval "_sel_bps=\$_cbps_$_k"
        CHOSEN_BASE="$_sel_base"
        if [ "$_sel_bps" -le 0 ]; then
            warn "这个源刚才测速不可用（$_sel_name），仍按你的选择使用"
        else
            ok "已选择：$_sel_name"
        fi
        return 0
    done
}

pick_gh_mirror() {
    _c="ghfast.top 加速|https://ghfast.top/https://github.com
gh-proxy.com 加速|https://gh-proxy.com/https://github.com
ghproxy.net 加速|https://ghproxy.net/https://github.com
GitHub 官方直连|https://github.com"
    _p="/SillyTavern/SillyTavern/archive/refs/heads/release.zip"
    choose_from_list "选择 GitHub 下载源" "$_c" "$_p" || return 1
    GH_BASE="$CHOSEN_BASE"
    ok "下载源：$GH_BASE"
    return 0
}

pick_npm_registry() {
    _c="淘宝 npmmirror|https://registry.npmmirror.com
腾讯云镜像|https://mirrors.cloud.tencent.com/npm
华为云镜像|https://repo.huaweicloud.com/repository/npm
npm 官方|https://registry.npmjs.org"
    _p="/express"
    choose_from_list "选择 npm 依赖源" "$_c" "$_p" || return 1
    NPM_REGISTRY="$CHOSEN_BASE"
    ok "依赖源：$NPM_REGISTRY"
    return 0
}

pick_termux_mirror() {
    _m=$(uname -m 2>/dev/null)
    case "$_m" in
        aarch64|arm64|arm64-v8a) ARCH_DIR="aarch64" ;;
        armv7*|armv8l|armeabi*)  ARCH_DIR="arm" ;;
        x86_64|amd64)            ARCH_DIR="x86_64" ;;
        i?86)                    ARCH_DIR="i686" ;;
        *)                       ARCH_DIR="aarch64" ;;
    esac
    _c="清华 TUNA|https://mirrors.tuna.tsinghua.edu.cn/termux/apt/termux-main
中科大 USTC|https://mirrors.ustc.edu.cn/termux/apt/termux-main
北外 BFSU|https://mirrors.bfsu.edu.cn/termux/apt/termux-main
南大 NJU|https://mirrors.nju.edu.cn/termux/apt/termux-main
南方科大 SUSTech|https://mirrors.sustech.edu.cn/termux/apt/termux-main
官方源|https://packages.termux.dev/apt/termux-main"
    _p="/dists/stable/main/binary-${ARCH_DIR}/Packages"
    choose_from_list "选择 Termux 软件源" "$_c" "$_p" || return 1
    TERMUX_MIRROR="$CHOSEN_BASE"
    ok "软件源：$TERMUX_MIRROR"
    return 0
}

apply_termux_mirror() {
    [ -n "$TERMUX_MIRROR" ] || return 0
    [ -n "$PREFIX" ] && [ -d "$PREFIX/etc/apt" ] || return 0
    _f="$PREFIX/etc/apt/sources.list"
    if [ -f "$_f" ] && [ ! -f "$_f.bak" ]; then
        cp "$_f" "$_f.bak" 2>/dev/null
    fi
    printf 'deb %s stable main\n' "$TERMUX_MIRROR" > "$_f"
    ok "已写入软件源：$_f"
    return 0
}

pick_node_mirror() {
    _c="淘宝 npmmirror|https://registry.npmmirror.com/-/binary/node
Node.js 官方|https://nodejs.org/dist"
    _p="/v22.14.0/node-v22.14.0-linux-arm64.tar.gz"
    choose_from_list "选择 Node 下载源" "$_c" "$_p" || return 1
    NODE_BASE="$CHOSEN_BASE"
    ok "Node 下载源：$NODE_BASE"
    return 0
}

#---------------- 版本预设 ----------------
set_preset() {
    REPO_HOST="$1"
    REPO_OWNER="$2"
    REPO_NAME="$3"
    REPO_REF="$4"
    REPO_REFNAME="$5"
    PRESET_NAME="$6"
    return 0
}

zip_url() {
    if [ "$REPO_HOST" = "gitee" ]; then
        printf 'https://gitee.com/%s/%s/repository/archive/%s.zip' "$REPO_OWNER" "$REPO_NAME" "$REPO_REFNAME"
    else
        printf '%s/%s/%s/archive/refs/%s/%s.zip' "$GH_BASE" "$REPO_OWNER" "$REPO_NAME" "$REPO_REF" "$REPO_REFNAME"
    fi
}

input_custom_repo() {
    REPO_OWNER=""
    REPO_NAME=""
    REPO_REF="heads"
    REPO_REFNAME=""
    REPO_HOST="github"
    PRESET_NAME=""
    printf '\n请输入仓库链接（例如 https://github.com/owner/repo 或 owner/repo）：'
    _in=""
    read -r _in 2>/dev/null || return 1
    _in=$(printf '%s' "$_in" | tr -d " \t\r\"'")
    [ -n "$_in" ] || { warn "已取消"; return 1; }
    case "$_in" in
        http://*)  _in="${_in#http://}" ;;
        https://*) _in="${_in#https://}" ;;
        git@github.com:*) _in="${_in#git@github.com:}" ;;
        git@gitee.com:*)  _in="${_in#git@gitee.com:}" ;;
    esac
    _in="${_in#www.}"
    _host=$(printf '%s' "$_in" | cut -d/ -f1)
    case "$_host" in
        gitee.com)
            REPO_HOST="gitee"
            _in=$(printf '%s' "$_in" | cut -d/ -f2-)
            ;;
        github.com)
            REPO_HOST="github"
            _in=$(printf '%s' "$_in" | cut -d/ -f2-)
            ;;
        *)
            REPO_HOST="github"
            ;;
    esac
    _in="${_in%.git}"
    REPO_OWNER=$(printf '%s' "$_in" | cut -d/ -f1)
    REPO_NAME=$(printf '%s' "$_in" | cut -d/ -f2)
    _nf=$(printf '%s' "$_in" | tr -cd '/' | wc -c | tr -d ' ')
    if [ "$_nf" -ge 2 ]; then
        _tail=$(printf '%s' "$_in" | cut -d/ -f3-)
        case "$_tail" in
            tree/*|blob/*)
                REPO_REFNAME=$(printf '%s' "$_tail" | cut -d/ -f2-)
                ;;
            tags/*)
                REPO_REF="tags"
                REPO_REFNAME=$(printf '%s' "$_tail" | cut -d/ -f2-)
                ;;
        esac
    fi
    case "$REPO_OWNER" in ''|*[!A-Za-z0-9._-]*) warn "仓库链接格式不对"; return 1 ;; esac
    case "$REPO_NAME" in ''|*[!A-Za-z0-9._-]*) warn "仓库链接格式不对"; return 1 ;; esac
    if [ -z "$REPO_REFNAME" ]; then
        printf '分支或标签名（直接回车=自动识别默认分支）：'
        _br=""
        read -r _br 2>/dev/null || true
        _br=$(printf '%s' "$_br" | tr -d ' \t\r')
        if [ -n "$_br" ]; then
            REPO_REFNAME="$_br"
        elif [ "$REPO_HOST" = "github" ] && command -v curl >/dev/null 2>&1; then
            info "查询默认分支..."
            REPO_REFNAME=$(curl -s -m 10 "https://api.github.com/repos/$REPO_OWNER/$REPO_NAME" 2>/dev/null | sed -n 's/.*"default_branch": *"\([^"]*\)".*/\1/p' | head -n 1)
        fi
        if [ -z "$REPO_REFNAME" ]; then
            warn "识别不到默认分支，请重新输入并带上分支（如 https://github.com/owner/repo/tree/main）"
            return 1
        fi
    fi
    PRESET_NAME="自定义：$REPO_OWNER/$REPO_NAME@$REPO_REFNAME"
    ok "已选择：$PRESET_NAME"
    return 0
}

choose_version() {
    while :; do
        ui_menu "选择酒馆版本" \
            "1. 官方稳定版（release 分支，最新稳定，推荐）" \
            "2. 官方固定版（1.19.1 标签）" \
            "3. 官方开发版（staging 分支，尝鲜）" \
            "4. 官方简体中文版（release，自带 zh-cn 语言包）" \
            "5. SillyTavern-Patch 中文分支（国产模型优化）" \
            "6. STC-MOD 中文整合版（酒馆 + 社区套件）" \
            "7. 自定义仓库链接（GitHub / Gitee）" \
            "0. 返回"
        case "$PICK" in
            1)
                set_preset "github" "SillyTavern" "SillyTavern" "heads" "release" "官方稳定版"
                return 0
                ;;
            2)
                set_preset "github" "SillyTavern" "SillyTavern" "tags" "1.19.1" "官方固定版 1.19.1"
                return 0
                ;;
            3)
                set_preset "github" "SillyTavern" "SillyTavern" "heads" "staging" "官方开发版 staging"
                return 0
                ;;
            4)
                set_preset "github" "SillyTavern" "SillyTavern" "heads" "release" "官方简体中文版"
                ZH_TIP="1"
                return 0
                ;;
            5)
                set_preset "github" "JiYeHuanXiang" "sillytavern-patch" "heads" "main" "SillyTavern-Patch 中文分支"
                return 0
                ;;
            6)
                set_preset "github" "zhaiiker" "SillyTavernMOD" "heads" "release" "STC-MOD 中文整合版"
                return 0
                ;;
            7)
                input_custom_repo && return 0
                ;;
            0|q)
                return 1
                ;;
        esac
    done
}

#---------------- Node ----------------
node_ok() {
    command -v node >/dev/null 2>&1 || return 1
    _nv=$(node -v 2>/dev/null | sed 's/^v//' | cut -d. -f1)
    case "$_nv" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_nv" -ge 20 ] 2>/dev/null
}

node_show() {
    if command -v node >/dev/null 2>&1; then
        printf '%s / npm %s' "$(node -v 2>/dev/null)" "$(npm -v 2>/dev/null)"
    else
        printf '未安装'
    fi
}

install_node() {
    if node_ok; then
        ok "Node 已就绪：$(node -v)"
        return 0
    fi
    title "安装 Node.js"
    case "$ENV_KIND" in
        termux)
            if ! command -v pkg >/dev/null 2>&1; then
                err "当前环境没有 pkg，无法安装 Node"
                return 1
            fi
            info "选择 Termux 软件源"
            if pick_termux_mirror; then
                apply_termux_mirror
                spin_run "更新软件包列表（pkg update）" "1~3 分钟" pkg update -y || warn "pkg update 有报错，继续尝试安装"
            fi
            if ! spin_run "安装 Node.js（pkg install nodejs-lts）" "下载约 40MB，1~4 分钟" pkg install -y nodejs-lts; then
                spin_run "改用备选包 nodejs（pkg install nodejs）" "1~4 分钟" pkg install -y nodejs || {
                    err "Node 安装失败，请检查网络或先执行 pkg update 后重试"
                    return 1
                }
            fi
            ;;
        debian|prefix)
            info "选择 Node 下载源"
            if ! pick_node_mirror; then
                err "没有选择 Node 下载源"
                return 1
            fi
            _v="v22.14.0"
            _d="$BASE/runtime"
            mkdir -p "$_d" || return 1
            _f="node-$_v-linux-arm64.tar.gz"
            _u="$NODE_BASE/$_v/$_f"
            info "下载：$_u"
            info "等待提示：约 40MB，预计 10 秒~3 分钟（下面出现进度条就是在下）"
            if ! curl -fL --progress-bar --connect-timeout 20 -o "$BASE/$_f" "$_u"; then
                rm -f "$BASE/$_f"
                err "Node 下载失败"
                return 1
            fi
            [ -s "$BASE/$_f" ] || { err "Node 下载失败"; return 1; }
            tar xzf "$BASE/$_f" -C "$_d" --strip-components=1 || { err "解压失败"; return 1; }
            rm -f "$BASE/$_f"
            export PATH="$_d/bin:$PATH"
            ;;
        *)
            err "不认识的环境，无法自动安装 Node"
            return 1
            ;;
    esac
    if node_ok; then
        ok "Node 安装完成：$(node -v)"
        return 0
    fi
    err "Node 安装后仍不可用"
    return 1
}

#---------------- 酒馆目录 ----------------
find_st() {
    for _d in "/workspace/SillyTavern" "$BASE/SillyTavern" "$HOME/SillyTavern" \
              "$HOME/sillytavern" "$HOME/SillyTavern-release"; do
        if [ -f "$_d/server.js" ] && [ -f "$_d/package.json" ]; then
            printf '%s' "$_d"
            return 0
        fi
    done
    return 1
}

deps_ok() {
    [ -d "$ST_DIR/node_modules/express" ]
}

download_st() {
    title "下载 SillyTavern 酒馆"
    _zip="$BASE/SillyTavern.zip"
    if [ -z "$REPO_OWNER" ] || [ -z "$REPO_REFNAME" ]; then
        choose_version || return 1
    fi
    if [ "$REPO_HOST" = "github" ]; then
        pick_gh_mirror || return 1
    else
        GH_BASE=""
    fi
    rm -f "$_zip"
    _u=$(zip_url)
    _ok=0
    while [ $_ok -eq 0 ]; do
        info "版本：$PRESET_NAME"
        info "下载：$_u"
        info "等待提示：安装包约 20~40MB，预计 30 秒~3 分钟（看当前网速）"
        if curl -fL --progress-bar --connect-timeout 20 --retry 2 -o "$_zip" "$_u"; then
            _ok=1
        else
            rm -f "$_zip"
            if [ "$REPO_HOST" = "github" ]; then
                warn "这个源下载失败，重新测速换一个"
                sleep 1
                pick_gh_mirror || return 1
                _u=$(zip_url)
            else
                err "下载失败：$_u"
                return 1
            fi
        fi
    done

    rm -rf "$BASE/.st_tmp"
    mkdir -p "$BASE/.st_tmp"
    if ! spin_run "解压安装包（约 100MB）" "10~60 秒" unzip -q -o "$_zip" -d "$BASE/.st_tmp"; then
        err "解压失败，安装包可能不完整"
        rm -f "$_zip"
        return 1
    fi
    _src=$(ls -d "$BASE"/.st_tmp/* 2>/dev/null | head -n 1)
    if [ -z "$_src" ] || [ ! -f "$_src/server.js" ]; then
        err "解压结果异常"
        return 1
    fi
    rm -rf "$BASE/SillyTavern"
    mv "$_src" "$BASE/SillyTavern"
    rm -rf "$BASE/.st_tmp"
    ST_DIR="$BASE/SillyTavern"
    ok "已解压到 $ST_DIR"
    return 0
}

install_deps() {
    if deps_ok; then
        ok "依赖已存在，跳过"
        return 0
    fi
    say "${C_D}中间有 warning 是正常的，最后看到 added xxx packages 即成功${C_R}"
    if ! pick_npm_registry; then
        err "没有选择依赖源，已取消"
        return 1
    fi
    cd "$ST_DIR" || return 1
    spin_run "安装依赖（npm install）" "5~15 分钟，约 340MB 依赖" npm install --omit=dev --no-audit --no-fund --registry="$NPM_REGISTRY"
    _rc=$?
    cd "$BASE" 2>/dev/null || true
    if [ $_rc -ne 0 ]; then
        err "依赖安装失败（退出码 $_rc），再执行一次会接着装"
        return 1
    fi
    grep -E 'added [0-9]+ package' "$BASE/.wait.log" 2>/dev/null | tail -n 1
    ok "依赖安装完成"
    return 0
}

#---------------- 启停 ----------------
is_running() {
    [ -f "$PIDF" ] || return 1
    _p=$(cat "$PIDF" 2>/dev/null)
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null
}

lan_ip() {
    _ip=""
    if command -v hostname >/dev/null 2>&1; then
        _ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    fi
    if [ -z "$_ip" ]; then
        _dev=$(ip route 2>/dev/null | awk '/default/ {print $NF; exit}')
        [ -n "$_dev" ] && _ip=$(ip -4 addr show "$_dev" 2>/dev/null | awk '/inet /{print $2; exit}' | cut -d/ -f1)
    fi
    printf '%s' "$_ip"
}

show_addr() {
    hr
    say "${C_B}打开地址${C_R}"
    say "  手机浏览器：${C_G}http://127.0.0.1:$PORT${C_R}"
    if [ "$LAN" = "1" ]; then
        _ip=$(lan_ip)
        [ -n "$_ip" ] && say "  局域网设备：${C_G}http://$_ip:$PORT${C_R}"
    fi
    hr
}

wait_ready() {
    _i=0
    printf '%s' "${C_D}等待服务就绪"
    while [ $_i -lt 120 ]; do
        sleep 1
        _i=$((_i+1))
        [ $((_i % 5)) -eq 0 ] && printf '.'
        if grep -q "listening on" "$LOG" 2>/dev/null; then
            break
        fi
        _pid2=$(cat "$PIDF" 2>/dev/null)
        if [ -n "$_pid2" ] && ! kill -0 "$_pid2" 2>/dev/null; then
            break
        fi
    done
    printf '%s\n' "$C_R"
}

start_bg() {
    if is_running; then
        ok "酒馆已经在运行（PID $(cat "$PIDF")）"
        show_addr
        return 0
    fi
    [ -n "$ST_DIR" ] || { err "还没有酒馆程序，请先执行 1"; return 1; }
    node_ok || { err "Node 不可用，请先执行 1"; return 1; }

    _args="--port $PORT --browserLaunchEnabled=false"
    [ "$LAN" = "1" ] && _args="$_args --listen --whitelist=false"

    cd "$ST_DIR" || return 1
    if command -v setsid >/dev/null 2>&1; then
        setsid sh -c "echo \$\$ > '$PIDF'; exec node server.js $_args" >> "$LOG" 2>&1 &
    elif command -v nohup >/dev/null 2>&1; then
        nohup node server.js $_args > "$LOG" 2>&1 &
        echo "$!" > "$PIDF"
    else
        node server.js $_args > "$LOG" 2>&1 &
        echo "$!" > "$PIDF"
    fi
    sleep 1
    _p=$(cat "$PIDF" 2>/dev/null)
    cd "$BASE" 2>/dev/null || true

    say ""
    info "启动中（PID $_p），首次启动要编译前端，稍等"
    info "等待提示：预计 15 秒~2 分钟（看手机性能）"
    wait_ready
    if kill -0 "$_p" 2>/dev/null; then
        ok "酒馆已启动"
        show_addr
        return 0
    fi
    err "启动失败，最后 15 行日志："
    tail -n 15 "$LOG" 2>/dev/null
    rm -f "$PIDF"
    return 1
}

stop_st() {
    if is_running; then
        _p=$(cat "$PIDF")
        kill "$_p" 2>/dev/null
        sleep 2
        kill -9 "$_p" 2>/dev/null
        rm -f "$PIDF"
        ok "酒馆已停止"
        return 0
    fi
    _p=$(ps -ef 2>/dev/null | grep "server\.js" | grep -v grep | awk '{print $2}' | head -n 1)
    if [ -n "$_p" ]; then
        kill "$_p" 2>/dev/null
        rm -f "$PIDF"
        ok "已结束残留进程（PID $_p）"
        return 0
    fi
    warn "当前没有在运行"
}

http_probe() {
    curl -s -o /dev/null -m 4 -w '%{http_code}' "http://127.0.0.1:$PORT/" 2>/dev/null || echo 000
}

do_status() {
    title "运行状态"
    info "环境：$(env_name)"
    info "Node：$(node_show)"
    if [ -n "$ST_DIR" ]; then
        _v=$(grep -m1 '"version"' "$ST_DIR/package.json" 2>/dev/null | cut -d'"' -f4)
        ok "酒馆：$ST_DIR ${_v:+(v$_v)}"
    else
        warn "酒馆：未安装"
    fi
    if is_running; then
        ok "状态：运行中（PID $(cat "$PIDF")），端口 $PORT，HTTP $(http_probe)"
        show_addr
    else
        warn "状态：未运行"
    fi
    hr
    info "日志：$LOG"
    pause_enter
}

do_log() {
    title "最近日志"
    if [ -f "$LOG" ]; then
        tail -n 30 "$LOG"
    else
        warn "还没有日志，先启动一次"
    fi
    pause_enter
}

do_deploy() {
    title "一键部署（初始化 + 安装 + 启动）"
    # ---- 环境初始化部分：缺什么补什么，做过就自动跳过 ----
    if [ "$ENV_KIND" = "termux" ] && [ ! -d /sdcard/Download ]; then
        info "步骤 0：申请存储权限"
        if command -v termux-setup-storage >/dev/null 2>&1; then
            info "等待提示：请在弹窗里点「允许」存储权限，点完会自动继续"
            termux-setup-storage
            _i=0
            while [ $_i -lt 60 ] && [ ! -d /sdcard/Download ]; do
                sleep 1
                _i=$((_i + 1))
            done
        fi
        if [ -d /sdcard/Download ]; then
            ok "存储权限正常"
        else
            warn "还没拿到存储权限，后面下载可能会失败"
        fi
    fi
    _lbin=""
    if [ "$ENV_KIND" = "termux" ] && [ -n "$PREFIX" ]; then
        _lbin="$PREFIX/bin/酒馆"
    elif [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then
        _lbin="/usr/local/bin/酒馆"
    fi
    if [ -n "$_lbin" ] && [ ! -x "$_lbin" ]; then
        info "步骤 0：安装快捷命令"
        install_launcher
        info "以后在终端输入：${C_G}酒馆${C_R} 就能直接打开菜单（英文 jiuguan 也行）"
    fi

    if [ -z "$ST_DIR" ]; then
        ST_DIR=$(find_st)
    fi
    _online="0"
    if [ -n "$ST_DIR" ]; then
        ok "已找到现有程序：$ST_DIR"
    elif [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/SillyTavern/server.js" ]; then
        ui_menu "发现部署包自带的主程序（免下载）" \
            "1. 直接使用自带的（最快）" \
            "2. 从网上下载 / 选其他版本"
        case "$PICK" in
            1)
                info "复制部署包自带的主程序 ..."
                rm -rf "$HOME/SillyTavern"
                if cp -r "$SCRIPT_DIR/SillyTavern" "$HOME/"; then
                    ST_DIR="$HOME/SillyTavern"
                    ok "主程序已复制"
                else
                    warn "复制失败，改为在线下载"
                fi
                ;;
            q)
                return 0
                ;;
            *)
                _online="1"
                ;;
        esac
    fi
    if [ "$_online" = "1" ] || [ -z "$ST_DIR" ]; then
        download_st || { sleep 2; return 1; }
    fi
    install_node || { sleep 2; return 1; }
    install_deps || { sleep 2; return 1; }
    say ""
    ok "环境就绪，正在启动"
    start_bg
    if [ "$ZH_TIP" = "1" ]; then
        say ""
        info "官方版自带简体中文语言包：手机浏览器是中文时界面会自动显示中文"
        info "如果显示英文：点界面左上角设置 → Language → 简体中文"
    fi
    pause_enter
}

do_version() {
    title "切换 / 重装版本"
    if [ -z "$ST_DIR" ]; then
        ST_DIR=$(find_st)
    fi
    if ! choose_version; then
        warn "已取消"
        pause_enter
        return 1
    fi
    say ""
    info "目标版本：$PRESET_NAME"
    say "  ${C_D}$REPO_HOST  $REPO_OWNER/$REPO_NAME  @ $REPO_REFNAME${C_R}"
    printf '继续吗？会替换当前程序，聊天数据保留 (y/N) '
    _yn=""
    read -r _yn 2>/dev/null || true
    case "$_yn" in
        y|Y) ;;
        *)
            warn "已取消"
            pause_enter
            return 1
            ;;
    esac
    if is_running; then
        st_stop >/dev/null 2>&1
    fi
    rm -rf "$BASE/.data_bak"
    if [ -n "$ST_DIR" ] && [ -d "$ST_DIR/data" ]; then
        mv "$ST_DIR/data" "$BASE/.data_bak" || { err "数据备份失败，已中止"; pause_enter; return 1; }
    fi
    rm -rf "$ST_DIR"
    ST_DIR=""
    if download_st && install_node && install_deps; then
        if [ -d "$BASE/.data_bak" ]; then
            rm -rf "$ST_DIR/data"
            mv "$BASE/.data_bak" "$ST_DIR/data"
            ok "聊天数据已恢复"
        fi
        say ""
        ok "版本切换完成"
        start_bg
    else
        err "切换失败"
        if [ -d "$BASE/.data_bak" ]; then
            warn "聊天数据还在：$BASE/.data_bak"
        fi
    fi
    pause_enter
}

install_launcher() {
    _self="$0"
    if command -v readlink >/dev/null 2>&1; then
        _r=$(readlink -f "$0" 2>/dev/null)
        [ -n "$_r" ] && _self="$_r"
    fi
    case "$_self" in
        /*) ;;
        *) _self="$(cd "$(dirname "$_self")" 2>/dev/null && pwd)/$(basename "$_self")" ;;
    esac
    _bindir=""
    if [ "$ENV_KIND" = "termux" ] && [ -n "$PREFIX" ] && [ -d "$PREFIX/bin" ]; then
        _bindir="$PREFIX/bin"
    elif [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then
        _bindir="/usr/local/bin"
    elif [ -d "$HOME/.local/bin" ]; then
        _bindir="$HOME/.local/bin"
    else
        mkdir -p "$HOME/.local/bin" 2>/dev/null && _bindir="$HOME/.local/bin"
    fi
    if [ -z "$_bindir" ]; then
        warn "找不到可写的命令目录，跳过快捷命令"
        return 1
    fi
    _sh="/bin/sh"
    [ "$ENV_KIND" = "termux" ] && _sh="/system/bin/sh"
    for _cmd in 酒馆 jiuguan; do
        _dst="$_bindir/$_cmd"
        # 先删掉旧文件/旧软链，避免写穿软链
        [ -L "$_dst" ] && rm -f "$_dst" 2>/dev/null
        [ -f "$_dst" ] && rm -f "$_dst" 2>/dev/null
        {
            printf '#!%s\n' "$_sh"
            printf '# SillyTavern 酒馆 快捷启动（由 酒馆.sh setup 生成）\n'
            printf 'exec sh "%s" "$@"\n' "$_self"
        } > "$_dst" 2>/dev/null || { warn "写入失败：$_dst"; return 1; }
        chmod 755 "$_dst" 2>/dev/null
    done
    ok "已安装快捷命令：$_bindir/酒馆（终端直接输入 酒馆 即可，英文 jiuguan 也行）"
    case "$_bindir" in
        "$HOME/.local/bin")
            grep -q '.local/bin' "$HOME/.bashrc" 2>/dev/null || printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.bashrc" 2>/dev/null
            warn "已把 ~/.local/bin 加进 PATH，重开终端或执行 . ~/.bashrc 后生效"
            ;;
    esac
    return 0
}

#---------------- 配置读写 ----------------
load_conf() {
    PORT="8000"
    LAN="0"
    [ -f "$BASE/tavern.conf" ] || return 0
    while IFS='=' read -r _k _v; do
        case "$_k" in
            PORT) PORT="$_v" ;;
            LAN)  LAN="$_v" ;;
        esac
    done < "$BASE/tavern.conf"
    return 0
}

save_conf() {
    {
        printf 'PORT=%s\n' "$PORT"
        printf 'LAN=%s\n' "$LAN"
    } > "$BASE/tavern.conf" 2>/dev/null && ok "已保存设置（$BASE/tavern.conf）" || warn "保存设置失败"
}

#---------------- 保活 / 开机自启 ----------------
toggle_wakelock() {
    if [ "$ENV_KIND" != "termux" ]; then
        warn "后台保活（wakelock）仅 Termux / ZeroTermux 支持"
        sleep 1
        return 1
    fi
    if [ -f "$BASE/.wakelock_on" ]; then
        if command -v termux-wake-unlock >/dev/null 2>&1; then
            termux-wake-unlock >/dev/null 2>&1
        fi
        rm -f "$BASE/.wakelock_on"
        ok "已释放 wakelock（关闭后台保活）"
    else
        if command -v termux-wake-lock >/dev/null 2>&1; then
            termux-wake-lock >/dev/null 2>&1
            : > "$BASE/.wakelock_on"
            ok "已申请 wakelock（后台保活已开）"
        else
            warn "当前环境没有 termux-wake-lock 命令"
        fi
    fi
    sleep 1
}

toggle_boot() {
    if [ "$ENV_KIND" != "termux" ]; then
        warn "开机自启（Termux:Boot）仅 Termux / ZeroTermux 支持"
        sleep 1
        return 1
    fi
    _bf="$HOME/.termux/boot/tavern-boot.sh"
    if [ -f "$_bf" ]; then
        rm -f "$_bf"
        ok "已关闭开机自启（删除 $_bf）"
        sleep 1
        return 0
    fi
    mkdir -p "$HOME/.termux/boot" 2>/dev/null || { warn "创建 ~/.termux/boot 失败"; sleep 1; return 1; }
    _run="$PREFIX/bin/酒馆"
    [ -x "$_run" ] || _run="$0"
    if command -v readlink >/dev/null 2>&1; then
        _r=$(readlink -f "$_run" 2>/dev/null)
        [ -n "$_r" ] && _run="$_r"
    fi
    {
        printf '#!%s/bin/sh\n' "$PREFIX"
        printf '# 开机自启脚本，由 酒馆.sh 设置生成\n'
        printf 'termux-wake-lock >/dev/null 2>&1\n'
        printf 'sh "%s" start >> "%s/tavern-boot.log" 2>&1\n' "$_run" "$HOME"
    } > "$_bf" 2>/dev/null || { warn "写入失败：$_bf"; sleep 1; return 1; }
    chmod 755 "$_bf" 2>/dev/null
    ok "已开启开机自启：$_bf"
    warn "手机上需要安装 Termux:Boot 并打开过一次，开机才会生效"
    sleep 2
}

#---------------- 备份 / 恢复 ----------------
do_backup() {
    while :; do
        if [ -z "$ST_DIR" ]; then
            ST_DIR=$(find_st)
        fi
        _sd=""
        [ -n "$ST_DIR" ] && _sd="$ST_DIR/data"
        _cnt=$(ls -1 "$BASE"/tavern_backup_*.tar.gz 2>/dev/null | wc -l | tr -d ' ')
        ui_menu "备份 / 恢复数据" \
            "1. 立即备份数据（现有 $_cnt 份备份）" \
            "2. 从备份恢复数据" \
            "3. 删除备份" \
            "0. 返回"
        case "$PICK" in
            1)
                if [ -z "$_sd" ] || [ ! -d "$_sd" ]; then
                    warn "没找到数据目录，请先部署并运行一次酒馆"
                    pause_enter
                    continue
                fi
                _out="$BASE/tavern_backup_$(date +%Y%m%d-%H%M%S).tar.gz"
                spin_run "备份数据（tar.gz）" "5~30 秒，数据越多越久" tar czf "$_out" -C "$ST_DIR" data
                if [ -s "$_out" ]; then
                    _sz=$(du -h "$_out" 2>/dev/null | cut -f1)
                    ok "备份完成：$_out（$_sz）"
                else
                    err "备份失败"
                fi
                pause_enter
                ;;
            2)
                _list=$(ls -1t "$BASE"/tavern_backup_*.tar.gz 2>/dev/null)
                if [ -z "$_list" ]; then
                    warn "没有找到备份文件（$BASE/tavern_backup_*.tar.gz）"
                    pause_enter
                    continue
                fi
                _n=0
                say ""
                say "可选备份："
                for _f in $_list; do
                    _n=$((_n + 1))
                    eval "_bk_$_n=\$_f"
                    _sz=$(du -h "$_f" 2>/dev/null | cut -f1)
                    printf '   %d) %s  %s\n' "$_n" "$(basename "$_f")" "$_sz"
                done
                printf '输入序号恢复（q 取消）：'
                _k=""
                read -r _k 2>/dev/null || continue
                case "$_k" in
                    q|Q|'') continue ;;
                    *[!0-9]*) warn "输入无效"; sleep 1; continue ;;
                esac
                if [ "$_k" -lt 1 ] || [ "$_k" -gt "$_n" ]; then
                    warn "输入无效"
                    sleep 1
                    continue
                fi
                eval "_sel=\$_bk_$_k"
                if [ -z "$ST_DIR" ]; then
                    warn "还没安装酒馆，不知道恢复到哪个目录"
                    pause_enter
                    continue
                fi
                if is_running; then
                    info "先停止正在运行的酒馆"
                    st_stop >/dev/null 2>&1
                fi
                _tmp="$BASE/.restore_tmp"
                rm -rf "$_tmp"
                mkdir -p "$_tmp"
                spin_run "解压备份" "5~30 秒" tar xzf "$_sel" -C "$_tmp"
                if [ ! -d "$_tmp/data" ]; then
                    err "备份内容不对，里面没有 data 目录"
                    rm -rf "$_tmp"
                    pause_enter
                    continue
                fi
                rm -rf "$ST_DIR/data"
                mv "$_tmp/data" "$ST_DIR/data"
                rm -rf "$_tmp"
                ok "数据已恢复：$(basename "$_sel")"
                info "回到菜单选 2 可重新启动酒馆"
                pause_enter
                ;;
            3)
                _list=$(ls -1t "$BASE"/tavern_backup_*.tar.gz 2>/dev/null)
                if [ -z "$_list" ]; then
                    warn "没有备份可删"
                    pause_enter
                    continue
                fi
                _n=0
                say ""
                say "备份列表："
                for _f in $_list; do
                    _n=$((_n + 1))
                    eval "_bk_$_n=\$_f"
                    printf '   %d) %s\n' "$_n" "$(basename "$_f")"
                done
                printf '输入要删除的序号（q 取消）：'
                _k=""
                read -r _k 2>/dev/null || continue
                case "$_k" in
                    q|Q|'') continue ;;
                    *[!0-9]*) continue ;;
                esac
                if [ "$_k" -ge 1 ] && [ "$_k" -le "$_n" ]; then
                    eval "_sel=\$_bk_$_k"
                    rm -f "$_sel" && ok "已删除 $(basename "$_sel")"
                fi
                pause_enter
                ;;
            0|q) return 0 ;;
        esac
    done
}

do_settings() {
    while :; do
        if [ "$LAN" = "1" ]; then _l="已开启"; else _l="已关闭（仅本机）"; fi
        if [ -f "$BASE/.wakelock_on" ]; then _wk="已开启"; else _wk="未开启"; fi
        if [ -f "$HOME/.termux/boot/tavern-boot.sh" ]; then _bt="已开启"; else _bt="未开启"; fi
        ui_menu "设置" \
            "1. 修改端口（当前 $PORT）" \
            "2. 局域网访问：$_l" \
            "3. 后台保活（wakelock）：$_wk" \
            "4. 开机自启（Termux:Boot）：$_bt" \
            "0. 返回"
        case "$PICK" in
            1)
                printf '新端口（1024-65535），回车保持不变：'
                read -r _np
                case "$_np" in
                    ''|*[!0-9]*) warn "保持 $PORT" ;;
                    *)
                        if [ "$_np" -ge 1024 ] && [ "$_np" -le 65535 ]; then
                            PORT="$_np"
                            save_conf
                            ok "端口改为 $PORT（重启酒馆后生效）"
                        else
                            warn "端口范围不对"
                        fi
                        ;;
                esac
                sleep 1
                ;;
            2)
                if [ "$LAN" = "1" ]; then LAN="0"; else LAN="1"; fi
                save_conf
                if [ "$LAN" = "1" ]; then ok "局域网访问已开启（重启酒馆后生效）"; else ok "局域网访问已关闭（重启酒馆后生效）"; fi
                sleep 1
                ;;
            3) toggle_wakelock ;;
            4) toggle_boot ;;
            0|q) return 0 ;;
        esac
    done
}

pause_enter() {
    printf '\n%s按回车返回菜单（输入 c 清屏，其它键也返回）：%s' "$C_D" "$C_R"
    _wait=""
    read -r _wait 2>/dev/null || true
    case "$_wait" in
        c|C) clear 2>/dev/null || true ;;
    esac
}

#---------------- 菜单 ----------------
ui_menu() {
    _t="$1"; shift
    _n=0
    for _o in "$@"; do
        _n=$((_n+1))
        eval "_o$_n=\$_o"
    done
    while :; do
        clear 2>/dev/null || true
        printf '%s%s%s\n' "$C_B$C_C" "$_t" "$C_R"
        hr
        _i=1
        while [ $_i -le $_n ]; do
            eval "_x=\$_o$_i"
            printf '  %s\n' "$_x"
            _i=$((_i+1))
        done
        hr
        printf '%s请输入序号后按回车（q 退出 / c 清屏）：%s' "$C_C" "$C_R"
        if ! read -r _k; then
            printf '\n'
            err "读不到键盘输入，请在终端里运行本脚本"
            return 1
        fi
        _k=$(printf '%s' "$_k" | tr -d ' \t\r')
        [ -z "$_k" ] && continue
        case "$_k" in
            q|Q) PICK="q"; return 0 ;;
            c|C) clear 2>/dev/null || true; continue ;;
        esac
        _i=1
        while [ $_i -le $_n ]; do
            eval "_x=\$_o$_i"
            if [ "${_x%%.*}" = "$_k" ]; then
                PICK="$_k"
                return 0
            fi
            _i=$((_i+1))
        done
        warn "没有这个序号：$_k"
        sleep 1
    done
}

main_menu() {
    while :; do
        if is_running; then _s="运行中"; else _s="未运行"; fi
        if [ -n "$ST_DIR" ]; then _i="已安装"; else _i="未安装"; fi
        ui_menu "酒馆控制台  v$VERSION   $(env_name) · $_i · $_s" \
            "1. 一键部署（初始化 + 安装 + 启动，第一次选这个）" \
            "2. 启动酒馆" \
            "3. 停止酒馆" \
            "4. 查看状态" \
            "5. 设置（端口 / 局域网 / 保活 / 自启）" \
            "6. 查看日志" \
            "7. 切换 / 重装版本（预设 6 个 / 自定义仓库）" \
            "8. 备份 / 恢复数据" \
            "0. 退出"
        case "$PICK" in
            1) do_deploy ;;
            2) title "启动酒馆"; start_bg; pause_enter ;;
            3) title "停止酒馆"; stop_st; pause_enter ;;
            4) do_status ;;
            5) do_settings ;;
            6) do_log ;;
            7) do_version ;;
            8) do_backup ;;
            0|q) say ""; say "再见～"; exit 0 ;;
        esac
    done
}

init() {
    detect_env
    load_conf
    ST_DIR=$(find_st)
    [ -n "$ST_DIR" ] || ST_DIR=""
}

main() {
    init
    case "$1" in
        start)   start_bg ;;
        stop)    stop_st ;;
        status)  do_status ;;
        setup|deploy)
            do_deploy
            main_menu
            ;;
        version) do_version ;;
        backup)  do_backup ;;
        env)
            info "环境：$(env_name)"
            info "BASE=$BASE"
            info "酒馆：${ST_DIR:-未安装}"
            info "Node：$(node_show)"
            ;;
        *)      main_menu ;;
    esac
}

main "$@"
