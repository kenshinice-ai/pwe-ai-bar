<div align="center">

# PWE AI Bar

**你所有 AI 编码工具的额度，收进菜单栏那 22 点。**
但它的本职是在该你出手的那一刻找到你。

[![下载](https://img.shields.io/badge/下载-最新版本-0E1729?style=flat-square)](https://github.com/kenshinice-ai/pwe-ai-bar/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B-A16207?style=flat-square)](#装)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-A16207?style=flat-square)](#装)
[![许可](https://img.shields.io/badge/许可-MIT-0E1729?style=flat-square)](LICENSE)

*PWE · 天域出品*

[English](README.md) · **简体中文**

<img src="docs/menubar-zh-Hans.png" alt="菜单栏读数" width="258">

<img src="docs/panel-zh-Hans-dark.png" alt="面板，深色" width="330"> <img src="docs/panel-zh-Hans-light.png" alt="面板，浅色" width="330">

<sub>中英双语，跟随系统或在应用内切换。面板是作者本机的真实用量（1.8.0，2026-12-30）；菜单栏那一条是 app 自己画的样例数字。</sub>

</div>

---

## 装

```bash
brew install --cask kenshinice-ai/tap/pwe-ai-bar
```

或者从 [pwestudio.site/aibar](https://pwestudio.site/aibar) 下载 `.dmg`。
两者是同一个文件，已由 Apple 签名并公证 —— **打开不会有安全提示**，
不需要右键「打开」，也不用去隐私设置里放行。如果你手上那份会弹警告，那份不是我们发的。

需要 **macOS 13 或更新版本，Apple Silicon 机型**。没有 Intel 版本。自动测试跑在 macOS 15 上；13 和 14 没有自动测试。

**界面中英双语**，设置里可切换。默认跟随系统 —— 但跟随系统未必对：
很多人是有意把 macOS 设成英文的，只跟随系统他们就永远看不到中文界面，所以两个选项都在。

已经登录 Claude Code 的话，应用直接复用那个登录 —— 不用重新输账号，也不会弹钥匙串授权框。
为什么不用，见下面「它不问你要密码」。

**卸载。** 开过「知道 Claude 什么时候在等你」的话，先在 **设置 → 工具** 里关掉它。
然后运行 `brew uninstall --cask pwe-ai-bar`，或者把 app 拖进废纸篓。
钩子写在 Claude Code 自己的设置里，删掉 app 不会带走它们。

---

## 它做什么

### 看板

- **Claude Code** 五小时与周窗口的真实百分比，来自 `/api/oauth/usage`；模型独立额度分开列；有预付余额时也显示
- **Codex** 额度，读它自己的 app server，零凭据；也显示账户拿到的免费重置次数和过期日，以及剩余 credits
- 当前会话的上下文占用
- 另外五家只读接入（见下表）
- **战绩页**：按 API 目录价折算的等效成本、按档位算的回本倍数，按模型、项目和日期看，日期区间可调。它就是面板里的一页
- **分享卡片**：把回本做成一张图，可以拷贝、存成 JPEG 或 PDF，也可以走系统的分享菜单。图在本机生成，不带项目名，金额可以不显示

需要你动手的事放在最上面，按钮就在旁边：Claude 在等你回话，或者登录该续了。
额度行的顺序固定，不跟着数字变；底部一个按钮，既写着数字是多久以前的，也负责重新读一次。

<img src="docs/settings-zh-Hans.png" alt="设置的「显示」页，上面是菜单栏的实时预览" width="520">

<sub>设置分四页。「显示」页最上面那一条，就是菜单栏将会显示的样子；图里的数字是样例。</sub>

### 续航仪

面板最上面是倒计时条，下面那个最大的数字只回答一个问题：**按这个节奏，到不到得了重置。**

Codex 报整数百分比，Claude 报到 0.1%，长时间的平台期是常态。误差不是可以抹平的高斯噪声，是量化 ——
所以这里没有回归、没有 EWMA、也没有卡尔曼，它们都在平均一个不存在的 ε。
取而代之的是两条界，跨度 *S* 小时：

```
rate.low  = max(0, Δp − s) / S        Codex 的 s 是 1，Claude 的是 0.1
rate.high = (Δp + s) / S
```

一个式子，三个想要的性质。平台期只给上界，于是有续航的**下**界 ——
可以说「至少还能跑这么久」，并且这句话是真的。单级跳的下界必为零，
于是一步永远不能宣布你会用尽。爆发随 *S* 增长自行衰减。
不确定性的出口就是区间的宽度，不需要另设置信度参数。判决共七种，各有颜色档。

完整规格：[docs/FORECAST_ENGINE_SPEC_2026-09-06.md](docs/FORECAST_ENGINE_SPEC_2026-09-06.md)

### 哨兵

看板那部分市面上已有十几个实现。真正值得为之装一个东西的是这部分：

- **额度重置了** —— 到点主动告诉你可以继续干活
- **Claude 在等你回话** —— 权限确认卡住时，菜单栏让位、通知弹出
- **离座推手机** —— 超过五分钟没碰键盘，提醒转发到 ntfy / Bark

会话事件需要装 hook：打开 **设置 → 工具 → 知道 Claude 什么时候在等你**。三个钩子以合并方式写进
`~/.claude/settings.json`，**不覆盖你已有的配置**，动手之前先校验并留一份逐字节备份；
配置损坏、不可读或是符号链接时停止安装。重复安装不会重复添加。

| 钩子 | 作用 |
|---|---|
| `Notification` | Claude 停下来等你 → 菜单栏让位、通知弹出 |
| `UserPromptSubmit` | 你回复了 → 几秒内清掉等待状态，而不是等这一轮结束 |
| `Stop` | 任务完成 → 离座时才提醒 |

`UserPromptSubmit` 不记录任何文本 —— 它的载荷就是你刚敲进去的东西，
而这个事件只需要终结等待状态。批准权限时没有事件可收，所以有会话在等的时候，
app 会看那个会话自己的日志，包括它的子代理的：命令开始跑、被拒绝或者跑完，等待就结束。
Claude Code 不说是哪条命令在提问，所以同时有几条时，要等它们都有了结果。

---

## 它不问你要密码

macOS 的钥匙串授权是按「条目 × 程序」给的。Claude Code 用 `/usr/bin/security` 创建自己的登录记录，
所以这条记录认这个工具 —— 而本应用正是通过同一个工具、用 Claude Code 自己用的那条命令去读。
**于是全程静默**：不弹框、不需要「始终允许」，升级之后、Claude Code 重新登录之后也不用再授权。
代价是一次约 20ms 的子进程，而且只在记录被写过、或距上次读取超过五分钟时才跑。

**它只读。** 应用从不续期这个登录，也从不写这条记录。1.4.0 及更早的版本两件都做，而且真付出过代价：
2026 年 9 月 8 日，某台机器上三次续期写不回去，那台机器的 CLI 只能重新登录。只读的代价写在下面「装之前先看」。

令牌只发往 `api.anthropic.com`，不去别处。**没有统计、没有崩溃上报、不需要任何账号。**另外的请求只来自更新：打开「自动安装新版本」或点「检查更新…」之前不会发出。它们发往 `pwestudio.site`，取版本清单；开关打开时，每天还取一次最新的模型价格。请求里带应用名、版本号，以及和所有网页请求一样的系统语言设置。

诊断命令一律不打印令牌、账号标识或服务器正文：

| 命令 | 用途 |
|---|---|
| `--cred` | 只显示配置说明 |
| `--credentials` | 只读查询额度，并打印 Claude Code 最近一次写入登录的时间和登录到期时间 |
| `--credprobe` | 用 security 工具读一次 Claude Code 的登录，打印耗时 |
| `--popover` | 打开真实面板并打印它的几何 |

---

## 八家为什么不一样

| | 怎么读 | 要授权吗 |
|---|---|---|
| **Claude Code** | `api.anthropic.com/api/oauth/usage`，凭据按 CLI 写进去的方式从钥匙串读回来 | 不要 |
| **Codex** | `codex app-server` 的 `account/rateLimits/read`；读不到就退回 rollout 日志 | 不要 |
| **Cursor** | 编辑器自己的 `state.vscdb`，Connect RPC 问 `api2.cursor.sh` | 不要 |
| **GitHub Copilot** | 插件配置 → `gh` 的 hosts.yml → `gh` 的钥匙串条目，问 `copilot_internal/user` | 不要 |
| **Devin** | `~/.local/share/devin/credentials.toml`，问 `server.codeium.com` | 不要 |
| **Grok** | `~/.grok/auth.json`，问 `cli-chat-proxy.grok.com` | 不要 |
| **Antigravity** | 钥匙串里 Google 的 OAuth 文档，问 Cloud Code | 不要 |
| **Gemini** | **读不到。** 桌面版只有 settings 数据库，没有任何额度字段；CLI 那个 `gemini_cli.token.usage` 是 token 计数不是额度 | — |

不是我们对八家用了八种办法，是八家各自决定了往本地写什么。

三条规矩对所有 provider 一致：

- **只读。** 不刷新任何令牌、不写任何凭据文件。别人的登录状态归他们自己管，
  这个 app 能做的最糟的事，就是把某人的 session 转到一半，让他在正干活的工具里被登出。
- **不请自来的事一件不做。** 找不到凭据就是没装，不发请求。钥匙串更严：
  只有这台机器上装了那个 app 才会去问它的条目 —— 去问一个没装的工具，等于凭空制造一次密码提示。
- **有界。** 每个子进程有截止时间，每个请求有超时，一家慢不拖累其余的（并行，不是排队）。

**默认只开 Claude Code 和 Codex。** 另外五家在设置里列着、显示检测到没有，
但要你自己打开 —— 打开就等于把本机找到的凭据发给一个你没让我们联系的厂商。
这个 app 别的权限都是等人给而不是默认拿，出站请求带着令牌不该是那个例外。

---

## 装之前先看

写在这里，比让你自己发现要好。

- **真正验证过的是 Claude Code 和 Codex 两家。** 另外五家 —— Cursor、Copilot、Devin、
  Grok、Antigravity —— 从未在真实账户上验证过，因为开发机上一个都没装。
  它们全部只读、以「装没装」为前提、并且有超时；但「应该能用」不等于「能用」。
  三处口径是反的（Devin 与 Antigravity 报**剩余**，Cursor 与 Grok 报**已用**），测试专门盯这一条。
- **它读你的 Claude Code 登录，但从不续期。** 以前应用会自己续期过期的令牌并写回；
  1.5.0 起续期交给 Claude Code —— 只有它存得下自己换来的新令牌。代价是：如果你有一阵子没用 Claude Code、
  登录已经过期，额度会停住。面板会说明原因，并给一个「打开 Claude Code」按钮 —— 用它一下，登录就会续期，
  额度随后自动恢复。
- **订阅价格默认取表内值。** Pro 与 Max 的月费写在 `pricing.json` 里，
  按服务器说的账户套餐取用；**在战绩页上可以改，支持美元与澳元**。识别不出档位时，
  页面显示等效成本但**不显示回本倍数** —— 一个建立在没人核实过的价格上的比值，
  读起来和正确的比值一样自信。回本只算 Claude 那一份：Codex 另外付费，所以它的用量计入等效成本，不计入倍数。

---

## 从源码构建

唯一的第三方库是负责安装更新的 [Sparkle](https://sparkle-project.org) 2.9.6（MIT 许可）。
`scripts/build-app.sh` 经 `../sparkle-deps.sh` 取得并链接它；`swift test` 和 CI 不带它构建，用一个从不检查的空壳代替。

```bash
swift test                      # 250 多个
./scripts/build-app.sh          # 组装并签名到 build/PWE AI Bar.app
open "build/PWE AI Bar.app"
```

本机构建是 ad-hoc 或 Apple Development 签名，只能在本机跑；
分发用的 Developer ID 签名与公证在发版机上完成。

要动代码请先读 **[docs/MECHANISMS.md](docs/MECHANISMS.md)** —— 里面写了三处不显然的机制
（为什么不弹钥匙串框、为什么对 Claude Code 的登录只读不续期、为什么速率是区间），
以及每一条「上一版为什么错」。设计方案全文在 [docs/design.html](docs/design.html)。

---

## 许可

源码按 [MIT](LICENSE) 授权 —— 这个 app 会读你的凭据，所以你应该能亲眼确认它拿这些凭据
做了什么，并且能自己构建一份来核对。

**品牌不在授权范围内**：名称、翼形标识与其向量数据、应用图标、以及那句 slogan。
你可以 fork、修改、再分发，但再分发的构建不能带着翼标、也不能用 PWE 或
Paradise Production 的名字让人以为那是官方版本 —— 把 `Sources/PWEAIBar/Brand/`
和应用名换成你自己的。

PWE AI Bar 免费，而且会一直免费：没有锁住的功能，app 也从不开口要。如果它在你的菜单栏里派上了
用场，[pwestudio.site/support](https://pwestudio.site/support) 说明了怎么支持我们 —— 所有免费的
PWE 工具共用这一页。

PWE Studio 菜单栏家族的第四位，接在 Loan Bar、Lumen Bar、Monitor 之后 ——
全部在 [pwestudio.site](https://pwestudio.site)。

PWE · 天域出品
