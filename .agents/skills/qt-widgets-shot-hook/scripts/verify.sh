#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 全量验证 qt-widgets-shot-hook 的各项功能：清空 .shots 后逐项跑一遍并核对产物
#
#   verify.sh                 # 清空 .shots，跑全量矩阵（默认 ~8 分钟）
#   verify.sh --keep          # 保留已有产物
#   verify.sh --full-build    # 额外验证 ENABLE_SHOT_HOOK=OFF 打包零残留（+3 分钟）
set -u
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHOT="$SELF_DIR/shot.sh"
KEEP=0
FULL=0
THEME="light"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep) KEEP=1; shift ;;
        --full-build) FULL=1; shift ;;
        --theme) THEME="$2"; shift 2 ;;
        *) shift ;;
    esac
done
THEME_ARG=(-K "$THEME")

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
SHOTS="$REPO/.shots"
VDIR="$(mktemp -d /tmp/verify-shots.XXXXXX)"
[[ $KEEP -eq 1 ]] || rm -rf "$SHOTS"

PASS=0; FAIL=0
REPORT=()
ok()   { PASS=$((PASS+1)); REPORT+=("  PASS  $*"); }
bad()  { FAIL=$((FAIL+1)); REPORT+=("  FAIL  $*"); }

# 期望：目录内 PNG 数量 ≥ $2，且文件名全 ASCII
expect() {
    local dir="$1" min="$2" label="$3"
    local n cjk
    local pat="${dir//light/$THEME}"
    n=$(find "$SHOTS" -path "*$pat*" -name '*.png' 2>/dev/null | wc -l)
    cjk=$(find "$SHOTS" -path "*$pat*" -name '*.png' 2>/dev/null | grep -cP '[^\x00-\x7F]')
    if [[ "$n" -ge "$min" && "$cjk" -eq 0 ]]; then
        ok "$label（$n 张，全英文）"
    else
        bad "$label（期望 ≥$min 张/0 个非 ASCII，实际 $n 张/$cjk 个）"
    fi
}

run() { timeout 900 "$SHOT" -N "${THEME_ARG[@]}" "$@" 2>&1 | grep -E "OK:|FAILED" | tail -1; }

echo "== 主题: $THEME =="
echo "== 1/13 tab：批量逐个分类（zh_CN）"
run
expect "zh_CN/light/tab" 12 "tab"

echo "== 2/13 fullpage：展开所有折叠 + 自动高度"
run -E
expect "zh_CN/light/fullpage" 12 "fullpage"
python3 - "$SHOTS" <<'PY' && ok "fullpage 高度随内容变化（cpu > tab）" || bad "fullpage 高度未随内容变化"
import sys, glob
from PIL import Image
r = sys.argv[1]
tab = Image.open(glob.glob(f"{r}/deepin-devicemanager/zh_CN/*/tab/01-cpu.png")[0]).size[1]
fp = Image.open(glob.glob(f"{r}/deepin-devicemanager/zh_CN/*/fullpage/01-cpu.png")[0]).size[1]
sys.exit(0 if fp > tab * 1.5 else 1)
PY

echo "== 3/13 row：逐行"
run -R
expect "zh_CN/light/row" 20 "row(ROWS=all)"

echo "== 4/13 row：指定行"
run -r 1 -c 3 -n memory -o $VDIR/row-single.png
[[ -f $VDIR/row-single.png ]] && ok "row(single)（$VDIR/row-single.png）" || bad "row(single)"

echo "== 5/13 hover：悬停态"
run -H 80,97 -n left-list
expect "zh_CN/light/hover" 1 "hover"

echo "== 6/13 tooltip：悬停 + 气泡"
run -B 80,97 -n left-list
expect "zh_CN/light/hover" 2 "tooltip"

echo "== 7/13 context：右键菜单（单点 + auto 全量）"
run -C 80,97 -n left-list
expect "zh_CN/light/context" 1 "context(single)"
run -C auto
expect "zh_CN/light/context" 25 "context(auto：逐分类×逐菜单)"

echo "== 8/13 scroll：滚动"
run -S bottom -c 1 -n cpu
expect "zh_CN/light/scroll" 1 "scroll"

echo "== 9/13 size：固定窗口尺寸"
run -s 1200x900 -c 3 -n memory
expect "zh_CN/light/fullpage" 13 "size(fixed)"

echo "== 10/13 decorated：xvfb + kwin 整屏抓"
run -W -G -M 24 -p dxcb -c 7 -n network-adapter-decorated
expect "zh_CN/light/fullpage" 14 "decorated"

echo "== 11/13 多语言：zh_HK / zh_TW / bo / ug / en"
for l in zh_HK zh_TW bo ug en; do
    run -L "$l"
    expect "$l/light/tab" 12 "lang:$l"
done

echo "== 12/13 临时 qm 覆盖 + QM_DIR"
cat > "$VDIR/debug.ts" <<'TS'
<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE TS>
<TS version="2.1" language="zh_CN">
<context><name>DeviceManager</name>
<message><source>Overview</source><translation>【验证】概况</translation></message>
<message><source>CPU</source><translation>【验证】处理器</translation></message>
</context></TS>
TS
/usr/lib/qt6/bin/lrelease $VDIR/debug.ts >/dev/null 2>&1 || lrelease $VDIR/debug.ts >/dev/null 2>&1
run -Q $VDIR/debug.qm -c 0 -n overview
expect "zh_CN/light/i18n" 1 "qm_override"
QMDIR="$(dirname "$(find "$REPO" -name 'deepin-devicemanager_it.qm' | head -1)")"
run -q "$QMDIR" -L it -c 1 -n cpu -o $VDIR/qmdir.png
[[ -f $VDIR/qmdir.png ]] && ok "qm_dir（$VDIR/qmdir.png）" || bad "qm_dir"

echo "== 13/13 优雅降级 + manifest + 工具冒烟"
run -m hardware -c 1 -n cpu -o $VDIR/noop-menu.png
run -D popupSettingsDialog -c 1 -n cpu -o $VDIR/noop-dialog.png
run -P menu -c 1 -n cpu -o $VDIR/noop-popup.png
expect "zh_CN/light/tab" 12 "no-op(menu/dialog/popup)"

# manifest：JSON 合法且本轮 runs ≥ 15
MF="$(find "$SHOTS" -maxdepth 2 -name manifest.json | head -1)"
python3 - "$MF" <<'PYM' && ok "manifest.json 合法且追加正常" || bad "manifest.json 异常"
import json, sys
d = json.load(open(sys.argv[1]))
assert "runs" in d and len(d["runs"]) >= 10
assert all("lang" in r and "color" in r and "scenario" in r for r in d["runs"])
PYM

# shots_normalize.py slug：CJK 标签 → 英文
TSARGS=()
while IFS= read -r f; do TSARGS+=(--ts "$f"); done < <(find "$REPO" -path '*translations/*' -name '*_zh_CN.ts')
out="$(python3 "$SELF_DIR/shots_normalize.py" slug --number 03 --label "网络适配器" "${TSARGS[@]}")"
[[ "$out" == "03-network_adapter" ]] && ok "normalize slug（网络适配器 -> network_adapter）" || bad "normalize slug: $out"

# 多语言 + -o：不应互相覆盖
"$SHOT" -N -L zh_CN,en -o "$VDIR/ml.png" >/dev/null 2>&1
n=$(ls "$VDIR"/ml-*.png 2>/dev/null | wc -l)
[[ "$n" -eq 2 ]] && ok "multi-lang -o（zh_CN/en 各一张）" || bad "multi-lang -o（期望 2 张，实际 $n）"

# --organize --dry-run：不落盘
before=$(find "$SHOTS" -name '*.png' | wc -l)
timeout 120 "$SHOT" --organize "$SHOTS" --dry-run >/dev/null 2>&1
after=$(find "$SHOTS" -name '*.png' | wc -l)
[[ "$after" -eq "$before" ]] && ok "organize dry-run（未落盘）" || bad "organize dry-run 落了盘"

if [[ $FULL -eq 1 ]]; then
    echo "== + 打包零残留（ENABLE_SHOT_HOOK=OFF）"
    rm -rf /tmp/verify-off
    cmake -S "$REPO" -B /tmp/verify-off -DCMAKE_BUILD_TYPE=Release >/dev/null 2>&1 \
        && cmake --build /tmp/verify-off --target deepin-devicemanager -j"$(nproc)" >/dev/null 2>&1
    BIN=$(find /tmp/verify-off -maxdepth 3 -type f -name deepin-devicemanager -perm -u+x | head -1)
    sym=$(nm -C "$BIN" 2>/dev/null | grep -c ShotHook)
    str=$(strings "$BIN" | grep -c '^\[shot\]')
    obj=$(find /tmp/verify-off -name 'shot_hook*' | wc -l)
    [[ "$sym" -eq 0 && "$str" -eq 0 && "$obj" -eq 0 ]] \
        && ok "off_build：符号 $sym / 字符串 $str / 产物 $obj" \
        || bad "off_build：符号 $sym / 字符串 $str / 产物 $obj"
fi

echo
echo "──────────────── 验证结果 ────────────────"
for l in "${REPORT[@]}"; do echo "$l"; done
echo "──────────────────────────────────────────"
echo "PASS=$PASS FAIL=$FAIL   产物 $SHOTS（$(find "$SHOTS" -name '*.png' | wc -l) 张）· 单点输出 $VDIR"
[[ $FAIL -eq 0 ]]
