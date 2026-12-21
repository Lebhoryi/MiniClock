# MiniClock for Windows

超轻量级 Windows 桌面置顶翻页时钟，纯原生 C + Win32 API，单个 `MiniClock.exe` 即可运行。

> Windows 10 / 11 x64 · 单文件绿色版 · 无需安装 · 无 Electron / .NET / WebView2 运行时

## 特点

- 始终置顶、无边框、透明背景、点击不抢焦点，全屏应用之上也能显示
- 双圆角深色卡片 + 细黑中缝的翻页时钟质感；默认隐藏秒数，右键开启外部透明秒数
- 支持 `小 / 中 / 大 / 特大` 四档尺寸、常规/粗体切换、拖动记忆与一键回右上角
- 右键时钟或系统托盘菜单即可操作；设置自动保存到 `HKCU\Software\MiniClock`
- 隐藏秒数时仅在分钟边界唤醒，显示秒数时 1 Hz 刷新；熄屏/休眠自动挂起定时器
- 每显示器 DPI 感知（Per-Monitor DPI Aware v2），支持多显示器；单实例运行
- 零运行时依赖：单个 exe，纯原生 C11 + Win32，无第三方库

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

构建产物：`windows/dist/MiniClock.exe`（单文件、无运行时依赖）。

## 性能

设计目标：单个原生 Win32 可执行文件、纯 C 实现、隐藏秒数时仅在分钟边界唤醒、空闲 CPU 0%。

| 指标 | 目标 | 实测（待集成后回填） |
| :--- | :---: | :---: |
| 单文件体积 | 极小（纯 C + Win32，无运行时） | 待集成后回填 |
| 空闲内存（工作集 / 私有字节） | 低占用 | 待集成后回填 |
| 空闲 CPU（隐藏秒数） | `0.0%` | 待集成后回填 |
| 空闲 CPU（显示秒数） | 1 Hz 刷新下近似 `0.0%` | 待集成后回填 |
| 运行时 DLL 依赖 | 仅系统库 | 待集成后回填 |
| 唤醒频率 | 隐藏秒数：每分钟 1 次 | 待集成后回填 |

> 上表实测数值待集成 / QA 完成后统一回填，当前不预填未测数据。

复现测量：

```powershell
powershell -ExecutionPolicy Bypass -File windows\tools\bench.ps1
```

## 目录结构

```
windows/
├── src/                    # 纯 C11 + Win32 源码
├── assets/                 # 图标等资源（MiniClock.ico）
├── build.sh / build.cmd    # 构建脚本（产出 windows/dist/MiniClock.exe）
├── tools/bench.ps1         # 性能测量脚本
├── package.ps1             # 发布打包脚本（产出 windows/dist/MiniClock-win64-v<版本>.zip）
├── docs/PERFORMANCE.md     # 架构与性能实现说明
└── README.md
```

实现细节见 [docs/PERFORMANCE.md](docs/PERFORMANCE.md)。

[MIT License](../LICENSE)
