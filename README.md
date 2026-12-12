# Image Canvas Drawer

把一张图片自动"画"到 Roblox 的画布上 —— 运行在注入器里的单文件 Luau 脚本。

支持 Free Draw、Spray Paint!、Draw & Donate、各类速写/涂鸦房，以及任何"用鼠标点在画布上落墨"的游戏。
脚本不依赖具体游戏的 RemoteEvent：它把你选定的屏幕矩形切成网格，然后用注入器的鼠标函数逐格落点。

```
注入器加载 → 选图片 → 框住画布 → Start → 自动画完
```

---

## 目录

- [能做什么](#能做什么)
- [和已有脚本的关系（GitHub 调研）](#和已有脚本的关系github-调研)
- [快速开始](#快速开始)
- [界面说明](#界面说明)
- [配置参考](#配置参考)
- [多色调色板（按像素上色）](#多色调色板按像素上色)
- [工作原理](#工作原理)
- [常见游戏参数](#常见游戏参数)
- [排错](#排错)
- [开发与测试](#开发与测试)
- [English quick start](#english-quick-start)
- [License](#license)

---

## 能做什么

| 能力 | 说明 |
| --- | --- |
| 任意图片来源 | `https://…` 直链、`rbxassetid://123`、注入器工作目录里的本地文件 |
| 两种图片解码 | 引擎原生 `EditableImage`（快）；不可用时自动退回**内置纯 Lua PNG 解码器**（不需要任何 Roblox 资源） |
| 画布定位 | 自动扫描（3D 零件**和**界面 Frame/ImageLabel 都能认）；按零件名投影朝向面；或点两下（左上 / 右下）手动框选 |
| 两种笔触 | `dots` 逐格点击（像素笔类游戏）；`lines` 每行一笔按下-拖动-抬起（扫描线类游戏，快很多） |
| 前置处理 | 阈值、反相、Sobel 描边（线稿模式）、Floyd–Steinberg 抖动（用黑白表现灰阶）、等比/拉伸网格 |
| 调色板 | 给每个颜色配一个屏幕坐标，脚本按 run 自动切换颜色，实现彩色画 |
| 预览 | 若执行器有 `Drawing` 库，可在屏幕上点出将要落墨的位置（限流绘制） |
| 无头 API | 不打开界面也能跑：`getgenv().ImageCanvasDrawer` |
| 热键 | `RightShift` 显示/隐藏，`P` 暂停/继续，`V` 停止 |

---

## 和已有脚本的关系（GitHub 调研）

做之前先查了现成实现，几个有代表性的：

| 项目 | 做法 | 局限 |
| --- | --- | --- |
| [octobertm6/Drawing-Hub](https://github.com/octobertm6/Drawing-Hub) | 针对每个游戏逆向 RemoteEvent（`DrawEvent:FireServer(...)`），配合 `getcustomasset` + `CreateEditableImageAsync` 解码 | 只对列出的几个游戏有效；游戏改协议就失效 |
| Lunariel 的 Spray Paint Auto Draw（见 [bypass.tools](https://bypass.tools/tr/scripts/rscripts/69415b93b6dfe46458a3c07d) / [xenoscripts](https://xenoscripts.com/script/spray-paint-script-keyless-auto-draw)） | `VirtualInputManager` 驱动鼠标 | 只针对 Spray Paint；画布尺寸写死 |
| [Artem1093z/ScriptsGo → PNG_Loader.txt](https://raw.githubusercontent.com/Artem1093z/ScriptsGo/refs/heads/main/PNG_Loader.txt) | 混淆脚本，PNG 载入 + 自动画 | 源码不可读、无法改 |
| [AaronChenMan/AutoDraw](https://github.com/AaronChenMan/AutoDraw) | macOS 上用 Python 移动真实鼠标 | 需要外部进程，不是游戏内脚本 |

本项目取的是**通用路线**：

- 不绑定任何游戏的 Remote，只走鼠标输入 → 换游戏基本不用改；
- 两种解码路径，`EditableImage` 被禁时仍能用（内置 PNG 解码器，无网络也行）；
- 笔触模式 + 调色板 + 抖动/描边，能应付不止"黑白像素点"；
- 带测试：15 个 PNG 用例（含调色板/16 位/亚字节位深/全部 5 种 filter/存储块与动态哈夫曼）、图像数学单测、以及一个 Roblox API mock 的端到端测试（真的会验证每一次点击落在哪个格子上）。

---

## 快速开始

1. 把 [`dist/image_canvas_drawer.lua`](dist/image_canvas_drawer.lua) 的内容放进执行器执行，或用你自己的托管地址：

   ```lua
   loadstring(game:HttpGet("https://raw.githubusercontent.com/qfmy78/image-canvas-drawer/main/dist/image_canvas_drawer.lua"))()
   ```

2. 进游戏，走到画布前，让画布尽量正对镜头、不要被 UI 挡住。
3. 面板里填图片来源 → 点 **载入**。
4. 定位画布（三种方式，任选）：
   - **扫描画布**：自动扫全图，按"扁平程度 / 面积 / 名字含 canvas·paint·draw·画板 / 有 SurfaceGui·Decal / 是否正对镜头"打分，直接框住最像画布的那个；点 **下一个** 换候选。
   - 已知零件名：填进输入框 → **按名定位**。
   - 手动：**左上** 点左上角、**右下** 点右下角。
   - 屏幕上会出现蓝色边框，确认它正好套住画布。
5. 调整 **网格**（横/竖格数）或 **间距**（每格像素）+ **重新规划** 看格子数。
6. 选 **笔触**：先试「点击」，慢的话改「拖线」。
7. **开始绘制**。画的过程不要动鼠标；`P` 暂停，`V` 停止。若还没框画布就点开始，脚本会先自动扫一次画布。

> 有些游戏需要先选中画笔/工具、把颜色切成黑色。脚本只负责点画布，工具选择请自己先做好。

---

## 界面说明

| 控件 | 作用 |
| --- | --- |
| 图片输入框 + **载入** | 图片地址/路径，载入并自动规划一次 |
| **适配** | 用当前「间距」反推网格数量 |
| **扫描画布** / **下一个** | 自动扫描并框住最像画布的表面（优先界面画布，其次贴合屏幕的 3D 平面），`下一个` 循环候选（右侧显示 第几个/共几个 + 界面/零件 + 名字） |
| **测试点击** | 在画布区中心 + 四角各点一下，用来确认你的执行器点击有没有生效 |
| 零件名 + **按名定位** | 按名字定位并把朝向镜头的面投影成矩形 |
| **左上** / **右下** | 手动点选左上角 / 右下角（点完自动成矩形） |
| **保存参数** / **复制参数** | 把当前调参按 PlaceId 记住 / 复制成 JSON（方便发给我做成内置预设） |
| 服务器名 `[PlaceId]` | 面板右侧显示，用于确认参数存到了哪个键 |
| **网格** 两个输入框 | 目标网格列数/行数（0 = 按图片比例自动推；单边上限 512，超了会自动压并提示） |
| **间距** | 每格占多少屏幕像素，用来反推网格 |
| **重新规划** | 重新生成规划并刷新预览 |
| **笔触** | 「点击」逐格点击 /「拖线」每行拖一笔 |
| **间隔** | 每次操作后的等待秒数（0 = 每 10 次让一帧） |
| **补点** | 拖线模式下每一笔中间插入多少个移动点（1 = 直达） |
| **阈值** | 亮度阈值，越小画得越少 |
| 反相 / 描边 / 抖动 | 颜色反转 / 只画边缘 / 像素抖动 |
| 旋转90° / 左右翻转 / 上下翻转 | 取向修正（投影方向不对时用） |
| **内缩+** | 每边内缩 2 像素，避开画布边框 |
| **开始绘制 / 暂停 / 停止 / 隐藏** | 开始 / 暂停（再点变「继续」）/ 停止 / 隐藏面板（`RightShift` 唤回） |
| 底部进度条 | 进度 + 预计剩余时间 |
| 日志区 | 解码方式、规划格数、候选画布、切换颜色、错误信息 |

界面全部为中文；面板底部两行日志会打印执行器名与输入后端，方便确认环境。

---

## 适配你自己的服务器

脚本不绑定任何游戏的 Remote，所以"适配"只需要把画布框准 + 记住参数：

1. 进你的服 → **扫描画布**（不行就 **左上/右下** 手框）→ 蓝色框套住画布。
2. 调 **网格** / **笔触** / **间隔** / **阈值**，点 **重新规划** 看格子数是否合理，先小网格试画一块；
   点 **测试点击** 确认画布上真的会出现笔迹（没反应就换 **笔触：拖线**，或换一个带鼠标注入的执行器）。
3. 满意后点 **保存参数** —— 参数会按 `PlaceId` 存进 `image_canvas_drawer/config.json`，下次进同一个服自动套用。
4. 想让脚本内置你这套预设（换电脑、换人也能直接用）：点 **复制参数**，把剪贴板里的 JSON 贴出来即可，里面就是 `placeId / rect / grid / mode / palette` 等全部参数，直接写成 `cfg.profiles[placeId]`。

面板底部会显示当前服务器名和 `PlaceId`，日志里也会打印，方便确认存储键是否正确。

特殊协议（不是靠鼠标点、而是要点某个 UI 按钮/换工具）也可以适配：把游戏里"落笔"的坐标记录进 `cfg.palette`（每个颜色一个屏幕坐标），脚本会在对应 run 前自动点一下。

## 配置参考

面板里的所有设置都写在 `getgenv().ImageCanvasDrawer.cfg`，并且会存到 `image_canvas_drawer/config.json`。
也可以完全不开界面，脚本加载后直接改：

```lua
local App = getgenv().ImageCanvasDrawer

App.cfg.image     = "https://example.com/pic.png"
App.cfg.gridW     = 64
App.cfg.gridH     = 64
App.cfg.gridLocked = true      -- 别让 spacing 覆盖 grid
App.cfg.mode      = "lines"
App.cfg.stepDelay = 0.008
App.cfg.lineSteps = 3
App.cfg.threshold = 0.5
App.cfg.rotate    = 0
App.cfg.flipX     = false
App.cfg.flipY     = false
App.cfg.inset     = 1
App.cfg.backend   = "auto"     -- auto | cursor | vim | relative
App.cfg.holdDelay = 0          -- 按下与抬起之间等待（某些游戏需要）
App.cfg.passes    = 1          -- 整幅重复几遍（颜色不够深时）
App.cfg.proxy     = true       -- 非 PNG 走 weserv 转 PNG
App.cfg.profiles  = {}         -- 按 PlaceId 存的预设，Save profile 自动写入

App.setRect({ x0 = 120, y0 = 90, x1 = 760, y1 = 540 })  -- 也可以手动给矩形
App.loadImage(App.cfg.image)
App.start()
```

`App` 上可用的方法：`loadImage(src)`、`makePlan()`、`setRect(rect)`、`autoDetect()`、`start()`、`stop()`、`preview()`。

---

## 多色调色板（按像素上色）

给 `cfg.palette` 一个数组：每项包含颜色和一个屏幕坐标（游戏里那个颜色按钮的位置）。
规划阶段会把每个格子映射到最接近的调色板颜色，运行时同一行里颜色变化就自动切色。

```lua
local App = getgenv().ImageCanvasDrawer
App.cfg.palette = {
    { color = "#000000", x = 60,  y = 640 },  -- 黑
    { color = "#ffffff", x = 100, y = 640 },  -- 白
    { color = "#ff0000", x = 140, y = 640 },  -- 红
}
App.cfg.solid = true     -- 连"纸"也画（需要白色在内的完整调色板）
App.makePlan()
App.start()
```

`solid = false`（默认）时只画暗部，白纸留空 —— 适合白底画布。
`solid = true` 时整幅都画，用调色板最近色还原原图 —— 适合"每个像素都能上色"的游戏。

---

## 工作原理

```
图片来源 ──► 解码 ──► 缩放采样 ──► 阈值/描边/抖动 ──► 每行 run 列表
             │                                            │
   EditableImage（原生）                        屏幕矩形 + 网格 → mapper
   内置 PNG 解码（兜底）                                 │
                                              Input：cursor / VIM / relative
                                                          │
                                              游戏收到的是普通鼠标点击
```

关键点：

- **画布矩形**用 `Camera:WorldToViewportPoint` 投影零件朝向镜头的那个面；手动模式直接用两次点击的坐标。
- **mapper** 把"第几列第几行"换算成屏幕像素（含旋转/翻转/内缩），所以同一份规划可以任意变换取向。
- **输入后端**：优先 `mousemoveabs` + `mouse1down/up`（真鼠标，ClickDetector、`mouse.Hit` 都吃）；没有就退 `VirtualInputManager:SendMouseButtonEvent`（坐标随事件走，命中测试照样过）；再退 `mousemoverel` + `mouse1click`。
- **不碰游戏的 Remote**，所以不需要为每个游戏改协议。
- **画布发现器**（`src/scout.lua`）对全图零件打分：扁平度、可见面面积、名字关键词（canvas/paint/draw/画板…）、是否挂 `SurfaceGui`/`Decal`/`Texture`、是否正对镜头、是否锚定；只有能投影到屏幕上的才进候选。
- **按 PlaceId 记忆**：`Save profile` 存一份，`applyProfile` 在进服时自动套用，`Copy profile` 导出 JSON 便于做成内置预设。

---

## 常见游戏参数

| 场景 | 建议 |
| --- | --- |
| Free Draw 类（点一下落一个像素） | `mode=dots`，`grid` ≈ 画布格数，`delay=0.005`，`spacing` 让每格 ≈ 一个像素块 |
| Spray Paint / 喷雾类 | `mode=lines`，`lineSteps=2~4`，`holdDelay=0.01`，笔刷本身有粗细就把 grid 调小 |
| 速写/白板类（拖动才出线） | `mode=lines`，`lineSteps=4`，`strokeDelay=0.004` |
| 只能点、一次一笔的游戏 | `mode=dots`，`delay=0.02`（太快会丢点） |
| 颜色偏浅 | `passes=2` 多画一遍，或降低 `threshold` |
| 画出来是反的 | 点 `flip X` / `flip Y`，竖版画布用 `rotate90` |
| 边缘压到画布框 | `inset +` 内缩几像素 |

---

## 排错

| 症状 | 原因 / 处理 |
| --- | --- |
| `load failed: … writefile unavailable` / `getcustomasset unavailable` | 执行器没有文件 API，`EditableImage` 路径不可用；若图片是 PNG，内置解码器会接管。仍失败就换执行器（Delta / Wave / Xeno 等） |
| 图片是 JPG/WEBP 且报解码失败 | 内置解码器只吃 PNG；保持 `cfg.proxy = true` 让脚本经 weserv 转成 PNG，或自己转成 PNG |
| 点了没反应 | 先点 **测试点击**：画布上有没有笔迹？没有 → 执行器没给鼠标函数（日志里 `输入后端：vim（绝对移动=false …）` 就是这种情况），换带鼠标注入的执行器，或把 **笔触** 改成 **拖线** 再试 |
| 扫描出一大堆 `Part`、框比屏幕还大 | 旧版问题；现在会过滤掉巨大/通用名字的零件，并按"是否贴合屏幕"筛，界面画布优先。仍不对就点 **下一个**，或用 **左上/右下** 手框 |
| 界面画布（Frame）里画不出来 | 这类游戏常要求按住拖动：**笔触：拖线** + **补点** 2~4 + **间隔** 0.005 |
| 画歪 / 只画了一部分 | 矩形没套准（看蓝色边框），或画布在透视下不是矩形 —— 用 **TL/BR** 手动框，必要时 `inset` |
| 行列颠倒 | `rotate90` |
| 画得太慢 | 改 `mode=lines`；`stepDelay=0`；`lineSteps=1` |
| 画得太浅/断线 | 提高 `passes`，缩小 `grid`（格子大一点更实），加 `holdDelay` |
| 游戏里鼠标位置和落点不一致 | 少数游戏用 `UserInputService` 的鼠标位置而非点击坐标；这时用 `backend="cursor"`，脚本会真的移动光标 |

---

## 开发与测试

```
src/            模块源码（png / image / exec / canvas / input / loader / drawer / gui / start）
build.py        把 src/*.lua 打包成 dist/image_canvas_drawer.lua（单文件、可直接 loadstring）
dist/           成品脚本
tests/          PNG 用例生成与校验、图像数学单测、Roblox API mock 的端到端测试
tools/luatest/  fengari（JS 里的 Lua VM）运行器，用来在 CI 里跑这些测试
```

```bash
python3 build.py          # 重新打包
tests/run_tests.sh        # 语法 + 15 个 PNG 用例 + 图像数学 + 端到端
```

端到端测试会用一个 Roblox mock：装上 `game` / `Instance` / `VirtualInputManager` / `UserInputService` 等，
真正跑一遍"载入图片 → 规划 → 逐格点击"，然后核对每一次点击落在哪个格子、有没有漏画或重复。

---

## English quick start

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/YOUR_USER/YOUR_REPO/main/dist/image_canvas_drawer.lua"))()
```

1. Load any image (URL, `rbxassetid://`, or a file in your executor workspace).
2. Point the script at the canvas: type the part name and press **Auto part**, or click **TL** / **BR** on the canvas corners.
3. Pick `dots` (click per cell) or `lines` (drag per row), press **Start drawing**.
   `RightShift` toggles the panel, `P` pauses, `V` stops.

Headless: `getgenv().ImageCanvasDrawer` exposes `loadImage / makePlan / setRect / start / stop`, with all settings in `.cfg`.
Optional palette: `cfg.palette = { {color="#ff0000", x=140, y=640}, … }` so runs switch colours automatically.

---

## License

MIT — see [LICENSE](LICENSE).
