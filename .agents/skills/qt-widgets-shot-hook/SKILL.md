---
name: qt-widgets-shot-hook
description:
  给 DDE/DTK Qt Widgets 应用加环境变量门控的静态截图钩子：启动 → 切到指定菜单/分类/表格行 →
  grab() 存 PNG → 退出，支持批量与逐行。交付为 1 个 commit / patch（5 文件，约 +835 行）。
  触发词："加截图钩子"、"静态截图"、"offscreen 截图"、"切换菜单截图"、"自动抓图验证 UI"、
  "截图 patch"、"menu screenshot hook"。
  不适用于：QML 应用（grab QQuickWindow 是另一套）、真机手点截图、动画中间帧。
---

# Qt Widgets 静态截图钩子

env 门控、走应用自己的点击链路、`QWidget::grab()` 不依赖 X/Wayland。
模板 `assets/shot_hook.{h,cpp}`，一键脚本 `scripts/shot.sh`。
成品示例 patch：`assets/0001-shot-hook.patch`（devicemanager 增量，基础钩子已在上游 master）。
其他应用按「落地 5 步」自行适配：模板 `assets/shot_hook.{h,cpp}` 是**最新完整版**（含 THEME / SIZE=auto / CONTEXT=auto），
换掉 5 个应用相关点位即可，**不要**从旧分支拷历史版本。

## 0. 能不能做（30 秒）

```bash
QT_QPA_PLATFORM=offscreen timeout 30 ./<build>/<exe>; echo $?   # 124 = 跑满，可行
```

| 现象 | 处理 |
|---|---|
| 124（跑满超时） | 可行，DTK 在 offscreen 下能渲染 |
| 0（秒退） | 查 polkit / 单实例信号量 / DBus 名被占 |
| 崩在某个控件 | 换 `-p xcb`（xvfb）再试 |

### polkit 拦路

```bash
pkcheck --action-id <app.action.id> --process $$; echo $?   # 0=免密，2=要密码
```

polkit 规则不能按可执行文件路径匹配，只能按「动作 + 用户」，所以安装版和编译版一起生效：

```bash
cat > /tmp/49-<app>-debug.rules <<'EOF'
polkit.addRule(function(action, subject) {
    if (action.id == "<app.action.id>" && subject.user == "<id -un>") return polkit.Result.YES;
});
EOF
pkexec install -m 0644 /tmp/49-<app>-debug.rules /etc/polkit-1/rules.d/
pkcheck --action-id <app.action.id> --process $$; echo $?          # 0
# 撤销：pkexec rm /etc/polkit-1/rules.d/49-<app>-debug.rules
```

- 目录 0700 root，装完 `ls` 报「权限不够」正常，用 `pkcheck` 判读；polkitd 立即重载。
- 用户名用 `id -un`（UOS 上可能带 `@`）。
- 实测按 `subject.user` 写的规则对应用的 `SystemBusNameSubject` 也生效（polkit 会把 system bus name 解析回 uid）；若仍被拦，用 `-DCMAKE_BUILD_TYPE=Debug`（上游 `DISABLE_POLKIT`）。
- 该规则装着时对应动作对该用户免密，属本机调试面，用完删（命令见上）。

## 1. 开关

| 变量 | 作用 |
|---|---|
| `DM_SHOT=<png>` / `DM_SHOT_DIR=<dir>` | 单张 / 批量（逐个左侧分类，`00-概况.png` …） |
| `DM_SHOT_MENU=hardware\|driver` | 标题栏菜单 |
| `DM_SHOT_CAT=<序号\|显示名>` | 左侧分类，序号自动跳过分隔行（优先用序号） |
| `DM_SHOT_ROW=<序号\|last>` | 选中表格某一行 |
| `DM_SHOT_ROWS=all` | 表格逐行各抓一张（`-rNN`），可与 `DM_SHOT_DIR` 组合 |
| `DM_SHOT_EXPAND=1` | 点开所有「更多」 |
| `DM_SHOT_SCROLL=<px\|bottom>` | 滚动滚动区（只对真有范围的生效） |
| `DM_SHOT_SIZE=WxH\|H\|auto` | 窗口尺寸：`WxH` 固定（≤8192）、只给高度则宽度不变、`auto` 按内容自动加高（配合 `-E` 整页入图） |
| `DM_SHOT_THEME=dark\|light` | 建窗口前强制 DTK 调色板（`shot.sh -K`），须 armed 才生效 |
| `DM_SHOT_HOVER=x,y` / `DM_SHOT_TOOLTIP=x,y` | 注入悬停 / 悬停 + 气泡 |
| `DM_SHOT_CONTEXT=x,y\|auto` | 触发右键菜单；`auto` = 逐个分类 × 每处菜单（左列表/详情表/概况/表格）各抓一张，文件名 `<分类>-m<序号>-<首项>` |
| `DM_SHOT_POPUP=menu\|view` | 弹出标题栏 ☰ 菜单（可再展开子菜单） |
| `DM_SHOT_DIALOG=<槽名>` | 调应用的对话框槽（如 `popupSettingsDialog`），抓对话框本身后关掉 |
| `DM_SHOT_DIALOG` + `DM_SHOT_CAT=all\|<序号\|名称>` | 对话框左侧分组逐个各抓一张（`-gNN-名称.png`） |
| `DM_SHOT_GRAB=screen` + `DM_SHOT_MARGIN=<px>` | 整屏抓（含装饰/阴影），需 xcb/dxcb |
| `DM_SHOT_LANG=<lang>` / `DM_SHOT_QM=<file.qm>` | 覆盖系统翻译：按语言名找 `<app>_<lang>.qm`（也认 `<lang>.qm`）/ 直接加载指定 qm |
| `DM_SHOT_QM_DIR=<dir>` | 指定 qm 目录（应用路径下的多语言），优先于自动搜索 |
| `DM_SHOT_SETTLE_MS` / `READY_TIMEOUT_MS` / `STEP_TIMEOUT_MS` / `KEEP` | 切页等待（默认 900）/ 等数据超时（30s）/ 切 tab 后等当前页表格填满的超时 / 抓完不退 |

## 2. 落地 5 步

**① 摸清链路**

```bash
grep -n "addWidget\|setCurrentIndex" <主窗口>.cpp        # stack / 页签容器
grep -rn "DListView\|DButtonBox\|QStackedWidget" src/
grep -n "emit itemClicked" -A5 <列表类>.cpp             # 真实点击链路
```

**② 拷模板换 5 个点**

| 模板里 | 换成 | 说明 |
|---|---|---|
| `MpButtonBox` | 标题栏 `DButtonBox` 的 objectName | 无 objectName 就先加一个 |
| `DStackedWidget` | 主 stack | `FindDirectChildrenOnly` 找 |
| `DeviceWidget` / `PageListView` / `DeviceListView` | 页面根控件 / 左列表 / 列表 view | 按类 `findChild` |
| ready 判定 | 分类列表 `rowCount()>1` / 当前页表格 `rowCount()>0` | 按应用的加载方式写，见坑位表 |
| `"Separator"` | 列表分隔行文本 | 分隔行不可选，序号要跳过 |
| `DM_SHOT_*` 前缀 | 目标应用前缀 | 避免和其他工具变量撞名 |

**③ CMake**（`GLOB_RECURSE` 的项目必须显式列出，否则已有 build 目录 `undefined reference`；`ENABLE_SHOT_HOOK` 默认建议 `OFF`，本地调试 `-DENABLE_SHOT_HOOK=ON`（`shot.sh` 构建前会自动帮你打开；用 `-N` 跳过构建时要自己保证已 ON））

```cmake
option(ENABLE_SHOT_HOOK "Enable env-gated static screenshot hook (debug/verification only)" ON)
if(ENABLE_SHOT_HOOK)
    add_definitions(-DENABLE_SHOT_HOOK)
    list(APPEND SRC_CPP ${CMAKE_CURRENT_LIST_DIR}/src/Tool/shot_hook.cpp)
    list(APPEND SRC_H   ${CMAKE_CURRENT_LIST_DIR}/src/Tool/shot_hook.h)
endif()
```

**④ 挂载**（主窗口构造末尾，一行）

```cpp
#ifdef ENABLE_SHOT_HOOK
    ShotHook::arm(this);   // 未设环境变量时立即返回
#endif
```

**⑤ 编译 + 跑**

```bash
cmake --build build --target <target> -j$(nproc)
QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORMTHEME=deepin DM_SHOT=/tmp/a.png ./build/<exe>
```

`scripts/shot.sh` 已封装：`-o/-d/-c/-m/-s/-E/-S/-R/-r/-H/-B/-C/-G/-M/-W/-p/-T/-k/-n`。

## 3. 样式保真（选跑法）

| 跑法 | 控件样式 | 图标/斑马纹 | 标题栏按钮 | 圆角/阴影 |
|---|---|---|---|---|
| `offscreen` | 退化（浅色扁平） | 无 | 无 | 无 |
| `offscreen` + `QT_QPA_PLATFORMTHEME=deepin` | 完整 | 有 | 无 | 无 |
| `xvfb-run` + `xcb`/`dxcb` | 完整 | 有 | 有 | 无 |
| `xvfb-run` + `kwin_x11` + `DM_SHOT_GRAB=screen` | 完整 | 有 | 有 | **有** |

- 样式来自平台**主题**插件（`libqdeepin.so`，key `deepin`），不是 dxcb；dxcb 只管窗口装饰。
- 离屏下 dxcb 起不来：`libdxcb.so` 是 xcb 派生插件，无 `DISPLAY` 直接 core dump。
- `QT_QPA_PLATFORMTHEME` 必须在**进程启动前**设，程序内 `qputenv` 已太晚。
- 默认调色板跟随系统主题；要固定一种用 `-K light|dark`（`DM_SHOT_THEME` 在建窗口前强制，仅本进程）。
- 圆角/阴影由合成器画，`grab()` 只有客户端区；kwin 在 Xvfb 里 GLX 报错但 XRender 仍工作。

## 4. 四个容易做错的地方

| 场景 | 做法 |
|---|---|
| **切页** | 不能改内部状态：按钮用 `click()`，私有槽用 `QMetaObject::invokeMethod(obj,"slot",Direct,Q_ARG(...))` |
| **悬停** | 事件发给 `win->childAt(p)` 命中的**子控件**、用子控件局部坐标；发给顶层窗口不会往下传 |
| **气泡** | `Qt::ToolTip` 是独立顶层窗口，`grab()` 抓不到：投递 `QHelpEvent(QEvent::ToolTip, local, global)` 后单独 `grab()` 按窗口坐标贴回（注意 `devicePixelRatio`） |
| **多语言** | `-L zh_CN,zh_HK,zh_TW,bo,ug,en` 逐个语言跑（每语言一个进程）。`en` 是源语言、没有 `.qm`，脚本自动补 `LANGUAGE=en_US` 让 `loadTranslator()` 什么都不加载；其余语言走 `DM_SHOT_LANG` 找 `<app>_<lang>.qm` |
| **多语言批量** | QWidget 文案在**建窗口时**定下，进程内切语言不可靠 → 一个进程一种语言，脚本循环：`shot.sh -o /tmp/a.png -L zh_CN,en,it` 产出 `a-zh_CN.png` / `a-en.png` / `a-it.png` |
| **调试翻译** | 文案在建窗口时就定下：translator 要在 `app.loadTranslator()` 之后、建窗口之前装（挂到 `main()` 里）。后装的优先，可只覆盖几个串；只想换语言时 `LANGUAGE=it_IT` 环境变量就够，不用改代码 |
| **对话框内分组** | 抓完首张后按 `DM_SHOT_CAT` 逐个分组：`list->setCurrentIndex(idx)` + `QMetaObject::invokeMethod(list, "clicked", Q_ARG(QModelIndex, idx))`（信号也在元对象里，等价点一下），每次等 `settle/2` 再抓；DTK `DSettingsDialog` 的分组是"滚到对应区块"而不是切页，图上是滚动位置变化 |
| **标题栏菜单 / 对话框** | 菜单用 `titlebar()->menu()->popup()`（非阻塞）+ 贴回；对话框是 `exec()` 模态，先排「抓对话框 + `close()`」的定时器再 `invokeMethod(槽)`，定时器在嵌套循环里触发，抓完 `close()` 让 exec 返回。对话框要 `grab()` 它自己（`topLevelWidgets()` 里 `Qt::Dialog` 那个），不是主窗口 |
| **右键菜单** | `QMenu::exec()` 阻塞：**先排好 `closeMenus` 定时器再调 `slotShowMenu`**（exec 在嵌套循环里等 close 返回）→ `menu->popup()` 非阻塞重显 → 抓主窗口 + `paintOverlays` 合成（菜单是独立 `Qt::Popup` 窗口）；半透明底板用 `palette().color(QPalette::Window)` 铺。遍历所有菜单用 `DM_SHOT_CONTEXT=auto`（逐分类 × 逐菜单源），**破坏性动作**（禁用设备/卸载驱动）**不要**自动点，只弹菜单截图 |

整屏抓：`QScreen::grabWindow(0, frameGeometry ± margin)`；offscreen 返回空 → 自动回落 `QWidget::grab()`。

```bash
shot.sh -o /tmp/a.png -W -G -M 24 -p dxcb            # xvfb+kwin+整屏抓（圆角+投影）
shot.sh -o /tmp/menu.png -W -G -M 24 -p dxcb -C 80,97  # 右键菜单
```

翻译自查（临时改一份 .ts → lrelease → 截图核对，不用装进系统目录）：

```bash
lrelease /tmp/debug.ts                    # 生成 /tmp/debug.qm（只写改动的几个 context 即可）
shot.sh -o /tmp/tr.png -Q /tmp/debug.qm   # 只有改过的串变，其余仍走系统翻译
shot.sh -o /tmp/it.png -L it              # 整语言切换
```

## 5. 坑位清单

| 坑 | 现象 | 解 |
|---|---|---|
| `findChild` + `FindDirectChildrenOnly` | 指针全 0x0 | `addWidget` 把控件 reparent 到 stack；去掉该 flag |
| `file(GLOB_RECURSE)` | 新增 cpp 链接 `undefined reference` | 显式 `list(APPEND)` 或先 `cmake -S . -B build` |
| 日志看不到 | `qWarning` 一行没有 | DDE 下日志进 journald：`journalctl --user --since -2min -o cat \| grep "\[shot\]"` |
| 分类/行序号错位 | 抓到的不对 | 分隔行不可选，序号统计要跳过 |
| 分类名对不上 | `category not found` | 显示文本是 `tr()` 过的，优先用序号 |
| `-L xx` 找不到 qm | `debug translator not found` | 有的项目 `.qm` 直接放 **bin 目录**（不在 `translations/` 子目录），所以搜索路径要包含 `applicationDirPath()`；找不到就用 `DM_SHOT_QM_DIR=<dir>` 或 `DM_SHOT_QM=<file>` 显式指定 |
| 抓到上一帧 | 右侧还是旧内容 | settle 900ms 起，重型页面 1500ms |
| 驱动页抓不到 | `menu not selectable` | Qt6 构建 `DISABLE_DRIVER` 隐藏该页，属正常 |
| 长页面抓不全 | 展开后仍被下沿切掉 | 正文随窗口拉伸不滚动（`maximum()` 恒 0）→ `DM_SHOT_SIZE=1000x2000` |
| 滚动区找不到 | `QScrollArea*` 搜不到 `DScrollArea` | DTK 的 `DScrollArea` 继承 `QAbstractScrollArea` |
| 进程秒退 | 没 PNG，exit 0 | 先 `pkcheck` 排鉴权，再查单实例信号量 / DBus 名。有的应用有**两道**闸门（`DBusObject::registerOrNotify()` + `setSingleInstance()`），armed 时要一起跳过。polkit 检查**不跳过**（安全红线）；装上文的调试规则即可过，或 Debug 构建 |
| 钩子日志看不到 | 一行 `[shot]` 都没有 | DTK 日志规则可能是 `*.warning=false`，默认 category 的 `qWarning` 被吞；日志直接写 stderr（`fprintf` / 自定义 `ShotLogger`） |
| 抓到空表 | 切了 tab 但表格还是转圈 | 表格是异步填的：切完 tab 要**等当前页** `rowCount()>0` 再 settle（`DM_SHOT_STEP_TIMEOUT_MS` 兜底），只等一次全局 ready 不够 |
| offscreen 退出时 abort | PNG 已生成但 exit 134 | 应用自身在无 X 环境析构崩，抓图不受影响；要干净退出用 `-p xcb`（xvfb） |
| 抓图目录消失 | 图没了 | 别输出 `/tmp`，落 `~/Pictures/<app>-shots/` |
| 巨型尺寸把机器打挂 | `DM_SHOT_SIZE=99999x99999` 直接 OOM | 钩子已钳制（边 ≤8192、margin ≤512），超限自动截到上限 |
| 只设辅助变量影响正常跑 | 仅 `DM_SHOT_THEME=dark`（无 `DM_SHOT`）也想改调色板 | 翻译/主题挂钩在 `armed()` 之下，未 armed 一律不生效 |

## 6. 输出规范（脚本执行，钩子不参与）

```
<root>/<app>/<lang>/<color>/<scenario>/<NN>-<CJK标签>-<ascii-slug>.png
```

| 层 | 取值 |
|---|---|
| `<root>` | 默认 `<仓库>/.shots`；`-d <dir>` 指定。`-o <file>` 是应急直出，跳过规范 |
| `<app>` | 默认仓库目录名（或 CMake 目标名），`-a` 指定 |
| `<lang>` | **总是存在**，默认 `zh_CN`；`-L en,it` 多语言 → 每语言一个进程各一份 |
| `<color>` | `light` / `dark`：`-K light\|dark` 会通过 `DM_SHOT_THEME` 在建窗口前强制 DTK 调色板；`auto` 按截图平均亮度判定（<120 判 dark） |
| `<scenario>` | `tab`（默认/`-c`）、`row`（`-r`/`-R`）、`fullpage`（`-E`/`-s`/`-G`，按内容自动加高并裁掉底部空白）、`hover`（`-H`/`-B`）、`context`（`-C`）、`menu`（`-P`）、`dialog`（`-D`）、`i18n`（`-Q`） |
| 文件名 | `<NN>-<英文label>[-<key>].png`，全英文：label 由 `-n` 给出（非英文会自动按应用 `_zh_CN/_zh_TW/_zh_HK/_bo/_ug.ts` 反查英文源串，藏文/维文按"只留字母数字"归一化后匹配），key 只有 `r03`/`g01`/`c01`/`menu-view` 这类紧凑标识；批量模式钩子写的 `NN-<显示名>` 跑完由 `shots_normalize.py` 统一转英文并重排 NN |

```
.shots/deepin-devicemanager/
├── manifest.json                                  # 每次运行追加：lang/color/scenario/platform/flags/git/文件清单
├── zh_CN/light/{tab,row,fullpage,context,hover,scroll,i18n}/
│   ├── tab/00-overview.png 01-cpu.png
│   └── context/00-cpu-m0-export.png 01-cpu-m1-copy.png …
├── zh_CN/dark/…                                   # 深色主题下的同名图，靠 color 层区分
└── en/light/tab/00-overview.png
```

- 联络表、对比图放 `_sheets/`，截图目录保持纯截图。
- **fullpage**：`-E` 时窗口高度按内容算（`DM_SHOT_SIZE=auto`），展开后按背景色裁掉底部空白；`DetailTreeView` 的展开行数受父窗口高度限制，所以钩子会先按表格行数预估撑高再点「更多」。
- **重复运行**：`NN` 由选择器推导（序号型用序号，其余 `00`），所以**同名覆盖**；内容变了会把旧图留成 `-v2`/`-v3`。
  列表批量（钩子自己写 `NN-<显示名>`）也是同名覆盖，重跑幂等。
- `--organize <dir> --dry-run` 先打印「源 → 目标」对照表（CJK 对齐），确认后再去掉 `--dry-run` 落盘；
- `--organize` 会按图片亮度把旧图分到 `light/` `dark/`；归类本身是**尽力而为**：按文件名关键词归类（`settings`→dialog、`-row`→row、`菜单`→menu、`contact-sheet`→`_sheets`…），
  内容重复的自动去重，同名不同内容的追加来源目录名（`-styled-dark`）。
- 迁移旧目录：`shot.sh --organize ~/Pictures/<app>-shots`（按文件名关键词归场景，自动剥掉旧 `NN-` 前缀，`-d` 指定根）。
- `.shots/` 建议进 `.gitignore`（或 `.git/info/exclude`），别混进 PR。

## 6.5 安全审查结论（打桩的安全面）

**威胁模型**：纯本地调试桩，全部动作以**当前用户**执行。

| 面 | 结论 |
|---|---|
| 编译期 | `ENABLE_SHOT_HOOK` 默认 `OFF`，且 OFF 时把源文件从 `GLOB_RECURSE` 里 `REMOVE_ITEM`——**不编译**（不是只靠链接器丢弃）；发布产物 `nm`/`strings`/产物三查为 0 |
| 运行期门控 | 双层：`armed()` 要求 `DM_SHOT` 或 `DM_SHOT_DIR`；**翻译/主题等辅助变量也挂在 armed() 下**，只设 `DM_SHOT_THEME` 不影响正常运行 |
| 无危险 API | `grep QProcess|system(|popen|socket|unlink` 全空——不执行进程、不联网、不删文件；`exec` 命中均为 `QMenu::exec()` |
| 鉴权 | polkit `checkAuthorizationSync` **原样保留、不绕过**；仅单实例闸门在 armed 时跳过（本地二次起进程，无特权边界） |
| 输入面 | `DM_SHOT_SIZE` 边长钳 ≤8192、`DM_SHOT_MARGIN` ≤512，防 `99999x99999` 直接 OOM；坏值只告告警不崩 |
| 输出面 | PNG 只写调用方给的路径；translator 只读指定 `.qm`（同用户文件读，Qt 自身解析面之外无额外风险） |
| 进程残留 | xvfb/kwin 由脚本起停，临时脚本用 `mktemp` 且跑完即删；`QMenu::exec()` 嵌套循环在抓完后 `closePopups()` 收尾 |
| `/tmp` | verify/organize 全部 `mktemp -d`；旧版脚本用固定名 `/tmp/verify-*.png` 有被符号链接覆写的风险（同机恶意用户场景），已修 |
| polkit 调试规则 | 装着时对应动作对该用户免密——**本机临时面**，调试完 `pkexec rm` 移除；不要带到生产机 |
| `[[ ]] && cmd` + `set -e` | 脚本坑：条件为假时函数以非零返回，`set -e` 直接杀脚本（曾导致 color-move/manifest 全被跳过）；收尾语句一律 `if` 形式 |

## 7. 验证

**全量自检**（清空 `.shots` 后逐项跑一遍并核对产物，含打包零残留）：

```bash
scripts/verify.sh                       # 浅色，19 项矩阵，约 8 分钟
scripts/verify.sh --theme dark          # 暗色（可重复跑，产物进 dark/）
scripts/verify.sh --keep --theme dark   # 追加暗色，保留浅色产物
scripts/verify.sh --keep       # 保留已有产物
scripts/verify.sh --full-build # 额外验证 ENABLE_SHOT_HOOK=OFF 的零残留
```

覆盖（23 项）：tab / fullpage(展开+自动高度) / row(逐行+单行) / hover / tooltip / context / scroll /
size(固定尺寸+OOM钳制) / decorated(xvfb+kwin) / 5 种语言 / 临时 qm / QM_DIR / driver 菜单降级 /
manifest 合法性 / normalize 冒烟 / 多语言 -o 不覆盖 / organize dry-run 不落盘 / 无入口优雅降级。
单点校验输出到 `mktemp -d`（不落 `.shots`，也避免 /tmp 固定名被符号链接攻击）。


- **必须看图**：`read` 直接看 PNG，抓图成功 ≠ 内容对（左侧高亮/右侧标题是否跟着切、有没有抓到等待页）。
- 文件 <20KB 或颜色数异常少 → 空白帧，settle 或 ready 判定不够。
- 批量产物拼 contact sheet 整体过目（PIL，中文用 `NotoSansCJK-Regular.ttc` index=2）。
- 交付前跑一次 `-DENABLE_SHOT_HOOK=OFF`，确认关掉仍能编译。

## 8. 交付

- devicemanager：**增量** 4 文件 **+386/-11**（基础钩子已在上游 master），`assets/0001-shot-hook.patch` 可 `git am`

commit message 说明「env 门控 + 真实点击链路 + grab 不依赖 X + OFF 可整块去掉 + 输入面钳制」，reviewer 才好接受。

## 9. 实测基线（Qt6/DTK6）

| 场景 | 耗时 | 产物 |
|---|---|---|
| 单张 | ~11s（ready 3.3s + settle 0.9s） | 1000×802 |
| 批量 12 分类 | ~30s | 12 张 |
| `ROWS=all` + `DIR`（逐行） | ~35s | 32 张 |
| `EXPAND=1`（16 个「更多」） | +0.6s | 全展开 |
| `SIZE=1000x2000` | ~12s | 整页入图 |
| `-W -G -M 24 -p dxcb` | ~20s | 1048×850，圆角+投影 |
| `-L it` / `-Q /tmp/debug.qm` | ~11s | 整语言切换 / 只覆盖改动的串 |

## 10. 适配示例（deepin-devicemanager）

钩子的适配目标 = 应用里的每个可切换界面元素。devicemanager 的完整清单与耗时：

| 维度 | 取值 | 耗时 | 产物 |
|---|---|---|---|
| 左侧分类（12） | `DM_SHOT_CAT` / 批量 | ~30s | tab/ 12 张 |
| 表格行 | `DM_SHOT_ROW` / `ROWS=all` | ~35s | row/ 32 张 |
| 右键菜单（**每分类每处**） | `DM_SHOT_CONTEXT=auto` | ~100s | context/ ~40 张 |
| 整页（展开全部折叠） | `-E`（SIZE=auto 自动加高） | ~60s | fullpage/ 12 张 |
| 主题 | `-K light\|dark` | ×2 | 每场景翻倍 |
| 语言 | `-L zh_CN,zh_HK,zh_TW,bo,ug,en` | 每语言一进程 | tab/ 各 12 张 |

无标题栏菜单 → `POPUP`/`DIALOG` 在本应用是空操作（打日志不崩）。适配新应用时先把这个清单列一遍，
有哪条就接哪条；菜单遍历**只弹不点**，破坏性动作不自动触发。

## 11. 未做

- 对话框/文件选择器等模态窗口：各自事件循环，确认链路差异大。
- 菜单**动作项**的逐个触发（点击每个菜单项后抓结果状态）：破坏性动作（禁用设备/卸载驱动/导出对话框）不自动点，当前只弹菜单截图；需要时按应用白名单逐项加。
