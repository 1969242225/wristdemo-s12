# 腕上 Demo 0.1.0

适用：只有 Windows 电脑、已配对 iPhone 的 Apple Watch Series 12 用户。目标是先验证免费开发账号是否能够安装自己的原生 watchOS 应用，不是正式上架版本。

## Demo 功能

- iPhone 宿主 App：安装验证说明。
- Apple Watch App：Hello, S12!、测试计数、重置计数。计数通过 AppStorage 保存在手表本地。
- 不申请 HealthKit、推送、App Group 或 iCloud 等可能要求付费账号的能力；不联网、不上传数据。

## 1. 免费编译

此项目使用 XcodeGen 描述 iPhone 与 watchOS 两个独立 target，Watch App 作为 iPhone App 的内嵌伴侣应用。
GitHub Actions 使用标准的 xcode-27 macOS runner；公开仓库的标准 runner 免费。此工作流明确跳过私有仓库，避免消耗私有仓库的计费分钟。

1. 解压此项目。在 GitHub 创建一个新的**公开**空仓库（仅在你同意公开此次没有私密信息的 Demo 源码时使用）。
2. 用 Git 把解压后 WristDemo 文件夹内的**全部**文件推送到仓库根目录，不能漏掉隐藏目录 .github/workflows。
   在 PowerShell 中，进入项目目录后执行（将 URL 换成你的仓库地址）：
   ```powershell
   git init -b main
   git add .
   git commit -m "Initial watchOS install demo"
   git remote add origin https://github.com/YOUR_ACCOUNT/WristDemo.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库的 Actions 标签，选择 Build iPhone + Apple Watch IPA。提交 main 后自动运行，也可以点 Run workflow 手动运行。
4. 只有 Build and validate device IPA 步骤成功，且上传产物成功，才代表构建通过。
5. 下载 Artifacts 中的 WristDemo-unsigned（ZIP），解压得到 WristDemo-unsigned.ipa、SHA256SUMS.txt 和 validation.txt。
6. IPA 是 device Release build，尚未进行个人开发账号签名，不能直接打开安装。

如果你有可用的 Mac，也可以在 Xcode 27+ 上安装 XcodeGen，然后运行：
```bash
brew install xcodegen
bash scripts/build_ipa.sh
```

## 2. Windows 安装到 Apple Watch（第三方实验方案）

- Windows 10 22H2/11 x64，Apple Devices 或 iTunes 提供 Apple Mobile Device Service，WebView2，USB 数据线。
- 已有配对好 S12 的 iPhone，建议专门的 Apple 测试账号。请勿把密码、证书、配对文件或 Apple ID 验证码发给他人、上传到 GitHub 或放入 CI 的日志。
- WatchBridge 是第三方开源工具，不是 Apple 官方提供，并且 Windows 发布的可执行文件未签名。请在自行核实源码、发布者及校验和后决定是否使用。建议先测试，不要在涉及重要数据的生产设备上贸然操作。

1. 从原项目 [WatchBridge Releases](https://github.com/AdminZachary/WatchBridge/releases) 下载 v0.1.10 或兼容的更新稳定版 Windows 压缩包。
2. 在 iPhone 已配对 S12 的情况下，使用 USB 连接 Windows，并在 iPhone 确认信任电脑。
3. 按 WatchBridge 官方项目文档操作，让手表显示开发者模式开关；在手表上自行打开开发者模式、重启并确认信任。
4. 按工具的提示登录个人 Apple 测试账号，选择刚刚生成的 WristDemo-unsigned.ipa，进行签名安装。
5. 在 S12 App 列表打开“腕上Demo”：显示 Hello, S12!，点击测试 +1，退出并重新打开后检查保存的计数。安装 iPhone 宿主不等于手表安装成功，两端必须分别验证。
6. 免费个人开发签名通常 7 天到期。WatchBridge 声称支持 Wi-Fi 自动续签，但该设备是否成功仍需单独检查；不要依赖未验证的自动续签。

注意：WatchBridge 当前要求 IPA 内嵌 iPhone 宿主和 Watch/*.app，不支持单独的 watch-only 包。Apple 更新可能影响第三方工具签名或安装。免费账号也无法获得部分高级 entitlement。

## 3. 本地检测

```bash
python3 -m unittest discover -s tests -v
bash -n scripts/build_ipa.sh
```

脚本 verify_ipa.py 检查 ZIP 完整性、两个 app 的 bundle ID 及配对关系、设备平台、版本一致性和 Mach-O 文件头。它不能验证签名、设备兼容性或真实运行。

## 4. 当前验证范围

Dot 云电脑为 Linux，没有 Xcode 或 Apple SDK。源码、配置 JSON/YAML、脚本语法及 5 个 IPA 结构检查单元测试已验证；**真实 Xcode 编译、最终 IPA 及 S12 安装未验证**。当前未登录 GitHub，未创建或公开仓库。不能将源码压缩包当 IPA 安装。

参考：
- GitHub Xcode runner: https://blog.github.com/changelog/2026-10-15-xcode-27-runner-image-generally-available/
- GitHub 免费标准 runner: https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job
- WatchBridge 项目: https://github.com/AdminZachary/WatchBridge
- S12 社区实测: https://github.com/AdminZachary/WatchBridge/pull/35
- Apple 免费签名: https://developer.apple.com/help/account/basics/about-your-developer-account/

## v0.2 — 腕上AI (分支 wrist-ai-v0.2)

原生 iPhone + watchOS 对话助手。使用自行配置的 HTTPS Anthropic Messages-compatible endpoint (`/v1/messages`)；不包含 API Key 或账号数据。iPhone 配置页支持向打开的已配对手表传输设置；密钥使用各自的本机 Keychain。手表端本地保存最近 40 条对话，调用时只取有限上下文，可新建对话清除。支持系统文本输入/听写（非实时语音通话），手动重试与取消、按需系统语音朗读。实验工具可获取本地时间、提出提醒建议；提醒需用户确认。本地通知需系统授权。

首次使用：安装后在 iPhone 打开 腕上AI，输入 HTTPS Base URL、模型 ID、新的 API Key，再打开手表腕上AI、保持亮屏，点击 iPhone 的“保存并发送到 Apple Watch”。也可在手表端输入。经中转站的对话请求会产生服务商可能收取的费用；不要发送生产机密。不会使用 OpenAI ChatGPT/Codex 账户或额度。

配置变更服务地址/模型会清除手表聊天历史。API 请求失败不会自动重试；不跟随 HTTP 重定向。工具默认关闭；如中转不兼容 tools 参数保持关闭。免费签名有效期仍遵循 Apple 个人团队限制。
