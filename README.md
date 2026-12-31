# 星语 StarTalk · 腕上的个人智能体

> 从一台 Windows 电脑出发，打造自己的 Apple Watch 个人 AI 助手。以个人 Jarvis 为长期目标，以原生手表交互、自选模型、可控工具和独立云端任务为核心，尽可能降低开发和运行成本。

**最新开发构建：v0.5.3 / build 8（2026-12-31）** · Swift / SwiftUI · iPhone + Apple Watch · Cloudflare Workers

- 历史公开预发布：[直接下载 v0.5.0 未签名 IPA](https://github.com/1969242225/wristdemo-s12/releases/download/v0.5.0/StarTalk-v0.5.0-unsigned.ipa) · [Release 与校验文件](https://github.com/1969242225/wristdemo-s12/releases/tag/v0.5.0)
- [最新源码 wrist-ai-v0.5.3](https://github.com/1969242225/wristdemo-s12/tree/wrist-ai-v0.5.3) · [v0.5.3 编译与测试记录 #14](https://github.com/1969242225/wristdemo-s12/actions/runs/52930410955)
- 本 README 介绍最新版本的整体方案；默认分支保留旧版源码，复现最新功能请切换 v0.5.3 分支。新版仅完成 Actions 免费构建，不新增公开 Release；安装前需自行签名，语音、后台提醒和长期稳定性仍需真机验证。

**核心理念：** 不买 Mac、不租常驻服务器、不依赖某个固定模型，依靠公开源码、云端原生编译、设备能力和可替换外部服务，构建可自主维护的微型个人 Agent。免费基础设施和模型推理费用分别核算。

## 一、项目起点与设计理论

本项目不是把网页聊天框缩小塞进手表，而是尝试让一个个人助手成为随手可用的腕上入口。起点是三个现实约束：只有 Windows 电脑，没有 Mac；希望使用个人已有的 AI 模型中转站，不绑定某一家 ChatGPT/Codex 订阅；希望定时任务在手机或电脑关闭后依然能够运行。

| 需求 | 设计决策 | 解决的问题 |
| --- | --- | --- |
| 快速、自然地问问题 | SwiftUI 原生 UI、表盘入口、点击或长按麦克风 | 避免每次掏手机、输入长文本 |
| 拥有个人记忆 | 手表本地完整记录、可配长上下文、手动长期记忆、iPhone 备份 | 让对话具有连续性；不依赖单一云端账号 |
| 自选 AI 模型 | Anthropic Messages 兼容协议、可配 Base URL / 模型 / API Key | 将模型服务与客户端解耦 |
| 从 Chatbot 到 Agent | 白名单函数调用、参数校验、读写分离、用户确认 | AI 可查询和提出任务，而不拥有任意执行权限 |
| 持久定时任务 | Serverless Worker + D1 持久化 + Cron | watchOS 受后台执行限制，不能代替全天在线服务器 |
| 无 Mac 开发 | Windows / 云端 Linux 编辑源码，GitHub Actions macOS 编译，Windows 签名安装 | 将写代码、Apple SDK 编译、设备签名三个阶段拆开 |
| 低成本、可维护 | 开源工具、标准免费 runner、免费域名和云端免费档优先 | 不自动付费；模型调用与免费基础设施分别计量 |

理论上，星语采用 **端侧交互 + 配对设备协作 + 模型推理 + 云端执行** 的分层架构。推理只是理解和生成文本；Agent 还需要工具、状态、权限、调度与结果交付。将工具执行从模型推理中分离，比赋予模型任意网络或 Shell 权限更易控制、测试和审计。

## 二、系统架构

```text
                         使用者 / Apple Watch
                                  │
                    表盘 WidgetKit / SwiftUI 聊天
                    ┌─────────────┴─────────────┐
                    │                         │
             手表本地历史和记忆            声音与输入交互
                    │                         │
                    │                 WatchConnectivity
                    │                         │
                    │                 配对 iPhone
                    │            配置 / Keychain / 本机 ASR / 备份
                    │                         │
       HTTPS + Anthropic Messages              │
          自定义模型中转站 ── AI 推理           │
                    │                         │
                    └──── 白名单工具请求 ───────┘
                                  │ HTTPS + Bearer Token
                          Cloudflare Worker
                    ┌─────────────┼─────────────┐
                    │             │             │
                RSS/Atom       D1 / SQL       Cron Trigger
                 信息源        任务 / 收件箱    每分钟检查到期任务
                    │             │             │
                    └──── 可选模型摘要 / 结果持久化 ┘
                                  │
                        Tavily Search / Extract
                        （即时全网检索、网页阅读）
```

五个相互解耦的部分：

1. **Apple Watch**：聊天展示、表盘入口、录音、语音合成、历史记录、工具确认与云端收件箱。
2. **配对 iPhone**：大屏配置自定义服务，保管凭据，通过 WatchConnectivity 下发配置、处理本地语音识别和历史备份。
3. **模型中转站**：提供兼容 Anthropic Messages 的 HTTPS 接口，用户自行选择服务与模型，不通过 Dot 或 Codex 账号推理。
4. **云端任务服务器**：通过 Cloudflare Workers 接收任务请求；Cron 驱动实际执行，D1 保存任务状态、运行记录和收件箱。与开发用的云电脑完全独立。
5. **可替换搜索服务**：Tavily 提供 Search / Extract API，Worker 保管其 Key 并代理只读请求。模型本身无需具有原生联网能力，也不用将搜索凭据下发手表。

## 三、核心功能与实现原理

### 3.1 AI 对话：模型无关、流式响应

客户端以 Swift 的 URLSession 发起 POST /v1/messages，自动规范化用户填写的 HTTPS Base URL，携带 x-api-key、anthropic-version 与 JSON 消息体。由用户选择模型 ID、API Key、最大输出和流式模式；兼容不同的 Anthropic Messages 中转站，不内置真实密钥。

普通对话使用 SSE（Server-Sent Events），接收 content_block_delta 等事件，逐步更新 UI；用户可取消，失败保留已显示内容，手动重试，避免自动重复计费。工具模式使用普通 JSON 请求，解析 tool_use / tool_result，再让模型生成回复。协议和工具逻辑集中在 Shared/RelayCore.swift，不与视图绑定。

普通对话路径不经过 Worker 或 Tavily，避免为每句问候额外发起搜索。模型最大输出默认 1,024 tokens，可配 256–4,096；上下文字符预算与模型实际 token 窗口不同。

### 3.2 长上下文与个人记忆

默认上下文预算为 **1,000,000 字符（不是 100 万 token）**，可切换 2 万 / 6.4 万 / 12.8 万 / 25.6 万 / 51.2 万 / 100 万字符。请求按时间逆序挑选最近完整消息至预算上限，再恢复原顺序；历史文件本身仍保存在手表 JSONL 中。手动维护长期记忆最多 16,000 字符，随系统提示传入模型。

手表与 iPhone 分工：手表是主要对话记录保存端，iPhone 支持主动发起本地备份与恢复，减少换表或重新签名导致的数据丢失风险。当前不是自动向量检索、无限记忆或跨设备云端数据库同步。模型实际上下文和费用受中转站限制；越长上下文通常首字等待越久。

### 3.3 两种语音交互：降低腕上输入成本

| 模式 | 实现 |
| --- | --- |
| 长按麦克风 | 长按约 240ms 开始录音，红色波形和触觉反馈提示；松手结束并发送，短按不误触发请求 |
| 点击麦克风 | 前台连续语音实验模式；约 80ms 采样音量，检测讲话与约 0.85s 停顿，自动提交；12s 无讲话则暂停 |
| ASR | 手表 AVAudioRecorder 采集一段音频，WatchConnectivity 传至配对 iPhone；Speech 的 SFSpeechURLRecognitionRequest 要求本机中文识别，不向第三方上传录音 |
| LLM | 识别后的文字走原本的模型中转站 API，与聊天记录共用 |
| TTS | 手表 AVSpeechSynthesizer 朗读模型结果；普通流式答复分句播放，去重并限制朗读 1,500 字符 |

每段录音最长 18 秒、48KB；需要麦克风许可、手机识别能力和配对通信。连续语音在播放期间暂停收听以避免回声误发，可手动打断、暂停、结束；播放后自动恢复收听。因此是近似通话体验的自动轮次模式，不是 ChatGPT 式原生实时全双工、音频直传或语音自动抢话。实际识别准确率、连接和感知延迟需再测试。

### 3.4 手表原生界面与表盘入口

品牌名为星语，视觉采用深色、蓝紫点缀与轨道细线图标。v0.5.0 将底部输入、发送和麦克风合并成紧凑栏，默认正文 14pt，可选 13/14/15/17pt，支持系统动态字号，让小屏尽量展示更多对话。WidgetKit 提供聊天、听写及语音三种 Complication 入口，通过应用 URL Scheme 跳转到对应页面；具体可用样式取决于表盘和 watchOS。

### 3.5 Agent 工具调用：可理解任务，但不能越权

工具通过 JSON Schema 声明，模型只能请求已启用的白名单能力；客户端实现参数验证与执行回传。默认关闭实验工具，需自行开启。

| AI 工具名 | 功能 | 执行位置 / 权限 |
| --- | --- | --- |
| get_local_time | 获取本地时间 | 手表，只读 |
| propose_reminder | 提醒建议（1 分钟至 7 天） | 手表，实际创建需确认 |
| search_news | 检索新闻或时事关键词 | 云端，仅配置的 RSS/Atom，只读 |
| web_search | 按关键词搜索全网，可指定时间范围 | Worker → Tavily Search，只读 |
| web_fetch | 阅读检索结果中的 HTTPS 链接或用户明确给出的公开链接 | Worker → Tavily Extract，只读 |
| list_scheduled_tasks | 查看自己的任务与状态 | 云端，只读 |
| propose_daily_task | 提议每日定时新闻任务 | 云端，先显示建议，再由用户确认创建 |

例如用户说“每天北京时间 9 点整理今日热点”，模型可提出标题、关键词、09:00、Asia/Shanghai 和是否调用模型摘要；App 展示确认后才发 POST /tasks。后台独立运行，结果写入收件箱。任务可在客户端明确操作下创建、编辑、启停、删除。模型只在工具启用且配置完成时获得联网能力；不能控制电脑、执行任意命令、访问任意手机资料或无确认执行外部写操作。

### 3.6 让任意兼容模型获得真实联网能力

同一个模型 ID 在桌面 Agent 与普通 API 中可能表现不同：桌面 Agent 往往额外提供搜索和网页抓取工具；仅调用 Messages 接口并不会自动拥有这些工具。因此星语不把模型的文字自述当成联网证明，而是在客户端实现独立的工具执行循环。

```text
用户：“今日新闻”
  → Watch：实时查询识别、检查全网搜索与云端工具开关
  → 中转站 LLM：接收 web_search / web_fetch 的 JSON Schema
  → tool_use：模型提出关键词或网址
  → Watch 校验参数 → HTTPS + Agent Token → Cloudflare Worker
  → Tavily Search / Extract → 真实网页资料 JSON
  → Watch tool_result → LLM 综合、附上新闻来源和日期
  → 保存对话 → 展示 / 朗读 / 回复完成提醒
```

- 实时全网搜索与定时 RSS 任务是独立路径，RSS 未配置不等于搜索不可用。当前搜索使用基础检索，每次最多 5 条结果；网页阅读每次一个网址。服务端保留提供方实际返回的摘要和正文，不再按 1,000 / 5,000 字符静默裁剪。2 MB 安全响应边界超出时明确报错；不是无限载荷。
- 一次联网问答最多 3 次工具调用、4 轮模型请求，防止无限循环和额度失控。模型必须支持 Anthropic 工具协议；工具失败时说明，不能编造实时新闻。工具多轮会增加往返延迟及 relay token 消耗。
- 检索关键词限定当前公开主题；网页链接限定用户提供或实际搜索所得，工具结果视为不可信资料。Worker 只向固定搜索提供商 API 发送请求，不把模型给出的 URL 当作任意网络目的地直接访问。搜索提供方可见查询内容，不应传入隐私、历史记忆或密钥。

### 3.7 Serverless 调度与信息管道

服务端曾探索 Java / Spring Boot 常驻服务原型，最终因需要电脑关闭后仍在线、且坚持零服务器租赁费用，选择 Cloudflare Workers + D1 + Cron。

```text
自然语言 → LLM 任务建议 → 用户确认 → Worker REST API
→ D1 保存任务与下次运行时间 → 每分钟 Cron 检查到期任务
→ 原子领用 / 运行 ID / 租约 → RSS 抓取、过滤、去重
→ 可选模型摘要 → D1 收件箱 → 客户端读取并标记已读
```

D1 提供 SQL 数据库；任务保存时间、时区、启用状态、下次运行时间、运行 ID、租约与结果状态。处理到期任务时通过数据库条件更新领取，降低重复执行风险，并持久化结果；异常或中断不自动重复已可能产生费用的模型调用。时间固定支持北京时间、日本时间及 UTC；最多 30 个任务，每分钟最多领用一个，多个同一时刻任务可能延后。当前抓取最多 3 个配置源，每源最多 128KB、最多 12 条资料；没有来源或结果时明确提示。可选摘要需服务端单独配置模型，不能凭空生成真实新闻。

### 3.8 息屏体验与错误提示（v0.5.3）

手表缩小屏幕不应牺牲有效聊天区域：沉浸式布局减少留白，支持关闭以防圆角和系统时间遮挡；紧凑正文默认 14pt，较早消息可按需展开，历史仍完整保存。

回复成功且保存本地后，前台调用 WatchKit 的触觉反馈；非 active 状态使用 UserNotifications 本地通知，通知只显示“回复已到达”而不暴露聊天内容。首次需授予通知权限，可在设置关闭。连续语音息屏时停止录音和朗读，但不主动取消正在等待的模型请求；用户主动打断/结束仍可以取消。watchOS 完全挂起时网络请求或通知可能延迟，**这不是 APNs 云推送，也不能保证永久后台运行**。

语音临时提示约 5 秒自动消失，聊天错误约 6 秒消失，可手动关闭；实际失败时保留精简重试入口，不自动重复可能计费的请求。

## 四、所有技术与工具清单

| 层次 | 具体工具 / 技术 | 在本项目中的职责 |
| --- | --- | --- |
| 开发环境 | Windows、Dot 云电脑（Linux） | Windows 负责真机安装；云端 Linux 负责源码编辑、Git、静态检查和后端开发。Dot 属于开发辅助而非部署服务器 |
| AI 辅助开发 | ChatGPT Dot | 需求分析、原型迭代、编写源码、测试与构建排障；非 App 推理依赖 |
| 版本管理 | Git、GitHub | 源码、历史版本分支、文档、版本标签、Release 与文件校验 |
| 仓库操作 | GitHub Web、GitHub CLI gh | 提交、手动触发构建、查询运行记录、将校验后产物附入 Release |
| 客户端语言 | Swift | 原生 iOS / watchOS 业务与协议实现 |
| 界面框架 | SwiftUI | 手表聊天、设置、任务、iPhone 配置页 |
| 表盘 | WidgetKit、SwiftUI、URL Scheme | 三种快捷组件与页面跳转 |
| 配对通信 | WatchConnectivity / WCSession | 设备配置、录音传递、识别结果、历史备份 |
| 语音 | AVFoundation（AVAudioRecorder、AVSpeechSynthesizer）、Apple Speech | 录音、本地朗读、iPhone 本机中文 ASR |
| 客户端网络 | Foundation、URLSession、SSE、JSON、HTTPS | 模型和 Agent API 请求、流式响应、错误处理 |
| 客户端存储 | Keychain / Security、JSONL、本地文件 | 密钥、配置、对话记录与备份 |
| AI 协议 | Anthropic Messages /v1/messages、JSON Schema | 自定义模型接入、函数调用与结果返回 |
| 全网搜索与网页提取 | Tavily Search API、Extract API | 为兼容模型提供实时外部信息，不依赖模型原生联网；基础检索使用免费 credits |
| 设备提醒 | WatchKit、UserNotifications | 成功触觉反馈、息屏本地通知及权限控制 |
| 云端执行 | Cloudflare Workers、TypeScript | 无需自管常驻机器的 HTTP API 和任务处理 |
| 云端存储 | Cloudflare D1、SQL Migration | 任务状态、运行幂等性和消息收件箱 |
| 云端调度 | Cloudflare Cron Triggers | 每分钟唤醒 Worker，检查到期任务 |
| 云端工具链 | Node.js、npm、TypeScript tsc、Wrangler CLI、esbuild | 安装依赖、类型检查、打包、D1 迁移、部署 |
| 云端测试 | Node Test Runner、Miniflare / workerd | 测试 API、定时触发和实际本地 D1 绑定 |
| 免费域名 | DigitalPlat FreeDomain、Cloudflare DNS、Worker Custom Domain | 从默认 workers.dev 域名切换至可自主管理的免费域名并使用 HTTPS；国内访问需实际验证 |
| Apple 编译 | Xcode、Apple SDK、xcodebuild、XcodeGen、Homebrew | 生成 Xcode 工程、构建 iPhone / Watch / Widget 真机应用；CI 按需安装 XcodeGen |
| 持续集成 | GitHub Actions、macOS 标准 runner、Ubuntu 标准 runner | 免费公开仓库手动编译及发布校验；不会使用私有仓库付费构建路径 |
| 安装 | WatchBridge、Windows Apple 设备驱动、USB / Wi-Fi、Apple ID | 配对 iPhone 与手表、启用开发者模式、签名与安装；社区第三方方案 |
| 校验与测试 | Python 3、unittest、plistlib、ZipFile、SHA-256、Swift mock tests | IPA 内容、Bundle ID、Widget 扩展、版本、协议、录音状态与朗读边界测试 |

## 五、从理论到真机：完整研发与交付流程

1. **验证可行性（v0.1）**：最小计数器 Demo，先解决没有 Mac 时的编译、签名、设备配对与安装。已在目标 Apple Watch Series 12 上实际运行并增加计数。
2. **验证模型（v0.2）**：引入原生聊天与模型客户端、iPhone 配置同步；使用自定义 Anthropic 兼容中转站，真实手表问答成功。网络错误与证书问题分别排查，不把签名成功误认为 API 可用。
3. **扩展个人助手（v0.3）**：定名星语、WidgetKit 表盘、长上下文、个人记忆、流式响应、iPhone 历史备份；解决扩展 Bundle ID 冲突，将 Widget 后缀调整为独立标识。继续保留宿主和手表原始标识，以便版本迭代。
4. **接通云端 Agent（v0.4）**：实现 Worker REST API、D1、RSS 与定时调度，正常部署；默认 workers.dev 在实际测试网络超时，因此申请免费域名并绑定 Cloudflare Worker；手表配套客户端连接测试成功。新闻源、模型摘要和长期调度仍需联调。
5. **改进腕上交互（v0.5.0）**：压缩页面与聊天字体，修复长按只打开页面的问题，增加长按即录、松手发送与轻点连续语音的双入口。完成 Swift 及 IPA 测试、Xcode 真机目标构建；历史 v0.5.0 已公开预发布。
6. **v0.5.1–v0.5.2**：强化紧凑布局、模型和服务端设置；引入 Tavily 真正的搜索/网页阅读工具，消除固定正文裁剪，保留安全边界和工具轮次上限。实际 HTTP 搜索及网页提取已验证；手表配置同步和端到端联网需继续验证。
7. **v0.5.3**：新增回复完成提醒和自动消失的提示，息屏不主动取消语音模式内已发起的推理。公开源码 CI #14 成功，保持仅免费编译、不新增 Release。

### 5.1 不用 Mac，如何编译出 Apple Watch IPA？

Swift 源码可以在 Linux / Windows 编写，但 iOS/watchOS 的 Apple SDK 真机编译必须在具备 Xcode 的 macOS 机器完成。GitHub Actions 提供这里需要的 macOS 标准 runner：

```text
Windows / 云端 Linux 写代码 → Git Push / Web Commit
→ Actions 手动构建 → macOS runner + XcodeGen + Xcode
→ xcodebuild build → iPhone 宿主嵌入 Watch App 和 Widget
→ 生成未签名 IPA → Python 核查 → SHA-256 校验
→ Actions Artifact（显式授权才发布 Release）→ 下载 → Windows WatchBridge 签名安装
```

三个 Xcode targets：WristDemo（iPhone）、WristDemoWatch（watchOS）、WristAIComplication（WidgetKit）；由 project.yml 统一生成。最低编译目标 iOS 18、watchOS 11，是否适用以具体设备及 SDK 为准。v0.5.0 原构建使用 macos-26-intel 标准 runner；公开仓库构建任务不自动运行，只手动触发。构建生成真正的设备目标二进制，而非模拟器包。

GitHub 操作：进入 [Actions](https://github.com/1969242225/wristdemo-s12/actions/workflows/build.yml)，Run workflow → 选择 wrist-ai-v0.5.3 → 保持 publish_existing 不勾选 → Run workflow。下载生成的 Actions Artifact，当前保留 7 天。工作流仅允许公开仓库的标准 runner；README 修改不会触发编译。已公开的历史 v0.5.0 无需重复编译。若有能够使用 Xcode 的 Mac，也可自行构建：

```bash
xcodegen generate
python3 -m unittest discover -s tests -v
bash scripts/build_ipa.sh
```

### 5.2 Windows 真机签名安装

1. 从自己的成功构建 Actions Artifact 下载 IPA 和校验文件，或从 [历史 v0.5.0 Release](https://github.com/1969242225/wristdemo-s12/releases/tag/v0.5.0) 下载对应旧版，核对 SHA-256。Windows PowerShell 可运行 Get-FileHash -Algorithm SHA256（指定 IPA 文件）。
2. 使用配对 iPhone，准备数据线、Apple 设备驱动，解锁 iPhone，确认信任此电脑；保持手表解锁、靠近手机。
3. 下载并核实 [WatchBridge](https://github.com/AdminZachary/WatchBridge) 官方项目来源；在 Windows 中选中 iPhone USB 连接，配对手表并根据提示开启开发者模式，重启手表完成确认。
4. 导入原始未签名 IPA，使用个人开发账号自行签名并安装；遇到登录或签名错误按实际提示排查，不提供 Apple ID 密码、证书、配对文件给他人。
5. 在 iPhone 和手表启动星语，按系统提示确认信任与权限。免费个人开发签名通常约 7 天有效，需要续签；不要将实验性安装方案当成 App Store 正式发布。

WatchBridge 社区工具支持首次 USB 配置后 Wi-Fi 安装与自动续签；需电脑运行且设备可达，不保证自动续签总能成功。WatchBridge 是独立社区项目，非 Apple 官方安装工具；此前旧版已安装成功，但不能保证所有账号、机型、系统版本或 Widget 扩展都能正常签名。官方替代路径是拥有 Mac 时使用 Xcode Personal Team 真机调试；App Store 发布是不同流程。

### 5.3 配置模型、语音与组件

- iPhone 星语内填写自定义 HTTPS Base URL、模型 ID、自己持有的 API Key（Anthropic Messages 兼容）；打开手表应用保持亮屏，保存并同步，先发送一句短消息验证。
- 在 iPhone 开启本机语音识别并确认系统授权，手表授权麦克风；轻点麦克风测试连续模式，长按测试录音，松手后识别；两种模式独立。
- 长按手表表盘 → 编辑 → Complication 槽位，选择星语聊天、听写或语音入口；布局依实际表盘为准。
- 设置聊天字号、上下文预算、模型工具权限和手动个人记忆。更新前先备份历史，避免重新签名/重装问题。

## 六、云端免费部署与 API

部署使用个人 Cloudflare 账号的 Workers Free、D1、Cron；免费域名来自 DigitalPlat，Cloudflare DNS 负责域名配置。个人部署地址、D1 ID、访问令牌、模型 Key 都不提交 Git。本项目不绑定他人的服务，复现者需要自己的账号和配置。

完整步骤见 [服务端 README](https://github.com/1969242225/wristdemo-s12/blob/wrist-ai-v0.5.3/server/README.md)。

```bash
cd server
npm ci
npm run check
npm test
npm run test:runtime
```

1. Cloudflare Dashboard 创建独立 D1，在 wrangler.jsonc 替换模板数据库 ID，应用 migrations/0001_init.sql。按核实过的账号与资源配置执行 Wrangler 部署。
2. 将不少于 32 字符的独立随机 AGENT_TOKEN 设为 Worker Secret；验证没有令牌返回 401，正确令牌返回 200。注意这不是模型 API Key，也不是 Cloudflare 管理账号令牌。
3. 配置 HTTPS 地址，必要时注册自己的免费域名、设置 DNS 并绑定 Worker Custom Domain；用 iPhone / 手表的实际网络测试是否可达。域名免费期限、DNS 与地区连通性不是永久保证。
4. 配置 RSS_FEEDS（最多 3 个可信来源）。若确需模型摘要，设置 MODEL_URL（完整 /v1/messages）、MODEL_NAME、MODEL_KEY（Secret）；模型可能产生用量或费用。先验证纯 RSS 任务，再开启 SCHEDULE_ENABLED 和 Cron。
5. 在 [Tavily](https://app.tavily.com/) 使用免费 Researcher 账户取得 Key，作为 Worker Secret `TAVILY_API_KEY` 配置；不启用按量付费。用于即时搜索，和 RSS、服务端摘要模型独立。
6. iPhone 星语云端配置页填写自己的服务端根地址、AGENT_TOKEN，测试连接、同步到手表。保持手表 App 前台直到确认同步；若同步失败，可在手表的任务/收件箱进入星语云端直接配置。单独打开“允许 AI 调用云端工具”和连接设置中的“全网搜索工具”。测试 /status 及真正的搜索接口，配置存在不等于调用成功。

所有接口前缀为 /api/v1，Header 为 Authorization: Bearer <AGENT_TOKEN>。

| HTTP | 路径 | 功能 |
| --- | --- | --- |
| GET | /status | 认证、调度、源与模型配置状态 |
| GET | /tools/time?zone=Asia/Shanghai | 时区时间 |
| GET | /tools/search?q=关键词 | 只检索已配置的 RSS/Atom |
| POST | /tools/web-search | JSON query、range（空/day/week/month），Tavily 基础搜索 |
| POST | /tools/web-fetch | JSON url，Tavily 基础网页提取 |
| GET、POST | /tasks | 获取任务列表 / 新建 |
| PUT、DELETE | /tasks/{id} | 修改 / 删除任务 |
| GET | /inbox | 获取执行结果 |
| POST | /inbox/{id}/read | 标记已读 |

每日热点示例（默认停用、不调用付费模型）：

```json
{
  "title": "每日热点",
  "query": "",
  "localTime": "09:00",
  "zone": "Asia/Shanghai",
  "enabled": false,
  "useModel": false
}
```

已配置数据源并确认启用后才会由 Cron 执行。当前是收件箱主动读取，不保证 watchOS 后台实时通知或精确到秒发送。

## 七、代码目录与职责

| 路径 | 内容 |
| --- | --- |
| Watch/WristDemoWatchApp.swift | 手表聊天、主要交互、语音会话和路由 |
| Watch/PressToSpeak.swift | 长按录音与语音控制 |
| Watch/ReplyCompletionAlert.swift | 本地回复完成通知、触觉反馈与通知许可 |
| Watch/PressSpeechPolicy.swift、VoiceConversationPolicy.swift | 最短/最长录音、讲话检测、静音、分句语音策略 |
| Phone/WristDemoApp.swift、PhoneSpeechBridge.swift | 手机配置及本地语音桥接 |
| Shared/RelayCore.swift、AgentCore.swift | Anthropic 协议、模型与 Agent HTTP 客户端、工具定义 |
| Shared/DeviceSettings.swift、HistoryBackup.swift、ChatHistoryDisk.swift | 凭据、设备通信、备份、历史文件 |
| Shared/StarTheme.swift、AgentViews.swift | 主题、任务与收件箱视图 |
| Complication/WristAIComplication.swift | 原生表盘入口 |
| project.yml | 三个 targets 与 Bundle ID、权限、版本配置 |
| server/src/worker.ts、server/migrations/ | TypeScript Worker、RSS、鉴权、Cron 与 D1 SQL |
| server/wrangler.jsonc、server/package.json | 无个人数据的部署模板与依赖 |
| tests/、server/test/ | Python / Swift / Node / Miniflare 测试 |
| scripts/build_ipa.sh、scripts/verify_ipa.py | 构建和 IPA 结构检查 |
| .github/workflows/build.yml | Xcode 构建、校验、Artifact 与 Release 流程 |
| docs/、SOURCE-CHECKS.md | 历史及源码检查记录 |

## 八、免费额度与个人使用量测算

截至 2026-12-31，以下为公开套餐额度，不是任何具体用户的剩余额度或永久承诺。坚持只使用免费套餐，不绑定收费模式或自动升级。

| 服务 / 产品 | 免费档与主要限制 | 星语中的使用量 |
| --- | --- | --- |
| [Cloudflare Workers](https://developers.cloudflare.com/workers/platform/limits/) | 10 万请求/天；每次活动 CPU 10ms，128 MB 内存 | 普通聊天不经过 Worker；云工具、状态、任务与收件箱才消耗请求 |
| [Cloudflare Cron](https://developers.cloudflare.com/workers/configuration/cron-triggers/) | 免费账号最多 5 个 Cron，单次活动 CPU 10ms | 1 个触发器，每分钟一次，约 1,440 次调度/日；一次最多领取一个到期任务 |
| [Cloudflare D1](https://developers.cloudflare.com/d1/platform/pricing/) | 日读 500 万行、日写 10 万行；账号总存储 5 GB，免费库最多 10 个；[单库 500 MB](https://developers.cloudflare.com/d1/platform/limits/) | 任务、运行记录及收件箱；对话历史默认保存在设备而不写 D1 |
| [Tavily](https://docs.tavily.com/documentation/api-credits) | Researcher 每月 1,000 credits；基础搜索每次 1 credit；基础提取每 5 个成功 URL 计 1 credit（按提供方实际计量） | 搜索与阅读按实际调用计；一次搜索返回最多 5 条，不等于 5 次搜索 |
| [DigitalPlat FreeDomain](https://github.com/DigitalPlatDev/FreeDomain) + Cloudflare DNS | 免费子域名、免费 DNS；有效期和续期以后台为准 | 一个独立 HTTPS 地址，不保证大陆网络始终可访问 |
| [GitHub Actions](https://docs.github.com/en/actions/concepts/billing-and-usage) | 公开仓库标准 runner 编译分钟免费；并发、资源、存储及保留策略仍受平台限制 | 一次构建约十几分钟；当前 Artifact 保留 7 天，不用收费大型 runner |
| [WatchBridge](https://github.com/AdminZachary/WatchBridge) + [Apple Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/) | 社区工具 + 免费开发账号；个人签名约 7 天 | 更新和续签需要设备连接；不等于付费 App Store 上架资格 |
| Apple AVFoundation、Speech、WidgetKit、WatchConnectivity、UserNotifications | 本项目调用设备系统框架，无独立按次收费 API | 本地录音、中文识别（设备需支持）、朗读、同步和通知 |
| 自选模型中转 API | 依中转站套餐、模型、额度、缓存及实际 token 计费 | 普通聊天、工具推理及可选服务端摘要均可能消耗模型余额；未承诺免费 |
| RSS/Atom | 取决于来源服务的公开访问条件 | 定时任务按配置抓取；尊重访问规则、频率限制及来源版权 |

**Tavily 是最可能先触顶的基础设施额度。** 以每月 30 日、全部 1,000 credits 可用估算：

| 每个联网问题平均消耗 | 月可问 | 日均可问 |
| --- | ---: | ---: |
| 1 credit（一次基础搜索） | 1,000 | 33 |
| 2 credits | 500 | 16–17 |
| 3 credits | 约 333 | 11 |

网页提取实际 credit 计量以 Tavily 控制台为准；表格按平均消耗示例而非固定问答计费。普通聊天、无模型的定时 RSS 任务不消耗 Tavily credits。若每天联网 10 问，每问平均 2 credits，则约用 600 credits/月。Cloudflare 日额度则远大于个人正常轻量调用，但单次 10ms CPU 对大载荷/解析仍可能成为瓶颈。D1 的行数是扫描/写入行数而非请求次数，索引也会增加写入，不能直接换算成相同次数的问答。

**模型预算单独计算**：每个普通问答通常一次请求，联网问答最多 4 轮，历史和工具全文都占用输入。假设中转站剩余 100 万 token，每问累计 2,000 token 则约 500 问；每问 20,000 token 则约 50 问。这里只是数学示例，不代表当前中转站赠送 100 万 token。真实计费可区分输入、输出、缓存及倍率。普通对话不使用 Dot/Codex 订阅推理额度。

用量可在 Cloudflare Dashboard → Workers/D1 Metrics、Tavily 控制台 Billing/Usage、GitHub Actions 和中转站账户分别检查。额度不足时降低使用频率或暂时停用对应工具；不默认启用任何超额付费。长上下文、完整网页证据与低成本/低延迟存在天然权衡。

## 九、真实验证结果与安全边界

- v0.1 真机计数、v0.2 真机文本对话已验证；v0.4 客户端云端连接已成功。新版语音、表盘、备份恢复及实际任务生成仍需真机联调。
- v0.5.3 [构建 #14](https://github.com/1969242225/wristdemo-s12/actions/runs/52930410955) 成功（提交 d7924d1a1df0de28bf1087d56d9caa37088ac672），通过 Python IPA 校验测试、Swift mock 测试、设备 IPA 编译与结构验证；发布步骤跳过。真实震动、息屏以及语音提示仍待实机确认。
- v0.5.0 [构建 #9](https://github.com/1969242225/wristdemo-s12/actions/runs/52886066412) 成功，含 Swift mock 与 8 项 IPA 模拟检查；[发布 #11](https://github.com/1969242225/wristdemo-s12/actions/runs/52890966834) 无重新编译，复核原始构建、结构、版本、凭据模式及 SHA-256，成功附加到 Release。实际二进制来自提交 72dfa8c，三组件均为 0.5.0 build 5。
- 服务端 TypeScript 类型检查、13 项测试（包括长内容和搜索/提取）、D1 迁移、Miniflare/workerd HTTP 鉴权和调度、重复触发及持久化通过。见 [服务端测试记录](https://github.com/1969242225/wristdemo-s12/blob/wrist-ai-v0.5/server/TEST-RESULTS.md)。已用真实 API 验证搜索及指定网页提取，手机端云端连接成功；手表端同步、全链路工具调用、RSS 定时摘要及长期网络与免费 CPU 预算仍需进一步测量。
- 开发编译：公开仓库标准 GitHub Actions runner，本次未使用付费 runner；仓库如改成私有，检查费用和策略后再运行。安装：个人开发签名有到期、续签和账号限制。托管：Cloudflare Workers/D1/Cron 免费档额度有限，不自动升级；免费域名需按条款续期。参见 [GitHub Actions](https://docs.github.com/actions)、[Workers 限制](https://developers.cloudflare.com/workers/platform/limits/)、[D1 价格](https://developers.cloudflare.com/d1/platform/pricing/)。
- 模型推理：用户自己的中转站单独计量，免费托管不等于免费 AI。长上下文、工具多轮、模型摘要会增加 API 消耗。
- 安全：模型 Key 和 Agent Token 分离保存在设备 Keychain / Worker Secret，仅 HTTPS，无真实密钥或个人部署地址写入公开仓库；限制模型调用的工具和外部来源，RSS 只作资料而不是指令。单用户服务目前不是多租户 SaaS。请不要用于处理公司机密或高敏感数据。

## 十、后续路线

优先完成 v0.5 的真机长按、连续语音、字号、组件和云端任务联调；进一步研究低延迟、自动语音打断、真正实时双工、语义记忆、更多经授权的工具、云端任务结果的可靠远程推送及后台可用性。这些是方向而非已实现功能。

星语的核心不是拥有最大的模型，而是将合适的模型、交互、可控工具、持久状态与低成本基础设施组合成一个真正可用的个人助手。
