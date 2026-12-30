# PWE AI Bar — 接手说明

最后更新 2026-12-30。这份只写**现在**。

- 各版本做了什么、怎么验证的：`history/HANDOFF_2026-12-23.md`（到 1.7.1 为止的整份原文）。
- 1.7.2：`history/1.7.2.md`。
- 不显然的机制、轮询节奏：`MECHANISMS.md`。动代码前先读它。
- 发版：`RELEASE.md`。

macOS 菜单栏应用，SwiftUI + AppKit，Swift Package，唯一的第三方依赖是 Sparkle（自动更新，1.7.0 起）。看八家 AI 编码工具的额度；
真正花力气的只有两件事：**读到 Claude 和 Codex 的真实数字**，以及**回答「按这个节奏，到不到得了重置」**。
其余六家是只读接入。

## 现在

- 已发布的最新版是 **1.8.0**（2026-12-30，Lee：「发 1.8.0 提交 同步 部署」）。GitHub release、cask、`/aibar/` 页和更新清单都是它（12-30 从线上下载核对）。
- 校验和 `b1d33b07…3fc8`，DMG 2,787,832 字节。发版提交前的 CI（52745798237）全绿，321 个测试。说明在 `releases/1.8.0-notes.md`。
- 已装的旧版会自己更新：本机 12-30 15:57 由 Sparkle 从 1.7.1 更新到 1.7.2（系统日志里有 `Autoupdate` 和新进程）。
- 1.8.0 是原来分给 1.7.3 和 1.8.0 的改动（清单在 `reviews/2026-12-29-fixes/HANDOFF.md`），加上界面重做（`design-2026-12-30/PLAN.md`）。
- 站点部署脚本又报了一次「更新检查仍答旧版」：上线后几秒内的缓存，随后连查五次都是 1.8.0。

- **1.9.0 写好了，未推送，未发布**（分支 `price-table-1.9`，工作树 `~/Developer/tools-2026-12-30/ai-bar-redesign`）。见下面「1.9.0」一节。

## 等 Lee

- **[决定] 发不发 1.9.0（战绩页进面板、分享卡片、价格表单独更新）** — 推荐：看过图就发，连工具站一起 · 不定则新模型仍要等发版才有价格 · 自 2026-12-30

- **[动手] 打开 PWE AI Bar，点「检查更新…」，再点「Install Update」** — 推荐：装上 1.8.0，看一眼面板和四页设置 · 不做则本机还是 1.7.2，新界面没有在真实账户上看过 · 自 2026-12-30

## 阶段

- **[阶段] 维护** — 下一步：发 1.9.0· 负责：PWE AI Bar 会话 · 卡在：等 Lee 说发 · 自 2026-12-30

---

> ⚠️ 改工具站页面前，先读 `pwe-release` 技能「The site」一节，再读 `PWE Loan Bar/site/README.md`「Layout and rhythm」（2026-10-21 改版后的规矩）。
> 不读就手改了页面的公共部分的话，`site/deploy.sh` 会停下。页头、产品栏、「Latest」、页脚由 `site/chrome.py` 生成；链接写成 `/aibar/`；部署后提交 `site/public/` 下被改的文件。
> 部署前先在 iCloud 里的 `PWE Loan Bar` 跑 `git status`：`deploy.sh` 上传的是工作区，不是某个提交。

---

## 1.9.0（2026-12-30 写好，未推送，未发布）

三件事：战绩页成为面板里的一页；分享卡片；价格表每天单独更新。说明在 `releases/1.9.0-notes.md`。

> ⚠️ 工具站的 `aibar-prices-1.8.1` 分支和 1.9.0 一起合并，不要提前。提前合并，下一次部署就会公布 1.8.0 还没有的功能。原因：页面文字写的是 1.9.0 的行为。

**战绩页和分享**
- `App/PanelPages.swift`：`PanelRoot` 按 `PanelRoute.page` 换页（额度、战绩、分享）。弹出框关掉就回到额度。
- 翻页时立即改弹出框高度；读数到达时不改（机制八照旧）。`--popover` 会依次翻页，量顶边有没有动（12-30 实测 0 点）。
- `closePopover` 用 `close()`，不用 `performClose`。价格编辑是挂在面板上的弹出框，`performClose` 只关它，留下一个没人看管的面板。
- `App/ShareCard.swift` 是卡片：360×450 点，永远深蓝。JPEG 是 2160×2700；PDF 是真文字，网址可点。
- 卡片上没有项目名和账号。`ShareCardTests` 从导出的文件里读回来验：二维码缩到 720 宽再压缩仍能扫，关掉金额后没有 `$`。
- 面板里只有分享页提到支持，链接是 `https://pwestudio.site/support`。

**价格表**（`Core/PriceFeed.swift`）
- 开关和更新检查是同一个（`Prefs.updateChecks`）。关着时不发请求。没有 Sparkle 的开发版也不发。
- 有回应（包括 404）就等一天；完全没有回应（离线）等一小时。
- 下载的表要通过 `accept`：日期不早于随应用附带的、不在未来，已知的模型和套餐一个不少，数字在合理范围。不通过就丢掉，继续用原来的。
- 上下文百分比也用这张表。表里没写 `context` 的模型，用随应用附带的数。
- 优先级：Application Support 里用户自己的 `pricing.json` → 下载的 → 随应用附带的。
- 随应用附带的表 2026-12-30 对过两个官方价目页：原有价格没有变化，补了五个 OpenAI 模型（gpt-5.5、5.4、5.4-mini、5.2、5.1）。

以后改价格（1.9.0 发布之后）：
1. 改 `Sources/PWEAIBar/Resources/pricing.json`，数字取自官方价目页。
2. 把 `_checked` 改成当天。
3. 提交到本仓库 `main`。
4. 部署工具站（要 Lee 的话）。成功判据：输出 `✓ aibar/prices.json  checked <当天>`，部署后 `/aibar/prices.json` 那一行是 `✓`。

未验证：从真实网址取表（文件还没上线）；工具站的完整部署流程（分支上只跑了 `prices.py`）；在 Lee 的真实账户上看战绩页；系统分享菜单里的各个目的地；旁白朗读。

---

## 怎么跑

```bash
swift test --scratch-path "$TMPDIR/pweaibar-spm"   # 336 个（2026-12-30）
./scripts/build-app.sh          # 组装、签名，并跑 --selfcheck 闸门
```

**编译产物不能留在 iCloud 里**（2026-09-16，Swift 6.4）。构建现在会给资源包签名，而 codesign 拒绝任何带着
iCloud 文件提供者反复盖上的 `com.apple.FinderInfo` 的 bundle —— 仓库里的 `.build` 会让 `swift build`
第一步就失败（`CodeSign … PWEAIBar_PWEAIBar.bundle failed`）。`release.sh` 和 `package.sh` 已经把
scratch path 默认指到 `$TMPDIR/pweaibar-spm`；手跑 `swift test` 时自己加 `--scratch-path`。
仓库里的 `.build` 还混着另一台机器的产物（`/Users/leeliu/...`），那是 iCloud 同步来的，删掉即可。

自检子命令（都不打印令牌、账号或服务器正文）：

| 命令 | 用途 |
|---|---|
| `--credentials` | 走 app 的同一条路径只读查询额度（以「人按刷新」的身份，钥匙串问了会等人答），并打印登录最近写入与到期时间 —— 机制二的验证方法。`--credentials-read-only` 是它的别名 |
| `--settings-demo [general\|display\|alerts\|tools]` | 打开真的设置窗口，读数是编的，不碰 Lee 的设置、钩子和钥匙串。可加 `--state expired\|signedout\|waiting\|token\|denied`、`--notch`、`--look dark\|light`、`-language en\|zh-Hans`。关窗即退出 |
| `--panel-demo [lean\|standard\|full]` | 打开面板，读数是编的，不联网。`--state waiting\|expired\|signedout\|token\|off`，`--page trophy\|share` 直接开在那一页，其余参数同上 |
| `--endurance <dir>` | 续航仪 14 个敌意状态 × 明暗两套，渲染成 PNG |
| `--panel <dir>` | 三种密度 × 明暗，真实数据 |
| `--probe` | 全链路 |
| `--version` | 打印版本号，和设置页页脚读同一处 |
| `--selfcheck` | 从 .app 内部证明每项资源都在 .app 内部；`build-app.sh` 拿它当出包闸门（机制七） |
| `--credprobe` | 用 `security` 读一次 Claude Code 的登录，打印修改时间、成败与耗时，从不打印值（机制一） |
| `PWEBAR_DEBUG=1` | 每次菜单栏重绘打一行。判断「是不是画得太频繁」，这个计数器比 profiler 快得多（机制九） |

**注意**：`--panel`、`--stress`、`--probe` 会各起一个完整的 `Store`，也就是**一次真实的网络请求**，
并且会写共享的 `~/Library/Caches/PWE AI Bar/history.json`。2026-09-23 起写之前先合并，不再互相覆盖，
但它们的读数仍会进同一份历史。

## 还没验证过的

- 1.8.0 用 Lee 的真实账户在菜单栏里走一遍。原因：会替换 Lee 正在用的那一份。真机核对项在 `reviews/2026-12-29-fixes/HANDOFF.md` 第二节。
- 旁白实际念出来的内容，和只用键盘走完设置。原因：只查了每个控件有名字。
- 点「好」之后真的注册登录项。原因：会改 Lee 的系统设置，没有代点。
- 被旧版本写过的登录，`security` 读会不会弹框，因机器而异。本机（被 1.4.0 写过）仍静默；另一台没看过。
- 另外五家（Cursor、Copilot、Devin、Grok、Antigravity）没有在真实账户上验证过。原因：本机一个都没装。
- macOS 13 和 14：没有自动测试（见 `RELEASE.md` 第五节），也没有真机记录。

## 已知风险，不打算改的

- **`offActor` 的超时会把一次慢成功报成失败**（定时器 15 秒、人按刷新 75 秒）。超时算一次读取失败，进入机制一的退避，
  所以一次慢的 securityd 可能让额度停 15 分钟；按「刷新」立刻重试。
- **FSEvents / kqueue 两个监听器**（2026-09-23）在 CI 的真内核上验证过会触发；2026-09-24 又把 `TreeWatcher` 单独接到本机
  真实的 `~/.claude/projects` 和 `~/.codex/sessions` 上跑了 45 秒，首次 `drain()` 按设计返回 `.unknown`，之后每 3 秒
  都报到了正在写的会话文件（共 24 个路径事件），路径拼写与调用方一致。**仍然没有在 app 里长时间跑过。**
  都是「失败就退回老路径」的设计；如果它们**报少了**，奖杯页最多晚 15 分钟、等待提醒最多晚 10 秒。
- **周窗口上的区间带只有约 11pt 宽**。七天的横轴上本来就该窄，信息由尺寸线和结论句承担，不打算改。
- `.fallsShort` 的大数字取自 `enduranceLow`、缺口取自 `enduranceHigh`，两者相加不等于 trip。
  两个数回答两个问题且都是下界，图上针与红线画在不同位置分得开，不打算改。

---

## 仓库地图

```
Sources/PWEAIBar/
  Core/        Forecast(预报引擎) History(采样环) Store(节奏) RuleEngine(提醒) Updater(Sparkle,2026-11-28)
               Model Prefs Pricing Readout PriceFeed ShareExport Probe(自检) Channel Notifier TokenEditor
               Resources(唯一的资源访问器,机制七)
  Providers/   Claude{Provider,CredentialStore,UsageClient,UsageMapper} Credentials
               Codex{Provider,AppServer} Extra{Source,Providers} Hook(含 DirectoryWatch)
               Transcript LineScanner TreeWatcher(FSEvents,2026-09-23)
  App/         PanelView EnduranceView Settings/(窗口、四页、模型、演示) SubscriptionPrice StatusIcon(含 PaintedState,机制九)
               PanelPages(翻页) TrophyView ShareView ShareCard UsageChart ProviderMark{,View} NotchWindow
               WindowSizing(NSWindow.setContentHeight,机制八)
  Brand/       Theme WingGauge BrandMark        Resources/  字体、图标、pricing.json
.github/workflows/ci.yml        macOS 上的 loccheck + build + test（2026-09-23）
docs/
  HANDOFF.md                    这份：现在的状态、等 Lee、怎么跑
  MECHANISMS.md                 九条不显然的机制，和轮询节奏
  RELEASE.md                    发版步骤
  BRIEF_2026-09-23.md           2026-09-23 那一轮的一页简报
  MAC_HANDOFF_2026-09-23.md     2026-09-23 那一轮的真机核对清单
  FORECAST_ENGINE_SPEC_2026-09-06.md            预报引擎规格（§9 是对抗审查结论）
  AI_USAGE_MENUBAR_RESEARCH_AND_IMPLEMENTATION_2026-09-05.md   为什么不用输密码
  CLAUDE_USAGE_IMPLEMENTATION_RESEARCH_2026-09-07.md   续期方案的调研（1.5.0 起不再续期，留档）
  design.html                   设计方案全文
  history/                      已经完成的几轮交接与审计报告，留档不再维护；各版本做了什么也在这里
```

---

## 约定

- **文档用中文，提交信息和代码注释用英文。** 注释解释「为什么」和「上一版为什么错」，不解释「做了什么」。
- 面板里不用缩写；菜单栏里才靠剪影省地方。**菜单栏静态，不做动画。**
- 品牌色：navy `#0E1729`、amber `#F5B335`（**只用于深底**）、deep amber `#A16207`（**只用于浅底**）、
  paper `#F7F5F2`、ink `#0C0A09`。**字体是系统字体**(1.2.0 起;Inter 没有汉字,双语界面里它
  从来只覆盖了一半读者 —— 见 `Brand/Theme.swift` 顶部)。间距按 φ = 1.618034,字号不按。
- 提交信息第一行是一句人话，不是 `feat:`。正文写清楚**为什么这么改**，以及改之前是怎么错的。
- 一次改动配一个能失败的测试。渲染类的改动跑一遍 `--endurance` / `--panel` 用眼睛看过再提交。
