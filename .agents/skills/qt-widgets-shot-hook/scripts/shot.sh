#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# 静态截图钩子的一键运行脚本（配套 qt-widgets-shot-hook 技能）
#
# 输出规范（脚本执行，钩子只负责"写你给它的路径"）：
#   <root>/<app>/<lang>/<color>/<scenario>/<NN>-<英文label>[-<key>].png
#   <root>      默认 <仓库>/.shots，可用 -d 指定
#   <app>       默认取 CMake 目标名/仓库目录名，可用 -a 指定
#   <lang>      总是存在，默认 zh_CN；-L 指定，多语言用逗号逐个进程跑
#   <color>     light/dark（-K 强制，并同步 DM_SHOT_THEME）；auto 按截图亮度判
#   <scenario>  tab/row/fullpage/hover/context/menu/dialog/i18n（由开关推导）
#
# 用法：
#   shot.sh -d /tmp/shots                     # 批量：顶部 tab/左侧分类各一张 → tab/
#   shot.sh -r 3 -n 处理器第6核               # 表格第 3 行 → row/00-处理器第6核-row-3.png
#   shot.sh -D popupSettingsDialog -c all     # 对话框逐分组 → dialog/
#   shot.sh -P view                           # 标题栏菜单+子菜单 → menu/
#   shot.sh -L zh_CN,en,it                    # 多语言：每语言一个进程
#   shot.sh --organize ~/Pictures/xxx-shots   # 把旧的平铺目录按规范迁进 .shots/
#   shot.sh --organize ~/Pictures/xxx-shots --dry-run   # 只打印「文件 → 目标路径」对照表，不落盘
#
# 可选：
#   -o <file>     单张直接指定文件（跳过规范，应急用）
#   -d <dir>      输出根目录（默认 <仓库>/.shots）
#   -a <app>      应用名（默认自动探测）
#   -n <label>    这张图的 CJK 标签
#   -c <序号|名|all>  分类/子按钮；对话框模式下=分组
#   -m <hardware|driver>  DM_SHOT_MENU
#   -r <n|last> / -R   选中表格行 / 逐行
#   -E            展开所有折叠（"更多"），窗口按内容自动加高 → fullpage/
#   -s <WxH|H>    指定窗口尺寸（只给高度则宽度不变）→ fullpage/
#   -S <px|bottom>  滚动
#   -H <x,y> / -B <x,y>  悬停 / 悬停+气泡
#   -C <x,y>      右键菜单
#   -P <menu|view> 标题栏菜单
#   -D <槽名>     对话框
#   -L <lang[,lang]> 覆盖系统翻译；-q <dir> 指定 qm 目录；-Q <file.qm> 直接给 qm
#   -K <light|dark|auto>  颜色维度：light/dark 会强制应用调色板（DM_SHOT_THEME），auto 按截图亮度判定
#   -G            整屏抓（配 -p xcb/dxcb 有装饰）；-W 在 xvfb 里起 kwin
#   -X            不加 QT_QPA_PLATFORMTHEME（样式会退化，仅排查用）
#   -k            抓完不退出（DM_SHOT_KEEP）；-N 跳过构建
#   -t <target> / -b <builddir> / -e <exe>  构建相关
#   -- <k=v ...>  透传环境变量
set -euo pipefail

OUT=""; DIR_ROOT=""; APP=""; LABEL=""
CAT=""; MENU=""; ROW=""; ROWS_ALL=0
EXPAND=0; SCROLL=""; HOVER=""; TOOLTIP=""; CONTEXT=""; POPUP=""; DIALOG=""
LANG_OVERRIDE=""; QM_DIR=""; QM_FILE=""; SIZE=""; MARGIN=""
GRAB_SCREEN=0; WM=0; PLATFORM="offscreen"; THEME=1; KEEP=0; NO_BUILD=0
COLOR="auto"
DRY=0
TARGET=""; BUILD_DIR=""; EXE=""; ORGANIZE=""
EXTRA_ENV=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) OUT="$2"; shift 2 ;;
        -d) DIR_ROOT="$2"; shift 2 ;;
        -a) APP="$2"; shift 2 ;;
        -n) LABEL="$2"; shift 2 ;;
        -c) CAT="$2"; shift 2 ;;
        -m) MENU="$2"; shift 2 ;;
        -r) ROW="$2"; shift 2 ;;
        -R) ROWS_ALL=1; shift ;;
        -E) EXPAND=1; shift ;;
        -S) SCROLL="$2"; shift 2 ;;
        -H) HOVER="$2"; shift 2 ;;
        -B) TOOLTIP="$2"; shift 2 ;;
        -C) CONTEXT="$2"; shift 2 ;;
        -P) POPUP="$2"; shift 2 ;;
        -D) DIALOG="$2"; shift 2 ;;
        -L) LANG_OVERRIDE="$2"; shift 2 ;;
        -q) QM_DIR="$2"; shift 2 ;;
        -Q) QM_FILE="$2"; shift 2 ;;
        -s) SIZE="$2"; shift 2 ;;
        -M) MARGIN="$2"; shift 2 ;;
        -G) GRAB_SCREEN=1; shift ;;
        -W) WM=1; shift ;;
        -p) PLATFORM="$2"; shift 2 ;;
        -X) THEME=0; shift ;;                # 不加 QT_QPA_PLATFORMTHEME
        -K) COLOR="$2"; shift 2 ;;
        -k) KEEP=1; shift ;;
        -N) NO_BUILD=1; shift ;;
        -t) TARGET="$2"; shift 2 ;;
        -b) BUILD_DIR="$2"; shift 2 ;;
        -e) EXE="$2"; shift 2 ;;
        --organize) ORGANIZE="$2"; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        --) shift; EXTRA_ENV=("$@"); break ;;
        -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NORMALIZER="$SELF_DIR/shots_normalize.py"

ROOT_REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT_REPO"

# ── 应用名 / 可执行文件 / 构建目录 ─────────────────────────────────────
detect_build() {
    if [[ -z "$BUILD_DIR" ]]; then
        for d in build obj-*-linux-gnu out; do
            [[ -f "$d/CMakeCache.txt" ]] && { BUILD_DIR="$d"; break; }
        done
    fi
    [[ -n "$BUILD_DIR" ]] || { echo "找不到构建目录，用 -b 指定" >&2; exit 2; }
    if [[ -z "$TARGET" && -f "$BUILD_DIR/CMakeCache.txt" ]]; then
        TARGET="$(sed -n 's/^CMAKE_PROJECT_NAME:STATIC=//p' "$BUILD_DIR/CMakeCache.txt" | head -1)"
        [[ -z "$TARGET" ]] && TARGET="$(basename "$ROOT_REPO")"
    fi
    local repo; repo="$(basename "$ROOT_REPO")"
    if [[ -z "$EXE" ]]; then
        EXE="$BUILD_DIR/$TARGET/$TARGET"
        # 与仓库同名的可执行（build/<name>/<name>、build/bin/<name> 等）
        [[ -x "$EXE" ]] || EXE="$BUILD_DIR/$repo/$repo"
        [[ -x "$EXE" ]] || EXE="$BUILD_DIR/bin/$repo"
        [[ -x "$EXE" ]] || EXE="$(find "$BUILD_DIR" -maxdepth 3 -type f -name "$repo" -perm -u+x 2>/dev/null | head -1)"
        [[ -x "$EXE" ]] || EXE="$(find "$BUILD_DIR" -maxdepth 3 -type f -name "$TARGET" -perm -u+x 2>/dev/null | head -1)"
        if [[ -z "$EXE" || ! -x "$EXE" ]]; then
            # 最后兜底：第一个可执行文件，排除测试/中间产物
            EXE="$(find "$BUILD_DIR" -maxdepth 3 -type f -perm -u+x ! -name '*.so*' \
                    ! -path '*/CMakeFiles/*' ! -path '*/tests/*' ! -name '*-test*' \
                    2>/dev/null | head -1)"
            [[ -n "$EXE" ]] && echo "==> 自动选中可执行文件: $EXE（不对用 -e 指定）" >&2
        fi
    fi
    [[ -n "$EXE" && -x "$EXE" ]] || { echo "找不到可执行文件（用 -e 指定）" >&2; exit 2; }
    [[ -z "$APP" ]] && APP="$(basename "$ROOT_REPO")"
    EXE="$(readlink -f "$EXE")"
}

# 应用自己的 zh_CN .ts：用来把 CJK 标签反查成英文源串（文件名统一英文）
ts_args() {
    local f
    while IFS= read -r f; do printf '%s\0' --ts "$f"; done \
        < <(find "$ROOT_REPO" -maxdepth 4 -path '*/translations/*.ts' \( -name '*_zh_CN.ts' -o -name '*_zh_TW.ts' \
             -o -name '*_zh_HK.ts' -o -name '*_bo.ts' -o -name '*_ug.ts' \) 2>/dev/null)
}

# 按截图平均亮度判明暗（<120 判 dark），用于 <lang>/<color>/<scenario> 的颜色维度
classify_color() {
    python3 - "$1" <<'PYCOLOR'
import sys
from PIL import Image
try:
    im = Image.open(sys.argv[1]).convert("L").resize((64, 64))
    mean = sum(im.getdata()) / (64 * 64)
    print("dark" if mean < 120 else "light")
except Exception:
    print("unknown")
PYCOLOR
}

# ── --organize：把旧的平铺目录按规范迁进 .shots/ ──────────────────────
organize() {
    local src="$1"
    [[ -d "$src" ]] || { echo "目录不存在: $src" >&2; exit 2; }
    local root="${DIR_ROOT:-$ROOT_REPO/.shots}"
    local app="${APP:-$(basename "$src" | sed 's/-shots$//; s/^Pictures$//')}"
    [[ -z "$app" ]] && app="$(basename "$(dirname "$src")")"
    local lang="zh_CN" nn=0 f base scen dest
    declare -A seq seen
    DRY_TMP=""
    [[ "$DRY" -eq 1 ]] && DRY_TMP="$(mktemp /tmp/organize-XXXXXX.tsv)"
    # 文件名关键词 → 操作分类
    # 语言：优先看路径里的 en/it/zh_CN 目录，再看文件名后缀
    lang_of() {
        case "$1" in
            */en/*|*_en.png|*_en-*) echo en ;;
            */it/*|*_it.png) echo it ;;
            *) echo zh_CN ;;
        esac
    }
    scen_of() {
        case "$1" in
            # 联络表/对比图
            *contact-sheet*|*compare*|*对比*|*groups*|*lang-compare*) echo _sheets ;;
            # 对话框（含分组 -gNN）
            *settings*|*对话框*|*dialog*|*-g0[0-9]*|*one-msg*) echo dialog ;;
            # 标题栏菜单 / 右键菜单
            *menu*|*菜单*) echo menu ;;
            *右键*|*context*) echo context ;;
            # 表格行（中英文两种命名）
            *行选中*|*-row*|*-r[0-9][0-9].png|*rows-all*) echo row ;;
            # 悬停/气泡
            *悬停*|*气泡*|*hover*) echo hover ;;
            # 整页/尺寸
            *整页*|*尺寸*|*size*) echo size ;;
            # 整屏抓（装饰/阴影）
            *kwin*|*整屏*|*dxcb*|*decorated*) echo decorated ;;
            # 翻译
            *翻译*|*i18n*|*_qm*) echo i18n ;;
            *) echo tab ;;
        esac
    }
    while IFS= read -r f; do
        base="$(basename "$f")"
        lang="$(lang_of "$f")"
        # 纯语言截图（en.png / 03-zh_CN.png）归 tab，且用语言名做 ascii 尾巴
        case "$base" in
            en.png|*-en.png|*_en.png) base="en.png" ;;
            it.png|*-it.png|*_it.png) base="it.png" ;;
            zh_CN.png|*-zh_CN.png|*_zh_CN.png) base="zh_CN.png" ;;
        esac
        scen="$(scen_of "$base")"
        if [[ "$scen" == "_sheets" ]]; then
            dest="$root/$app/_sheets"
        else
            local col; col="$(classify_color "$f")"
            [[ "$col" == "unknown" ]] && col="auto"
            dest="$root/$app/$lang/$col/$scen"
        fi
        [[ "$DRY" -eq 1 ]] || mkdir -p "$dest"
        # 内容相同 → 跳过；同名不同内容 → 追加来源目录名区分（如 -styled-dark）
        local h; h="$(md5sum "$f" | cut -d' ' -f1)"
        [[ -n "${seen[$h]:-}" ]] && continue
        seen["$h"]="$dest"
        local name="${base#[0-9][0-9]-}"
        local stem="${name%.png}" ext="${name##*.}"
        if ls "$dest"/*-"$name" >/dev/null 2>&1; then
            name="${stem}-$(basename "$(dirname "$f")").${ext}"
        fi
        seq["$dest"]=$(( ${seq["$dest"]:-0} + 1 ))
        nn=$(printf '%02d' $(( ${seq["$dest"]} - 1 )))
        if [[ "$DRY" -eq 1 ]]; then
            printf '%s\t%s\n' "${f#$src/}" "${dest#$root/}/${nn}-${name}" >> "$DRY_TMP"
        else
            cp -n "$f" "$dest/${nn}-${name}" 2>/dev/null || true
        fi
    done < <(find "$src" -type f -name '*.png' | sort)
    if [[ "$DRY" -eq 1 ]]; then
        # 按显示宽度对齐（CJK 占两列），输出「源 → 目标」对照表
        python3 - "$DRY_TMP" <<'PYALIGN'
import sys, unicodedata
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
w = lambda s: sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in s)
pad = max((w(r[0]) for r in rows), default=0)
for src, dst in rows:
    print(f"{src}{' ' * (pad - w(src) + 2)}-> {dst}")
PYALIGN
        rm -f "$DRY_TMP"
        echo
        echo "==> dry-run：以上 $(find "$src" -type f -name '*.png' | wc -l) 个源文件，未落盘（去掉 --dry-run 执行）"
        for d in "${!seq[@]}"; do
            printf '   %-56s %s 张\n' "${d#$root/}" "${seq[$d]}"
        done | sort
    else
        echo "==> 已迁移到 $root/$app/"
        find "$root/$app" -type f -name '*.png' | sed "s|$root/||" | sort | head -40
        echo "... 共 $(find "$root/$app" -type f -name '*.png' | wc -l) 张"
    fi
    exit 0
}

[[ -n "$ORGANIZE" ]] && organize "$ORGANIZE"

# 项目把 ENABLE_SHOT_HOOK 默认设成 OFF 时，本地调试要显式打开，否则钩子被编掉
enable_hook_option() {
    grep -rqs "option(ENABLE_SHOT_HOOK" "$ROOT_REPO" --include=CMakeLists.txt 2>/dev/null || return 0
    local cur; cur="$(sed -n 's/^ENABLE_SHOT_HOOK:BOOL=//p' "$BUILD_DIR/CMakeCache.txt" 2>/dev/null)"
    [[ "$cur" == "ON" ]] && return 0
    echo "==> 打开 ENABLE_SHOT_HOOK=ON（项目默认 OFF，仅本地调试）" >&2
    cmake -S "$ROOT_REPO" -B "$BUILD_DIR" -DENABLE_SHOT_HOOK=ON >/dev/null
}

detect_build
if [[ "$NO_BUILD" -eq 0 ]]; then
    enable_hook_option
    echo "==> 构建 $TARGET"
    cmake --build "$BUILD_DIR" --target "$TARGET" -j"$(nproc)"
fi

# ── 操作分类（scenario）：按优先级推导，一个场景一个目录 ────────────────
scenario() {
    if   [[ -n "$DIALOG" ]]; then echo dialog
    elif [[ -n "$POPUP" ]]; then echo menu
    elif [[ -n "$CONTEXT" ]]; then echo context
    elif [[ -n "$TOOLTIP$HOVER" ]]; then echo hover
    elif [[ -n "$QM_FILE" ]]; then echo i18n      # 临时 qm 覆盖；-L 只是语言维度，不换场景
    elif [[ "$GRAB_SCREEN" -eq 1 ]]; then echo fullpage
    elif [[ -n "$ROW" || "$ROWS_ALL" -eq 1 ]]; then echo row
    elif [[ "$EXPAND" -eq 1 || -n "$SIZE" ]]; then echo fullpage   # 整页/完整内容（expand 自动加高）
    elif [[ -n "$SCROLL" ]]; then echo scroll
    else echo tab; fi
}

# ascii slug：能机械推导的部分（tab 序号/行号/菜单子项/对话框分组）
# 可机械推导的 ascii slug（可能为空 → 说明是"列表批量"而不是指定目标）
slug_raw() {
    local s=""
    if [[ -n "$DIALOG" ]]; then
        if [[ "$CAT" =~ ^[0-9]+$ ]]; then printf 'g%02d' "$CAT"; else echo "dialog"; fi
        return
    fi
    if [[ -n "$POPUP" ]]; then echo "menu${POPUP:+-$POPUP}"; return; fi
    [[ "$CAT" =~ ^[0-9]+$ ]] && s+="c$(printf '%02d' "$CAT")"
    [[ "$ROW" =~ ^[0-9]+$ ]] && s+="${s:+-}r$(printf '%02d' "$ROW")"
    [[ "$ROWS_ALL" -eq 1 ]] && s+="${s:+-}rows"
    [[ -n "$MENU" ]] && s+="${s:+-}$MENU"
    [[ -n "$SIZE" && "$SIZE" != "auto" ]] && s+="${s:+-}$SIZE"
    [[ -n "$SCROLL" ]] && s+="${s:+-}$SCROLL"
    [[ -n "$TOOLTIP" ]] && s+="${s:+-}tooltip"
    [[ -z "$TOOLTIP" && -n "$HOVER" ]] && s+="${s:+-}hover"
    [[ -n "$CONTEXT" ]] && s+="${s:+-}context"
    echo "$s"
}


SCEN="$(scenario)"
ROOT="${DIR_ROOT:-$ROOT_REPO/.shots}"
LANGS_RAW="${LANG_OVERRIDE:-zh_CN}"
IFS=',' read -ra LANGS <<< "$LANGS_RAW"

RUNNER=()
if [[ "$WM" -eq 1 || ( "$PLATFORM" != offscreen && "$PLATFORM" != minimal ) ]]; then
    command -v xvfb-run >/dev/null || { echo "需要 xvfb-run（apt install xvfb）" >&2; exit 2; }
    RUNNER=(xvfb-run -a --server-args="-screen 0 1600x1200x24")
fi

LIMIT=120
if [[ -n "$CAT" || -n "$ROW" || "$ROWS_ALL" -eq 1 || "$CONTEXT" == "auto" ]]; then
    LIMIT=600
fi
[[ "$WM" -eq 1 ]] && LIMIT=$((LIMIT + 20))

# 单次运行：run_once <lang> <outdir>
run_once() {
    local lang="$1" outdir="$2"
    local en=(QT_QPA_PLATFORM="$PLATFORM")
    [[ "$THEME" -eq 1 ]] && en+=("QT_QPA_PLATFORMTHEME=deepin")
    en+=("DM_SHOT_LANG=$lang")
    # 英文是源语言、没有对应 .qm，用 LANGUAGE 让 loadTranslator() 什么都不加载
    case "$lang" in
        en|en_*) en+=("LANGUAGE=en_US") ;;
    esac
    [[ -n "$QM_DIR" ]] && en+=("DM_SHOT_QM_DIR=$(readlink -f "$QM_DIR")")
    [[ -n "$QM_FILE" ]] && en+=("DM_SHOT_QM=$(readlink -f "$QM_FILE")")
    [[ -n "$CAT" ]] && en+=("DM_SHOT_CAT=$CAT")
    [[ -n "$MENU" ]] && en+=("DM_SHOT_MENU=$MENU")
    [[ -n "$ROW" ]] && en+=("DM_SHOT_ROW=$ROW")
    [[ "$ROWS_ALL" -eq 1 ]] && en+=("DM_SHOT_ROWS=all")
    [[ "$EXPAND" -eq 1 ]] && en+=("DM_SHOT_EXPAND=1")
    [[ -n "$SCROLL" ]] && en+=("DM_SHOT_SCROLL=$SCROLL")
    [[ -n "$HOVER" ]] && en+=("DM_SHOT_HOVER=$HOVER")
    [[ -n "$TOOLTIP" ]] && en+=("DM_SHOT_TOOLTIP=$TOOLTIP")
    [[ -n "$CONTEXT" ]] && en+=("DM_SHOT_CONTEXT=$CONTEXT")
    [[ -n "$POPUP" ]] && en+=("DM_SHOT_POPUP=$POPUP")
    [[ -n "$DIALOG" ]] && en+=("DM_SHOT_DIALOG=$DIALOG")
    [[ -n "$SIZE" ]] && en+=("DM_SHOT_SIZE=$SIZE")
    [[ -n "$MARGIN" ]] && en+=("DM_SHOT_MARGIN=$MARGIN")
    [[ "$GRAB_SCREEN" -eq 1 ]] && en+=("DM_SHOT_GRAB=screen")
    [[ "$KEEP" -eq 1 ]] && en+=("DM_SHOT_KEEP=1")
    # -K light|dark 时让应用真的切调色板（否则 color 目录名和实际渲染不一致）
    [[ "$COLOR" == "light" || "$COLOR" == "dark" ]] && en+=("DM_SHOT_THEME=$COLOR")
    en+=("${EXTRA_ENV[@]}")

    local cmd=()
    if [[ -n "$OUT" ]]; then
        # 应急直出；多语言时每个语言都带后缀（含第一个），避免覆盖且好辨认
        local out="$OUT"
        if [[ "${#LANGS[@]}" -gt 1 ]]; then
            out="${OUT%.png}-$lang.png"
        fi
        en+=("DM_SHOT=$out")
        cmd=(env "${en[@]}" "$EXE")
    else
        local raw; raw="$(slug_raw)"
        # NN 由选择器推导（序号型用序号，其余 00），重复运行保持同名 → 覆盖语义
        local base="00"
        if [[ "$CAT" =~ ^[0-9]+$ ]]; then base="$(printf '%02d' "$CAT")"
        elif [[ "$ROW" =~ ^[0-9]+$ ]]; then base="$(printf '%02d' "$ROW")"; fi
        # 列表类（逐行 / 无选择器）走批量，其余单张
        local is_batch=0
        [[ "$ROWS_ALL" -eq 1 ]] && is_batch=1
        [[ "$CONTEXT" == "auto" ]] && is_batch=1   # auto 右键扫描自己写多张，必须走 DM_SHOT_DIR
        # 没有任何"选中某个具体目标"的选择器 → 批量（逐个分类各一张）；SIZE/EXPAND 是渲染方式，不算目标
        [[ -z "$LABEL$CAT$ROW$DIALOG$POPUP$CONTEXT$HOVER$TOOLTIP$SCROLL" ]] && is_batch=1
        if [[ "$is_batch" -eq 0 ]]; then
            # 单张：<NN>-<英文label>[-<key>].png（CJK 标签由 .ts 反查成英文）
            local mapfile_args=()
            while IFS= read -r -d '' a; do mapfile_args+=("$a"); done < <(ts_args)
            local name
            name="$(python3 "$NORMALIZER" slug --number "$base" --label "$LABEL" \
                    --key "$raw" "${mapfile_args[@]}")"
            en+=("DM_SHOT=$outdir/$name.png")
        else
            # 批量：让钩子按列表逐张写 NN-<显示名>.png
            en+=("DM_SHOT_DIR=$outdir")
        fi
        cmd=(env "${en[@]}" "$EXE")
    fi

    if [[ "$WM" -eq 1 ]]; then
        command -v kwin_x11 >/dev/null || { echo "需要 kwin_x11（dde-kwin）" >&2; exit 2; }
        local script; script="$(mktemp /tmp/shot-wm-XXXXXX.sh)"
        CLEANUP_WM="$script"
        {
            echo '#!/bin/bash'
            echo 'kwin_x11 --replace >/tmp/shot-kwin.log 2>&1 &'
            echo 'sleep 2'
            printf 'exec env'
            for e in "${en[@]}"; do printf ' %q' "$e"; done
            printf ' %q\n' "$EXE"
        } > "$script"
        chmod +x "$script"
        CLEANUP_WM="$script"
    fi
    echo "==> [$lang/$SCEN] ${en[*]}"
    timeout "$LIMIT" "${RUNNER[@]}" "${cmd[@]}" >/dev/null 2>&1 || true
    if [[ -n "${CLEANUP_WM:-}" ]]; then
        rm -f "$CLEANUP_WM"
        CLEANUP_WM=""
    fi
}

# fullpage：按内容自动算高度，展开的内容才不会被窗口下沿裁掉
if [[ "$EXPAND" -eq 1 && -z "$SIZE" ]]; then
    SIZE="auto"
    echo "==> expand：窗口高度按内容自动算（-s 可覆盖）" >&2
fi

# ── 跑 + 写 manifest ─────────────────────────────────────────────────
APP_ROOT="$ROOT/$APP"
MANIFEST="$APP_ROOT/manifest.json"
GIT_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
GIT_BR="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"


# 单张落盘：同名覆盖；内容不同则把旧图改名 -v2/-v3 保留
install_png() {
    local src="$1" dest="$2"
    if [[ ! -f "$dest" ]]; then
        mv -f "$src" "$dest"
    elif cmp -s "$src" "$dest"; then
        rm -f "$src"
    else
        local stem="${dest%.png}" k=2
        while [[ -f "${stem}-v${k}.png" ]]; do k=$((k + 1)); done
        mv -f "$dest" "${stem}-v${k}.png"
        mv -f "$src" "$dest"
    fi
}

for lang in "${LANGS[@]}"; do
    outdir="$APP_ROOT/$lang/$SCEN"
    mkdir -p "$outdir"
    run_once "$lang" "$outdir"

    # manifest：每次运行追加一条，记录参数与产出文件（便于复现）
    files_json="$( (cd "$outdir" && ls -1 *.png 2>/dev/null || true) | awk '{printf "%s\"%s\"", (NR>1?",":""), $0}' )"
    entry=$(printf '{"lang":"%s","color":"%s","scenario":"%s","platform":"%s","theme":"%s","size":"%s","flags":"%s","git":"%s","branch":"%s","dir":"%s","files":[%s]}' \
        "$lang" "$COLOR" "$SCEN" "$PLATFORM" "$([[ $THEME -eq 1 ]] && echo deepin || echo none)" "${SIZE:-auto}" \
        "cat=$CAT menu=$MENU row=$ROW rows_all=$ROWS_ALL expand=$EXPAND scroll=$SCROLL popup=$POPUP dialog=$DIALOG context=$CONTEXT hover=$HOVER" \
        "$GIT_SHA" "$GIT_BR" "${outdir#$ROOT/}" "$files_json")
    if [[ -f "$MANIFEST" ]]; then
        python3 - "$MANIFEST" "$entry" <<'PY'
import json,sys
p,entry=sys.argv[1],json.loads(sys.argv[2])
d=json.load(open(p)) if open(p).read().strip() else {"runs":[]}
d.setdefault("runs",[]).append(entry)
json.dump(d,open(p,"w"),ensure_ascii=False,indent=2)
PY
    else
        printf '{"app":"%s","runs":[%s]}\n' "$APP" "$entry" > "$MANIFEST"
    fi

    # 颜色维度：逐张按亮度归类后移动到 <lang>/<color>/<scenario>/
    for f in "$outdir"/*.png; do
        [[ -f "$f" ]] || continue
        col="$COLOR"
        [[ "$col" == "auto" ]] && col="$(classify_color "$f")"
        target="$APP_ROOT/$lang/$col/$SCEN"
        mkdir -p "$target"
        install_png "$f" "$target/$(basename "$f")"
    done
    [[ -d "$outdir" ]] && rmdir "$outdir" 2>/dev/null || true
    # 统一英文命名（幂等）：批量模式下钩子写的是 CJK 名，这里一起转
    mapfile_ts=(); while IFS= read -r -d '' a; do mapfile_ts+=("$a"); done < <(ts_args)
    python3 "$NORMALIZER" dir "$APP_ROOT/$lang" "${mapfile_ts[@]}" >/dev/null 2>&1 || true
    echo "OK: ${APP_ROOT#$ROOT_REPO/}/$lang/*/$SCEN"
done
if [[ "$APP_ROOT" == "$ROOT_REPO"/* ]]; then
    echo "==> 输出根: ${APP_ROOT#$ROOT_REPO/}"
fi
