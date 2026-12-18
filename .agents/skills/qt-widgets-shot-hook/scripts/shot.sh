#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# DDE/DTK Qt Widgets 应用静态截图钩子的一键运行脚本（配套 qt-widgets-shot-hook 技能）
#
# 用法：
#   shot.sh -o /tmp/a.png                 # 单张截图
#   shot.sh -o /tmp/a.png -c 3 -s 1200x900 # 指定左侧分类序号 + 窗口尺寸
#   shot.sh -d /tmp/shots                 # 批量：每个左侧分类各一张
#   shot.sh -d /tmp/shots -m driver       # 批量，先切到"驱动管理"菜单
#   shot.sh -o /tmp/a.png -p dxcb         # 走 xvfb + dxcb（带标题栏窗口按钮）
#   shot.sh -o /tmp/a.png -E -S bottom    # 展开所有"更多" + 滚到底
#   shot.sh -d /tmp/shots -R              # 每个分类 × 表格每行各一张（内存2条/CPU16核…）
#   shot.sh -o /tmp/a.png -B 80,97        # 注入悬停 + 气泡提示（左列表第 2 项）
#   shot.sh -o /tmp/a.png -C 80,97 -W -G  # 右键菜单 + xvfb 带 WM + 整屏抓（含阴影圆角）
#
# 可选：
#   -t <target>   构建目标名（默认自动探测 CMakeCache 里的 add_executable 名）
#   -b <dir>      构建目录（默认 ./build，找不到再试 ./obj-*）
#   -e <exe>      直接指定可执行文件（给了就不构建）
#   -p <platform> 平台插件：offscreen（默认）/ xcb / dxcb（后两个自动套 xvfb-run）
#   -T            不加载 deepin 平台主题插件（默认加载，否则样式退化：浅色/无图标）
#   -E            展开所有"更多"按钮
#   -S <px|bottom> 滚动右侧滚动区
#   -R            表格逐行各抓一张（DM_SHOT_ROWS=all）
#   -r <n|last>   选中表格第 n 行（DM_SHOT_ROW）
#   -H <x,y>      注入悬停；-B <x,y> 悬停 + 气泡提示
#   -C <x,y>      在坐标处模拟右键，抓应用的右键菜单
#   -G            整屏抓（DM_SHOT_GRAB=screen），配合 -W 才有窗口装饰/阴影
#   -M <px>       整屏抓向外扩的像素（阴影余量，默认 0，建议 24）
#   -W            在 xvfb 里先起 kwin_x11 再跑（真机级窗口装饰）
#   -n            不构建，直接跑现有二进制
#   -k            抓完不退出（人工看窗口，配 -o/-d 都行）
#   -- <额外 env> 透传（如 -- DM_SHOT_SETTLE_MS=1500）
set -euo pipefail

OUT=""
DIR=""
CAT=""
MENU=""
SIZE=""
TARGET=""
BUILD_DIR=""
EXE=""
NO_BUILD=0
KEEP=""
PLATFORM="offscreen"
THEME=1
EXPAND=0
SCROLL=""
ROWS_ALL=0
ROW=""
HOVER=""
TOOLTIP=""
CONTEXT=""
GRAB_SCREEN=0
MARGIN=""
WM=0
EXTRA_ENV=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) OUT="$2"; shift 2 ;;
        -d) DIR="$2"; shift 2 ;;
        -c) CAT="$2"; shift 2 ;;
        -m) MENU="$2"; shift 2 ;;
        -s) SIZE="$2"; shift 2 ;;
        -t) TARGET="$2"; shift 2 ;;
        -b) BUILD_DIR="$2"; shift 2 ;;
        -e) EXE="$2"; shift 2 ;;
        -p) PLATFORM="$2"; shift 2 ;;
        -T) THEME=0; shift ;;
        -E) EXPAND=1; shift ;;
        -S) SCROLL="$2"; shift 2 ;;
        -R) ROWS_ALL=1; shift ;;
        -r) ROW="$2"; shift 2 ;;
        -H) HOVER="$2"; shift 2 ;;
        -B) TOOLTIP="$2"; shift 2 ;;
        -C) CONTEXT="$2"; shift 2 ;;
        -G) GRAB_SCREEN=1; shift ;;
        -M) MARGIN="$2"; shift 2 ;;
        -W) WM=1; shift ;;
        -n) NO_BUILD=1; shift ;;
        -k) KEEP=1; shift ;;
        --) shift; EXTRA_ENV=("$@"); break ;;
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

[[ -n "$OUT" || -n "$DIR" ]] || { echo "需要 -o <png> 或 -d <目录>" >&2; exit 2; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT"

# ── 构建目录/目标/可执行 ──────────────────────────────────────────────
if [[ -z "$BUILD_DIR" ]]; then
    for d in build obj-*-linux-gnu out; do
        [[ -f "$d/CMakeCache.txt" ]] && { BUILD_DIR="$d"; break; }
    done
fi
[[ -n "$BUILD_DIR" ]] || { echo "找不到构建目录，用 -b 指定" >&2; exit 2; }

if [[ -z "$TARGET" && -f "$BUILD_DIR/CMakeCache.txt" ]]; then
    # 取主程序目标：CMakeCache 里 CMAKE_PROJECT_NAME，退化到仓库目录名
    TARGET="$(sed -n 's/^CMAKE_PROJECT_NAME:STATIC=//p' "$BUILD_DIR/CMakeCache.txt" | head -1)"
    [[ -z "$TARGET" ]] && TARGET="$(basename "$ROOT")"
fi

if [[ -z "$EXE" ]]; then
    EXE="$BUILD_DIR/$TARGET/$TARGET"
    [[ -x "$EXE" ]] || EXE="$(find "$BUILD_DIR" -maxdepth 3 -type f -name "$TARGET" -perm -u+x | head -1)"
fi
[[ -n "$EXE" && -x "$EXE" ]] || { echo "找不到可执行文件（用 -e 指定）" >&2; exit 2; }

if [[ "$NO_BUILD" -eq 0 ]]; then
    echo "==> 构建 $TARGET"
    cmake --build "$BUILD_DIR" --target "$TARGET" -j"$(nproc)"
fi

# ── 组装环境变量 ──────────────────────────────────────────────────────
ENVS=(QT_QPA_PLATFORM="$PLATFORM")
# 关键：不加载 deepin 平台主题插件时 DTK 调色板会退化（浅色、无图标、无斑马纹）
[[ "$THEME" -eq 1 ]] && ENVS+=("QT_QPA_PLATFORMTHEME=deepin")
[[ "$EXPAND" -eq 1 ]] && ENVS+=("DM_SHOT_EXPAND=1")
[[ -n "$SCROLL" ]] && ENVS+=("DM_SHOT_SCROLL=$SCROLL")
[[ "$ROWS_ALL" -eq 1 ]] && ENVS+=("DM_SHOT_ROWS=all")
[[ -n "$ROW" ]] && ENVS+=("DM_SHOT_ROW=$ROW")
[[ -n "$HOVER" ]] && ENVS+=("DM_SHOT_HOVER=$HOVER")
[[ -n "$TOOLTIP" ]] && ENVS+=("DM_SHOT_TOOLTIP=$TOOLTIP")
[[ -n "$CONTEXT" ]] && ENVS+=("DM_SHOT_CONTEXT=$CONTEXT")
[[ "$GRAB_SCREEN" -eq 1 ]] && ENVS+=("DM_SHOT_GRAB=screen")
[[ -n "$MARGIN" ]] && ENVS+=("DM_SHOT_MARGIN=$MARGIN")
[[ -n "$OUT" ]] && ENVS+=("DM_SHOT=$OUT")
[[ -n "$DIR" ]] && ENVS+=("DM_SHOT_DIR=$DIR")
[[ -n "$CAT" ]] && ENVS+=("DM_SHOT_CAT=$CAT")
[[ -n "$MENU" ]] && ENVS+=("DM_SHOT_MENU=$MENU")
[[ -n "$SIZE" ]] && ENVS+=("DM_SHOT_SIZE=$SIZE")
[[ -n "$KEEP" ]] && ENVS+=("DM_SHOT_KEEP=1")
ENVS+=("${EXTRA_ENV[@]}")

# dxcb/xcb 需要真实 X server：离屏起不来（dxcb 是 xcb 派生插件，无 DISPLAY 会崩）
RUNNER=()
if [[ "$WM" -eq 1 || "$PLATFORM" != offscreen && "$PLATFORM" != minimal ]]; then
    command -v xvfb-run >/dev/null || { echo "需要 xvfb-run（apt install xvfb）" >&2; exit 2; }
    RUNNER=(xvfb-run -a --server-args="-screen 0 1600x1200x24")
fi

EXE="$(readlink -f "$EXE")"
RUN_CMD=(env "${ENVS[@]}" "$EXE")
if [[ "$WM" -eq 1 ]]; then
    command -v kwin_x11 >/dev/null || { echo "需要 kwin_x11（dde-kwin）" >&2; exit 2; }
    WM_SCRIPT="$(mktemp /tmp/shot-wm-XXXXXX.sh)"
    {
        echo '#!/bin/bash'
        echo 'kwin_x11 --replace >/tmp/shot-kwin.log 2>&1 &'
        echo 'sleep 2'
        printf 'exec env'
        for e in "${ENVS[@]}"; do printf ' %q' "$e"; done
        printf ' %q\n' "$EXE"
    } > "$WM_SCRIPT"
    chmod +x "$WM_SCRIPT"
    RUN_CMD=("$WM_SCRIPT")
fi

echo "==> 跑钩子: ${ENVS[*]}"
# 超时兜底：ready 30s + settle + 每张抓图，批量按 30s 基准 + 5s/张
LIMIT=120
[[ -n "$DIR" ]] && LIMIT=300
[[ "$WM" -eq 1 ]] && LIMIT=$((LIMIT + 20))
timeout "$LIMIT" "${RUNNER[@]}" "${RUN_CMD[@]}" >/dev/null 2>&1 || true

# ── 结果 ──────────────────────────────────────────────────────────────
if [[ -n "$OUT" ]]; then
    [[ -f "$OUT" ]] && echo "OK: $OUT ($(stat -c%s "$OUT") bytes)" || { echo "FAILED: 没有生成 $OUT" >&2; exit 1; }
fi
if [[ -n "$DIR" ]]; then
    n=$(find "$DIR" -name '*.png' 2>/dev/null | wc -l)
    echo "OK: $DIR 下 $n 张"
    [[ "$n" -gt 0 ]] || { echo "FAILED: 没有生成任何 PNG" >&2; exit 1; }
fi

# 日志在 journald（DDE 应用 qWarning 不进 stderr），顺手打最近几行
if command -v journalctl >/dev/null; then
    journalctl --user --since "-3min" -o cat 2>/dev/null | grep '\[shot\]' | tail -5 || true
fi
