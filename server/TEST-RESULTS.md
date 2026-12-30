# 本地测试
- TypeScript 类型检查通过。
- 8 项 Node 测试通过：北京时间计算、RSS/Atom、拒绝实体、来源去重、模拟 Anthropic 协议、鉴权/停用默认值、任务领用和收件箱、模型失败不重试及中断恢复。
- Wrangler D1 本地迁移成功（5 条 SQL）。
- Wrangler dev 在当前云电脑受网络接口枚举限制而无法启动；改用官方 Miniflare/workerd SDK 运行实际 Worker/D1 绑定。HTTP 鉴权、调用 scheduled 处理函数、重复触发不重复写入、关闭与重启后的 D1 持久化检查全部通过。
- 以上测试均未连接真实 Cloudflare 账号，未消耗 API Key 或 Codex 额度。实际部署另行验证了 HTTP 401/200、定时触发与 D1 结果持久化；实际 RSS/模型负载及长期网络稳定性仍需测试。
