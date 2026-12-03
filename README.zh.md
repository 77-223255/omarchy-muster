# Muster

[English](README.md) · **中文**

在 Omarchy 状态栏里看住你的 coding agent:谁在跑、谁在等你、谁刚干完活 ——
完成时还有提示音和系统弹窗;不要求任何终端复用器,而用了 tmux 或 herdr 时,
点一下也能直接跳到对应的 pane。

- **状态栏图标** —— 每个有会话的 agent 一个标记,按"谁更急"排序(先 blocked,
  再 working)。每个标记按**自己那个会话的状态**着色:blocked 用警示色、working 用
  主题强调色、idle 用状态栏文字色 —— 混在一起也能一眼分清,而不是整条图标全变成
  同一种颜色。标记用的是 **omarchy 品牌字体里带名字的字形**,不是我自己凑的符号。
  不管 bar 是横是竖,图标只占**一个槽位**,
  不会随会话数量变长:从第二个 agent 开始,标记就在这一个槽位里滚过去 —— 横 bar
  左右滚、竖 bar 上下滚 —— 而且首尾相接不留空档(和 omarchy 媒体插件跑长歌名的
  方式一样)。再忙也不会把时钟挤走,而无论跑着多少个 agent,每个都有自己的标记。
  它始终显示;没有会话时是一枚双勾 —— 会消失的图标是点不开的图标。
- **面板**(点图标打开)—— 每个会话一张卡片:agent 的标记 + 它所在的项目文件夹,
  下面一行是状态要说的话(最后一条 prompt;阻塞时则说明是哪一种阻塞 —— 需要授权、
  有个问题、需要登录 —— 以及写入端给的提示)。卡片上不写 agent
  名字 —— 标记说明是谁,文件夹说明在哪。卡片内部永远是同一个灰色,状态体现在
  **边框和标题**上:working 是柔和的主题色呼吸边框,blocked 用警示色,idle 不变。
  没有计时器:面板只回答"有没有在跑、要不要我去看"。
- **提醒** —— 一次运行结束时响一声 + 发一条 Omarchy 通知;点通知会聚焦到那个终端,
  如果会话在 tmux 或 herdr 里,还会切到它所在的 pane。
  面板里**左键点卡片**同样聚焦到那个终端,**右键点卡片**则按需触发同样的提醒,
  通知标题会带上 `test`,不会和真实完成混淆。

## 截图

![面板:一张带消息的阻塞卡片、两个进行中的会话和一个空闲会话](preview.png)

只有这一张,同时就是市场列表卡片:只有面板本身,从真实 1:1 截图里裁出来,放在透明画布
上,背后什么都没有。里面的四条 session 是合成记录,不涉及真实工作内容。

## 状态是怎么来的

**只认记录(records)。** agent 每个会话写一个小 JSON 文件,插件只监听那个目录。
状态从不来自窗口标题或进程列表,也没有规则引擎 —— 没有任何会猜错状态、或者悄悄
失效的东西。(写记录时会沿父进程链查一次窗口 id,但那只是为了让点击能聚焦到
正确的终端,从不参与判断状态。)自带的 pi 桥接上报精确的 `working` / `blocked` / `idle`,外加一个
`completedRuns` 计数器,让"刚跑完一次"不可能被漏掉。

所以接入别的 agent 同样是精确的:写记录即可,见下面的「接入其它 agent」。

## 安装

```bash
# 1. 安装 shell 插件
omarchy plugin add https://github.com/77-223255/omarchy-muster.git --enable
omarchy plugin enable shienze.muster left     # 如果上面没加 --enable,这里选位置

# 2. 装 pi 桥接:把插件自己的文件加进 ~/.pi/agent/settings.json
#    "extensions": ["~/.config/omarchy/plugins/shienze.muster/pi/muster.ts"]

# 3. 体检:它依赖的每个外部命令都会检查一遍
~/.config/omarchy/plugins/shienze.muster/bin/muster-doctor
```

`extensions` 里这一条是推荐的装法:它直接指向插件自己的文件,所以
`omarchy plugin update shienze.muster` 会就地更新桥接,而卸载插件也不会留下悬空链接。

老的软链方式仍然可用:

```bash
ln -sfn ~/.config/omarchy/plugins/shienze.muster/pi/muster.ts \
        ~/.pi/agent/extensions/muster.ts
```

唯一要注意的是:`omarchy plugin remove shienze.muster` 会删掉目标文件,在
`~/.pi/agent/extensions/` 留下一个坏软链,需要你自己删掉。

桥接要**重启 pi** 才会加载。改 `.qml` 是热重载的,但 `Model.js` 是 QML 缓存的库,
和 IPC 目标一样要 `omarchy restart shell` 才会更新。

### 从源码目录开发

`omarchy plugin add` 已经会在 `~/.config/omarchy/plugins/shienze.muster/` 留下一个
完整的 Git checkout(带 `origin` remote),直接在那里改就行:保存 `.qml` 就热重载,
也能像别的 clone 一样开分支、提交、推送。`omarchy plugin update shienze.muster`
会把上游的新提交拉进这个目录。

如果你想改自己另外放的 checkout,就用软链把插件路径指过去 —— shell 会跟随软链,
插件 id 仍然来自 `manifest.json`:

```bash
ln -sfn ~/Projects/omarchy-muster ~/.config/omarchy/plugins/shienze.muster
omarchy-shell shell rescanPlugins
omarchy plugin enable shienze.muster left
```

## 卸载

```bash
# 1. 移掉 pi 桥接:删掉 ~/.pi/agent/settings.json 的
#    "extensions" 数组里那一条 —— 如果是软链装法,则删掉链接
rm -f ~/.pi/agent/extensions/muster.ts

# 2. 移除 shell 插件(会删掉状态栏条目和插件目录)
omarchy plugin disable shienze.muster
omarchy plugin remove shienze.muster

# 3. 删掉它读的会话记录
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/muster"
```

`omarchy plugin remove` 只做两件事:删插件目录、删 `~/.config/omarchy/shell.json`
里的那条条目。Omarchy 自己的通知状态在
`~/.local/state/omarchy/notifications/`(`live.json`、`history.json`、
`quiet.json`);想清掉 toast 历史和勿扰/稍后提醒状态就一起删。如果你是上面那种
"软链 checkout"的装法,改成删软链和你的 clone:

```bash
rm -f ~/.config/omarchy/plugins/shienze.muster
rm -rf ~/Projects/omarchy-muster
```

除了 `~/.config/omarchy/` 和 state home,它不写任何文件;也不会在你不知情的情况下
覆盖用户配置(改设置只有你在面板里点)。state home 是 `$XDG_STATE_HOME`(默认
`~/.local/state`),插件在其中创建 `omarchy/muster/sessions` 与 `omarchy/muster/marks`
——如果 `omarchy` 或 `~/.local/state` 还不存在也会一并创建。卸载插件不会删除这些状态,
上面的卸载步骤会。(完成提醒还会让 omarchy 自己的通知服务弹一条 toast,而那个服务的
状态留在 `~/.local/state/omarchy/notifications/`;本插件不会把 prompt、消息、会话名
或工作目录发过去,只发 agent 标签、一个固定的状态词,以及点击要用的窗口 id。)

**隐私。** record 里包含最后一条用户 prompt 和工作目录。这些状态只留在本机,
不会离开这台机器。`sessions/` 目录及其中的 record 都以仅属主可读的权限创建
(`0700` / `0600`),其他本地用户读不到;想核对权限可以运行 `muster-doctor`。
写入端也不会把任何用户文本当作命令行参数——进程的命令行在运行期间对任何本地用户
都是可读的(`/proc/<pid>/cmdline`)。`bin/muster-report` 把 prompt、blocked 详情、
name 和工作目录都从文件描述符读进来(`--prompt-fd`、`--message-fd`、`--name-fd`、
`--cwd-fd`),再用 `jq --rawfile` 交出去:命令行里只会出现 `/dev/fd/N`,不会出现值
本身。没有 `--name` / `--cwd` / `--prompt` / `--message` 这种退路,它们会直接被
拒绝。凡是会进入命令行参数的值都被限制成携带不了文本的形状:`--agent` 和
`--session` 用来决定 record 文件名,限制在纯 id 字符集(`[A-Za-z0-9._-]`);
`--pid` 必须是数字(它会进入 bash 算术);`--window` 只能是 `auto`/`none`/十六进制
地址;`--state` 只能是四个状态词;`--kind` 只能是 `permission`/`question`/`auth`
(或空);`--herdr-pane` 最多 64 字符;`--tmux-pane` 只能是
`%` 加数字(不在 tmux 里时可以留空);`--herdr-socket` 和 `--tmux-socket` 只能是
绝对路径,每段只允许 `[A-Za-z0-9._-]`,不能有空段、`.` 或 `..`。socket 不合形状
会被丢掉而不是报错:跳转退回默认服务器。
路径也按同样标准 vetting:本插件在 state home 之下创建的每一个组件都必须是由你
拥有的真实目录,所以别人在 `…/omarchy/muster` 埋一个软链接无法把 sessions 目录
整体搬到别处。写入端以只读方式锁住该目录(而不是使用可预测的锁文件),并把每条
record 由同一次打开独占创建并写入(`O_EXCL`)之后再原子改名——
同用户的写入者无法通过预埋软链接把写入重定向到另一个文件;shell 侧的 mark SVG
也是同样的写法。每个字段都有上限(prompt/message 240 字符、name 80、cwd 1024),
所以一条 record 不会超过读取端接受的 64 KiB;相邻的 mark SVG 也是这样写入:
逐层进入目录并在进入后重新校验,才暂存与发布。被 kill 的 agent 留下的 record
会在下次 shell 启动时(超过一周后)被清除,被中断写入留下的暂存文件一小时后清除。

读取端不信任 record:它拒绝跟随符号链接、拒绝任何非普通文件,并且每次最多
只读 64 KiB。因此一个 agent 写下的 record 既不能让 shell 转去读别的文件,
也不能让它在特殊文件上阻塞,更不能让它无上限地占用内存。上面的 `quiet.json`
读取遵循同一条规则:只在要响之前读、只读属于你的普通文件、读取有上限——文件缺失、
读不了或格式不对都按「不静音」处理,坏掉的状态文件绝不吃掉一次提醒。

## 通知内容

提醒默认不带正文——只写 agent 和状态,不写 prompt——因为文本仍会经过
`omarchy-notification-send` 的命令行(可从 `/proc/<pid>/cmdline` 看到),
通知引擎还会把 summary 和 body 存进 `~/.local/state/omarchy/notifications/`
下的历史里;放进提醒就会被读到、也会留在磁盘上。带正文的版本是部件设置里的
`notifyContent`(默认关闭,由 manifest schema 暴露),需要显式开启,不是隐藏的改代码。

提醒把发送者标成 `Muster`,所以当前 Omarchy 通知引擎会按应用分组、应用勿扰和
按来源的稍后提醒,并保留历史。(发送器默认的 `omarchy-action` 是留给 Omarchy
自己的操作确认 toast 的:它会绕过勿扰,并在静音时被丢弃。)状态图标用 `--image`
发送;新引擎的 `-i` 是主题图标名,不是文件路径。

声音跟随的是 **shell 自己的静音规则**,而不只是 toast:开着勿扰时不响(shell 把它
写在 `~/.local/state/omarchy/notifications/quiet.json`;提示音只在**要响之前**用一次
有上限的 `bash` 读取这个文件,从不监听——那个路径上的 FIFO 或软链不能有机会卡住
长驻的 shell),焦点屏上有真正的全屏窗口时也不响——那种情况下 shell 同样会静音通知
卡片。被门控的只有声音;卡片弹不弹仍然由 shell 决定,而 `hyprctl` 失败一律按
「没有全屏」处理,绝不让一个坏掉的工具吃掉一次提醒。

同一个会话重复结束会**就地更新自己那张卡**,而不是再叠一张:发送时用 `-p` 把引擎
给的 id 读回来,下次提醒再用 `-r` 交还给它;键是会话的 record,而不是 pid。更新失败
时会忘掉这个 id,把这次提醒当作新卡重试一次——发送端的偶发故障不会让那个会话从此
永远静音;整个发送还有看门狗和一个小队列兜底。

## 用法

| 位置 | 操作 |
|------|------|
| 状态栏图标 | 左键 = 开面板,中键 = 测试提醒 |
| 面板卡片 | 左键 = 聚焦该会话的终端,右键 = 发测试提醒 |
| 面板按键 | `j`/`k` 移动,Enter 聚焦选中卡片,`t` 对选中卡片发测试提醒,Esc 关闭 |
| IPC | `omarchy-shell shienze.muster <open\|close\|toggle\|test\|focus\|status>` |

```bash
omarchy-shell shienze.muster status | jq '.details[]'
# {"agent":"pi","state":"working","folder":"tiny-model-primitives",
#  "pid":835161,"completedRuns":3,"window":"0x601dc3f347b0","pane":"","herdrSocket":"",
#  "tmux":"%3","tmuxSocket":"/tmp/tmux-1000/default"}
```

`focus` 不打开面板直接跳过去——跑的就是卡片左键那套代码——可以给 `status` 里的下标,
也可以给它跳转用的地址,所以绑个快捷键也能用:

```bash
omarchy-shell shienze.muster focus 0        # status 里的第一个会话
omarchy-shell shienze.muster focus w1:p2    # 那个 herdr pane 里的会话
omarchy-shell shienze.muster focus 0x601dc3f347b0
```

IPC 跳转做了限流:每秒最多一次 —— 这个方法和测试提醒一样,任何同用户进程都能调,而每次
跳转都要起一个 shell。面板里卡片自己的左键点击不受此限。

## 设置

只有两个开关,面板里可以点,也存在 `~/.config/omarchy/shell.json`:

| 键 | 默认 | 含义 |
|-----|---------|------|
| `soundEnabled` | `true` | 运行结束时响一声 |
| `notifyEnabled` | `true` | 运行结束时发系统通知 |

其余参数**刻意写死在代码里** —— 一个因为某个歪设置而悄悄不响的部件,比一个需要
改一行代码才能调的要糟得多。服务常量在 `Service.qml` 顶部,两个声音常量在
`Chime.qml`:

| 常量 | 值 | 含义 |
|----------|-------|---------|
| `refreshIntervalSec` | `2` | 备用扫描间隔;装了 `inotifywait` 后新记录会立刻出现 |
| `staleAfterSec` | `120` | 多久没心跳就忘掉一条记录(桥接每 30s 心跳一次) |
| `debounceMs` | `2000` | 多个会话同时结束只提醒一次 |
| `soundFile` | freedesktop `complete.oga` | |
| `soundPlayer` | `paplay` | `pw-play` / `mpv` 也行 |

## 动效

面板内容以一小段淡入 + 6px 上浮出现(卡片之间错开 ~30ms,整段不超过 250ms),状态变化时
边缘与标题是交叉淡变而不是硬切。所有时长都走 shell 的 `Style.duration()`,所以
`omarchy toggle animations off` 会把它们全部变成瞬时切换 —— 包括 working 卡片边缘的
呼吸。面板关着的时候没有任何动画在跑。

## 语言

面板、状态栏提示和提醒文案会跟随 **Setup › Region › Language** 里选的语言实时变化,
和 shell 自己的字符串一样:目录在 `i18n/`,通过 shell 的 `Commons.Translations` 读取,
缺条目就回退到英文。目前随插件发布英文和简体中文(`zh-CN.json`)。加一门语言就是加
一个扁平的 JSON 文件,文件名用 Omarchy 的语言代码(`da.json`、`pt-BR.json` ……
`$OMARCHY_PATH/default/i18n/locales.json` 里是全部五十种)。agent 名、产品名、
`Muster` 品牌和路径不翻译,状态词翻译的是含义而不是拼写。`tests/security.py` 会把各
语言目录互相对齐(同样的键、同样的 `%1` 占位符、不允许空值),也会检查 QML 里真正
用到的键是否都在 `en.json` 里。

`manifest.json` 里的插件名和描述不翻译:那是 shell 的插件列表,不是本插件的文案。

## 记录契约

每个会话一个 JSON 对象,放在
`$XDG_STATE_HOME/omarchy/muster/sessions/`(默认 `~/.local/state/...`),文件名以
`.json` 结尾即可。写入要原子(临时文件 + `rename`),并定期重写一次当心跳。

| 字段 | 说明 |
|-------|-------|
| `schemaVersion` | `1` |
| `agent` | 必填;任何 id 都行,omarchy 自己的别名(`claude-code`、`oh-my-pi`、`cursor`…)会归并到规范 id |
| `sessionId`、`name`、`cwd`、`project` | 身份与显示;`project` 默认取 `cwd` 的最后一段;各字段有上限(name 80、cwd 1024、project 256、prompt/message 240) |
| `state` | `working` \| `blocked` \| `idle` \| `unknown` |
| `kind` | `permission` \| `question` \| `auth`;仅 `blocked` 有意义 —— 表示卡片在等授权、等回答还是等登录。其它状态下为空;`blocked` 上报不带它就会清掉。 |
| `message` | `blocked` 时显示 |
| `lastPrompt` | 显示在卡片上 |
| `pid` | 归属进程;也是去重依据(同 pid 的多条只留最新) |
| `windowAddress` | Hyprland 窗口地址;让通知被点击时能聚焦那个终端 |
| `herdrPane` | herdr pane id;点击时切到那个 pane(最多 64 字符) |
| `herdrSocket` | herdr 服务器 socket(绝对路径,来自 `$HERDR_SOCKET_PATH`);空 = 默认会话。用了 `herdr --session work` 这种命名会话就必须有它,否则点击会打到默认服务器 |
| `tmuxPane` | tmux pane id(`%3`);点击时选中窗口和 pane,并把已连接的客户端切过去 |
| `tmuxSocket` | tmux 服务器 socket(绝对路径,来自 `$TMUX`);空 = 默认服务器 |
| `updatedAt` | 毫秒时间戳;决定过期(`staleAfterSec`) |
| `completedRuns` | **提醒的触发器** —— 每完成一次运行就 +1 |
| `seq` | 单调递增的写入计数,用来在两条同 pid 记录里挑最新的 |

两个 socket 字段都按同一条绝对路径规则校验。写入端继承来的值也会重新校验;不合形状
就存成空,而不是让整次写入失败。

提醒看的是 `completedRuns` **增长**,而不是状态变化 —— 所以哪怕一次很短的运行在
两次扫描之间就 `working → idle` 过去了,也照样会响,且只响一次。

## omarchy 自带的 agent

`omarchy default agent` 接受的 22 个 agent id(外加它的 `local` 项)全部按名字
认识,同时也接受这个命令自己就会归并的写法:`claude-code`、`oh-my-pi`、`open-code`、
`cursor`、`github-copilot`、`gemini`、`gemini-cli`、`antigravity`、
`antigravity-cli`、`kimi-code`、`qwen-code`、`deepseek`、`deepseek-harness`、
`minimax`、`minimax-code`、`kilocode`、`kilo-code`、`devin-cli`、`ampcode`、
`openrouter`、`muse-code`、`musecode`;另外还有几个只有本插件会归并的:`anthropic`、
`openai-codex`、`pi-coding-agent`、`cursor-cli`、`google-antigravity`,以及已经退役的
`kiro`、`command-code`、`cmdc`。用这些写法写的记录会归并到规范 agent,不会变成
第二个。`gemini` 及它的旧写法归并到 `agy`:omarchy 用 Antigravity 取代了 Gemini CLI,
同样把旧写法指向它,标记和名字也跟着走。

id 和别名就是 `Model.js` 的 `AGENTS` 与 `ALIASES` 两张表,它们镜像
`omarchy default agent`(`/usr/share/omarchy/bin/omarchy-default-agent`)打印出来的
那份清单。标记是 `/usr/share/fonts/omarchy/omarchy.ttf` 里带名字的字形
(U+E900–U+E923),外加 Copilot 的 Nerd Font 字形;`tests/security.py` 负责把两张标记
表互相对齐。

`kiro-cli` 和 `commandcode` 已经不是可选默认项,但字体仍保留它们的字形(U+E914、
U+E91A),用它们写下的记录照样能画出标记;`goose`、`mistral`、`phantombot` 正相反,
有字形(U+E913、U+E915、U+E91B)却没有对应的 default-agent id。`local` 只有名字:
omarchy 自己画 `local.svg`,Muster 只显示 "Local model",不带标记。`grok` 仍叫
"Grok",尽管菜单的 `install.ai.cli.grok` 行写的是 "Grok Build" —— 那个命令还叫它
"Grok"。

其它 id 也能用,只是以自己的 id 显示(没有标记,除非你给它一个)。加一个 agent
就是在 `Model.js` 顶部的 `AGENTS` 表里加一行,填上 omarchy 给它的码点;想让它出现在
完成 toast 上,再在 `Service.qml` 的 `markScript` 里加一行 —— toast 的图标就是按 id
生成的那张 SVG。`tests/security.py` 会比对这两张表,只加一处会直接让测试失败,而不是
留下一个画不出来的标记。

## 接入其它 agent

不是 pi 的 agent,一律用 `bin/muster-report` 上报:

```bash
report=~/.config/omarchy/plugins/shienze.muster/bin/muster-report

$report --agent claude --session "$SESSION_ID" --state idle --completed  # 响一声 + 弹窗
$report --agent claude --session "$SESSION_ID" --state blocked --kind permission  # 等授权
```

`$report --help` 会列出全部选项,包括从描述符读值和复用器覆盖项。所有原本要打字的
参数都从文件描述符传入——`--prompt-fd`、`--message-fd`、
`--name-fd`、`--cwd-fd`,不走参数:进程命令行在运行期间对本地用户可读
(`/proc/<pid>/cmdline`)。`0` 就是 stdin,其他描述符也行,here-string
(`3<<<"$TITLE"`)是最短写法。工作目录默认就是调用者的 `$PWD`,只有当 agent 运行在
别处时才需要 `--cwd-fd`。

它会用 `--pid`(默认 `$PPID`)沿进程链在 Hyprland 窗口列表里找到你所在的终端,
所以"点通知聚焦终端"不需要额外配置。复用器会把 pane 从窗口里藏起来:pane 的进程
要么祖先里根本没有窗口(herdr 的父进程是 `herdr server` 守护进程),要么窗口属于服务器
而不是 pane。在 herdr 里记录会带上 `$HERDR_PANE_ID` 和 `$HERDR_SOCKET_PATH`;
在 tmux 里会带上 `$TMUX_PANE` 和 `$TMUX` 里的 socket,于是点击时既切到那个 pane,
也聚焦到终端窗口。包装脚本知道得更清楚时,可以用 `--herdr-pane`、`--herdr-socket`、
`--tmux-pane`、`--tmux-socket` 覆盖。
于是 Claude Code 的 `Stop` hook 只要一行:

```jsonc
// ~/.claude/settings.json
{ "hooks": { "Stop": [ { "hooks": [ { "type": "command",
  "command": "~/.config/omarchy/plugins/shienze.muster/bin/muster-report --agent claude --session \"$CLAUDE_SESSION_ID\" --state idle --completed" } ] } ] } }
```

### omarchy 提供了什么、没提供什么

**没有**一个统一的 agent 状态钩子可接。相邻的有下面这些:

- `omarchy agent` 启动默认 agent 时,会给每个它开出来的窗口打上 class
  **`org.omarchy.agent`**(故意所有 agent 共用,给窗口规则和主题用)。这是一个
  可靠的"这是 omarchy 启动的 agent 窗口"信号,但它不告诉你**是哪个** agent、
  也**不知道在不在跑** —— 而且 `--inline` 会绕过它。
- `omarchy agent logo <id>` 会打印 agents 面板给这个 id 用的 SVG 标记路径(面板
  没有对应资源时退回 `local.svg`)。面板的资源集只覆盖大约 30 个 id,`pi`、`omp`、
  `ori`、`crush`、`freebuff`、`kilo`、`amp` 都没有 —— 这就是图标用的是字体的具名
  字形,而不是那些 SVG 的原因。
- `omarchy agent resume` 会安排下次登录(或每次登录)时恢复会话,它恢复的是会话,
  不报告实时状态。
- `~/.config/omarchy/hooks/<event>.d/` 只是生命周期钩子:`battery-low`、
  `font-set`、`post-boot`、`post-update`、`pre-refresh-pacman`、`theme-set`。
  没有一个会在 agent 活动时触发。
- Omarchy 现在会安装 herdr 的 agent 集成(`omarchy-agent-integrate-herdr`),于是
  它装好的 agent 会把生命周期状态报给 herdr;这些状态住在 herdr 里
  (`herdr agent list`),不在 shell 能读的文件里。它告诉 herdr 每个已集成会话的
  状态,但不能替代状态栏部件:Muster 仍然需要自己的 record。
- `omarchy-agent-usage-<agent>` **确实是**统一插件接口,但那是**额度**:一个
  agent 一个采集器,写一条 `omarchy.agents` 读的 JSON 记录。本插件刻意照它的
  形状做"状态"。

所以状态只能由 agent 自己报:它有 hook 就用 hook(Claude 的 `Stop`、Codex 的
`notify`、pi 的扩展 API),没有就套一层 wrapper。汇入口都是上面那一行命令。

## 安全检查

`python3 tests/security.py` 是依照
[agent-security-playbook](https://github.com/77-223255/agent-security-playbook)
做的对抗性测试。它只用临时的 state home,从不碰已安装插件的 record。检查分几类:

- 静态工具:shellcheck、semgrep、gitleaks、qmllint,装了 Omarchy 时再加上
  `omarchy plugin validate`;
- 写入端与读取端:恶意 umask 与权限修复、符号链接/FIFO/超大 record、argv 与算术
  注入、锁并发与超时、一万个文件的列表风暴,以及 QML 里逐字的读、建目录和 mark 脚本;
- 提示音与发送端:quiet 标志读取的形状和基于 HOME 的路径、8 秒看门狗与 16 项队列,
  以及 `-p`/`-r` 的失败重试;
- 文案目录对齐:两份 `i18n/` 目录的键和 `%1` 占位符必须一致,QML 用到的键必须都在
  `en.json` 里;
- socket 校验三表联动:同一组接受/拒绝用例分别跑 bash 的 `socket_path_ok`、
  `pi/muster.ts` 的 `socketPath` 和 `Model.js` 的 `safeSocketPath`。

机器能渲染时,还会在 Wayland 会话里跑 `omarchy agent look plugin`,任何 QML 错误都算失败。

`python3 tests/click-targets.py` 是针对真实桌面的另一套测试:分别造一个普通终端、
一个 tmux pane、一个 herdr pane 的会话,调用 `focus`(也就是卡片左键和通知点击跑的
那段代码),再检查是不是真的跳过去了。缺工具就跳过,跑完会把记录、tmux server、
herdr 会话全部清掉;`--only tmux` 只跑一个,`--keep` 保留现场。herdr 那边之前用 `--`
传 pane id(它的参数解析器直接 exit 2),配合 `|| true` 让每次 herdr 跳转都静默失败
——就是这套实机测试抓到的。

## 依赖

无构建步骤、无包管理器、运行期不联网。语言是宿主定的,不是选的:omarchy 的状态栏
部件/服务必须是 QML,pi 扩展必须是 TypeScript。

| 部分 | 语言 | 依赖 |
|-------|----------|-----------|
| `Service.qml`、`BarWidget.qml`、`Panel.qml`、`Record.qml`、`Chime.qml` | QML | omarchy shell(Quickshell、Qt 6),以及 `muster-doctor` 会逐项检查的系统命令 |
| `Model.js` | JavaScript(QML 引擎) | 无 |
| `pi/muster.ts` | TypeScript | pi 自带的 Bun 运行时;只用 node 内置模块,零 npm 依赖 |
| `bin/muster-report` | Bash | `jq`、`flock`、`awk` 和 coreutils |
| 提醒 | — | `paplay`(或 `pw-play`/`mpv`)和 `omarchy-notification-send` |

`bin/muster-doctor` 就是完整的依赖清单:它会把上面这些部件调用到的外部命令逐项
检查(`--json` 给机器读),必需项缺失时以非 0 退出。没链接 pi 桥接只算"可选",
不算缺失 —— 桥接只有用 pi 才需要。

用 Rust 在这里没有收益:它既当不了 Quickshell 插件,也当不了 pi 扩展,编译型组件
只能是"一个带 socket 的独立守护进程"(正是本插件要避免的重东西),或者替换掉一个
在 omarchy 上本来就有的 `jq`+`flock` 脚本。

## 刻意不做的事

去检测那些什么都不上报的 agent(抓窗口标题、嗅探进程)。这个东西写过、能用,代价
是 ~700 行加一个规则引擎 —— 因为终端外面的部件看不到 pane 内容;而且一个进程托管
多个窗口的终端(ghostty 单实例、kitty)会让 `pid → 窗口` 产生歧义,光凭标题匹配
证明不了什么。接入新 agent 的正解是给它写 hook。哪天真想要自动检测,**省钱的版本**
是拿 omarchy 自己的 `org.omarchy.agent` class 当闸门(而不是嗅探进程),而且它应该
是独立的小插件,不该塞进这里。

## 文件

| 路径 | 作用 |
|------|---------|
| `manifest.json` | 插件清单(`service` + `bar-widget`) |
| `Service.qml` | 单例:监听记录、排序会话、触发提醒 |
| `Chime.qml` | 完成提示音:静音规则、全屏探测、看门狗与队列 |
| `BarWidget.qml` | 状态栏图标、设置推送、IPC |
| `Panel.qml` | 会话面板和两个开关 |
| `Record.qml` | 单条记录的文件监听 |
| `Model.js` | 记录归一化、排序、agent 名字与标记 |
| `i18n/en.json`、`i18n/zh-CN.json` | 插件自己的文案,每门 Omarchy 语言一个扁平目录 |
| `pi/muster.ts` | pi → 记录 桥接 |
| `bin/muster-report` | 给其它 agent 的记录写入器 |
| `bin/muster-doctor` | 依赖体检 |
| `tests/security.py` | 来自 playbook 的对抗性安全检查 |
| `tests/click-targets.py` | 三种跳转目标的实机测试:窗口、tmux pane、herdr pane |
| `preview.png` | 面板截图,同时是市场列表卡片 |
| `docs/submission-body.md` | 提交 issue 的正文 |
| `docs/marketplace-submission.md` | 如何提交那个 issue |

## 排查

```bash
omarchy-shell shienze.muster status | jq '.details[]'   # 部件当前看到什么
~/.config/omarchy/plugins/shienze.muster/bin/muster-doctor   # 依赖
journalctl --user --since "5 min ago" -o cat SYSLOG_IDENTIFIER=omarchy-shell | grep -i muster
omarchy-shell shienze.muster test                        # 验证提醒链路
```

- **图标一直是暗的**:没有记录在写。跑一个 agent,或者用 `muster-report` 手写一条。
- **崩溃后会话还挂着**:最后一次心跳起 `staleAfterSec` 之后它会自动消失。
- **没有声音**:`command -v paplay`,并检查面板里的 *Completion sound* 开关。
- **改完代码 IPC 函数不见了**:`omarchy restart shell`。

## 许可

MIT —— 见 [LICENSE](LICENSE)。
