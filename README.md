# MiniClock

超轻量级 macOS 桌面置顶翻页时钟，纯原生 Objective-C + AppKit + CoreText 实现，零 Swift 运行时与第三方依赖。

![MiniClock Preview](assets/preview.png)

## 下载

前往 [Releases](https://github.com/Lebhoryi/MiniClock/releases/latest) 直接下载最新版 `MiniClock.dmg`（支持 macOS 13.0+，Apple Silicon 与 Intel 通用二进制）。

## 功能特点

- **始终置顶，不抢焦点**：浮动在普通窗口与全屏应用上方（`statusBar` 层级），隐藏 Dock 图标，点击或拖动不会打断当前工作窗口。
- **翻页钟细黑缝质感**：两块黑色圆角方块显示时、分，配微立体上下明暗过渡与像素对齐的纤细中缝。
- **外部透明秒数**：默认不显示秒数；右键可开启，以透明无底色白字悬浮在分钟黑框右上角（带柔和阴影，浅色/深色背景都清晰）。
- **四档尺寸 & 粗体切换**：支持 `小` / `中` / `大` / `特大`，以及常规/粗体等宽数字切换。
- **自由拖动与右上角锚定**：默认贴靠右上角，拖动后自动记忆位置，右键可一键「回到右上角」或「退出 MiniClock」。
- **极致轻量低功耗（v1.1.0）**：
  - 纯 Objective-C（`-Os -flto -Wl,-dead_strip`），零 `libswift*` 动态库依赖。
  - **熄屏 / 锁屏 / 休眠自动挂起定时器**，亮屏瞬间同步时间，零无效唤醒。
  - **双子视图局部重绘**：开启秒数时，59/60 秒仅重绘外部秒数区域，不触碰时/分卡片。
  - 静态卡片背景与 CoreText 行对象缓存，零堆分配 `gettimeofday` 取时 + 拖动位置防抖持久化。
  - 可执行文件 **`202 KB`**（Universal `arm64 + x86_64`），DMG 安装包 **`500 KB`**（HFS+ 最大压缩），运行时内存占用约 **`11 MB`**，空闲 CPU `0.0%` / 唤醒 `0` / 能耗 `0.0`。

## 安装方式

1. 下载并双击打开 `MiniClock.dmg`。
2. 将 `MiniClock.app` 拖入 `Applications` 文件夹。
3. 在聚焦搜索（`Cmd + Space`）中搜 `MiniClock` 启动即可。

> 由于为本地 ad-hoc 签名，首次打开若被 macOS Gatekeeper 拦截，请在终端执行一次：
> ```bash
> xattr -cr /Applications/MiniClock.app
> ```
> 或在「系统设置 → 隐私与安全性」中点击「仍要打开」。

## 从源码构建

需要安装 Xcode Command Line Tools（macOS 13+）：

```bash
chmod +x build.sh
./build.sh
```

构建完成后会在 `build/MiniClock.app` 与项目根目录生成 `MiniClock.dmg`。

## License

[MIT](LICENSE)
