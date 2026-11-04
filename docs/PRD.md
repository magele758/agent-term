# agent-term PRD

给接手的人。`PLAN.md` 是过时的 v1 spike：一个窗口、`zsh -f`、没有标签、没有侧栏、没有审批。不要按它施工。`TASKS.md` 记录已经落地的行为，剩下的工作以这份文档为准。

## 进展

2026-10-28 的 `main`（`70143c5`，已推到 `origin/main`）是一个能打开的 macOS 终端，不是 spike。

已经能用：

- 登录 shell、嵌套分屏、查找、命令面板、字号和 10 套内置主题。
- 侧栏把窗口显示成标签，能按项目、日期或不分组排列。分组、固定和改名只活在这次进程里。
- Agent 侧栏。回复不写进终端。一次只有一条 shell 审批时，允许或拒绝会生效。
- 块状模式对「还没滚出缓冲区顶部、输出里不再出现命令文本」的短命令能给出输出和退出码。
- `scripts/build.sh` 会编 App、编 `gate`，并跑 headless 的 TermCore 测试。

还不可靠，而且之前没有自动化把它们抓住：

- 块状模式读的是终端缓冲区最前面的一屏，不是当前屏幕。长输出会在大约 2 秒后被画成失败，命令可能还在跑。
- 分屏之后，块状输入进的是开窗口时的第一块面板，不是焦点面板。
- API Key 写在 `~/.agent-term/config.json` 明文里。钥匙串开关是关的。README 和旧任务清单写的是钥匙串。
- `gate` 只看命令的第一行，而且没有装任何放行规则。两条 shell 审批会叠成一个弹层，被盖住的那条永远等。
- 读文件的边界曾经用字符串前缀，`/仓库-其它` 会被当成 `/仓库` 里面。这条已经改成路径比较，并由 `scripts/verify.sh` 守住。
- Agent 的工具根目录是本仓库，不是当前面板的目录。
- 界面不用 `TermCore.Workspace`。测试绿不代表窗口上的分屏绿。

`scripts/verify.sh` 现在覆盖纯逻辑。窗口像素、CRT 观感、分隔条手感仍然要人看。

## 产品是什么

agent-term 是 macOS 上的本地终端。一个窗口里跑登录 shell，可以嵌套分屏，旁边有一个要审批的 Agent。使用者是在这台 Mac 上写代码、想让 Agent 读当前工作区并在获准后跑命令的人。界面是 AppKit，终端视图是 SwiftTerm 1.18.0。不引入 Electron。

不做这些事：

- 不换掉 SwiftTerm，不把依赖从 1.18.0 升走来躲开编译错误。
- 不把 `../ppeng-agent-core` 的代码拷进这个仓库。运行时用 `AGENT_CORE` 指向 `@ppeng/agent-loop` 的 `dist/`。
- 不给 Agent 无审批的写文件或联网工具。模型地址上的 HTTP 请求是用户配好的，不算工具联网。写文件和 shell 里的联网必须先经过审批。
- 不做 SSH、远程会话，也不把一次按键同时送进多个面板。
- 不把 `TermCore.Workspace` 接进窗口。那是第三套会话模型。

## 已经交付的行为

文档和代码不一致的地方写在同一条里。

- 手动启动的 `NSApplication`，没有 storyboard。入口在 `Sources/TermApp/main.swift` 末尾。
- 主窗口 identifier 是 `agent-term`。macOS 原生窗口标签是关的。`⌘N` 和 `⌘T` 都是再开一个窗口。侧栏里的「标签」背后多半是一个窗口，不是同一个窗口里的标签页。
- 快速终端是 identifier 为 `quick-terminal` 的浮动面板，快捷键是 Control、Command 和反引号。它有自己的 shell 和 Agent 栏，没有标签栏。
- 默认同时露出左侧标签栏和右侧 Agent 栏。块状模式默认关闭。布局在 `Sources/TermApp/AgentDock.swift` 的 `ShellView`。
- 终端视图是 `LocalProcessTerminalView` 的子类，在 `Sources/TermApp/Learn.swift`。界面不调用 `Sources/TermCore/Session.swift`。
- 登录 shell 默认打开。shell 为空时用 `SHELL`，再空则 `/bin/zsh`，参数 `-l`。`Session` 里的 `zsh -f` 只给 headless 测试用。
- 新面板的目录来自当前面板。`liveDirectory` 用 `proc_pidinfo` 读子进程 cwd。
- `⌘D` 左右分屏，`⌘⇧D` 上下分屏。分隔条可拖，比例夹在 0.15 到 0.85。实现是 `SplitView`，可以嵌套。
- `⌘W` 关闭当前面板。只剩一个面板时关掉窗口。最后一个主窗口关闭时应用退出，并停掉正在跑的 Agent 进程。`⌘⇧W` 直接关窗口。
- `⌥⌘` 加方向键按面板中心移动焦点。`⌘]` / `⌘[` 按视图树切换。`⌘⇧↩` 暂时藏起同级的另一侧。`⌃⌘=` 把分隔比设回 0.5。
- 侧栏默认按项目分组。项目名是从 cwd 向上找到的 `.git` 目录名。也可以不分组，或按今天、昨天、更早。排序按创建时间或最近使用。固定一个标签时，会把它从命名分组里移出。
- 命名分组里的「新建标签」把面板直接加进 `TerminalHost`，并隐藏其它 `TermPane`。这条路径不走 `SplitView`。右键菜单只认窗口的 id，所以这种额外面板的右键打不开。关掉它只是 `removeFromSuperview`，shell 还在。
- `⌘⇧T` 恢复最近关掉的面板，最多留 6 个。
- 选中文字后，如果这次点击没按着 `⌘`，选区会进剪贴板。`http`、`https`、`file`、`mailto` 用系统打开。没有 SSH。
- `⌘F` 查找，`⌘G` / `⌘⇧G` 下一个和上一个。查找走 SwiftTerm 的缓冲区，不限于可见行。
- 非 CRT 主题会尝试打开 Metal，缓冲模式 `perRowPersistent`。失败被吞掉，底栏显示 GPU 或 CPU。
- 内置主题：默认、Nord、Dracula、Tokyo Night、Catppuccin、Solarized、Paper、辐射、琥珀、蓝。`~/.agent-term/themes/*.json` 按文件名变成额外主题，必须有前景色、背景色和 16 色。
- 字体、字号、行高、光标形状、透明度和 Option 作为 Meta 能保存。`⌘=` / `⌘-` / `⌘0` 改字号，范围 9 到 28，重置是 13。缺字形时试 MesloLGS NF。
- CRT 盖在辐射、琥珀、蓝上，不只是辐射。`CRTOverlay` 抓终端视图的位图，再用自己的 Metal 着色器画。着色器里已经有桶形弯曲（曲率 0.20）和光晕。`TASKS.md` 里「弯曲和逐字光晕没做」这句过时了。采样前把终端层透明度临时设回 1。Metal 设备或着色器失败时，层会停在透明度 0，字可能没地方显示。这次没有开窗口证实最后这一句的画面。
- `⌘K` 把焦点放进 Agent 输入框，不会马上跑模型。栏默认就是开的。`TASKS.md` 写「`⌘K` 运行 Agent」，和代码不一致。
- `⌘↩` 发送，`⌥⌘↩` 排队，普通回车换行。模型地址或模型名为空时，发送会改去打开设置。
- `⌃⌘↩` 把选区，或没有选区时 `screenText()` 的结果，截到 4000 字，附到下一次提示。回复只追加到侧栏。
- 每次发送新起一个 `node agent/run.mjs`。父工具是 `read_file`、`list_dir`、`spawn_agent`。子 Agent 另有 `run_shell`，不能再 `spawn_agent`。没有 `write_file`。
- `run_shell` 把命令交给 `gate check`。规则是空的：空命令 `deny`，其它命令按第一行 `ask`。允许之后用 `/bin/zsh -c` 跑原始整段，超时 120 秒。询问阶段没有超时。
- `⌘⇧P` 命令面板。`⌘⇧B` 切换块状界面。块状把命令包成 `{ 命令; }; printf ... __AGENT_TERM_EXIT` 发进 `TerminalHost.shown`。
- `⌘1` 到 `⌘9` 在焦点不是 `NSTextView` 时跳侧栏。终端视图会吃掉这组键。

快捷键表以 README 为日常入口。上面这些是 README 没写全、或写错了的行为。

## 运行与配置

本机是 Apple Silicon、macOS 14、Swift 6.1，只有 Command Line Tools，没有 `xcodebuild`。`swift test` 不可用。不要用裸 `swift build` 或裸 `swiftc` 代替脚本：manifest 链接和重复的 bridging modulemap 都会失败。SwiftTerm 带进来的 argument-parser 插件在这台机器的 Swift 6.1.2 上编不过。

```bash
scripts/build.sh
DYLD_LIBRARY_PATH=.build-direct .build-direct/TermApp
```

`scripts/build.sh` 用 `xcrun swiftc` 编。SwiftTerm 源码默认在 `/tmp/stprobe/repo`，可用 `SWIFTTERM` 改。headless 模块和 UI 模块分开放。测试失败时 App 不会编出来。真正编译的测试是 `Tests/TermCoreTests/Runner.swift` 和 `FeatureRunner.swift`。同目录的 `SessionTests.swift` 和 `FeatureTests.swift` 是 XCTest 副本，脚本不编它们。

`scripts/fix-swiftpm.sh` 是另一条路，让 `swift build --target TermApp` 能过。不要删 `scripts/build.sh`。

配置文件是 `~/.agent-term/config.json`。API Key 现在不在钥匙串里。`Keychain.enabled` 固定是 `false`，因为未签名的调试二进制每次重建都会被登录钥匙串当成新 App。`Keychain.save` 因此直接返回，`Config.encode` 仍把 `modelApiKey` 写进 JSON。Agent 栏的保存路径连 `Keychain.save` 都不调用。加载时，JSON 里的 key 优先，否则读 `AGENT_API_KEY`，再否则读旁边 `ppeng-agent-core/.env` 的 `RAW_AGENT_API_KEY`。

Agent 循环在 `<仓库>/../ppeng-agent-core/packages/agent-loop/dist/`。App 用 `AGENT_CORE` 指向它。node 的当前目录被设成 `ppeng-agent-core`，工具的 root 仍是本仓库。

审批文件在 `~/.agent-term/ask/<一次运行的 UUID>/`。`run.mjs` 写 `<uuid>.req`，App 每 100 毫秒扫一次，允许写 `allow`，拒绝写 `deny`。进程退出后删掉这个目录。`AGENT_GATE` 指向 `.build-direct/headless/gate`。

离线检查，不需要 key：

```bash
node agent/run.mjs echo echo "列出当前目录" "$PWD"
node agent/run.mjs echo echo parallel-sleep "$PWD"
```

## 已知缺陷

每条都对过代码。标了「已复现」的，审计时跑过程序。

1. 块状模式会把还在跑的长命令画成失败。已复现。`TermPane.screenText` 在有选区时返回选区；否则 `getText` 的行号从 0 开始，不加 `yDisp`。6 行终端喂进 20 行再加退出标记后，`getText` 里没有标记，`getLine` 的可见行里有。`pollBlocks` 每 0.25 秒看一次，同一份字符串连续 8 次且没有标记，就把块停掉。退出码仍是 nil，卡片画成红色。进程可能还在跑。
2. 块状命令进 `TerminalHost.shown`，不是焦点面板。`split` 把 root 换成 `SplitView` 时不更新 `shown`。`shown` 仍是第一块，`??` 不会落到焦点。
3. 保存设置或 Agent 栏的模型配置，都会把 API Key 写进 `config.json`。把 `Keychain.enabled` 改成 true 也不够：`encode` 不看这个开关，迁移之后 `save()` 会把 key 写回去。
4. 非 CRT 主题在窗口已经存在时把 `backgroundOpacity` 封到 `min(配置值, 0.78)`。填 1 会存 1，画出来是 0.78。辐射、琥珀、蓝忽略这个字段，并把终端层透明度设成 0。
5. `gate` 只看第一行。批准 `echo ok` 时，同一字符串后面的换行和 `curl` 会由 `zsh -c` 一起跑。前缀规则如果在这之前接上，`git status; rm -rf /` 会被放行。所以现在不要接前缀放行。
6. 审批弹层只留最后一个 id。`spawn_agent` 用 `Promise.all`，两条 ask 会盖住第一条。`waitAsk` 没有超时，被盖住的那次一直等。侧栏没有停止按钮。
7. 工具根目录是含 `agent/run.mjs` 的仓库，不是面板 cwd。提示里写了当前目录，读文件和 shell 并不在那里。
8. 分组加号造出的面板和窗口标签共用一行 UI。右键对不上窗口 id。关闭不 `terminate`。按项目分组建出的行，切回「不分组」后会从侧栏消失，进程还在。
9. `commandBlocks`、对话、排队和审批都挂在唯一的 `App` 上。第二个窗口看到同一份。
10. headless `Session` 是 80×24、`zsh -f`。界面是登录 shell，尺寸跟着窗口。`Screen` 的注释已经承认 OSC 133 的行号会算错。界面的查找、附件和块状模式都没用这个类型。

块输出的纯函数切片已经改掉，不再用「命令字符串最后一次出现的位置」下刀。`printf`、输出里再出现命令、以及上一条命令留下的退出标记，由 `Tests/Logic/blockfeed.swift` 守住。滚动和选区那条（缺陷 1）还在。

## 开发特性

顺序是先让已经露给用户的行为可信，再加新能力。不做「重写架构」这种版本。界面改动要和现在的侧栏同一套：间距、字号字重、对齐、截断、选中和悬停。行为能跑不算做完。

前缀放行不在全文检查之前做。长期记忆不在工作目录改对之前做。不把 `TermCore.Workspace` 接进界面。

### 1. 密钥不进配置文件

- 保存设置和保存 Agent 栏之后，`~/.agent-term/config.json` 里没有 `modelApiKey`。
- 退出再打开，设置里的 API Key 栏仍是原来的值。
- README 和实现说的是同一件事。要么钥匙串开着并且读得回，要么文档不再写钥匙串。未签名调试二进制不能每编译一次就问一次登录密码。
- 验收：保存后 `python3 -c "import json;print('modelApiKey' in json.load(open('$HOME/.agent-term/config.json')))"` 输出 `False`。再打开 App，key 栏还有值。

### 2. 审批对着实际会跑的命令

- `printf 'echo ok\ncurl https://example.com\n' | .build-direct/headless/gate check` 的输出含有 `curl`，并且不是单独的 `ask\techo ok`。
- `git status; rm -rf /` 在任何放行规则下都不能因为前缀 `git ` 被允许。
- 子 Agent 同时交出两条 ask 时，侧栏对两条都能点允许或拒绝。
- 拒绝 `touch ./agent-term-approval-probe && curl -I https://example.com` 之后，探针文件不存在。
- 运行中可以停止。停止后状态回到空闲，这次的 ask 目录不再被轮询。
- 这版不增加可保存的放行规则。

### 3. Agent 使用当前面板的目录

- 面板 `cd` 到一个临时目录，里面放一个标记文件。让 Agent 列出当前目录。
- 回复或过程里有这个标记，没有本仓库的 `Package.swift`。
- 未点允许时，临时目录里仍然只有原来的标记文件。
- 侧栏写明一次发送是一个新进程。这版不保存 agent-loop 的会话存储。
- 父循环如果要跑 shell，走和子 Agent 同一个 gate。

### 4. 块状输出跟这条命令走

- 块状模式跑一条先打印 80 行、再睡眠 3 秒、再打印 `END` 的命令。
- 睡眠的 3 秒里，卡片保持运行中。
- 结束后退出码是 0，能看到超过 40 行时的「还有」提示，并且 `END` 在输出里。
- 终端里选中一行再等待轮询。卡片输出不是那一行选区。
- 分屏后，块状命令进焦点面板。
- 不把 `TermCore.Screen` 整份接进界面，除非块状模式真的改用它，并且删掉现在的字符串猜测。

### 5. 一个窗口里的标签和分屏是同一棵树

- 启动后只有一个 `agent-term` 窗口。`⌘T` 之后窗口数仍是 1，侧栏多一个标签，两个标签里都能输入。
- 再按 `⌘D`。窗口数仍是 1，两个 shell 同时看得见。
- `⌘W` 关掉一个面板，另一个还能输入，对应的 shell 已结束。
- 分组里新建的那一行，右键菜单能打开，关闭会结束 shell。
- 退出再打开。侧栏不显示上次的分组名，除非这版把分组写进文件，并且重新打开后侧栏和文件一致。

### 6. 主题下字看得见，透明度听设置

- 主题选默认，透明度保存为 1。背景不透出后面的内容。
- 主题选辐射。执行 `echo hi`，`hi` 看得见。琥珀和蓝同样看一次。
- CRT 的着色器编译失败时，终端层不再停在透明度 0。
- 着色器里的曲率和光晕保持原样。这版不重写 CRT。

## 自动化验证

能自动化的是不依赖窗口的行为。不能自动化的是要人眼看的质感：CRT 上字是否清楚、分隔条拖拽、悬停和选中、第二个窗口的像素。这台机器没有 `xcodebuild`，做不了 XCUITest。

`scripts/verify.sh` 不重编 SwiftTerm。它做这些事：

- 编译并运行 `Tests/Logic/blockfeed.swift`，锁住块输出切片。
- 编译并运行 `Tests/Logic/tabgroups.swift`，锁住分组的命名、移动和删除。
- 编译并运行 `Tests/Logic/gate.swift`。正确的空规则、前缀匹配要过。`git status; rm` 和换行后的 `rm` 如果仍被放行，打印 `KNOWN`，不把这次运行判失败。特性 2 落地后，这两条必须改成失败条件。
- 如果 `.build-direct/headless` 里已经有上次 `build.sh` 的产物，再跑 `TermCoreTests` 和 `FeatureTests`。
- 用 headless SwiftTerm 喂一个 6 行终端。如果 `getText` 看不到退出标记而 `getLine` 看得到，打印 `KNOWN`。这就是特性 4 要修的读屏问题。
- `node scripts/verify-agent.mjs`：工作区边界（兄弟目录、目录符号链接、文件符号链接）、没有审批目录时不执行、`gate` 缺失、空命令拒绝、写了 `allow` 之后 `printf hi` 会跑。

```bash
scripts/verify.sh
```

整次编译和 App 打包仍走 `scripts/build.sh`。它慢，而且通过不等于窗口行为正确。

调试时先跑 `scripts/verify.sh`。它红了，就是纯逻辑回归。它绿了，剩下的才值得开窗口看：块状长输出、分屏后的块输入、审批弹层、CRT 三个主题、透明度 1。

## 非目标

- 不换 SwiftTerm，不引入 Electron，不做 `.xcodeproj` 或 Interface Builder。
- 不把 agent-loop 的源码拷进本仓库。
- 不给 Agent 无审批的写文件工具或联网工具。
- 不把桶形弯曲和光晕再立成一个从零开始的版本。着色器里已经有，来源是位图采样。
- 不做 SSH，不做广播输入，不做远程会话。
- 不按 `PLAN.md` 把标签、分屏、设置、审批和 Metal 删回去。
- 不把 `TermCore.Workspace`、`Pane` 和 `Session` 接进 App。
