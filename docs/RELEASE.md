# 发版步骤

写于 2026-12-29，照 `scripts/release.sh` 和 `scripts/package.sh` 的现状整理。**未核实**：没有人照着这一页在第二台 Mac 上走过。

负责人：每一步标了「Lee」的只能 Lee 做，其余由发版机上的会话做。

> ⚠️ GitHub release 发出后，不要替换上面的 DMG。
> 替换后，工具站的部署会停，已装的 app 也会拒绝这次更新。
> 原因：更新清单里的签名和字节数是对那个文件算的。

## 一、第一次用一台 Mac 发版

1. **Lee**：把 Developer ID 证书连私钥（`.p12`）导入登录钥匙串。
   成功判据：`security find-identity -v -p codesigning` 列出 `Developer ID Application`。
2. **Lee**：运行 `xcrun notarytool store-credentials PWE_NOTARY --team-id 2SQV3H5MH9 --apple-id <你的 Apple ID>`。
   成功判据：`xcrun notarytool history --keychain-profile PWE_NOTARY` 列出以前的提交。
3. **Lee**：把更新签名的私钥导入登录钥匙串，账户名 `pwe-tools`（步骤在 `07 TOOLS/AUTO-UPDATE.md` §1）。
   成功判据：`scripts/release.sh` 的预检打印 `✓ update signing key: account pwe-tools`。
4. 确认 `07 TOOLS` 文件夹在：仓库要放在它里面，旁边有 `sparkle-deps.sh` 和 `ship-check.sh`。
   成功判据：在仓库里运行 `ls ../sparkle-deps.sh ../ship-check.sh`，两个都列出来。

## 二、试打一次安装盘，不上传

这一步不发布、不打标签、不推送。

1. 运行 `swift test --scratch-path "$TMPDIR/pweaibar-spm"`。
   成功判据：最后一行是 `Executed … tests, with 0 failures`。
2. 运行 `PWEBAR_DIST="$TMPDIR/pweaibar-trial" ./scripts/package.sh --notarize`。
   成功判据：该文件夹里有 `PWE-AI-Bar-<版本>.dmg`。
3. 运行 `spctl -a -t open --context context:primary-signature -vv "$TMPDIR"/pweaibar-trial/*.dmg`。
   成功判据：输出里有 `source=Notarized Developer ID`。

## 三、正式发版

1. 切到 `main`，拉到最新。
   成功判据：`git status` 显示干净，并且与 `origin/main` 一致。
2. 等 GitHub 上 `main` 最新一次 CI 跑完。
   成功判据：Test 一步是绿的。如果显示 cancelled 而且没有一步跑过，就是没分到机器，重跑。
3. 写好更新说明，存成仓库外的一个 `.md` 文件。
   成功判据：中英文各一段，说的是用户看得见的变化。
4. **Lee** 说「发」以后，运行 `scripts/release.sh <版本> <说明文件>`。
   成功判据：最后打印 `Done.` 和 release 的网址，上面有 `✓ published checksum matches`。
5. 复制脚本末尾打印的 `edSignature`、`length`、`build`、`sha256`。
6. 把这四个值和 `notes_en`、`notes_cn` 两句话交给工具站会话。
   成功判据：对方回复已写进 `_release.js`。
7. **Lee** 在工具站会话里说「部署」。
   成功判据：`curl -s https://pwestudio.site/updates/aibar.xml` 里有新版本号。

> ⚠️ 第 7 步完成之前，不要对外说新版已发布。
> 在那之前，已装的 app 不会知道有新版。
> 原因：1.7.0 起 app 只读更新清单。

## 四、中途失败

- 如果 `git push` 之前失败，脚本会把 `VERSION` 和 cask 还原。修好原因，重跑同一条命令。
- 如果标签已经推上去，脚本会打印两种处理办法。首选换下一个修订号重发。

## 五、测试跑在哪些系统上

GitHub 的机器最旧是 macOS 15（macOS 14 的在 2026-11-02 停了，13 更早）。所以 13 和 14 没有自动测试，README 照实写了。
想在 macOS 26 上跑一遍：GitHub 的 Actions 页 → CI → Run workflow → 选 `macos-26`。这个按钮要等工作流文件进了 `main` 才出现。

每次 CI 会把测试画出来的面板、设置页、菜单栏图存成 `pictures`，留 7 天，不用 Mac 也能看界面。
