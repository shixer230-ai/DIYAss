# aiChat 云函数（AI 分析 + DIYAss-Agent-1.0 极低 Token 装机）

手机端不直接持有任何 API Key，所有 AI 调用与云端核价统一经此单云函数代理：

- `general` / `reliability` / `parse`：原有整机分析与截图解析（普通用户每日 20 次，donator 每日 50 次）
- `agent_parse`：极简自然语言需求/追问增量解析（`max_tokens: 320`，与 `agent_explain` 共享 AI 装机每日 Token 额度：普通用户 10 万 tokens/日，donator 30 万 tokens/日）
- `agent_explain`：可选极简方案解说（`max_tokens: 192`，仅发送最终选定事实，不虚构价格和跑分）
- `quotes`：**0 LLM Token** 批量定向核价（`market_quotes` 全局缓存 + `cloud_plans` 社区实付价 + 7 层防误抓联网抽价）
- `chat_sync_list` / `chat_sync_save` / `chat_sync_delete`：AI 装机历史对话云端同步（服务端按登录 `uid` 强隔离，不消耗每日 AI 次数）

## 部署步骤（腾讯云开发控制台）

1. 打开 [腾讯云开发控制台](https://console.cloud.tencent.com/tcb)，进入环境 `diyhelper-d4g1qnj5l0db7d16e`。
2. 左侧「云函数」→ 找到 `aiChat`（运行环境 Node.js 16 / 18，超时时间 **60 秒**）。
3. 直接上传本目录打包好的 `aiChat.zip`，点击「保存并部署」。

## 环境变量

- 必填：
  - `DEEPSEEK_API_KEY`：DeepSeek API 密钥
- 选填：
  - `DEEPSEEK_MODEL`：默认 `deepseek-chat`；若账号已切换为官方新模型可填 `deepseek-flash`（会自动为支持思考开关的模型关闭 thinking 模式以省 Token）
  - `BOCHA_API_KEY`：博查搜索 API Key（推荐，国内直连快）
  - `BAIDU_SEARCH_API_KEY`：百度千帆搜索 API Key
  - `TAVILY_API_KEY`：Tavily Search API Key
  - 未配置搜索 Key 时自动走免 Key 必应公开搜索 + `cloud_plans` 社区行情兜底

## 数据库集合（可选但推荐）

- `ai_usage`（无权限）：每日限流与同会话额度复用
- `market_quotes`（无权限）：全局共享硬件行情缓存（GPU 6h / CPU 12h / 其它 24h）
- `agent_chats`（无权限，由云函数按 `uid` 隔离读写）：AI 装机历史对话云端同步存储（每用户上限 20 条、单条上限 64 KB）
