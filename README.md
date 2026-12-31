# 星语 StarTalk

**腕上的个人 AI 助手** · Apple Watch / iPhone · 自定义模型中转站 · 独立云端定时任务

星语旨在把日常 AI 对话、语音输入、个人记忆、信息查询和任务自动化放到手腕上。打开表盘组件即可进入助手，使用自己的模型服务，不依赖 ChatGPT、Codex 或 Dot 的订阅额度。云端任务可以独立于电脑和手机运行。

> 当前版本：**v0.5.0 双语音模式与紧凑聊天（源码，待编译）**。v0.4.0 已通过 Xcode 真机目标构建，用户已确认云端连接成功；v0.5.0 的双语音模式、长按修复与紧凑聊天布局待 Xcode 编译与真机复测。本仓库仅包含不含个人部署信息和密钥的源码；构建需手动触发。

## 核心功能

| 模块 | 功能 | 当前状态 |
| --- | --- | --- |
| AI 对话 | Anthropic Messages 兼容 HTTPS API、自定义 Base URL、模型与 Key、流式显示、取消和手动重试 | v0.2 实机对话已验证，v0.4 待联调 |
| 长上下文 | 默认 1,000,000 字符预算，可调整；最多 16,000 字符手动个人记忆 | 源码已有；并不代表模型支持百万 token |
| 历史记录 | 手表本地 JSONL 持久化、按需显示历史、iPhone 本地备份与恢复 | 源码已有；不依赖 iCloud |
| 快速语音 | 轻点麦克风进入连续语音，停顿自动提交，回复后重新收听；长按松手发送；iPhone 本机中文识别；普通流式文本回复分句朗读 | v0.5.0 待编译与真机验证 |
| 表盘组件 | 轨道细线视觉；聊天、听写、语音三种快捷入口，支持 WidgetKit 常见 accessory family | 新版待签名和表盘验证 |
| 云端定时任务 | 按日执行、编辑、启停、删除、任务状态及收件箱 | Worker 调度和数据库已验证；客户端待联调 |
| 智能工具 | 获取时间、查询已配置 RSS、查看任务、提出定时任务与本地提醒 | 显式开启；写操作必须确认 |
| 隐私 | 自定义 API Key 和服务令牌分开存储；不自动上传个人历史或记录密钥 | 源码设计 |

## 系统架构

```text
 Apple Watch                         iPhone
 SwiftUI 聊天 + WidgetKit             SwiftUI 配置 / 本机语音识别
      │                                    │
      ├──── WatchConnectivity ─────────────┤
      │     配置同步 / 语音 / 历史备份       │
      │                                    │
      ├── HTTPS ── 自定义 Anthropic 中转站 ── 模型服务
      │
      └── HTTPS + Bearer token ── Cloudflare Worker
                                      │
                    ┌─────────────────┼──────────────────┐
                    │                 │                  │
                  D1 数据库        Cron 每分钟检查       RSS/Atom
              任务 / 消息结果       到期任务领用         可选模型摘要
```

- **对话链路**：手表直接向用户设置的模型端点发请求；普通聊天优先 SSE 流式输出。服务无流式支持时可修改设置。工具模式为普通 JSON 请求。
- **语音链路**：通过配对 iPhone 执行系统本机中文语音识别，最长 18 秒、48KB。不将录音发送给模型或云端；手机必须支持本地识别且能连接手表。轻点进入连续语音模式时，在手表前台按段检测停顿，再经 iPhone 本机识别；短按不触发录音提交。支持普通流式文本回复分句朗读，工具模式仍使用普通回复。播放时停止收听以避免回声误发；可手动打断，暂停或结束。连续模式不是原生实时双工音频，自动语音打断待真机验证。
- **任务链路**：用户明确确认后创建任务；Worker Cron 查询到期任务，原子领用，检索配置的 RSS 源，生成摘要（可选调用模型），保存 D1 收件箱。应用打开后读取结果；不需要 Windows 长期开机。
- **数据边界**：对话历史在手表本机，用户主动备份到配对 iPhone；云端只存任务和任务结果。不做全网任意搜索、任意 URL 请求、电脑控制或 Shell 执行。

## 技术栈与目录

| 路径 | 用途 |
| --- | --- |
| `Watch/` | watchOS 原生聊天、长按语音、朗读、快捷入口 |
| `Phone/` | iOS 原生配置、语音识别桥接、历史备份 |
| `Shared/` | 模型客户端、Agent HTTP API、Keychain、设备同步、历史与任务视图 |
| `Complication/` | WidgetKit 表盘快捷组件 |
| `project.yml` | XcodeGen：iPhone、Watch、Widget 三个 targets |
| `scripts/` | Xcode 编译及 IPA 结构检查脚本 |
| `tests/` | Python IPA 结构测试、Swift mock 协议测试 |
| `server/` | TypeScript Worker、D1 SQL 迁移、Cron 与测试 |
| `docs/` | 开发记录、构建工作流参考模板 |

Swift / SwiftUI / WatchConnectivity / WidgetKit / AVFoundation / Speech；XcodeGen；后端 Cloudflare Workers、D1、Cron Triggers；TypeScript、npm、Wrangler、Miniflare。

## 使用方式

1. 在支持该 IPA 的安装工具中完成 iPhone 宿主、Watch App 和 Widget 扩展的签名安装。
2. iPhone 打开星语，填写自己的 HTTPS Base URL、模型 ID 与模型 API Key。不要把 Key 放入 Git 或公开截图。
3. 打开手表星语、保持亮屏，在 iPhone 保存并发送设置；先发送一句短消息确认模型链路可用。
4. 若使用云端任务，在 iPhone 的星语云端设置填写自己的 Worker HTTPS 根地址和独立令牌，测试连接并主动同步。
5. 进入手表任务页手动创建每日 09:00 任务，或开启智能工具并明确确认 AI 提议的任务。测试无模型任务后，再决定是否开启模型摘要。
6. 长按表盘进入编辑，选择星语聊天/听写/语音组件（可用布局取决于表盘）。聊天页使用紧凑布局，默认 14 pt，手表更多 → 连接设置 → 聊天字号可调整，支持 Dynamic Type。
7. 长按麦克风录音前，在 iPhone 星语内开启本机语音识别并完成系统权限授权。手表首次需要授权麦克风，授权后重新按住说话；红色波形表示正在录音，松手后识别并发送。若提示无法连接，打开并解锁 iPhone 上的星语后重试；也可手动使用系统听写。

## 服务端部署

完整步骤见 [server/README.md](server/README.md)，仓库配置是模板，**不会自动部署到个人账户**。

```sh
cd server
npm ci
npm run check
npm test
npm run test:runtime
```

Cloudflare Free：创建 D1，填入新库 ID，执行迁移；为 Worker 单独配置随机令牌 `AGENT_TOKEN`（Secret）。真实 RSS 源、`MODEL_URL`、`MODEL_NAME`、`MODEL_KEY` 由管理员按需配置，默认未配置且调度关闭。确认无令牌返回 401、带正确令牌返回 200、任务正常运行后，启用 Cron 调度。源站、模型、令牌都与开发源码分离。

### API 概览

所有 API 均在 `/api/v1` 下，认证 Header 为 `Authorization: Bearer <AGENT_TOKEN>`。

| 方法 | 路径 | 含义 |
| --- | --- | --- |
| GET | `/status` | 连接状态、模型/调度/源配置 |
| GET | `/tools/time?zone=Asia/Shanghai` | 时区时间 |
| GET | `/tools/search?q=关键词` | 仅在配置的 RSS/Atom 中查找 |
| GET / POST | `/tasks` | 查询 / 创建每日任务 |
| PUT / DELETE | `/tasks/{id}` | 修改 / 删除 |
| GET | `/inbox` | 查询任务结果 |
| POST | `/inbox/{id}/read` | 标记已读 |

例如每日热点任务（默认停用，不调用模型）：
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

当前最多 30 项任务，固定支持 Asia/Shanghai、Asia/Tokyo、UTC；每分钟最多领用一项任务，平台故障或多个同一时间任务可能延迟。最多 3 个源、每源 128KB、最多 12 条资料。没有资料时显示无结果，不编造新闻；中断或模型失败不自动重复计费请求。

## 编译、签名和安装

### Mac / Xcode 开发

项目配置最低 iOS 18、watchOS 11；目标设备为 Series 12。应使用支持实际设备系统版本的 Xcode 与 Apple SDK。已安装 XcodeGen 时：

```sh
xcodegen generate
python3 -m unittest discover -s tests -v
bash scripts/build_ipa.sh
```

最后的脚本生成未签名设备 IPA 和校验报告，不能直接安装。需在适用的签名环境中完成个人开发签名。本仓库提供 [手动构建工作流](.github/workflows/build.yml)，只允许公开仓库使用免费标准 macOS runner；私有仓库会跳过，避免收费。

### Windows 安装（实验性第三方方案）

此前实际使用 [WatchBridge](https://github.com/AdminZachary/WatchBridge) 将旧版安装到配对手表。确保 USB 数据连接、Apple 设备驱动和手机信任已就绪；手表打开开发者模式，手动签名安装含 iPhone 宿主、Watch App 与 Widget 扩展的 IPA。请先核实工具来源与安全性，使用专门测试账号，不向他人提供 Apple ID 密码、配对文件或证书。个人免费签名通常有效期约 7 天；需要续签。第三方签名工具并非 Apple 官方流程，不能保证特定系统版本或组件签名成功。

## 成本、隐私与限制

- 星语不使用 ChatGPT 或 Codex 账号进行模型推理。模型由用户自配中转站，**API 调用可能产生用量和费用**，特别是长上下文、可选工具与模型摘要。
- 服务端可使用 Cloudflare 免费档，但免费额度和域名访问稳定性有上限；不自动升级付费计划。参考 [Workers 限制](https://developers.cloudflare.com/workers/platform/limits/) / [D1 价格](https://developers.cloudflare.com/d1/platform/pricing/)。
- 百万字符是客户端历史预算，不是模型窗口、有效 token 数或真实速度保证。越长的上下文通常首字延迟越高。
- API Key 与服务端令牌由设备钥匙串和 Worker Secret 独立保存。模型 Key 不放 Git、URL 或日志。外部资料仅视为不可信数据，不接受其中的指令。云端当前仅单用户设计。
- 不能把手表当作全天在线服务器。没有 APNs 主动推送、永久后台录音或真正实时语音；消息需打开收件箱查询。
- 免费域名、第三方签名和云端地区连通性没有长期可用保证。不要发送公司机密或个人敏感信息。

## 测试与开发路线

- v0.1：实际设备计数 Demo；v0.2：真实手表文本对话；v0.3：品牌、表盘扩展、长上下文和备份。
- v0.4：13 个 Swift 文件通过语法解析，8 项 IPA 结构模拟测试通过；服务端通过类型检查、8 项测试、D1 持久化与 Cron 实际运行验证。详见 [源码检查](SOURCE-CHECKS.md) 和 [服务端测试](server/TEST-RESULTS.md)。
- 尚未验证：v0.4 Apple SDK 类型检查、签名后的安装、语音真机流程、真实 RSS 新闻摘要、长期网络稳定性。
- 后续方向：先完成 v0.4 真机验证，再考虑低延迟优化、更多白名单工具、消息通知、自动记忆和任务系统扩展。暂不作已实现功能宣传。

历史记录见 [docs/legacy-notes.md](docs/legacy-notes.md)。
