# agent-term — 不点允许就不改你的文件

60 秒内在同一扇窗口里分屏看报错和命令，旁边的本地助手必须等你点允许，才会改文件或执行命令。钥匙放进 macOS 钥匙串，打开窗口不用先登录云端账号。

## 90 秒快速体验

先克隆，再跑不打开窗口的检查。通过时最后一行是 `verify passed`。

```bash
git clone https://github.com/magele758/agent-term
cd agent-term
scripts/verify.sh
```

要看图形界面，需要 Apple Silicon、macOS 14 和 Swift 6.1，并且本机已经有终端视图的源码目录（见文末编译运行）。然后：

```bash
scripts/build.sh
DYLD_LIBRARY_PATH=.build-direct .build-direct/TermApp
```

桥接尖刀：`agent-term`

## 诚实对比（/vs）

| 维度 | 本项目 | 常见替代方案 / 旧工作流 |
| --- | --- | --- |
| 打开与账号 | 本地打开，不要求云端登录 | Warp 的云同步和团队功能更完整。已经接受云账号时，它仍然更合适 |
| 改文件前的确认 | 不点允许就不执行写文件和命令 | 左边 Ghostty 或 iTerm2、右边聊天窗口，复制报错更熟，但粘贴出去的命令会直接跑 |
| 脚本与远程 | 登录 shell 和嵌套分屏可用，脚本生态还薄 | Ghostty / iTerm2 的触发器、远程会话和长期打磨仍然更合适。只想要成熟终端时不必换 |
| 助手从哪来 | 本仓库不含完整助手循环，要另接本地目录 | 云端一体终端把模型和界面绑在一起，少接一条本地路径 |

## 不适用边界（When Not to Use）

- 不适合不需要审批侧栏、只想要成熟脚本环境和远程会话的人
- 不适合必须用云端团队同步、共享会话的人
- 不适合 Linux、Windows，或没有 Apple Silicon、macOS 14、Swift 6.1 的机器
- 不适合指望本仓库单独跑完助手循环的人。运行时要用 `AGENT_CORE` 指向 `@ppeng/agent-loop` 的 `dist/`
- Limitations: 不打开窗口的检查覆盖不到磷光像素和分隔条拖拽手感。图形界面编译还依赖本机一份终端视图源码。
- When not to use: 上面任何一条就是你的主任务时，继续用现在的终端。

## 实机演示与验证

仓库里的实机截图：

![单面板和 Agent 侧栏](docs/terminal.png)

![左右分屏](docs/split.png)

60 秒体验：克隆后在仓库根目录执行 `scripts/verify.sh`，通过时最后一行是 `verify passed`。

选「辐射」主题时，每个面板盖一层 CRT：磷光、扫描线、暗角、圆角管框。其它主题是普通终端配色。

产品范围、已经不可靠的地方、以及接下来要做的特性写在 [docs/PRD.md](docs/PRD.md)。不打开窗口就能跑的检查是 `scripts/verify.sh`。

## 效果

单面板，右侧是 Agent 对话。状态空闲，模型名来自本机配置。

![单面板和 Agent 侧栏](docs/terminal.png)

`⌘D` 左右分屏。新面板继承当前目录，分隔条可拖。

![左右分屏](docs/split.png)

## 能做什么

- 登录 shell（`zsh -l`），`.zshrc` / `.bashrc` 生效。
- 嵌套分屏：`⌘D` 左右，`⌘⇧D` 上下。分隔条可拖，比例限制在 0.15–0.85。`⌘⌥方向键` 移动焦点，`⌘W` 关闭当前面板。
- 主题：默认、Nord、Dracula、Tokyo Night、Catppuccin、Solarized、Paper、辐射、琥珀、蓝。也可把 JSON 调色板放到 `~/.agent-term/themes/`。
- 字体、字号、行高、光标形状、透明度、Option 作为 Meta。`⌘=` / `⌘-` / `⌘0` 改字号，`⌘⇧P` 打开命令面板。
- Agent 侧栏：`⌘K` 打开。回复写在侧栏里，不灌进终端。
- 写文件和 shell 走审批。没有「允许」就不会执行。

## 快捷键

| 按键 | 作用 |
| --- | --- |
| `⌘D` | 左右分屏 |
| `⌘⇧D` | 上下分屏 |
| `⌘⌥方向键` | 移动焦点 |
| `⌘W` | 关闭当前面板 |
| `⌘,` | 设置 |
| `⌘K` | 打开 Agent |
| `⌘↩` | 发给 Agent |
| `⌘⌥↩` | 排队 |
| `⌘⌃↩` | 附上当前屏幕 |
| `⌘⇧P` | 命令面板 |

这些动作也在「窗口」和「Agent」菜单里。

## 配置

`~/.agent-term/config.json` 存字体、颜色、shell、模型地址和模型名。API Key 在登录钥匙串里，service `agent-term`，account `modelApiKey`，不写进配置文件。

Agent 循环不在这个仓库。运行时用 `AGENT_CORE` 指向 `@ppeng/agent-loop` 的 `dist/`，默认是旁边的 `../ppeng-agent-core/packages/agent-loop/dist/`。

## 编译运行

需要 Apple Silicon、macOS 14、Swift 6.1。SwiftTerm 固定在 v1.18.0。

```bash
scripts/build.sh
DYLD_LIBRARY_PATH=.build-direct .build-direct/TermApp
```

`scripts/build.sh` 把 headless 模块和 UI 模块分开放，互不覆盖，然后编 App、编审批用的 `gate`，并跑 TermCore 测试。

界面是 AppKit。`scripts/build.sh` 读取环境变量 `SWIFTTERM`，未设置时使用 `/tmp/stprobe/repo`。那里要放 SwiftTerm v1.18.0 的源码。没有这份目录时，不要跑图形界面编译；上面的 `scripts/verify.sh` 仍然可以跑。

## 实现说明

macOS 上的原生终端。一个窗口里嵌套分屏，旁边是带审批的本地 Agent。终端用 SwiftTerm，界面是 AppKit，不带 Electron。
