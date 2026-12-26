# aiChat 云函数（AI 分析 + DIYAss-Agent-1.0 极低 Token 装机）

手机端不直接持有任何 API Key，所有 AI 调用与云端核价统一经此单云函数代理：

- `general` / `reliability` / `parse`：原有整机分析与截图解析（普通用户每日 20 次，donator 每日 50 次）
- `agent_parse`：自然语言需求/追问增量解析与场景推理思维链（`max_tokens: 540`，与 `agent_explain` 共享 AI 装机每日 Token 额度：普通用户 10 万 tokens/日，donator 30 万 tokens/日）
- `agent_explain`：可选深度方案解说与结构化选配思维链（`max_tokens: 440`，仅发送最终选定事实，不虚构价格和跑分）
- `agent_vision`：AI 聊天图片上传分析（最多 3 张图，校验 base64 文件魔数防伪造与 SSRF，默认调用 `deepseek-flash` 原生视觉模型，结合客户端本地硬件库实时行情与 OCR 辅助文字分析，共享每日 Token 额度并在不支持视觉时自动降级 OCR 分析）
- `quotes`：多轨实时核价（支持 `new / tray / used / salvage` 四轨 + DeepSeek 独立搜索 + 单次批量金额 ID 语义标注 + Huber/MAD/IQR 抗离群聚合 + 24h 动态异动切档；命中全局 `market_quotes` 共享缓存 0 Token，未命中计入每日 Token 账本）
- `price_feedback`：用户实付价众包反馈（写隔离集合 `crowd_inbox` + UID HMAC 去标识 + 每日 10 件限频，不消耗 AI Token）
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
  - `DEEPSEEK_VISION_MODEL`：图片分析所用多模态模型，默认 `deepseek-flash`
  - `BOCHA_API_KEY`：博查搜索 API Key（推荐，国内直连快）
  - `BAIDU_SEARCH_API_KEY`：百度千帆搜索 API Key
  - `TAVILY_API_KEY`：Tavily Search API Key
  - 未配置搜索 Key 时自动走免 Key 必应公开搜索 + `cloud_plans` 社区行情兜底

## 数据库集合（可选但推荐）

- `ai_usage`（无权限）：每日限流与同会话额度复用
- `market_quotes`（无权限）：全局共享硬件行情缓存（GPU 6h / CPU 12h / 其它 24h）
- `agent_chats`（无权限，由云函数按 `uid` 隔离读写）：AI 装机历史对话云端同步存储（每用户上限 20 条、单条上限 64 KB）
