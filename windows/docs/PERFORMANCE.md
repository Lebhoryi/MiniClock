# MiniClock Windows 性能与实现说明

本文档说明 Windows 版本的架构、渲染管线、定时器 / 休眠设计与测量方法，目标与 macOS v1.1.0 保持一致：**单文件、零运行时依赖、空闲几乎不耗 CPU、只在时间变化时重绘**。

## 架构总览

- **语言与依赖**：纯 C11 + Win32 API，无 C++ 运行时、无 .NET / Electron / WebView2、无第三方库。
- **产物**：单个 `windows/dist/MiniClock.exe`，由 Zig 0.17.1 交叉编译（`zig cc -target x86_64-windows-gnu`），构建不依赖 MSVC / Visual Studio。
- **窗口**：分层窗口（`WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW`，`WS_POPUP` 无边框），透明背景、点击不激活、不出现在任务栏（托盘图标负责常驻入口）。
- **进程模型**：单实例（命名互斥量）；已存在实例时直接退出。
- **设置持久化**：`HKCU\Software\MiniClock`，保存尺寸、粗体、显示秒数、位置 / 锚定状态。
- **DPI / 多显示器**：Per-Monitor DPI Aware v2（`SetProcessDpiAwarenessContext`），按所在显示器 DPI 计算像素尺寸，改变显示器 / DPI 时重建缓存并重新定位。
- **平台事件**：`WM_TIMECHANGE`、`WM_TIMER`、`WM_DISPLAYCHANGE`、`WM_DPICHANGED`、`WM_POWERBROADCAST`、`WM_SETTINGCHANGE`、托盘回调与 `WM_TASKBARCREATED`（explorer 重启后重建托盘图标）。

## 渲染管线

1. **预乘 Alpha DIB**：离屏 32bpp 预乘 alpha 位图（`CreateDIBSection`），整帧写入后退出示屏，通过 `UpdateLayeredWindow` 一次性提交；不使用 GDI 逐元素绘制到屏幕，不触发 `WM_PAINT` 重绘风暴。
2. **静态内容缓存**：
   - 背景（双圆角深色卡片、微立体阴影、细黑中缝）在启动 / 尺寸 / DPI / 粗体变化时绘制一次并缓存；每秒刷新只合成数字区域。
   - 数字字形位图（0–9 各一张，按当前尺寸与字重预渲染，预乘 alpha）启动时生成并缓存；刷新时仅做位图合成（按位拷贝 / 简单 alpha 混合），不做文字排版与抗锯齿栅格化。
3. **按需重绘**：
   - 保存上一帧的时 / 分（显示秒数时再加秒）字符串；`UpdateDisplayedTime` 仅在值变化时重建帧并调用 `UpdateLayeredWindow`。
   - 隐藏秒数时整分钟才重绘一次；显示秒数时仅重绘秒数区域（其余像素来自背景缓存），不重排整帧文字。
   - 尺寸 / 粗体 / DPI / 显示器变化 → 重建全部缓存并强制重绘一帧。
4. **透明与命中**：`UpdateLayeredWindow` 的 alpha 通道决定视觉透明；窗口矩形内的命中测试保持可拖动，透明区域不拦截桌面操作。

## 定时器与休眠设计

- **不轮询、不 `timeBeginPeriod`**：仅用单次 `SetTimer` / 一次性定时，不提升系统定时器精度，不影响整机功耗与其它进程。
- **隐藏秒数（默认）**：计算到下一个分钟边界的毫秒数，设置下一次唤醒（分钟对齐），每分钟仅唤醒 1 次。回调时读取本地时间、刷新显示、重新排下一次唤醒；若系统时钟抖动导致提前醒来（仍同一分钟），按剩余时间再次调度，不重绘。
- **显示秒数**：1 Hz 调度，按系统时间对齐到整秒。
- **挂起**：
  - `WM_POWERBROADCAST` 收到 `PBT_APMSUSPEND`（系统休眠）→ 取消定时器；收到 `PBT_APMRESUMEAUTOMATIC` / `PBT_APMRESUMESUSPEND` → 恢复并重排定时器。
  - 显示器关闭（`GUID_CONSOLE_DISPLAY_STATE` 电源设置通知，`WM_POWERBROADCAST` / `WM_SETTINGCHANGE`）→ 取消定时器；显示器重新点亮 → 强制刷新并重排。
- **校正重排**：`WM_TIMECHANGE`（手动改时间 / NTP 跳变）、`WM_SETTINGCHANGE`（时区 / 区域变化）、`WM_DISPLAYCHANGE`、`WM_DPICHANGED` 后立即重读时间、强制刷新并按新时间重排下一次唤醒。
- **零空闲开销**：隐藏秒数且无交互时，进程 60 秒才收到一次定时消息，其余时间完全阻塞在消息循环，空闲 CPU 为 0%。

## 内存与二进制体积策略

- **纯 C，无重型运行时**：不链接 C++ 标准库、不使用 CRT 启动开销大的子系统（`-nostartfiles`/自定义入口按需），CRT 仅保留必要部分；无外部依赖 DLL（只依赖系统自带 `kernel32` / `user32` / `gdi32` / `shell32` 等）。
- **编译选项**：`-Os`（优化体积）、`-ffunction-sections -fdata-sections` 配合 `-Wl,--gc-sections` 剔除未引用代码 / 数据、链接后 `strip` 符号表。
- **零动态分配**：窗口、位图、字形缓存均为固定大小静态 / 一次性分配（尺寸档位固定、字形 10 张），运行期不频繁 `malloc/free`，不产生堆碎片。
- **栈上小对象**：时间格式化用固定栈缓冲区，避免格式化时的堆分配。
- **资源内嵌**：图标（`windows/assets/MiniClock.ico`）在构建时以资源形式嵌入 exe，运行时不读外部文件。

## 测量方法（对应 `windows/tools/bench.ps1`）

| 项目 | 方法 |
| :--- | :--- |
| 单文件体积 | `MiniClock.exe` 的字节数（`Get-Item .Length`） |
| 内存占用 | 进程稳定后读取 `WorkingSet64` 与 `PrivateMemorySize64`（`Get-Process`） |
| 空闲 CPU | 隐藏秒数状态下采样一段时间内进程 `TotalProcessorTime` 增量 ÷ 墙钟时间，取百分比；再测显示秒数状态作对比 |
| 运行时 DLL 依赖 | 解析 PE 导入表，列出导入的 DLL（应仅系统库） |

复现命令（仓库根目录）：

```powershell
powershell -ExecutionPolicy Bypass -File windows\tools\bench.ps1
```

实测数值统一记录在 [`windows/README.md`](../README.md) 的「性能」表格中，由集成 / QA 完成后回填。
