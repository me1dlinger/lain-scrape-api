# Lain Scrape

自托管的元数据抓取服务，面向音乐文件整理：按标题、艺人、专辑检索网易云音乐与 QQ 音乐的候选条目，并取回封面和歌词。服务提供 JSON API、异步批处理任务和一套同源管理控制台。

版本 `1.0.0`。完整协议见 [docs/lain-scrape-api.md](docs/lain-scrape-api.md)。

## 快速开始

Docker：

```bash
docker compose up -d
```

或本地运行：

```bash
export PATH=/path/to/dart-sdk/bin:$PATH
dart pub get
dart run bin/lain_scrape_api.dart
```

默认监听 `8385`，数据目录 `./data`，API 密钥 `admin@scrape`。浏览器打开 `http://localhost:8385/` 会先要求登录，登录后使用搜索、任务和日志页面。

```bash
curl -s http://localhost:8385/health
curl -s -H 'X-API-Key: admin@scrape' \
  -H 'content-type: application/json' \
  -d '{"key":{"title":"晴天","artist":"周杰伦"}}' \
  http://localhost:8385/api/v1/scrape/search
```

## 配置

优先级：环境变量 > `config.conf` > 内置默认值。`CONFIG_FILE` 可指定配置文件路径，默认读取工作目录的 `config.conf`。可参考 [config.conf.example](config.conf.example)。

| 环境变量 | 配置文件 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `PORT` | `[server] port` | `8385` | 监听端口 |
| `DATA_DIR` | `[server] data_dir` | `./data` | SQLite、日志与图片缓存目录 |
| `API_KEY` | `[api] api_key` | `admin@scrape` | API 密钥 |
| `RATE_LIMIT_PER_MINUTE` | `[api] rate_limit` | `600` | 单 IP 每分钟请求上限 |
| `LOG_RETENTION_DAYS` | `[log] retention_days` | `30` | 请求日志保留天数 |
| `BASE_URL` | `[upstream] base_url` | 空 | 生成图片链接的公开地址；空则按请求推导 |
| `CONFIG_FILE` | - | `config.conf` | 配置文件路径 |

每个上游源可单独配置：

| 变量前缀 | 含义 |
| --- | --- |
| `NETEASE_` / `QQ_` + `ENABLED` | 是否启用 |
| `TIMEOUT_MS` | 单次上游超时 |
| `PROXY` | 该源的 HTTP 代理；SOCKS5 会记录警告并直连 |
| `SEARCH_PER_MINUTE`, `SEARCH_BURST` | 搜索令牌桶 |
| `DETAIL_PER_MINUTE`, `LYRIC_PER_MINUTE`, `COVER_PER_MINUTE` | 详情、歌词、封面的令牌桶 |
| `CONCURRENCY`, `DETAIL_CONCURRENCY` | 搜索与详情并发 |

任务与缓存可通过 `JOBS_*`、`CACHE_*`、`IMAGE_CACHE_LIMIT_BYTES`、`IMAGE_MAX_BYTES` 调整，具体键名见 `config.conf.example`。

## 认证

所有 `/api/v1/*` 接口与请求日志接口都要求密钥，支持四种传递方式：

- `X-API-Key: <key>`
- `Authorization: Bearer <key>`
- 查询参数 `?api_key=<key>`
- 登录后签发的会话 Cookie

失败返回 `403` 与固定的 `{"code":403,"msg":"invalid api key","body":null}`。公开路径为 `/health`、`/assets/*`、`/favicon.svg`、`/api/auth/*`。

控制台页面使用服务端渲染的登录页：未登录访问任意页面直接返回登录表单，不会先闪现应用外壳。登录接口：

```bash
curl -i -X POST -H 'content-type: application/json' \
  -d '{"key":"admin@scrape","remember":true}' \
  http://localhost:8385/api/auth/login
```

`remember` 为真时同时下发 30 天记住 Cookie；退出登录会立即在服务端撤销该会话。

## 端点

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/health` | 存活检查，公开 |
| GET | `/api/v1/health` | 版本、运行时间、各源状态、缓存与预算 |
| POST | `/api/v1/scrape/search` | 按 `ScrapeKey` 检索候选 |
| POST | `/api/v1/scrape/batch` | 创建异步批处理任务 |
| GET | `/api/v1/jobs` | 任务列表（支持 `status`、`limit`、`offset`） |
| GET | `/api/v1/jobs/{id}` | 任务进度 |
| GET | `/api/v1/jobs/{id}/results` | 任务结果，`include=cover,lyrics` 可附带封面与歌词 |
| POST | `/api/v1/jobs/{id}/cancel` | 取消任务 |
| GET | `/api/v1/sources` | 各源运行状态与预算 |
| GET, HEAD | `/api/v1/images/{imageId}` | 读取缓存图片，`size=orig\|300\|512` |
| POST | `/api/v1/scrape/resolve` | 按 `source` + `sourceId` 解析封面与歌词 |
| GET | `/api/v1/lyrics` | 读取单个条目的歌词 |
| POST | `/api/v1/lyrics/batch` | 批量读取歌词 |
| GET | `/api/v1/stats` | 请求、上游、缓存与任务计数 |
| GET | `/api/logs` | 请求日志查询 |

响应统一使用 `{code, msg, body}` 外层，同时把协议字段放在顶层，因此直接读取 `body.groups` 或 `groups` 均可。错误额外带 `error` 对象：

```json
{
  "code": 429,
  "msg": "upstream rate limited",
  "body": null,
  "error": {
    "code": "upstream_rate_limited",
    "message": "netease is cooling down",
    "retryable": true,
    "retryAfterMs": 58000,
    "source": "netease",
    "requestId": "req_..."
  }
}
```

### 检索

`ScrapeKey` 的字段都可省略，服务会按约定补全：文件名在第一个 `" - "` 后取标题，目录的父目录作为专辑、祖父目录作为艺人，文件名开头的数字作为音轨号。

```bash
curl -s -H 'X-API-Key: admin@scrape' -H 'content-type: application/json' \
  -d '{
    "key": {"filename":"03 - 晴天.flac","directory":"/music/周杰伦/叶惠美"},
    "options": {"sources":["netease","qq"],"mode":"all","limitPerSource":5}
  }' \
  http://localhost:8385/api/v1/scrape/search
```

`options` 支持 `sources`、`mode`（`all` / `first`）、`parallelSources`、`sourcePriority`、`limitPerSource`、`excludeIds`、`score`、`includeUpstreamUrl`、`timeoutMs`、`cachePolicy`（`default` / `refresh`）。单个源失败不会让整体失败，错误按源写入 `errors`；`cache.hit` 与 `cache.ageMs` 表示是否命中缓存。同一关键词一分钟内第四次换一批会收到 `client_throttled`。

### 任务

```bash
curl -s -H 'X-API-Key: admin@scrape' -H 'content-type: application/json' \
  -d '{
    "items": [{"itemId":"a","key":{"title":"晴天","artist":"周杰伦"}}],
    "options": {"sources":["netease"],"includeCover":true,"includeLyrics":true}
  }' \
  http://localhost:8385/api/v1/scrape/batch
```

创建返回 `202` 与 `jobId`，随后轮询 `/api/v1/jobs/{id}`；任务状态为 `queued`、`running`、`done`、`failed` 或 `cancelled`，每条结果的状态为 `ok`、`empty`、`failed` 或 `pending`。空闲时轮询间隔取响应中的 `nextPollAfterMs`。任务在启动时写入 SQLite，进程重启后未完成的任务会重新排队，已完成条目不会再次请求上游。

### 封面与歌词

图片以 `img_` 加 `sha256(upstreamUrl + "|" + source)` 前 16 位命名，原图以及 300、512 两个尺寸落盘；响应带 `ETag`、`Cache-Control: immutable` 与 `X-Image-Source`，支持 `If-None-Match` 返回 `304`。只接受 JPEG、PNG，单图上限 5 MiB，磁盘 LRU 上限 2 GiB。

```bash
curl -s -H 'X-API-Key: admin@scrape' \
  'http://localhost:8385/api/v1/lyrics?source=netease&sourceId=186016&inline=true'
```

## 上游源

| 源 | 搜索 | 详情 / 歌词 | 备注 |
| --- | --- | --- | --- |
| 网易云音乐 | `music.163.com` 搜索接口 | 详情、LRC 歌词 | 需要能访问网易云；海外网络常需代理 |
| QQ 音乐 | `u.y.qq.com` 与旧版搜索回退 | 详情、歌词接口 | 需要能访问 QQ 音乐；海外网络常需代理 |

两个源都不需要账号 Cookie 或开发者密钥，但都受地域网络与反爬策略影响。被限流时服务进入冷却并按 Retry-After 退避；403/429 不会重试。`proxy` 可按源配置 HTTP 代理，SOCKS5 目前会告警并直连。

排查与测试不依赖真实上游：提供者均接受注入的 `UpstreamClient`，测试使用固定夹具和离线客户端，任何测试或启动路径都不会访问公网。

## 控制台

- `/` 搜索：填写标题、艺人、专辑或直接选源，查看按来源分组的候选与得分；点选候选后在同一页查看封面与歌词。
- `/jobs` 任务：实时轮询进度、成功/空结果/失败计数、各源状态与取消按钮。
- `/logs` 请求日志：成功率、耗时、状态过滤，数据来自 `/api/logs`。
- `/docs` 本文档，支持 Markdown 原文视图。

控制台不展示虚构指标；页面上的每个数字都来自上述接口。

## 部署

镜像 `meidlinger1024/lain-scrape-api`，同时发布 `linux/amd64` 与 `linux/arm64`，标签为版本号与 `latest`。容器以 `/data` 为持久化卷，内置 `libsqlite3-0`；服务启动时自行解析 `libsqlite3.so.0`，无需额外的开发包。

打 tag `v1.0.0` 即触发多架构构建与推送；也可在 Actions 页面手动触发。构建需要仓库 Secrets `DOCKERHUB_USERNAME` 与 `DOCKERHUB_TOKEN`。

## 开发

```bash
dart pub get
dart analyze --fatal-infos
dart test
dart compile exe bin/lain_scrape_api.dart -o build/lain_scrape_api-amd64
```

测试覆盖认证矩阵、页面门禁、任务生命周期、缓存命中与刷新、令牌桶与冷却、错误映射、图片尺寸与 ETag、日志查询与脱敏。

## 限制

- 上游接口没有官方契约，字段或风控策略变化可能导致解析失败；失败会按源上报，不会拖垮整次检索。
- 图片只缓存已经抓取过的条目，未抓取时返回 `404`。
- 任务持久化只保证重启后重新排队，不保证已发出的上游请求不重复。
- 当前不提供 SSE 或 WebSocket 推送，客户端使用轮询。
