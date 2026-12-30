# v0.4 源码检查
- 基于公开仓库 wrist-ai-v0.3 已验证 commit b4ec44627932738525738715102e780e611c4128。
- 13 个 Swift 文件全部通过 tree-sitter-swift 语法解析；这不等于 Xcode 类型检查。
- 8 个 Python IPA 结构校验测试通过（模拟 IPA 结构）。
- git diff --check 通过。
- 新增 Swift mock tests：独立 Agent URL、token/模型密钥隔离、工具 schema、任务时间验证与收件箱解析。待用户明确同意编译时运行。
- 不包含真实密钥、用户专属域名、个人历史、IDE/认证配置或 Git 凭据。未执行真实模型请求、未编译 App。新代码待 Xcode 与真机测试。
