# PWE AI Bar — 会话约定

现状和约定在 `docs/HANDOFF.md`，机制在 `docs/MECHANISMS.md`，发版步骤在 `docs/RELEASE.md`；整组约定在上一级 `07 TOOLS/CLAUDE.md`。本文件只放写作规则和术语表。

## 写作规则 · STE-lite v1

适用：操作步骤、发布和回滚、交接（HANDOFF、「等 Lee」）、警告、写给其他会话的说明。

1. 一步一个动作。动词在前。条件放在句首：「如果……，就……」。
2. 句长：中文不超过 40 字，英文不超过 20 词。代码、路径、命令不计。
3. 每一步写成功判据：期望的输出、状态码或版本号。`healthy`、退出码 0 不算证据，除非写明它证明了什么。
4. 警告用 `> ⚠️`。第一句写做什么或不做什么，第二句写不照做的后果，然后写原因。一个警告只讲一个危险。
5. 用主动语态。待办写明负责人。
6. 一词一义：只用本仓库术语表里的词。一个新词有两个意思时，先拆成两个词，再写进表里。
7. 会变的值带日期：「2026-10-03 实测」。没核实的写「未核实」，并写原因。没做的不写成已做。
8. 步骤、原因、事故经过分开放。事故经过不打断步骤。

不适用：
- 说明和原因段：不限句长，但第一句给结论。
- 历史日志（*-LOG.md、按日期记的流水）：保留原样。
- 产品文案和品牌文案（任何语言）、App Store 文案、面向访客的 AI prompt。
- 交接文件里「等 Lee」条目的格式：沿用全局约定，这里不改。
- TTS 旁白和配音稿：不拆句（qwen-tts 实测：拆句 10 次全败）。
- 经文、古籍、文化内容。

旧文档不批量改写。你改哪一节，就按规则整理哪一节。

## 本仓库的范围
- 适用：`docs/HANDOFF.md`、`docs/MECHANISMS.md`、`docs/RELEASE.md`、`docs/reviews/`、`docs/MAC_HANDOFF_*.md`、`docs/BRIEF_*.md`。
- 不适用：`README*.md`（给客户的）、`docs/history/`（历史，留档不再维护）。

## 术语表
| 用这个 | 意思（只有这一个） | 不要用 |
|---|---|---|
| 登录 | Claude Code 存在钥匙串里的那一条（服务名 `Claude Code-credentials`），里面有令牌和到期时间 | 凭据、credential；单写「记录」（「记录」还指写进 defaults 的记录和留下的书面记录） |
| 登录项 | macOS 登录时自动启动本 app 的那个开关 | 单写「登录」 |
| 令牌 | 调用额度端点用的 OAuth access token：来自登录，或读者在设置里填的「备用令牌」（1.8.0 前叫「手动令牌」） | token |
| token | 模型用量的计数单位（奖杯页的 token 数） | 令牌 |
| 续期 | 用登录里的 refresh token 换一枚新令牌，再写回登录。1.5.0 起只有 Claude Code 做 | 刷新、refresh（旧代码 `ClaudeUsageClient.refresh`、`claudeRefreshAt` 里的 refresh 就是续期） |
| 刷新 | 立刻再读一次额度：面板的「刷新」、菜单的「立即刷新」 | 续期 |
| 额度窗口 | 一段会重置的额度周期，如五小时窗口、周窗口 | 单写「窗口」（它在本仓库还指 macOS 窗口，也被用来说一段时间缝） |
| 陈旧 | 读数是上一次成功读到的，现在读不到新的（`isStale`；界面上显示「旧读数」） | stale 指钩子脚本过时（界面上写「钩子脚本是旧版本的」） |
| 更新清单 | Sparkle 读的那份 XML（appcast），地址 `https://pwestudio.site/updates/aibar.xml`，由工具站生成并签名 | feed、appcast；单写「清单」 |
| 限流 | 服务器返回 429，按 `Retry-After` 或退避等待后再问 | rate limit、速率限制（`rateLimitTier` 是档位，`quotaLimits` 是额度窗口的上限） |
