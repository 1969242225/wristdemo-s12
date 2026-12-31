# 星语 Cloudflare Agent 0.1
独立于已有 Java Spring Boot 原型。单用户 TypeScript Worker + D1 + Cron，适合个人轻量任务。不依赖一直运行的 Windows 或 Dot 云电脑。v0.4 客户端已接入 API；本仓库包含无个人部署参数的通用模板。
## 本地验证
Node.js 24、npm。安装 npm 依赖后执行：
```
npm ci
npm run check
npm test
npm run test:runtime
```
测试中的 key、token、RSS、模型和任务全部是假数据。test/ 仅本地测试，部署入口为 src/worker.ts，绝对不部署测试入口。
## 免费部署步骤（需用户登录及确认）
Cloudflare Dashboard 保持 Workers Free（不升级、不绑卡、不添加付费资源）。
1. 新建独立 D1 数据库 startalk-agent（仅用于星语）；将得到的 database_id 写入 wrangler.jsonc，替换全零占位符。
2. 对这个新 D1 应用 migrations/0001_init.sql。可用 Wrangler CLI（经用户授权后登录）运行 `npx wrangler d1 migrations apply DB --remote`；核对目标库。
3. 部署前创建至少 32 字符的随机 AGENT_TOKEN（Cloudflare Worker Secret，不放入源码、Git、URL、聊天或日志；在手机 Keychain 中保存相同 token）。没有 token 时 API 默认拒绝所有请求；SCHEDULE_ENABLED 默认 false。
4. Worker 域名使用账号下单独的 workers.dev HTTPS 子域，不使用公司域名；只在确认目标账号、名称和免费计划后部署。通过 Secret 配置 token 后检查无 token 返回 401，正确 token 返回 status OK。
5. 配置最多 3 个经确认可信的 RSS/Atom HTTPS 地址（RSS_FEEDS 逗号分隔），必要时调整源，拒绝重定向和过大内容。如果要调用用户自己的中转站，MODEL_URL 为完整 HTTPS /v1/messages，MODEL_NAME 为模型名，MODEL_KEY 仅使用 Worker Secret；中转站可能收费。不要在配置文件写真实 key。测试先使用无模型模式。
6. 验证实际 Free CPU 预算、从手表网络能访问此 HTTPS 域名、RSS 源和中转站可达，再启用 SCHEDULE_ENABLED=true；每分钟 Cron 检查最早到期任务，最多执行一项。多项同一时刻可能延后；服务平台无精确到秒保证。默认所有新任务停用、不请求 AI，须用户确认才启用。
7. 之后手表端添加服务端地址和 Token，读取消息收件箱，明确确认后创建/修改/删除任务。具体 App 联调和新 IPA 仍需用户批准。
## API
所有请求需 Authorization: Bearer <AGENT_TOKEN>。
与现有 Java 原型相同的 /api/v1 路由：
- GET /status、GET /tools/time?zone=Asia/Shanghai、GET /tools/search?q=关键词
- GET/POST /tasks；PUT/DELETE /tasks/{id}
- GET /inbox；POST /inbox/{id}/read
POST /tasks JSON 如 {"title":"每日热点","query":"","localTime":"09:00","zone":"Asia/Shanghai","enabled":false,"useModel":false}。只支持 Asia/Shanghai、Asia/Tokyo、UTC 三个固定时区；最多 30 个任务；模型请求仅在用户显式启用 useModel 的任务且有新闻资料时发生。
## 免费配额及限制
[Workers 限制](https://developers.cloudflare.com/workers/platform/limits/)：免费每日 100000 次请求，每次活动 CPU 10ms，网络等待时间不计。每分钟 1440 次小型 Cron 检查；最多 3 个源、每源 128KB、最多 12 条结果、模型最多 1200 tokens。不能保证真实部署后的 CPU 预算一定足够，因此先测再启用；超限停用或缩小资源，不自动升级。D1 按免费额度运行，[官方价格](https://developers.cloudflare.com/d1/platform/pricing/)。并非完整浏览器、任意命令执行或全网搜索；目前只是配置源的 RSS/Atom 检索与可选摘要。不提供原生推送、自动调用任意外部工具、个人数据上传或无限长期记忆。客户端打开即可获取收件箱，后台通知需另行解决。

### 全网搜索工具（与定时 RSS 分离）
- 在 Tavily 的免费 Researcher 计划创建 API Key；禁止开启按量付费。
- 将 Key 作为 Worker Secret `TAVILY_API_KEY` 配置，禁止写入源码、配置文件或客户端。
- 新增认证 POST /api/v1/tools/web-search（query、可选 range=day/week/month）和 POST /api/v1/tools/web-fetch（url）。
- 服务仅向固定 Tavily HTTPS API 发请求，每次最多返回 5 条搜索结果、抓取 1 个网址；保留服务商返回的完整摘要与正文。过大载荷返回 413，不静默截断；无自动重试。
- 旧 RSS 路径、D1 定时任务和收件箱不变。客户端开启全网搜索工具后可在一次问题内调用最多 3 个工具、4 轮模型请求；模型调用可能消耗中转站额度。
