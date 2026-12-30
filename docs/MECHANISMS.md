# 不显然的机制，和轮询节奏

2026-12-29 从 `HANDOFF.md` 原样拆出来（当时的整份在 `history/HANDOFF_2026-12-23.md`）。改到哪一节，就按现状改哪一节。
代码注释和旧文档里说的「机制一」到「机制九」就是下面这九节。

2026-12-29 起与下文不同的三处（代码在分支上，**未核实**：还没有随版本发布）：

- 选了每 5 或 15 分钟时，说完一段话不再补问。选「自动」或「每分钟」照旧。
- 服务器答 404、5xx 或读不懂的内容时，按 1、2、5、15、60 分钟重试；以前每分钟一次。按「刷新」立刻重试。
- 采样归到账号名下，账号读自 `~/.claude.json`；以前归到登录的指纹，每次续期都从头攒。

---

## 不显然的机制

读代码之前先读这几段，否则会把它们当成过度设计删掉。后三条是 1.0.13–1.1.1 补的，
每一条都是「只在构建机以外才看得见」的那类问题。

### 一、Claude Code 的登录：用 `security` 读，只读不写（1.5.0 整节重写）

**一条规则：读 Claude Code 的登录，用 Claude Code 自己用的那条命令，而且从不写它。**
`ClaudeCredentialStore` 跑的是

    /usr/bin/security find-generic-password -a <账户> -s "Claude Code-credentials" -w

Claude Code 用 `security` 工具创建这条记录，所以记录的分区列表里有 `apple-tool:`、访问列表里有
`/usr/bin/security` —— **这个工具读它不弹框，与是谁启动了工具无关**（分区检查看的是发起访问的那个进程的签名）。
进程内的 `SecItemCopyMatching` 是另一个读者：它以本 app 的身份去问，而本 app 只有在有人点过「始终允许」之后
才在列表上，下一次 `claude auth login` 重建记录又会把它清掉。1.0.10–1.4.0 走的正是这条路，所以当时需要
「改用钥匙串授权」按钮，而且每次重新登录之后都要再按一次。1.5.0 删掉了那个按钮和它背后的一切。

**那 1.0.9 fork 同一个工具，为什么每轮都弹框？** 已知的是：那时这个 app 自己也在写这条记录（续期后写回），
而 Lee 看到过 Claude Code 自己读登录时弹框。推断是别的程序写过之后，记录不再认这个工具。**这个推断没有逐一复现**，
而且 2026-09-15 有一个反例：1.4.0 在 14:27 写过之后，`security` 读取依然静默 —— 所以不是每次写都会触发。
但不写，就不可能是我们触发的。**写已经删掉了**：`ClaudeCredentialStore.IO` 没有任何会改动东西的成员
（结构测试用 `Mirror` 盯着），整个 app 只有这一个文件运行 `security`，而且只用 `find-generic-password` 一个动词。

其余的进程内钥匙串读取（Cursor / gh / Antigravity 的条目，以及 Claude 那条记录的**属性**）照旧两道 UI 闸都关 ——
一个条目有两道互不相干的闸：

| 闸 | 管什么 | 用什么关 |
|---|---|---|
| LocalAuthentication | 带 `SecAccessControl` 的条目（Touch ID、密码） | `kSecUseAuthenticationContext` + `LAContext.interactionNotAllowed` |
| 经典 ACL | `login.keychain` 上的普通条目 | **只有** `SecKeychainSetUserInteractionAllowed(false)` |

`Credentials.quietRead` / `quietAttributes` 同时关两道。别的工具的条目是它们在自己进程里建的，`security` 读它们
**会**弹框（1.0.9 在设置页上每次打开都弹）—— 所以走工具的只有 Claude Code 这一条。

**万一还是弹了**（钥匙串被锁，或者记录还带着旧版本写过的痕迹），三道保险，都在 `ClaudeProvider.candidates`：

- **定时器的读取只等 5 秒**（`timerPatience`），失败就记下来（`claudeUnreadable*`，存 defaults，跨重启）。
  **在记录的修改时间变化之前、或者退避到期之前，定时器不再运行工具。** 退避 15 分钟起，同一条记录每再失败一次翻倍，
  封顶 4 小时；修改时间一变（Claude Code 写过了）立刻重试。慢的 securityd 和没人答的弹框从这里看一模一样，
  所以是退避而不是永久停：前者不该让额度停一天，后者不该按时间表回来。
- **人按「刷新」是唯一的例外**（面板的刷新按钮、菜单的「立即刷新」→ `asked: true`）：越过退避，读取等 60 秒
  （`personPatience`），够人点到「始终允许」。定时器那次读取还在途时人按了刷新，会等它结束、再自己读一次，
  不拿定时器那份失败交差（`windows(force:asked:)`）。
- **有手动令牌时它顶上**，但失败照样记录，不因为读数恢复了就去重跑工具。

**不必每轮起一个进程。** 记录的修改时间是属性，读属性不需要授权、也不会弹框。修改时间没变、上次读取不到 5 分钟，
就沿用上次读到的内容（`lastRead`）；5 分钟上限是为了盖住「同一秒内又被写了一次」—— 一秒粒度的时间戳看不见它。
收到 401 时绕过这份缓存重读一次。

诊断：`--credprobe` 打印记录的修改时间、读取成败与耗时，从不打印值。**走的是 `security` 工具，记录检查的是工具的签名，
所以从哪个构建跑结论都一样** —— 以前「必须在真签名 bundle 里跑」的限制随进程内读取一起没了。

`Providers/ClaudeCredentialStore.swift`、`Providers/ClaudeProvider.swift`、`Providers/Credentials.swift`。

### 二、令牌不再由我们续期（1.5.0；想加回来之前请读完整节）

1.0.1–1.4.0 这个 app 自己续期：到期前几分钟拿记录里的 refresh token 去换，再 compare-and-swap 写回同一条记录。
**1.5.0 把这一整套删了** —— `persist`、`storable`、`rotate`、`exchange`、`rotations`、`claudeRotationBlockedUntil`、
`ClaudeUsageClient.refresh`，连同守着它们的八条不变量和各自的测试。

删的理由是两个代价，都不能靠更小心来消除：

1. **续期只对存得下替代品的一方是安全的。** 换发让服务端作废旧 refresh token，替代品的唯一一份在响应里。
   2026-09-08，一台机器上三次写回失败（当时的 CAS 回读还在 fork `security`，弹框没人答），三个替代品全丢，
   那台机器上 CLI 共享的登录只能用 `claude auth login` 重建。1.1.0 加的「先证明存得下，再花掉令牌」缩小了窗口，
   但证明和写回之间永远有一道缝。
2. **写会改动别人的记录**，而 Claude Code 自己读登录时弹框，正出现在这个 app 写它的那段时间（机制一）。
   不写，这条记录就只有 Claude Code 用 `security` 写，两边用同一个分区读。

**代价，而且面板必须说出来：** Claude Code 很久没用、令牌过期时，额度停住。面板显示
「Claude Code 的登录已于 … 过期 —— 打开 Claude Code 即可恢复」，旁边一个「打开 Claude Code」按钮
（`ClaudeLogin.openClaudeCode()`，在终端里运行 `claude`）。Claude Code 续期并写回之后，下一次读取
（修改时间变了，所以立刻）就恢复，不需要再按任何东西。

**2026-10-02 补上了这句话里没兑现的两处（文档 26 的 A 和 B，已随 1.6.1 发布）：**

- **过期不再清空读数。** 令牌寿命 8 小时，一晚上不用，早上必定过期 —— 以前这时面板和菜单栏的数字全部消失。
  过期的意思是「现在问不到」，不是「刚才的答案错了」，所以 `fetch` 的 catch 不再对 `.expired` 清 `cache`：
  读数留着、标 `isStale`（`History.observe` 和 `canNotify` 本来就挡 stale，所以不污染预测样本、不发假警报），
  重置时间已过的窗口照旧变成「待确认」（菜单栏放不下这个词，画一条「—」）。菜单栏里陈旧的数字降到 0.55 透明度，
  **确认用尽的除外** —— 「用尽」在重置之前一直是事实，不该看起来不确定。会清空的仍是「这个答案可能属于别人」
  的那几种：`.unauthorized`、`.forbidden`、`.notLoggedIn`、`.notInstalled`、`.credentialsChanged`。
- **「立刻」以前并不立刻。** 修改时间只在一次扫描里被读到，而过期的前提正是几小时没人干活，那时扫描已经慢到 900 秒
  —— 所以实际是「打开 Claude Code 之后最多等一刻钟，或者按一次刷新」。现在 `blocker.waitsOnClaudeCode`
  （`.expired` / `.keychainRefused`）期间，`Store.watchLogin` 每 10 秒（事件计时器那一拍）问一次
  `ClaudeProvider.loginMoved()`：只读记录的**属性**（实测中位 1.46 ms，不可能弹框），变了才触发一次普通的定时器读取。
  **它不运行 `security` 工具，退避机制一条没动。** 修改时间读不到（nil）不算变化，否则就成了按时间表跑工具。

守着这两处的测试：`testAnExpiredLoginKeepsItsLastReadingMarkedStale`、`testALoginTheServerRejectsStillClearsTheReading`、
`testLoginMovedIsTrueOnlyWhileBlockedAndOnlyAfterAWrite`、`testAnUnknownStampIsNotAMove`、
`LoginWatchTests.testAnExpiredLoginRecoversOnceClaudeCodeWritesItWithNobodyAsking`。前后两条撤掉改动后都失败过（10-02 验过）。
`--stress` 多了一帧 `stress-expired-*.png`：过期、读数保留的早晨 —— 这个状态开发时永远看不到，因为开发会让登录一直是新的。

**2026-10-14：「用一次 Claude Code 就会续期」只对终端版成立（`06e068b`，随 1.6.2 发布）。**

结论：桌面版的 Claude Code 从不续这条登录。它把自己的令牌经环境变量 `CLAUDE_CODE_OAUTH_TOKEN` 交给会话，
在自己的加密存储里续期。所以只在桌面版里工作时，登录 8 小时后过期，之后就一直过期。

实测（2026-10-14，本机）：

- 登录最后写入 10-12 22:07，到 10-14 18:24 没动过，期间每天在用桌面版。
- 「打开 Claude Code」按钮的脚本最后写于 10-12 22:07，与登录写入是同一分钟。
- 本机没有终端版 `claude`，只有桌面版自带的 `~/Library/Application Support/Claude/claude-code/<版本>/<构建>/claude.app/Contents/MacOS/claude`。
- 用它跑 `claude -p "/usage"`（去掉宿主令牌）：0 轮、0 token、$0、5 秒；登录从 `20261012110750Z` 变成 `20261014072550Z`，是 Claude Code 自己写的。
- `claude auth status` 不续期（与 09-16 一样）。

做法（`ClaudeRenewer`、`ClaudeProvider.renewIfDue`、`Store.watchLogin`）：

1. 每 10 秒那一拍，如果修改时间没动，就看是否该请 Claude Code 续期。
2. 四个条件同时成立才跑：登录是 `.expired`；上次读到的登录有 refresh token；设置「工具 → 登录过期时自动续期」已打开（`claudeAutoRenew`，默认关）；不在退避期内。
3. 命令固定为 `<claude> -p /usage --no-session-persistence --settings {"disableAllHooks":true} --output-format json`，工作目录固定为 `~/Library/Caches/PWE AI Bar`，去掉 `CLAUDE_CODE_*` 和 `ANTHROPIC_*` 环境变量。
4. 跑完看登录的修改时间：动了才算成功；没动就退避，15 分钟起翻倍，最多 4 小时（`claudeRenewFailures`、`claudeRenewAfter`）。
5. 面板的「打开 Claude Code」先在后台做同一件事（不看开关、不看退避）；失败才打开终端。终端里跑的是找到的那个 Claude Code，不再是光秃的 `claude`。

**本 app 仍然不续期、不写登录**：写登录的永远是 Claude Code。`ClaudeRenewerTests` 用结构测试盯着渲染器文件里没有钥匙串调用、文件写入或网络请求，并把命令逐字钉死。

> ⚠️ 不要把 `/usage` 换成任何会进模型的提示。换了就会每 8 小时替用户花一次额度。默认关、只跑 `/usage`，是 Lee 授权的前提。

为什么有四个条件：CodexBar 在后台跑 `claude /status`，对登录里只有 `mcpOAuth` 的用户每小时打开一次浏览器（steipete/CodexBar#1844），
之后改成默认只在用户操作时跑。

守着它的测试：`testAnExpiredLoginIsHandedToClaudeCodeOnlyWhenTheUserTurnedThatOn`、`testARenewalThatMovesNothingWaitsBeforeTheNext`、
`testALoginThatCouldNotBeReadIsNeverHandedOn`、`testARecordWithNothingToRenewIsNeverHandedOn`、
`LoginWatchTests.testAnExpiredLoginIsRenewedThroughClaudeCodeWithNobodyAsking`，以及 `ClaudeRenewerTests` 五条。
开关和后台触发各撤掉一次，对应测试都失败过（10-14 验过）。

**2026-10-16 实测，本机 1.6.3**：登录在 10-14 18:25 之后又被续过，最后一次写入是 10-16 10:41（UTC `20261015234146Z`），新到期 18:41。
「打开 Claude Code」按钮的脚本仍停在 10-12 22:07，说明这期间没人点过；本机没有终端版 `claude`，所以写回登录的是 AI Bar 请来的 Claude Code。
`claudeRenewFailures`、`claudeRenewAfter`、`claudeUnreadableCount` 都不存在，即一次续期都没失败过。Lee 10-16 确认菜单栏显示正常。


现在的形状（`ClaudeProvider.probe`）：

- 令牌没过期就用，**离过期多近都不续**；过期了直接 `.expired(到期时间)`，不发请求。
- 有手动令牌时，过期的 CLI 登录让位给它。
- **401 不再是续期的信号，而是重读的信号**：绕过缓存重读一次，记录变了（Claude Code 刚续过）就换新令牌再问，没变就是 `.unauthorized`。

**这个方案的前提已经看见了（2026-09-16）：Claude Code CLI 续期之后，会把新令牌写回这条记录。**
本机当天 14:36:15 令牌过期，面板进入「已过期」；跑一次真正的对话（`claude -p 'Say OK.'`）之后，记录的修改时间
从 `20260915203615Z` 跳到 `20260916044110Z`（本地 14:41:10），面板随即恢复。
**`claude auth status` 不算**：退出码 0，但没有续期、也没有写记录 —— 会写的是真的用一次。
在这之前所有能观察到的写入都是我们自己做的（1.4.0 的 `claudeRefreshAt` 和记录的修改时间逐秒一致）。

验证方法留着，因为 CLI 的行为将来可能变：

    "/Applications/PWE AI Bar.app/Contents/MacOS/PWEAIBar" --credentials

看「登录最近写入」和「登录到期」。现在除了 Claude Code 没有别人写这条记录，**如果哪天用过 CLI、令牌已过期、
修改时间却不动，这个方案就需要重新审视** —— 那说明额度会一直停着。

守着这两节的测试（`ClaudeUsageTests`、`ReadOnlyLoginTests`）：
`testANearlyExpiredLoginIsReadNotRenewed`、`testAnExpiredLoginStopsAndPointsAtClaudeCode`、
`testOnceClaudeCodeRenewsTheNextReadRecovers`、`testA401ReReadsTheLoginInsteadOfRenewingIt`、
`testTheLoginIsReadThroughTheSecurityToolAndOnlyRead`、`testAFileDoesNotHideARefusedRecord`、
`testATimerDoesNotRetryAReadThatFailed`、`testAPersonAskingRetriesAndWaitsForAnAnswer`、
`testAPersonAskingDuringATimerReadGetsAReadOfTheirOwn`、`testAnUnchangedRecordIsNotReadAgain`，
以及结构测试 `testOnlyTheCredentialStoreRunsTheSecurityTool`、`testNothingCanWriteOrRenewClaudeCodesLogin`。
退避、文件不吞拒绝、人按刷新自己读、人按刷新等 60 秒、401 重读、修改时间缓存 —— 这六道各自撤掉之后对应测试都失败过
（2026-09-15 验过），恢复后全绿。

**不要把续期加回来**，除非同时解决「替代品存不下」和「写会改动别人的记录」—— 前者在不写的前提下无解。

`Providers/ClaudeProvider.swift`、`Providers/ClaudeUsageClient.swift`（只剩一个只读端点）、`App/ClaudeLogin.swift`。

### 三、速率是区间，不是数字

**每一条读数都是整数**（Claude 的 `utilization`、Codex 的 `usedPercent`），长时间的平台期是常态。
误差不是高斯噪声，是量化。所以不要往这里放回归、EWMA 或卡尔曼——它们都在平均一个不存在的 ε。

```
rate.low  = max(0, Δp − 1) / S        （S 为小时）
rate.high = (Δp + 1) / S
```

两端都是界。一个式子带来三个想要的性质：平台期只给上界（于是有续航**下界**，敢说「至少还能跑」）；
单级跳的下界必为零（于是**一步永远不能宣布你会用尽**）；爆发随 S 增长自行衰减。
**区间的宽度就是不确定性的出口**，不需要另设置信度参数。

判决单边、共七个、各有颜色档，求值顺序写在 `Forecast.make` 里且顺序本身是被对抗审查逼出来的，
改之前先读那几段注释。完整规格：[FORECAST_ENGINE_SPEC_2026-09-06.md](FORECAST_ENGINE_SPEC_2026-09-06.md)，
§9 记了三个对手 agent 提的 20 条里哪些照做了、哪些没做以及为什么。

`Core/Forecast.swift`、`Core/History.swift`、`App/EnduranceView.swift`。

---

### 四、订阅价格是读出来的，不是猜出来的

**档位来自 `rateLimitTier`，不是 `subscriptionType`。** 后者只说 "max"，分不出 5× 和 20×，
而那是**两倍**的差别。1.0.0–1.0.5 里价格是写死的常量 `20`（Pro 价），所以一个 Max 5× 账户
看到的回本是 782×，真值 156×——**错了五倍，而且页面从不显示订阅价，所以没有任何地方看着不对**。

`Pricing.planKey(tier:type:)` 只在能确定时返回档位；**只有 "max" 没有 tier 时返回 nil**。
拿不到价格时 `Trophy.subscriptionMonthly` 为 nil，页面就**不显示回本倍数**，改为在战绩页上请读者填。
一个建立在没人核实过的价格上的比值，读起来和正确的比值一样自信——这就是它比不显示更糟的原因。

**A$150 和 US$100 都是 Max 5× 的价，彼此不是汇率换算。** Anthropic 按地区定价，
所以 `Subscription` 存两个数：`monthly` 给读者看（他真付的币种），`monthlyUSD` 用来算倍数
（等效成本本身就是 USD 目录价）。**等效成本不做币种换算**——那需要一个本应用没有可靠来源的汇率。
战绩页上两个数都可以改（1.8.0 前在设置里）；留空则取 `pricing.json` 的 `subscriptions` 表。

### 五、摘要按「天 × 模型」分桶

`Digest.perDayModel: [Int: [String: Counts]]`。以前是 `perModel` 全历史总和 + `perDay` 只有成本，
那样的话日期区间**只能影响头部三个数字**，「按模型」和「Token」还是全历史——一个自己跟自己
矛盾的页面。现在区间对整页生效。代价是磁盘缓存格式升到 v3（v2 会被丢弃重建；2026-09-23 为消息去重又升到 v5），
体量是天数 × 模型数，几千行。

区间按**日历天**回溯，不是活跃天：「最近 7 天」必须是同一个跨度，不然数字会因为两个原因
同时移动，失去可比性。而摊销的订阅费按**区间内的活跃天**算——两个工作日的一周，
你并没有花掉七天的订阅。

### 六、双语：英文在调用点，中文在表里

`L("key", "English")`。`en.lproj` 由 `Tools/loccheck` 从源码生成，只有 `zh-Hans.lproj`
是手维护的，于是漂移只可能朝一个方向发生。

> **手改 `en.lproj` 是无效操作。** 下一次 `loccheck`（`build-app.sh` 和 `release.sh` 都会跑）
> 会按调用点重新生成它，你的修改无声消失。这条上面写着，我照样犯了两次，两次都对外说了「已修复」
> 而其实没有 —— 所以现在有 `NoTerminalHomeworkTests.testEnglishIsGeneratedFromTheCallSites` 盯着。
> **改英文去调用点，改中文去表。**这个 app 是中文先写的，所以改造是**反过来**的：
中文搬进表，英文写到调用点。**方向别改回去**——缺一个 key 时回退到英文，
英文读者看到的是英文；反过来的话，缺 key 会给英文读者显示中文，
而那正是测试时没人会注意到的失败。

**它的失败是静默的。** `.lproj` 解析不到时每个 `L()` 都回退，app 在两种语言下渲染得
一模一样，构建绿、测试绿、面板看着完全正常。这个坑踩过两次：`.lproj` 放在 `Resources/`
里面时 SwiftPM 两个都不打包；挪到 target 根之后它又把 `zh-Hans.lproj` 写成 `zh-hans.lproj`，
`path(forResource:)` 按大小写没匹配上。`resolve()` 因此自己按大小写不敏感找目录，
`LocalisationTests` 直接断言中文表**取得到**——除了它没有任何东西会注意到这种回退。

三条规矩：

1. **语序不同的地方用 `String(format:)`，不要拼接。**「%@没有新读数」对
   "No reading for %@"——拼接能出对的英文和坏掉的中文。
2. **不许拿显示文案当判断条件。** 改造前有三处这么写的（`title == "管理凭据"`、
   `hookState == "未安装"`、`states[.claude] == "已登录"`），翻译之后每一处都会
   稳定地走错分支。全部换成了 case。
3. **存进 defaults 的记录存 key，不存句子。** `claudeRefreshOutcome` 原来存中文句子，
   而那是一条比写它的那次运行活得更久的法证记录——事后没法翻译。（这条记录 1.5.0 随续期一起删了；规矩留着。）

`loccheck` 是构建闸门（`build-app.sh` 里，编译之前），不是提醒。汉字排印按品牌标准
§7.2 例外：`Theme.labelSize` / `labelTracking`，汉字 +1pt、0.4× 字距。

### 七、资源只在构建机上找得到（1.0.13 修）

**1.0.0 到 1.0.12 在构建它的那台 Mac 以外一律打不开** —— 能装、能启动，然后什么都不出现：
没有菜单栏图标、没有窗口，因为它死在创建状态栏项之前。

SwiftPM 给**可执行**目标生成的 `Bundle.module` 按两条路径找资源包：先找
`Bundle.main.bundleURL`（.app 的**根目录**），再退回**编译时写死的绝对路径**
`…/.build/arm64-apple-macosx/release/PWEAIBar_PWEAIBar.bundle`。而 `build-app.sh` 把资源包放在
`Contents/Resources`（.app 该放的地方），所以第一条在任何机器上都失败，第二条只在有源码检出的
那台机器上成立。首次触碰是当时的 `Theme.registerFonts()` → `fatalError`。**构建机永远发现不了。**
（1.2.0 换成系统字体后已经没有这个函数了;留着这段是因为坑在资源解析上,不在字体上。）

- `Bundle.resources`（`Core/Resources.swift`）是唯一的访问器：`Contents/Resources` → .app 根 →
  `.module` 兜底（保留只为 `swift run` / `swift test`）。一条结构测试禁止其他源码碰生成的访问器。
- `--selfcheck` 让**组装好的 app 从自身内部**证明每项资源都在自身内部（两种字体、价格表、hook 脚本、
  两个语言包），`build-app.sh` 拿它当出包闸门，不过就拒绝出包。
- **复现任何回归的方法**：把 `.build/arm64-apple-macosx/release/PWEAIBar_PWEAIBar.bundle` 改名，再启动。

### 八、窗口高度由视图申报，不是问出来的（1.1.0 修）

面板早就是这个契约（见「已知风险」里 1.0.1–1.0.4 那条记录），**设置窗口 1.0.10–1.0.14 却不是**：
它用 `NSHostingView.fittingSize` 定高，而那个数**在页面完成布局之前恒为 0**（两种 `sizingOptions`
都实测过）。于是设置窗口在别的机器上**只开出一根标题栏** —— 而 Claude 的全部可改项都在那扇窗里，
「claude 那里改不了」就是这件事。

现在设置页和面板同一套：内容量进 `SettingsHeight` 这个 `PreferenceKey`，取 `min(内容, 天花板)`，
经 `onHeight` 报给窗口；`NSWindow.setContentHeight`（`App/WindowSizing.swift`）负责应用。两个细节
各坑过一轮：

- **`reduce` 必须用 `max`**。ScrollView 的内部也会以默认值 0 参与同一个键，而且可能**后到** ——
  用「取最新值」会把量到的 678 覆写成 0，回调只响一次且带着 0。
- **`.fullSizeContentView` 的窗口把内容藏在标题栏底下**，窗口内容高度必须是页面高度**加上**
  `contentRect.height − contentLayoutRect.height`（没有工具栏时是 32 pt，设置窗口从 1.8.0 起带工具栏，更高），否则页面会静静地滚掉那一截。

测它要把 run loop **分成小片泵**（`30 × run(until: +0.02)`）；一次长的 `run(until:)` 会在 SwiftUI
把偏好传播完之前就返回，测试什么都看不到。

### 九、菜单栏重绘会自我触发（1.1.1 修）

空转时烧掉 49–66% 的一个核，而且在往上爬。这是自己追自己的尾巴：`redraw` 赋值
`statusItem.button.image` → AppKit **重新解析按钮的 effective appearance** →
`observe(\.effectiveAppearance)` 的观察者触发 → 再 redraw。**每秒约 3,050 次**，只被 run loop 限速。

两道闸，缺一不可：

- 观察者取 `options: [.old, .new]`，外观名没变就返回。**这是环本身。**
- `PaintedState`（`App/StatusIcon.swift`）比对**画出来的字节**（TIFF）加提示语，一样就不碰图层，
  这样将来任何调用方都打不开这个环。**刻意比对绘制结果而不是「输入键」**：图标里有倒计时，
  键就得懂时间，而键一旦和渲染器脱节，菜单栏会**冻住** —— 比原 bug 更糟。

**定位它靠的不是 profiler。** `sample` 是墙钟采样，显示主线程「在 Core Animation 里」，
但大半其实**阻塞在 `mach_msg` 等渲染服务器**；`ps -M` 每线程只报 0.4%。一击定案的是应用自己的
计数器：`PWEBAR_DEBUG=1`，12 秒 36,601 次。**判断「是不是跑得太频繁」，廉价计数器胜过 profiler。**

## 轮询节奏

这里有过一个反向逻辑：任何窗口一变红就把 TTL 压到 60 秒。一天 1440 次请求，换来一小时的
`Retry-After`，然后面板显示了 33 小时前的数字——**在读者最在意的那一刻打得最狠，产出最少的信息**。

现在跟着「这个数字有没有可能动过」走：

| 情形 | 间隔 |
|---|---|
| 窗口已用尽 | 等它自己滚过去再加一拍 |
| 重置在 5 分钟内 | 2 分钟 |
| 其余 | 5 分钟（AI Usage 出厂默认也是 5 分钟） |

另一半是事件驱动：一个回合落地后 25 秒问一次，去抖 90 秒（`Store.scheduleSettle`）。钩子事件本身
2026-09-23 起由 `DirectoryWatch` 盯 spool 目录即时读取，10 秒一次的定时器只是兜底和时钟。
心跳负责不让数字发霉，事件负责让它在真的发生了什么的时候到达。**正因为有后者，前者才敢慢。**

**但这套推理是我们的，不是读者的**（1.1.6）。计量网络、电池供电的笔记本上，「就是每十五分钟一次」
是完全正当的要求，所以设置里能选固定间隔，`Store.interval` 先看 `Prefs.refreshInterval`，
`.automatic` 才回落到上面那张表。默认仍是自动。

### 追踪 ≠ 出现在菜单栏（1.1.6）

两个问题被当成一个开关问了很久：**查不查**，和**要不要在菜单栏占位**。八家一起挤，栏位先用完的
永远不是读者的兴趣，而此前唯一的控制是一个对所有家一起生效的密度开关。现在
`Prefs.showsInMenuBar(_:)` 管后者。1.8.0 起两个问题在设置的两页上：查不查在「工具」，占不占位在「显示」。

`menuBarProviders` **空集表示全部** —— 升级绝不能悄悄清空谁的菜单栏；集合只在读者第一次拿掉
某一家时才被具象化（`setMenuBar`）。

顺带修掉一个真 bug:`StatusIcon.providers` 的门控以一个「匹配除这两家之外全部」的 `||` 分句结尾，
于是**其余五家绕过了追踪开关**——开关在别处都生效，唯独在菜单栏不生效。现在只有一道门,
并且有结构测试盯着不许再开旁路。
