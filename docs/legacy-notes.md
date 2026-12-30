# 历史开发记录（非当前安装指南）

以下为此前各阶段的原始记录，含当时限制和测试状态，以根目录 README 的当前状态为准。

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

### 星语 v0.3.0

- 新品牌「星语」，深海蓝背景、蓝紫轨道波形图标与聊天/语音配色，iPhone 设置页和 Apple Watch 统一视觉。
- Watch WidgetKit 扩展包含三个独立表盘快捷组件：星语对话、星语听写、星语语音。支持圆形、矩形、行内、角落；具体可用位置取决于表盘。长按表盘 → 编辑 → 复杂功能，选择相应组件。
- 三个入口分别打开聊天、快速听写界面、语音助手界面。听写使用 watchOS 系统输入；语音助手在用户发送文本后自动朗读回答，可停止或重听。没有实时音频通话，也没有新增付费语音服务。
- 延续 v0.2.0 中转站协议、密钥本地存储和提醒确认；提供细分网络错误码。不自动重发请求。
- IPA 内新增 Watch/…app/PlugIns/WristAIComplication.appex，必须使用支持嵌套 watchOS WidgetKit 扩展签名的工具安装。免费签名工具不保证支持所有扩展；若签名失败或表盘找不到组件，保留 v0.2.0 使用并检查安装日志。
- WidgetKit 只包含静态快捷按钮，不访问密钥及聊天历史，不在表盘显示隐私信息。

#### 长上下文、记忆和速度
- 默认提交最近最多 1,000,000 字符上下文，可在 iPhone 或手表的设置选择 20,000 至 1,000,000 字符（并非 token）。实际模型限制及费用由中转站决定；更长上下文会增加输入费用及首字延迟。
- 手表以本机 JSONL 日志保存完整对话，不再只保留最近 40 条，界面按需展开早期记录。旧版历史迁移到本地文件。清除对话会删除本地日志；如切换服务地址或模型，现有版本仍会清除对话以免把旧服务的内容带入新服务。
- 可在 iPhone 手动维护最多 16,000 字符个人记忆，保存并同步后随请求发送。记忆不需要单独调用模型；不会自动提取、上传或总结个人数据。不要在记忆里写入密码、单位机密等敏感内容。
- 默认启用 Anthropic SSE 流式回复（需中转站支持），边生成边显示；若服务返回普通 JSON，则读取同一响应，不重发。工具模式仍为普通请求。网络失败不自动重试；不支持流式时可在设置关闭。共享临时 HTTPS 会话可复用连接，无 Cookie、无缓存、不跟随重定向。语音助手会在回复完成后自动朗读。

#### iPhone 本地备份和恢复
- 手表主界面本地备份图标 → 备份到 iPhone。配对设备通过 WatchConnectivity 文件传输队列传输；手机端「聊天记录本地备份」显示保存时间和记录数。需要等待两端确认，后台传输不保证立即完成。
- 手机端选择「发送备份到 Apple Watch」，手表打开本地备份页面，收到后确认恢复。为了避免误发给不同服务，恢复时要求当前配置的 API 地址和模型与备份匹配。
- 备份只包含对话记录、API 地址、模型和备份时间，不含 API Key 或个人记忆设置；不会上传云端或调用模型。备份仅在 iPhone 应用沙盒中；不要卸载手机 App，否则备份也会丢失。需要时可以手动删除。
- 备份暂用 64MB 单文件安全上限；超过时保留原历史，提示无法发送。真实 WatchConnectivity 文件传输与侧载签名兼容性必须在配对真机验证。

### 星语 v0.4.0 本地源码预览（未编译、未发布）

- 保留原 iPhone host / watchOS bundle ID、100 万字符上下文上限、流式文本与本地历史备份。
- 修复表盘组件 bundle ID 为 `com.wristdemo.installcheck.watchkitapp.startalkwidget`，采用轨道细线图形。输入区固定在底部，简化消息气泡与更多菜单。
- 手表长按录音、松开发送给配对 iPhone；需要在 iPhone 星语内主动开启本机中文语音识别。最多 18 秒、48KB；系统不支持或两设备无法连接时自动退回系统听写，未配置独立语音 API。录音仅用于本机识别、完成/失败后清除，不上传中转站/云端。
- iPhone「星语免费云端」设置单独的 HTTPS 服务端与访问令牌（非模型 Key）；令牌仅入各自设备钥匙串，通过主动 WCSession 消息同步。服务端地址留空、令牌留空，仓库无个人域名或密钥。更改地址须重新输入令牌。
- 云端任务管理：每天指定时间、暂停/启用、编辑、删除；删除须确认。收件箱展示服务端结果，可标记已读。AI 工具显式开启：RSS 查询、任务列表、提出每日任务建议，写入必须经用户确认。没有开放任意 URL、shell 或任意工具执行能力；不假冒全网搜索。工具模式使用普通非流式响应，普通聊天仍可流式；工具查询内容可能发给用户配置的模型。若中转站不支持工具，可关闭并直接使用手动管理。
- 云端模型摘要需要管理员自行在 Worker 配置 MODEL_URL（完整 HTTPS /v1/messages）、MODEL_NAME 和 MODEL_KEY（Secret）；使用模型会消耗中转站额度。默认 Cloudflare 部署没有真实模型 key、没有 RSS 源。先配置真实可信 RSS 并手动测试；没有源时不给出虚构新闻。任务录入不自动启用模型。
- 应用不提供永久后台运行或 APNs 推送。服务端独立定时执行，手表打开收件箱查询。实际设备语音、网络、表盘显示需真机验证。
- 这份源码尚未运行 Apple Xcode 构建或 Swift 类型检查；仅完成 Swift 语法解析、已有 IPA Python 结构测试及差异检查。Swift mock tests 已追加，等明确批准后在免费 GitHub macOS runner 上完整执行并打包。未推送任何改动。
