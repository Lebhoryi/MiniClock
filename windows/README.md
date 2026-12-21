# MiniClock for Windows

超轻量级 Windows 桌面置顶翻页时钟，纯原生 C + Win32 API，单个 `MiniClock.exe`（约 121 KB）即可运行。

> Windows 10 / 11 x64 · 单文件绿色版 · 无需安装 · 无 Electron / .NET / WebView2 运行时

## 特点

- 始终置顶、无边框、透明背景、点击不抢焦点，全屏应用之上也能显示
- 双圆角深色卡片 + 细黑中缝的翻页时钟质感；默认隐藏秒数，右键开启外部透明秒数
- 支持 `小 / 中 / 大 / 特大` 四档尺寸、常规/粗体切换、拖动记忆与一键回右上角
- 右键时钟或系统托盘菜单即可操作；设置自动保存到 `HKCU\Software\MiniClock`
- 隐藏秒数时仅在分钟边界唤醒，显示秒数时 1 Hz 刷新；熄屏/休眠自动挂起定时器
- 每显示器 DPI 感知（Per-Monitor DPI Aware v2，Manifest 声明 + `shcore!GetDpiForMonitor`），支持多显示器；单实例运行
- 零运行时依赖：单个 exe，纯原生 C11 + Win32，无第三方库，运行时仅依赖系统 DLL

## 使用

1. 双击 `MiniClock.exe` 启动，时钟默认出现在主屏右上角。
2. 左键按住时钟拖动即可移动位置，松开后自动记住。
3. 右键时钟或托盘图标打开菜单：
   - `显示秒数`：开启/关闭外部秒数（默认关闭）
   - `粗体数字`：常规/粗体切换
   - `尺寸`：`小 / 中 / 大 / 特大`
   - `回到右上角`：恢复默认位置
   - `退出 MiniClock`：退出
4. 所有设置（尺寸、粗体、秒数、位置）自动保存，下次启动沿用。
5. 未内置开机自启动；如需开机启动，可将 `MiniClock.exe` 的快捷方式放入 `shell:startup` 目录。

## 构建

环境要求：Windows 10 / 11 x64；Zig 0.17.1。无需安装 Visual Studio / MSVC。

```bash
# 安装 Zig（任选其一）
pip install ziglang==0.17.1
# 或从 https://ziglang.org/download/ 下载解压并加入 PATH
```

在仓库根目录执行：

```bash
bash windows/build.sh
```

或在 `cmd` / PowerShell 中：

```powershell
windows\build.cmd
```

构建产物：`windows/dist/MiniClock.exe`（单文件、无运行时依赖，图标与 Manifest 已内嵌）。

### 打包发布

```powershell
powershell -ExecutionPolicy Bypass -File windows\package.ps1
```

生成 `windows/dist/MiniClock-win64-v1.1.0.zip`（可用 `-Version` 指定版本号），内含 `MiniClock.exe`、`README.md`、`LICENSE`，并打印 zip 大小与 SHA256。

## 性能

设计目标：单个原生 Win32 可执行文件、纯 C 实现、隐藏秒数时仅在分钟边界唤醒、空闲 CPU 0%。实测环境：Windows 11 x64，2560×1440，96 DPI，隐藏秒数与显示秒数两种状态均已测量。

| 指标 | 实测 | 说明 |
| :--- | :--- | :--- |
| 单文件体积 | **121.0 KB**（123,904 bytes） | 单文件自包含 exe，图标 + Manifest 已内嵌 |
| 空闲内存（工作集 / 私有字节） | 隐藏秒数（默认）**12.4 MB / 2.26 MB**；显示秒数 **12.6 MB / 2.53 MB** | `WorkingSet64` / `PrivateMemorySize64` |
| 空闲 CPU（隐藏秒数） | **0.000%** | UI 线程 0.00 ms / 10 s 采样；进程总 CPU 同为 0.00 ms |
| 空闲 CPU（显示秒数） | **0.000%** | 1 Hz 刷新，10 s 采样 0.00 ms |
| 启动累计 CPU | **约 156 ms** | bench.ps1 3 s warmup 内测得；不同机器会波动 |
| 运行时 DLL 依赖 | **仅系统库** | 无 libgcc / libstdc++ / UCRT 运行时或第三方运行时（测试机被系统安全 / 音频软件注入的 DLL 不计入） |
| 唤醒频率 | 隐藏秒数：每分钟 1 次；显示秒数：每秒 1 次；熄屏 / 休眠挂起：0 | 分钟边界对齐的单次 `SetTimer` |

> 注：`bench.ps1` 通过 `GetThreadTimes` 测量 UI 线程 CPU，并识别系统注入的 DLL；测试机曾出现安全软件注入线程占用 CPU 造成的误报，已通过隔离 UI 线程测量排除。

复现测量：

```powershell
powershell -ExecutionPolicy Bypass -File windows\tools\bench.ps1
```

## 目录结构

```
windows/
├── src/                      # 纯 C11 + Win32 源码（main.c、render.h）
├── assets/                   # 图标资源（MiniClock.ico、icon_preview.png）
├── MiniClock.manifest        # PerMonitorV2 DPI 感知清单（构建时嵌入 exe）
├── build.sh / build.cmd      # 构建脚本（产出 windows/dist/MiniClock.exe）
├── tools/
│   ├── generate_icon.py      # 生成 MiniClock.ico
│   ├── verify_ico.py         # 校验 ico 尺寸与帧
│   ├── make_res.py           # 纯 Python stdlib 生成含图标 / Manifest 的 COFF .rsrc 对象
│   └── bench.ps1             # 性能测量脚本
├── package.ps1               # 发布打包脚本（产出 windows/dist/MiniClock-win64-v<版本>.zip）
├── docs/PERFORMANCE.md       # 架构与性能实现说明
└── README.md
```

`tools/make_res.py` 直接输出含 `RT_ICON` / `RT_GROUP_ICON` / `RT_MANIFEST` 的 COFF `.rsrc` 目标文件再由 `zig cc` 链接，因为 pip 版 Zig 0.17.1 未附带 `zig rc` 所需的 resinator，且 lld-link 不接受原始 `.res`。

实现细节见 [docs/PERFORMANCE.md](docs/PERFORMANCE.md)。

[MIT License](../LICENSE)
