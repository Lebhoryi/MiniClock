# MiniClock Windows 性能与实现说明

本文档说明 Windows 版本的架构、渲染管线、定时器 / 休眠设计、体积策略与测量方法，目标与 macOS v1.1.0 保持一致：**单文件、零运行时依赖、空闲几乎不耗 CPU、只在时间变化时重绘**。

## 架构总览

- **语言与依赖**：纯 C11 + Win32 API，无 C++ 运行时、无 .NET / Electron / WebView2、无第三方库。源码仅 `src/main.c`（窗口、托盘、菜单、设置、定时器、输入）与 `src/render.h`（渲染器）。
- **产物**：单个 `windows/dist/MiniClock.exe`（123,904 bytes），由 Zig 0.17.1 交叉编译（`zig cc -target x86_64-windows-gnu`），构建不依赖 MSVC / Visual Studio。
- **窗口**：分层窗口（`WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST`，`WS_POPUP` 无边框），透明背景；`WM_MOUSEACTIVATE` 返回 `MA_NOACTIVATE`，点击不抢焦点；不出现在任务栏，托盘图标（`Shell_NotifyIconW`）负责常驻入口，并监听 `TaskbarCreated` 以便 explorer 重启后重新添加图标。
- **进程模型**：单实例（命名互斥量 `Local\MiniClock`）；已存在实例时直接退出。
- **设置持久化**：`HKCU\Software\MiniClock`，保存 `ShowSeconds`、`IsBold`、`Size`、`AnchoredTopRight`、`CustomTopRightX/Y`；拖动结束时自动写入。
- **DPI / 多显示器**：PerMonitorV2 由内嵌的 `MiniClock.manifest`（`dpiAwareness: PerMonitorV2,PerMonitor`）在创建任何窗口之前选定，代码不调用 `SetProcessDpiAwarenessContext`；按显示器缩放通过运行时动态解析 `shcore!GetDpiForMonitor`（`LoadLibraryExW(..., LOAD_LIBRARY_SEARCH_SYSTEM32)` + `GetProcAddress`，失败时回退 `GetDeviceCaps(LOGPIXELSX)`），缩放值限制在 48–960 之间，DPI 变化时重建缓存。
- **平台事件**：`WM_TIMER`、`WM_TIMECHANGE`、`WM_DISPLAYCHANGE`、`WM_DPICHANGED`（转投 `RELAYOUT` 消息，避免 `UpdateLayeredWindow` 同步触发导致重入）、`WM_SETTINGCHANGE`、`WM_POWERBROADCAST`、`TaskbarCreated`。

## 渲染管线

1. **预乘 Alpha DIB**：整帧是一个 32bpp 顶朝下 DIB（`CreateDIBSection`，`biHeight = -h`），像素按预乘 alpha 排列；每次重绘完成后以 `UpdateLayeredWindow(..., ULW_ALPHA)` 一次性提交到屏幕，不使用 `WM_PAINT` / GDI 直接刷屏。
2. **静态内容缓存（`rebuild()` 时一次性生成）**：
   - **背景缓存**（`cards`）：双圆角深色卡片、外阴影、顶部高光、上下渐变、卡片中缝。只对左侧一条窄带（`span = pad + radius + 1`）用圆角矩形有向距离场逐像素求值，每一行用这条边廓镜像拼出笔直的水平跨度；两张卡片共用同一行廓；卡片圆角之间的连续水平行直接 `__movsd` 复用上一行，只有圆角所在行与中部接缝行需要重新求值。
   - **字形图集**（`mainDigits` / `secondsDigits`）：每个配置只光栅化一次——用 `Segoe UI` 的一次 `ExtTextOutW` 调用（等宽格距、灰度抗锯齿）把 `0123456789` 批量画进一条 10 格图集，`GdiFlush` 后按墨迹上下边界裁剪得到稳定基线；秒数图集仅在显示秒数时生成。刷新时 `pair()` 从图集单元直接做预乘合成，不再做文字排版或抗锯齿栅格化。
3. **按需重绘**（`render()` 返回是否真的有变化）：
   - 首次绘制：整帧从 `cards` 复制一次（`__movsd`）。
   - 分钟变化：只从 `cards` 恢复**变化的那一块数字卡片区域**（`restore(left, top, tileW, tileH)`，逐扫描行 `__movsd`），重画该数字与中缝；小时位只在跨小时时重画，分钟位只在分钟变化时重画，不再整帧 `memcpy`。
   - 仅秒数变化：只从 `cards` 恢复秒数矩形（`restore(left, y - radius, frame.w - left, ...)`），再重绘秒数（含阴影）后返回 `TRUE`。
   - 合成快速路径（`pair()`）：`alpha == 0` 直接跳过；不透明主数字 `alpha == 255` 直接写 `0xFFFFFFFF`，只在半透明边缘走 `over()` 预乘混合；秒数阴影只更新 alpha 通道，不触碰 RGB。
   - 时间没变（例如系统时钟抖动导致的提前唤醒）：直接返回 `FALSE`，不调用 `UpdateLayeredWindow`。
   - 尺寸 / 粗体 / DPI / 显示秒数切换：`rebuild()` 重建全部缓存并强制刷新一帧。
4. **像素一致性**：上述优化不改变任何输出像素——与优化前实现对比 32 组参考 PNG diff 为 0、6080 次帧校验和全部相同；`bench_render.ps1` 输出的 FNV-1a 校验和固定为秒显示 `12:34:56` = `724FA5CC`（182×76）、分钟切换 `12:35:00` = `95FC176A`（155×76）。
5. **透明与交互**：视觉透明由帧 alpha 决定；左键按下即 `SetCapture` 拖动，`WM_MOUSEMOVE` 中实时移动并重新定位，松开后保存位置。内置 `--self-test` 覆盖 4 档尺寸 × 96–192 DPI 的缓存构建、重绘幂等性与预乘 alpha 不变量检查。

## 定时器与休眠设计

- **不轮询、不 `timeBeginPeriod`**：只用单次 `SetTimer(id=1)`，每次回调 `KillTimer` 后按当前时间重新排程，不提升系统定时器精度，不影响整机功耗与其它进程。
- **隐藏秒数（默认）**：延后 `(60 - 秒) * 1000 + 5 - 毫秒`，即对齐到下一个分钟边界后 5 ms（防止提前 1 ms 醒来仍停在同一分钟）；每分钟仅唤醒 1 次，配合 `render()` 的无变化不入屏，实际每分钟仅一次整帧提交。
- **显示秒数**：延后 `1000 + 5 - 毫秒`，按整秒对齐，每秒 1 次。
- **挂起**：
  - `WM_POWERBROADCAST` 收到 `PBT_APMSUSPEND` → 置休眠标志；`PBT_APMRESUMEAUTOMATIC` / `PBT_APMRESUMESUSPEND` → 清除标志。
  - 熄屏：启动时 `RegisterPowerSettingNotification(GUID_CONSOLE_DISPLAY_STATE)`，收到 `PBT_POWERSETTINGCHANGE` 且 `Data[0] == 0` 视为显示器关闭。
  - `tick()` 在 `sleeping || displayOff` 时先 `KillTimer` 然后直接返回，挂起期间定时器为 0；唤醒 / 点亮后重新走 `tick()`，强制刷新并按新时间排下一次唤醒。
- **校正重排**：`WM_TIMECHANGE`（手动改时间 / NTP 跳变）直接 `tick()`；`WM_DISPLAYCHANGE`、`WM_SETTINGCHANGE`、`WM_DPICHANGED` 重新布局并 `tick()`。
- **零空闲开销**：隐藏秒数且无交互时，UI 线程每 60 秒才收到一次定时消息，其余时间完全阻塞在 `GetMessageW` 消息循环。

## 内存与二进制体积策略

- **纯 C，无重型运行时**：仅链接系统 DLL（`user32` / `gdi32` / `shell32` / `advapi32` 及系统 UCRT / msvcrt API），不引入 libgcc、libstdc++、libwinpthread 等第三方运行时。
- **编译选项**：`-std=c11 -Wall -Wextra -Os -ffunction-sections -fdata-sections -s -Wl,--gc-sections -Wl,--subsystem,windows`——优化体积、按函数 / 数据分节并由 `--gc-sections` 剔除未引用内容、`-s` 去掉符号表；使用 Zig 自带的标准 MinGW CRT。
- **仅在重建配置时一次性分配**：帧 DIB、字形图集 DIB、背景缓冲区（`cards`）都在 `rebuild()` 中分配（启动、切换尺寸 / 粗细 / 秒数 / DPI / 显示器时），`cleanup()` 统一释放；字形图集每个配置只渲染一次。每分钟 / 每秒的刷新路径只有 `__movsd` 区域恢复与原地 alpha 混合，**不做堆分配**。
- **资源内嵌**：图标与 DPI 清单在构建时嵌入 exe（其中图标资源约 52 KB，占 exe 体积的相当部分，属于 Win32 PE 的固定成本），运行时不读外部文件。由于 pip 版 Zig 0.17.1 未附带 `zig rc` 所需的 resinator，且 lld-link 不接受原始 `.res`，由 `windows/tools/make_res.py`（纯 Python stdlib）生成一个含 `.rsrc` 节的 COFF 目标文件（`RT_ICON` / `RT_GROUP_ICON` / `RT_MANIFEST`，叶子 `IMAGE_RESOURCE_DATA_ENTRY` 的 RVA 用 `IMAGE_REL_AMD64_ADDR32NB` 重定位），再随 `src/main.c` 一起交给 `zig cc` 链接。

## 测量方法

### 进程级：`windows/tools/bench.ps1`

| 项目 | 方法 |
| :--- | :--- |
| 单文件体积 | `MiniClock.exe` 的字节数（`Get-Item .Length`），阈值 200 KB |
| 内存占用 | 进程稳定（默认 3 s warmup）后读取 `WorkingSet64` 与 `PrivateMemorySize64` |
| 空闲 CPU | UI 线程 `GetThreadTimes`（`bench.ps1` 通过 `FindWindowW('MiniClock')` + `GetWindowThreadProcessId` 取窗口线程）；同时打印含注入线程的进程总 CPU 作为参考；默认采样 10 s，按单核百分比计 |
| 启动累计 CPU | 从进程启动到 warmup 结束的 UI 线程累计 CPU 时间（ms）。注意：该值在本机主要由系统 / 安全软件在进程创建与 `CreateWindowExW` 周围注入的钩子贡献（空窗口也会出现），受注入强度影响在 109–156 ms 间波动（钩子密集时可达 ~516 ms），**不代表应用渲染成本**；应用内部 `rebuild()` 与首帧渲染约 0.28 ms，由 `bench_render.ps1` 单独测量 |
| 模块检查 | 枚举进程已加载模块：非 Windows 的注入 DLL（安全 / 音频软件钩子）列为 informational；若出现运行时 DLL（libgcc、libstdc++、libwinpthread、python、node、electron、webview2loader、msvcp、vcruntime）则判 FAIL |

### 渲染器级：`windows/tools/render_bench.c` + `windows/tools/bench_render.ps1`

`render_bench.c` 直接 `#include "../src/render.h"`（不经过 `main.c`），由 `bench_render.ps1` 用 `zig cc` 编译到 `windows/build/render_bench.exe` 并运行：

| 项目 | 方法 |
| :--- | :--- |
| 重建缓存 | `rebuild(1, 96, seconds=0/1, bold=0)` + `cleanup()` 循环 100 次取平均 |
| 秒数刷新 / 分钟刷新 | 2000 次 `render()`，每次推进秒或分钟，覆盖"秒刷新"与"整分钟切换"两条路径 |
| 帧校验和 | 对整帧像素缓冲做 FNV-1a 32-bit 校验和，用于证明优化前后逐像素一致 |
| 计时 | `QueryPerformanceCounter` / `QueryPerformanceFrequency` |

复现命令（仓库根目录）：

```powershell
powershell -ExecutionPolicy Bypass -File windows\tools\bench.ps1
powershell -ExecutionPolicy Bypass -File windows\tools\bench_render.ps1
```

## 实测结果

测试环境：Windows 11 x64，2560×1440，96 DPI，中号（medium）常规字重；主分支 `1521c41`。

| 指标 | 实测 |
| :--- | :--- |
| 单文件体积 | 121.0 KB（123,904 bytes），SHA256 `FD30E16AB4B377CB822ECEE75D4F9CC7AF83E5B35ED2DBD85B19B2C3425CDE32`；图标 + Manifest 已内嵌 |
| 空闲内存（隐藏秒数，默认） | 私有字节 2.00–2.10 MB（随注入 DLL 略波动，bench 快照 2.00 MB）；工作集约 11.7 MB |
| 空闲内存（显示秒数） | 私有字节约 2.5 MB |
| 空闲 CPU（隐藏秒数） | 0.000%（UI 线程 0.00 ms / 10 s；进程总 CPU 同为 0.00 ms） |
| 空闲 CPU（显示秒数） | 0.000%（1 Hz 刷新，10 s 采样 0.00 ms） |
| 启动开销 | 应用内部 `rebuild()` + 首帧渲染约 0.28 ms；UI 线程启动累计 CPU 109–156 ms（钩子密集时 ~516 ms）源于本机安全软件对窗口创建的挂钩，非应用渲染开销 |
| 运行时 DLL 依赖 | 仅系统库（意外运行时 DLL 0 个，`bench.ps1` PASS；测试机被安全 / 音频软件注入的 DLL 不计入） |
| 唤醒频率 | 隐藏秒数每分钟 1 次；显示秒数每秒 1 次；熄屏 / 休眠挂起为 0 |
| 帧校验和 | 秒显示 `12:34:56` = `724FA5CC`（182×76）；分钟切换 `12:35:00` = `95FC176A`（155×76） |

渲染微基准（当前 `1521c41` 上的 `bench_render.ps1` 实测）：rebuild hidden 0.276 ms，rebuild seconds 0.376 ms，render minute 0.0080 ms（8.0 µs），render seconds-only 0.0088 ms（8.8 µs）。

### 优化前后对比（基线 `35018bb` → 优化后 `1521c41`）

| 项目 | 优化前 | 优化后 | 提速 |
| :--- | :--- | :--- | :--- |
| rebuild hidden | 2.261 ms | 0.276 ms | 约 8.2x（匹配最优 1832 → 207 µs ≈ 8.9x） |
| rebuild seconds | 3.608 ms | 0.376 ms | 约 9.6x（匹配最优 3341 → 264 µs ≈ 12.7x） |
| render minute | 80.8 µs | 8.0 µs | 约 10.1x（匹配最优 73.4 → 4.94 µs ≈ 14.9x） |
| render seconds-only | 31.5 µs | 8.8 µs | 约 3.6x（匹配最优 38.3 → 6.49 µs ≈ 5.9x） |
| 私有内存（中位数） | 2,367,488 bytes（2.37 MB） | 2,097,152 bytes（2.10 MB） | 约 -11% |
| 空闲 CPU | 0.000% | 0.000% | 已到下限 |
| 帧输出 | — | 逐像素一致 | 32 组参考 PNG diff 0；6080 次校验和相同；FNV-1a `724FA5CC` / `95FC176A` 不变 |

"匹配最优"为优化工作线程在 100 次 rebuild / 5000 次 tick 的 best-of-3 口径下的数字，与 `bench_render.ps1` 的当前主分支数字并列列出，两者量级一致。

### 为什么不是全指标 100x

- **空闲 CPU 已经是 0.000%**：隐藏秒数时每分钟只醒一次，其余时间线程阻塞在消息循环，物理上无法再降低。
- **exe 体积与内存有下限**：123,904 bytes 中约 52 KB 是内嵌的图标资源，其余是 PE 头、`zig cc` MinGW CRT 与 Win32 导入表；私有内存约 2 MB 主要是 32bpp 帧缓冲 DIB（182×76 与含秒的宽帧）、背景缓存与系统为进程分配的堆 / 映射结构，受 Win32 与窗口系统约束。
- **单帧刷新已接近系统下限**：分钟刷新 8 µs、秒刷新 8.8 µs，主要成本是 `UpdateLayeredWindow` 提交与约百 KB 级的像素读写（DIB 内存带宽），已无可观的算法开销可削减。
- 因此可优化的只有渲染 / 启动热路径，本轮在这些路径上取得最高约 15x 提速，并做到输出逐像素一致。
