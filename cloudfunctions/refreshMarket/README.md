# refreshMarket 定时锚点行情预热云函数

每天在北京时间 `08:17`、`14:17`、`21:17` 自动运行 3 轮，刷新 24 个跨品类风向标锚点（全新/二手显卡、盒装/散片/二手 CPU、DDR4/DDR5 内存、PCIe 4.0 固态），写入全站共享集合 `market_quotes` 与 `market_indexes`，让所有用户在 AI 装机与硬件库详情里 **0 Token 命中最新行情**。

## 部署步骤（腾讯云开发控制台）

1. 打开腾讯云开发控制台，进入环境 `diyhelper-d4g1qnj5l0db7d16e`。
2. 左侧「云函数」→ 新建云函数 `refreshMarket`（运行环境 Node.js 16 / 18，超时时间 **60 秒**，内存 256 MB）。
3. 环境变量配置：
   - 必填：`DEEPSEEK_API_KEY`（与 `aiChat` 共用即可，同时驱动独立搜索 `/v1/tools/search` 与批量语义标注）
   - 建议：`REFRESH_ADMIN_SECRET`（控制台手工测试用密钥，测试入参传 `{"secret":"你的密钥","force":true}` 即可查看完整 `diag` 并跳过 4 小时防重锁）
   - 建议：`CROWD_HMAC_SALT`（与 `aiChat` 保持一致的随机去标识盐）
   - 选填：`DEEPSEEK_PRICE_MODEL`（默认复用 `DEEPSEEK_MODEL` 或 `deepseek-chat`，也可单独配 `deepseek-flash`）
   - 选填：`BOCHA_API_KEY` / `BAIDU_SEARCH_API_KEY` / `TAVILY_API_KEY`（主备交叉召回）
4. 上传 `refreshMarket.zip`，在云函数「触发器」页添加定时触发器 `0 17 8,14,21 * * * *`（或随 `config.json` 自动导入），并在控制台安全规则中关闭客户端直接调用权限（函数代码入口亦会拒绝一切带客户端 `uid` 或无定时/密钥来源的调用）。
5. 数据库集合（权限均设为「无权限 / 仅云函数可读写」）：
   - `market_quotes`（已存在，用于四轨缓存）
   - `market_indexes`（新建，存储各品类分组对数收益指数）
   - `refresh_jobs`（新建，分布式防重锁与运行日志）
   - `crowd_inbox`（新建，供 `aiChat` 接收脱敏众包实付价）
