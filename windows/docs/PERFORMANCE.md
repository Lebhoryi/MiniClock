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
2. **静态内容缓存**：
   - **背景缓存**（`cards`）：双圆角深色卡片、外阴影、顶部高光、上下渐变、卡片中缝在 `rebuild()` 时用几何距离场逐像素绘制一次到独立缓冲区，之后每分钟重绘只需 `memcpy` 回帧缓冲。
   - **字形图集**（`mainDigits` / `secondsDigits`）：每个配置只光栅化一次——用 `Segoe UI` 的 `DrawTextW`（灰度抗锯齿）把 0–9 画进一条 10 格等宽图集，记录墨迹上下边界以稳定基线；秒数图集仅在显示秒数时生成。刷新时 `pair()` 从图集单元直接做预乘 source-over 混合（`over()`），不再做文字排版或抗锯齿栅格化。
3. **按需重绘**（`render()` 返回是否真的有变化）：
   - 分钟变化：从 `cards` 恢复整帧，重新合成 HH、MM 与中缝。
   - 仅秒数变化：从 `cards` 恢复 MM 卡片右侧区域，重绘秒数（含阴影）后返回 `TRUE`。
   - 时间没变（例如系统时钟抖动导致的提前唤醒）：直接返回 `FALSE`，不调用 `UpdateLayeredWindow`。
   - 尺寸 / 粗体 / DPI / 显示秒数切换：`rebuild()` 重建全部缓存并强制刷新一帧。
4. **透明与交互**：视觉透明由帧 alpha 决定；左键按下即 `SetCapture` 拖动，`WM_MOUSEMOVE` 中实时移动并重新定位，松开后保存位置。内置 `--self-test` 覆盖 4 档尺寸 × 96–192 DPI 的缓存构建、重绘幂等性与预乘 alpha 不变量检查。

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
- **仅在重建配置时一次性分配**：帧 DIB、字形图集 DIB、背景缓冲区（`cards`）都在 `rebuild()` 中分配（启动、切换尺寸 / 粗细 / 秒数 / DPI / 显示器时），`cleanup()` 统一释放；字形图集每个配置只渲染一次。每分钟 / 每秒的刷新路径只有 `memcpy` 与原地 alpha 混合，**不做堆分配**。
- **资源内嵌**：图标与 DPI 清单在构建时嵌入 exe，运行时不读外部文件。由于 pip 版 Zig 0.17.1 未附带 `zig rc` 所需的 resinator，且 lld-link 不接受原始 `.res`，由 `windows/tools/make_res.py`（纯 Python stdlib）生成一个含 `.rsrc` 节的 COFF 目标文件（`RT_ICON` / `RT_GROUP_ICON` / `RT_MANIFEST`，叶子 `IMAGE_RESOURCE_DATA_ENTRY` 的 RVA 用 `IMAGE_REL_AMD64_ADDR32NB` 重定位），再随 `src/main.c` 一起交给 `zig cc` 链接。

## 测量方法（对应 `windows/tools/bench.ps1`）

| 项目 | 方法 |
| :--- | :--- |
| 单文件体积 | `MiniClock.exe` 的字节数（`Get-Item .Length`），阈值 200 KB |
| 内存占用 | 进程稳定（默认 3 s warmup）后读取 `WorkingSet64` 与 `PrivateMemorySize64` |
| 空闲 CPU | UI 线程 `GetThreadTimes`（`bench.ps1` 通过 `FindWindowW('MiniClock')` + `GetWindowThreadProcessId` 取窗口线程）；同时打印含注入线程的进程总 CPU 作为参考；默认采样 10 s，按单核百分比计 |
| 启动累计 CPU | 从进程启动到 warmup 结束的累计 CPU 时间（ms） |
| 模块检查 | 枚举进程已加载模块：非 Windows 的注入 DLL（安全 / 音频软件钩子）列为 informational；若出现运行时 DLL（libgcc、libstdc++、libwinpthread、python、node、electron、webview2loader、msvcp、vcruntime）则判 FAIL |

复现命令（仓库根目录）：

```powershell
powershell -ExecutionPolicy Bypass -File windows\tools\bench.ps1
```

## 实测结果

测试环境：Windows 11 x64，2560×1440，96 DPI，隐藏秒数（默认）与显示秒数两种状态均测。

| 指标 | 实测 |
| :--- | :--- |
| 单文件体积 | 121.0 KB（123,904 bytes），单文件自包含 exe，图标 + Manifest 已内嵌 |
| 空闲内存（隐藏秒数） | 工作集 12.4 MB / 私有字节 2.26 MB |
| 空闲内存（显示秒数） | 工作集 12.6 MB / 私有字节 2.53 MB |
| 空闲 CPU（隐藏秒数） | 0.000%（UI 线程 0.00 ms / 10 s；进程总 CPU 同为 0.00 ms） |
| 空闲 CPU（显示秒数） | 0.000%（1 Hz 刷新，10 s 采样 0.00 ms） |
| 启动累计 CPU | 约 156 ms（warmup 3 s 内测得，随机器波动） |
| 运行时 DLL 依赖 | 仅系统库（无 libgcc / libstdc++ / UCRT 运行时或第三方运行时；测试机被安全 / 音频软件注入的 DLL 不计入） |
| 唤醒频率 | 隐藏秒数每分钟 1 次；显示秒数每秒 1 次；熄屏 / 休眠挂起为 0 |

> 测试机曾出现安全软件注入线程占 CPU 导致的进程总 CPU 误报，`bench.ps1` 改为隔离 UI 线程（`GetThreadTimes`）测量后消除，并把系统注入 DLL 归为 informational。
