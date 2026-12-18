---
name: qt-widgets-shot-hook
description:
  给 DDE/DTK Qt Widgets 应用加环境变量门控的静态截图钩子：启动 → 切到指定菜单/分类/表格行 →
  grab() 存 PNG → 退出，支持批量与逐行。交付为 1 个 commit / patch（4 文件，约 +770 行）。
  触发词："加截图钩子"、"静态截图"、"offscreen 截图"、"切换菜单截图"、"自动抓图验证 UI"、
  "截图 patch"、"menu screenshot hook"。
  不适用于：QML 应用（grab QQuickWindow 是另一套）、真机手点截图、动画中间帧。
---

# Qt Widgets 静态截图钩子

env 门控、走应用自己的点击链路、`QWidget::grab()` 不依赖 X/Wayland。
模板 `assets/shot_hook.{h,cpp}`，成品 patch `assets/0001-shot-hook.patch`，一键脚本 `scripts/shot.sh`。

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
- Debug 构建定义 `DISABLE_POLKIT` 也能跳过鉴权，但只管 Debug，不管 `/usr/bin` 版。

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
| `DM_SHOT_SIZE=WxH` | 窗口尺寸；**整页入图靠加高窗口** |
| `DM_SHOT_HOVER=x,y` / `DM_SHOT_TOOLTIP=x,y` | 注入悬停 / 悬停 + 气泡 |
| `DM_SHOT_CONTEXT=x,y` | 触发应用右键菜单 |
| `DM_SHOT_GRAB=screen` + `DM_SHOT_MARGIN=<px>` | 整屏抓（含装饰/阴影），需 xcb/dxcb |
| `DM_SHOT_SETTLE_MS` / `READY_TIMEOUT_MS` / `KEEP` | 切页等待（默认 900）/ 等数据超时（30s）/ 抓完不退 |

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
| `"Separator"` | 列表分隔行文本 | 分隔行不可选，序号要跳过 |
| `DM_SHOT_*` 前缀 | 目标应用前缀 | 避免和其他工具变量撞名 |

**③ CMake**（`GLOB_RECURSE` 的项目必须显式列出，否则已有 build 目录 `undefined reference`）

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
- 调色板跟随系统主题，不是写死深色；要固定一种得在真实会话先切系统主题。
- 圆角/阴影由合成器画，`grab()` 只有客户端区；kwin 在 Xvfb 里 GLX 报错但 XRender 仍工作。

## 4. 四个容易做错的地方

| 场景 | 做法 |
|---|---|
| **切页** | 不能改内部状态：按钮用 `click()`，私有槽用 `QMetaObject::invokeMethod(obj,"slot",Direct,Q_ARG(...))` |
| **悬停** | 事件发给 `win->childAt(p)` 命中的**子控件**、用子控件局部坐标；发给顶层窗口不会往下传 |
| **气泡** | `Qt::ToolTip` 是独立顶层窗口，`grab()` 抓不到：投递 `QHelpEvent(QEvent::ToolTip, local, global)` 后单独 `grab()` 按窗口坐标贴回（注意 `devicePixelRatio`） |
| **右键菜单** | `QMenu::exec()` 阻塞：定时器在嵌套循环里照样跑，`settle*2/3` 把弹层 `close()` 让 exec 返回 → `menu->popup()` 非阻塞显示 → 抓图贴回；菜单半透明，先铺 `palette().color(QPalette::Window)` 底板 |

整屏抓：`QScreen::grabWindow(0, frameGeometry ± margin)`；offscreen 返回空 → 自动回落 `QWidget::grab()`。

```bash
shot.sh -o /tmp/a.png -W -G -M 24 -p dxcb            # xvfb+kwin+整屏抓（圆角+投影）
shot.sh -o /tmp/menu.png -W -G -M 24 -p dxcb -C 80,97  # 右键菜单
```

## 5. 坑位清单

| 坑 | 现象 | 解 |
|---|---|---|
| `findChild` + `FindDirectChildrenOnly` | 指针全 0x0 | `addWidget` 把控件 reparent 到 stack；去掉该 flag |
| `file(GLOB_RECURSE)` | 新增 cpp 链接 `undefined reference` | 显式 `list(APPEND)` 或先 `cmake -S . -B build` |
| 日志看不到 | `qWarning` 一行没有 | DDE 下日志进 journald：`journalctl --user --since -2min -o cat \| grep "\[shot\]"` |
| 分类/行序号错位 | 抓到的不对 | 分隔行不可选，序号统计要跳过 |
| 分类名对不上 | `category not found` | 显示文本是 `tr()` 过的，优先用序号 |
| 抓到上一帧 | 右侧还是旧内容 | settle 900ms 起，重型页面 1500ms |
| 驱动页抓不到 | `menu not selectable` | Qt6 构建 `DISABLE_DRIVER` 隐藏该页，属正常 |
| 长页面抓不全 | 展开后仍被下沿切掉 | 正文随窗口拉伸不滚动（`maximum()` 恒 0）→ `DM_SHOT_SIZE=1000x2000` |
| 滚动区找不到 | `QScrollArea*` 搜不到 `DScrollArea` | DTK 的 `DScrollArea` 继承 `QAbstractScrollArea` |
| 进程秒退 | 没 PNG，exit 0 | 先 `pkcheck` 排鉴权，再查单实例信号量 / DBus 名 |
| 抓图目录消失 | 图没了 | 别输出 `/tmp`，落 `~/Pictures/<app>-shots/` |

## 6. 验证

- **必须看图**：`read` 直接看 PNG，抓图成功 ≠ 内容对（左侧高亮/右侧标题是否跟着切、有没有抓到等待页）。
- 文件 <20KB 或颜色数异常少 → 空白帧，settle 或 ready 判定不够。
- 批量产物拼 contact sheet 整体过目（PIL，中文用 `NotoSansCJK-Regular.ttc` index=2）。
- 交付前跑一次 `-DENABLE_SHOT_HOOK=OFF`，确认关掉仍能编译。

## 7. 交付

一个 commit、4 文件、约 +770 行，`assets/0001-shot-hook.patch` 可 `git am`：

```
CMakeLists.txt            | 11 +
src/<Page>/MainWindow.cpp |  9 +
src/Tool/shot_hook.cpp    | 691 +
src/Tool/shot_hook.h      |  57 +
```

commit message 说明「env 门控 + 真实点击链路 + grab 不依赖 X + OFF 可整块去掉」，reviewer 才好接受。

## 8. 实测基线（Qt6/DTK6）

| 场景 | 耗时 | 产物 |
|---|---|---|
| 单张 | ~11s（ready 3.3s + settle 0.9s） | 1000×802 |
| 批量 12 分类 | ~30s | 12 张 |
| `ROWS=all` + `DIR`（逐行） | ~35s | 32 张 |
| `EXPAND=1`（16 个「更多」） | +0.6s | 全展开 |
| `SIZE=1000x2000` | ~12s | 整页入图 |
| `-W -G -M 24 -p dxcb` | ~20s | 1048×850，圆角+投影 |

## 9. 未做

- 对话框/文件选择器等模态窗口：各自事件循环，确认链路差异大。
- 页签切换：本应用右侧无页签，`DM_SHOT_TAB` 无处可指。
