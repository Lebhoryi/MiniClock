# MiniClock

超轻量级 macOS 桌面置顶翻页时钟（纯原生 Objective-C + AppKit + CoreText）。

[**下载 MiniClock.dmg (v1.1.0)**](https://github.com/Lebhoryi/MiniClock/releases/download/v1.1.0/MiniClock.dmg) · [全部 Releases](https://github.com/Lebhoryi/MiniClock/releases) · macOS 13.0+（Apple Silicon & Intel 通用）

![MiniClock Preview](assets/preview.png)

## 性能对比

![MiniClock Benchmark](assets/benchmark.png)

| 指标 | 优化前（初版 Swift） | 优化后（v1.1.0 纯 ObjC） | 变化 |
| :--- | :---: | :---: | :---: |
| DMG 安装包 | `918 KB` | **`500 KB`** | **-45.5%** |
| 物理内存 Footprint | `17 MB` | **`11 MB`** | **-35.3%** |
| Universal 二进制 | `302 KB` | **`202 KB`** | **-33.1%** |
| 启动累计 CPU | `0.67 s` | **`0.11 s`** | **-83.6%** |
| 空闲 CPU · 熄屏唤醒 | `0.0%` · 每秒 | **`0.0%` · `0`** | 零负担 |

## 特点

- 始终置顶不抢焦点，隐藏 Dock，支持全屏应用之上显示
- 双黑块微立体翻页质感 + 细黑中缝；默认隐藏秒数，右键开启外部透明秒数
- 支持 `小 / 中 / 大 / 特大` 四档尺寸、常规/粗体切换、拖动记忆与一键回右上角
- 熄屏/休眠自动挂起定时器、开秒数 59/60s 局部重绘、零 Swift 运行时依赖

## 安装

1. 打开 `MiniClock.dmg`，将 `MiniClock.app` 拖入 `Applications`。
2. 按 `Cmd + Space` 搜索 `MiniClock` 启动。
3. 首次打开若被拦截，执行：`xattr -cr /Applications/MiniClock.app`

## 构建

```bash
chmod +x build.sh && ./build.sh
```

## Windows 版

[**下载 MiniClock.exe (Windows)**](https://github.com/Lebhoryi/MiniClock/releases/download/v1.1.0/MiniClock.exe) · [zip 打包版](https://github.com/Lebhoryi/MiniClock/releases/download/v1.1.0/MiniClock-win64-v1.1.0.zip) · Windows 10 / 11 x64 原生单文件版：纯 C + Win32，单个 `MiniClock.exe` 仅 **121 KB**，私有内存 **2.0–2.1 MB**，空闲 CPU **0.0%**，运行时仅依赖系统库；渲染热路径优化后提速约 **8–15x** 且输出逐像素一致。使用说明与性能详情见 [windows/README.md](windows/README.md)。

```bash
bash windows/build.sh
# 或 Windows 下：windows\build.cmd
```

产物：`windows/dist/MiniClock.exe`。

[MIT License](LICENSE)
