# MiniClock

原生桌面翻页时钟，包含 macOS 与 Windows 实现。

## 平台入口

| 平台 | 源码与说明 | 构建 |
|---|---|---|
| macOS | `Sources/`、`Resources/`、根 README | `bash build.sh` |
| Windows | `windows/src/`、`windows/README.md` | `windows\build.cmd` 或 `bash windows/build.sh` |

- 开始前核对当前分支、Git 状态和目标平台，保留已有未提交修改。优先修改本次任务对应平台的代码。
- 保持置顶、不抢焦点、设置持久化和低空闲开销。Windows 保持原生 C / Win32 与单文件发布方式。
- UI 修改检查隐藏/显示秒数、尺寸、粗体、拖动、托盘与右键菜单。涉及窗口行为时补查 DPI、多显示器、外部点击和休眠恢复。
- 构建通过、脚本检查、真实交互测试分别报告，未实测项明确注明。
- 性能测量参考 `windows/tools/bench.ps1` 与 `bench_render.ps1`，先检查其运行时间、采样频率及清理逻辑是否符合全局诊断规则。记录环境和前后数据，不直接引用 README 历史数据作为本次实测。
- 不覆盖正在使用的程序、不更改开机启动或发布版本，除非任务明确需要。
- 默认中文、结论先行。UI 用前后并排图，性能用短表，目录用树。保留复现命令与未验证项。
