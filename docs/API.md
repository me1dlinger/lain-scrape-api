# lain-scrape-api 接口手册

按标题、艺人、专辑或文件名检索网易云音乐与 QQ 音乐的候选，取回封面与歌词；批量任务异步执行、可轮询、可取消。

- 默认监听端口 `8385`，示例使用 `http://localhost:8385`。
- 除 `/health`、静态资源与 `/api/auth/*` 外，接口都需要密钥。
- 所有 JSON 请求体上限 1 MiB；请求体必须是 JSON 对象。

## 目录

1. 通用约定
2. 鉴权
3. 接口清单
4. 健康与状态
5. 检索
6. 批量任务
7. 封面图片
8. 歌词
9. 登录会话
10. 错误码
11. 客户端接入要点

## 1. 通用约定

### 1.1 Base URL

部署地址由使用方决定，建议用 `BASE_URL` 配置项固定对外地址（例如 `https://scrape.example.com`）。不配置时，服务按请求的 `Host` 与访问方式（http/https）推导，结果随请求变化。

```text
http://localhost:8385
```

### 1.2 响应结构

`/health` 与 `/api/v1/health` 直接返回裸对象，没有外层结构：

```json
{"status": "ok", "service": "lain-scrape-api", "version": "1.0.0", "uptimeMs": 66595}
```

其余 JSON 接口返回 `{code, msg, body}` 外层，**同时**把业务字段平铺在顶层，`body` 是同一份内容的副本。因此 `data.requestId` 与 `data.body.requestId` 等价，客户端任取其一。

```json
{
  "requestId": "req_1a278678eb5bb45c4",
  "normalizedKeyword": "晴天|周杰伦",
  "...": "业务字段平铺在顶层",
  "code": 200,
  "msg": "success",
  "body": {"...": "与顶层业务字段完全相同"}
}
```

- `code`：与 HTTP 状态一致；`msg`：成功为 `success`，创建任务（202）为 `accepted`。
- 失败响应：`{code, msg, body: null, error, requestId}`，`error` 是机器可读的错误对象，`msg` 与 `error.message` 相同。

```json
{
  "code": 400,
  "msg": "body.key must be an object",
  "body": null,
  "error": {
    "code": "invalid_key",
    "message": "body.key must be an object",
    "retryable": false,
    "requestId": "req_1a278680a79d2e055"
  },
  "requestId": "req_1a278680a79d2e055"
}
```

两处例外，客户端必须容忍 `error` 缺失：鉴权中间件的 403 只返回 `{"code":403,"msg":"invalid api key","body":null}`；登录失败（401）只返回 `{"code":401,"msg":"invalid api key","body":null}`。

`error` 字段：`code`（机器码，见第 10 节）、`message`、`retryable`、`retryAfterMs`（可重试时）、`source`（上游音源）、`requestId`。

本手册的成功示例省略 `body` 子对象，它始终与顶层的业务字段完全相同。

### 1.3 响应头

| 响应头 | 说明 |
| --- | --- |
| `x-request-id` | 请求 id；请求带 `X-Request-Id` 时沿用该值 |
| `x-ratelimit-limit` / `-remaining` / `-window` / `-reset` | 仅状态码 < 400 时返回；窗口固定 60 秒，`-reset` 为毫秒时间戳 |
| `retry-after` | 429 且带 `retryAfterMs` 时返回，单位秒，向上取整 |
| `x-upstream-source` | 错误来自某个音源时标注来源 id |
| `access-control-allow-origin` | 恒为 `*` |

### 1.4 时间

两种格式，按字段区分：

- **Unix 毫秒整数**：任务的 `createdAt`、`startedAt`、`finishedAt`，`since`（统计起点），`cooldownUntil`，`cache.expiresAt`，歌词的 `fetchedAt`。
- **ISO-8601 UTC 字符串**：`/api/v1/health` 的 `startedAt`（如 `2026-12-15T06:31:55.579758Z`），`/api/logs` 的 `createdAt`。

时间字段可为 `null`：任务未开始没有 `startedAt`，未结束没有 `finishedAt`。

### 1.5 标识

| 标识 | 形态 | 说明 |
| --- | --- | --- |
| `requestId` | `req_` + 十六进制 | 每次请求唯一，报错时带上便于排查 |
| `jobId` | `job_` + 十六进制 | 批量任务 id，创建后不变 |
| `imageId` | `img_` + 16 位十六进制 | 封面的稳定 id，由上游地址与音源推导 |
| 候选 `key` | `<source>:<sourceId>` | 跨接口标识一个候选，可直接放入 `excludeIds` |

`sourceId` 是音源侧 id 的字符串形式（网易云为数字串，QQ 为字母数字串），不要假设它是数字。

## 2. 鉴权

### 2.1 密钥来源与优先级

| 优先级 | 来源 | 说明 |
| --- | --- | --- |
| 1 | 环境变量 `API_KEY` | 最高优先级 |
| 2 | 配置文件 `[api] api_key` | `CONFIG_FILE` 指向的 INI，默认 `./config.conf` |
| 3 | 内置默认值 | `admin@scrape`，生产环境必须覆盖 |

### 2.2 凭据形式

同一个密钥可以四种方式提交，服务按以下顺序依次尝试：

| 顺序 | 形式 | 示例 |
| --- | --- | --- |
| 1 | 请求头 `X-API-Key` | `X-API-Key: change-me` |
| 2 | 请求头 `Authorization: Bearer` | `Authorization: Bearer change-me` |
| 3 | 查询参数 `api_key` | `?api_key=change-me` |
| 4 | 登录 Cookie | `lain_scrape_session`，或长期 Cookie `lain_scrape_remember` |

```sh
curl -H 'X-API-Key: change-me' http://localhost:8385/api/v1/stats
curl -H 'Authorization: Bearer change-me' http://localhost:8385/api/v1/stats
curl 'http://localhost:8385/api/v1/stats?api_key=change-me'
```

查询参数会进入访问日志的脱敏处理：日志中 `api_key`、`key`、`token`、`apikey` 的值会被抹去。即便如此，生产环境仍建议用请求头，避免密钥出现在浏览器历史与代理日志里。

### 2.3 受保护范围与 403

需要密钥：`/api/v1/*` 全部接口，以及 `/api/logs`。公开：`/health`、`/assets/*`、`/favicon.svg`、`/api/auth/*`。`OPTIONS` 预检一律放行。

未携带或携带错误凭据时：

```http
HTTP/1.1 403 Forbidden
content-type: application/json; charset=utf-8
x-request-id: req_1a278680a6e34756a
```

```json
{"code": 403, "msg": "invalid api key", "body": null}
```

注意是 **403 而不是 401**，且响应中没有 `error` 对象。浏览器页面（`/`、`/jobs`、`/logs`、`/docs`）在未登录时由服务端直接返回登录页，状态码仍为 200，客户端不能用状态码判断页面是否已登录。

### 2.4 登录 Cookie

| Cookie | 有效期 | 签发条件 |
| --- | --- | --- |
| `lain_scrape_session` | 12 小时 | 登录成功即签发 |
| `lain_scrape_remember` | 30 天 | 登录时 `remember: true` |

属性固定为 `Path=/; HttpOnly; SameSite=Lax`，通过 HTTPS 访问时附加 `Secure`。两个 Cookie 的值为 `<过期毫秒>.<HMAC>`，服务端会重新校验，客户端不应解析。

长期 Cookie 有效而会话过期时，任意一次带 Cookie 的请求都会自动续签 `lain_scrape_session`。退出登录会清除两个 Cookie，并撤销当前会话——同一 Cookie 在 12 小时内继续使用会得到 403。

## 3. 接口清单

| 方法 | 路径 | 鉴权 | 说明 |
| --- | --- | --- | --- |
| GET | `/health` | 公开 | 存活检查 |
| GET | `/api/v1/health` | 密钥 | 版本、运行时间、音源状态、缓存与任务计数 |
| GET | `/api/v1/sources` | 密钥 | 音源运行状态与每分钟预算 |
| GET | `/api/v1/stats` | 密钥 | 进程内请求、上游、缓存与任务计数 |
| GET | `/api/logs` | 密钥 | 请求日志查询 |
| POST | `/api/v1/scrape/search` | 密钥 | 单首检索候选 |
| POST | `/api/v1/scrape/resolve` | 密钥 | 按候选补全封面与歌词 |
| POST | `/api/v1/scrape/batch` | 密钥 | 创建批量任务，返回 202 |
| GET | `/api/v1/jobs` | 密钥 | 任务列表 |
| GET | `/api/v1/jobs/{jobId}` | 密钥 | 任务进度 |
| GET | `/api/v1/jobs/{jobId}/results` | 密钥 | 任务结果，分页 |
| POST | `/api/v1/jobs/{jobId}/cancel` | 密钥 | 取消任务 |
| GET | `/api/v1/images/{imageId}` | 密钥 | 读取缓存封面 |
| HEAD | `/api/v1/images/{imageId}` | 密钥 | 同上，仅响应头 |
| GET | `/api/v1/lyrics` | 密钥 | 读取单条歌词 |
| POST | `/api/v1/lyrics/batch` | 密钥 | 批量读取歌词 |
| POST | `/api/auth/login` | 公开 | 用密钥换取会话 Cookie |
| GET | `/api/auth/login` | 公开 | 固定返回 400，提示用 POST |
| POST | `/api/auth/logout` | 公开 | 退出登录，清除 Cookie |
| GET | `/api/auth/logout` | 公开 | 同上 |
| GET | `/api/auth/session` | 公开 | 当前会话状态 |

## 4. 健康与状态

### 4.1 GET /health

公开的存活检查，裸对象，无外层结构。适合容器探针。

**响应 200**

```json
{"status": "ok", "service": "lain-scrape-api", "version": "1.0.0", "uptimeMs": 66595}
```

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `status` | string | 恒为 `ok` |
| `service` | string | 恒为 `lain-scrape-api` |
| `version` | string | 服务版本 |
| `uptimeMs` | int | 进程已运行毫秒数 |

```sh
curl http://localhost:8385/health
```

### 4.2 GET /api/v1/health

裸对象，无外层结构，需要密钥。用于判断音源是否可用、缓存与队列状况。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `ok` | bool | 恒为 `true` |
| `version` | string | 服务版本 |
| `uptimeMs` | int | 运行毫秒数 |
| `startedAt` | string | 进程启动时间，ISO-8601 UTC |
| `sources[]` | array | 每个音源的运行状态，字段见下 |
| `cache` | object | `searchEntries`、`imageEntries`、`lyricsEntries`、`cacheEntries`、`bytes`、`startedAt` |
| `budget` | object | 每个音源 `{usedLastMinute, limit}`，`limit` 为搜索每分钟额度 |
| `jobs` | object | `{running, queued, doneLast24h}` |

`sources[]` 每项：`id`、`displayName`、`enabled`、`state`（`ok` / `degraded` / `cooldown` / `disabled`）、`reqPerMinute`、`inFlight`、`queueDepth`、`cooldownUntil`、`consecutiveFailures`、`lastLatencyMs`、`lastError`、`hasLyrics`、`hasCover`。

**响应 200（节选）**

```json
{
  "ok": true,
  "version": "1.0.0",
  "uptimeMs": 66627,
  "startedAt": "2026-12-15T06:31:55.579758Z",
  "sources": [
    {
      "id": "netease",
      "displayName": "网易云音乐",
      "enabled": true,
      "state": "ok",
      "reqPerMinute": 12,
      "inFlight": 0,
      "queueDepth": 0,
      "cooldownUntil": null,
      "consecutiveFailures": 0,
      "lastLatencyMs": 0,
      "lastError": null,
      "hasLyrics": true,
      "hasCover": true
    }
  ],
  "cache": {"searchEntries": 0, "imageEntries": 0, "lyricsEntries": 0, "cacheEntries": 0, "bytes": 0, "startedAt": 1797316315579},
  "budget": {"netease": {"usedLastMinute": 0, "limit": 12}},
  "jobs": {"running": 0, "queued": 0, "doneLast24h": 0}
}
```

```sh
curl -H 'X-API-Key: change-me' http://localhost:8385/api/v1/health
```

**错误**：403（无密钥）。

### 4.3 GET /api/v1/sources

只返回音源状态数组，内容与 `/api/v1/health` 的 `sources` 相同，适合高频轮询。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `sources[]` | array | 音源状态，字段同 4.2 |

```sh
curl -H 'X-API-Key: change-me' http://localhost:8385/api/v1/sources
```

**响应 200（顶层，`body` 为同一份副本）**

```json
{
  "sources": [
    {"id": "netease", "displayName": "网易云音乐", "enabled": true, "state": "ok", "reqPerMinute": 12, "inFlight": 0, "queueDepth": 0, "cooldownUntil": null, "consecutiveFailures": 0, "lastLatencyMs": 0, "lastError": null, "hasLyrics": true, "hasCover": true},
    {"id": "qq", "displayName": "QQ 音乐", "enabled": true, "state": "ok", "reqPerMinute": 12, "inFlight": 0, "queueDepth": 0, "cooldownUntil": null, "consecutiveFailures": 0, "lastLatencyMs": 0, "lastError": null, "hasLyrics": true, "hasCover": true}
  ],
  "code": 200,
  "msg": "success"
}
```

**错误**：403（无密钥）。

### 4.4 GET /api/v1/stats

进程启动以来的计数器，重启即归零。`since` 为统计起点（Unix 毫秒）。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `since` | int | 计数起点，Unix 毫秒 |
| `requests.search` | int | 检索请求数 |
| `requests.batchItems` | int | 提交过的批量条目总数 |
| `requests.images` | int | 图片请求数 |
| `requests.lyrics` | int | 歌词请求数 |
| `upstream.<source>` | object | `requests`、`403`、`429`、`avgLatencyMs`（有请求时才有） |
| `cache.search` | object | `{hits, misses}` |
| `cache.images` | object | `{hits, misses}` |
| `jobs` | object | `{running, queued, doneLast24h}` |

```sh
curl -H 'X-API-Key: change-me' http://localhost:8385/api/v1/stats
```

**响应 200**

```json
{
  "since": 1797316315579,
  "requests": {"search": 3, "batchItems": 2, "images": 0, "lyrics": 6},
  "upstream": {},
  "cache": {"search": {"hits": 0, "misses": 3}, "images": {"hits": 0, "misses": 0}},
  "jobs": {"running": 0, "queued": 0, "doneLast24h": 1},
  "code": 200,
  "msg": "success"
}
```

`upstream` 键只在对应音源被真正调用过之后出现，可能为空对象。

**错误**：403（无密钥）。

### 4.5 GET /api/logs

请求日志查询。只记录 `/api/*`（`/api/logs` 与 `/api/auth/*` 自身不记录）。

| 参数 | 类型 | 默认 | 取值 |
| --- | --- | --- | --- |
| `limit` | int | `50` | 1..200，超出被夹到边界 |
| `offset` | int | `0` | 0..1000000 |
| `status` | string | 无 | 精确状态码（`404`）或区间 `2xx`..`5xx` |
| `since` | string | 无 | ISO-8601 时间，只返回该时间之后 |
| `q` | string | 无 | 在路径与查询串中做包含匹配 |
| `method` | string | 无 | HTTP 方法，大小写不敏感 |
| `ok` | bool | 无 | `1/true/yes/on` 或 `0/false/no/off` |

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `enabled` | bool | 日志库不可用时为 `false`，`items` 为空 |
| `items[]` | array | `id`、`createdAt`（ISO-8601 UTC）、`method`、`path`、`query`、`ip`、`status`、`ok`、`durationMs`、`userAgent` |
| `total` | int | 满足条件的总数 |
| `limit` / `offset` | int | 实际生效的分页参数 |
| `summary` | object | `total`、`success`、`failed`、`successRate`（百分比，一位小数）、`avgDurationMs`、`maxDurationMs` |

```sh
curl -H 'X-API-Key: change-me' 'http://localhost:8385/api/logs?limit=2&status=2xx'
```

**响应 200（顶层）**

```json
{
  "enabled": true,
  "items": [
    {"id": 11, "createdAt": "2026-12-15T06:33:27.107143Z", "method": "GET", "path": "/api/v1/stats", "query": "", "ip": "127.0.0.1", "status": 200, "ok": true, "durationMs": 2, "userAgent": "curl/7.88.1"}
  ],
  "total": 11,
  "limit": 2,
  "offset": 0,
  "summary": {"total": 11, "success": 11, "failed": 0, "successRate": 100.0, "avgDurationMs": 9.4, "maxDurationMs": 46},
  "code": 200,
  "msg": "success"
}
```

**错误**：400 `invalid_key`（`status` 不是 `2xx`..`5xx` 或数字；`since` 不是 ISO-8601），403（无密钥），429（单 IP 超过每分钟额度）。

## 5. 检索

### 5.1 POST /api/v1/scrape/search

按一个 `ScrapeKey` 检索候选，结果按音源分组。这是同步接口，通常几百毫秒返回。

**请求体**

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `key` | object | 是 | 检索键，字段见下表；至少提供 `title`、`artist`、`album` 之一 |
| `options` | object | 否 | 检索选项，见下表 |

`key` 字段：

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `title` | string | 标题 |
| `artist` | string | 艺人 |
| `album` | string | 专辑 |
| `track` | int | 音轨号 |
| `year` | int | 年份 |
| `filename` | string | 原始文件名；可从中推断标题（` - ` 之后）、音轨号（前导数字）与目录信息 |
| `directory` | string | 所在目录路径；可推断专辑与艺人 |
| `excludeIds` | array | 需要排除的 `<source>:<sourceId>`，用于「换一批」 |

`options` 字段：

| 字段 | 类型 | 默认 | 取值与限制 |
| --- | --- | --- | --- |
| `sources` | array/string | 全部音源 | 只查指定音源，如 `["netease"]` |
| `mode` | string | `first` | `first`：按优先级逐个音源，命中即停；`all`：查全部 |
| `parallelSources` | bool/int | `false` | `true` 等同 8，并强制 `mode=all`；整数 0..8 为并发音源数；0 表示不并行 |
| `sourcePriority` | array/string | 配置的优先级 | 参与 `first` 的尝试顺序 |
| `limitPerSource` | int | `5` | 1..10 |
| `excludeIds` | array/string | 无 | 排除的候选 id，格式 `<source>:<sourceId>` |
| `score` | bool | `true` | 是否计算匹配分 |
| `includeUpstreamUrl` | bool | `false` | 在封面对象中附带 `upstreamCoverUrl` |
| `timeoutMs` | int | 音源默认超时 | 1..60000 |
| `cachePolicy` | string | `default` | `refresh` 表示跳过缓存重新查 |

`mode=first` 时只有被查询且命中的音源出现在 `groups` 中；`mode=all` 时每个音源一个键。上游返回 0 条不是错误，该音源不出现键，`errors` 可以为空。

**响应 200**

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `requestId` | string | 本次请求 id |
| `key` | object | 补全后的检索键（用 `filename`/`directory` 推断出的字段会被填上） |
| `normalizedKeyword` | string | 归一化后的检索词，`标题|艺人|专辑` 形式 |
| `groups` | object | 音源 id → 候选数组，按 `score` 降序 |
| `errors` | object | 音源 id → 错误对象，仅失败音源出现 |
| `elapsedMs` | int | 服务端耗时 |
| `cache` | object | `{hit, ageMs}`，命中时 `ageMs` 为缓存年龄 |

候选（`ScrapeCandidate`）字段：`source`、`sourceId`、`key`、`title`、`artist`、`album`、`albumArtist`、`year`、`track`、`score`、`cover`、`hasLyrics`、`durationMs`。

`cover` 为对象或 `null`（上游没有封面）：`imageId`、`url`（原图）、`thumbUrl`（`?size=300`）、`width`、`height`（未缓存时为 `null`）、`cached`、`mime`（未缓存时默认 `image/jpeg`），`includeUpstreamUrl: true` 时另有 `upstreamCoverUrl`。

```sh
curl -s -H 'X-API-Key: change-me' -H 'content-type: application/json' \
  -d '{"key":{"title":"晴天","artist":"周杰伦"}}' \
  http://localhost:8385/api/v1/scrape/search
```

**响应（顶层，`body` 为同一份副本）**

```json
{
  "requestId": "req_1a278678eb5bb45c4",
  "key": {"title": "晴天", "artist": "周杰伦"},
  "normalizedKeyword": "晴天|周杰伦",
  "groups": {
    "netease": [
      {
        "source": "netease",
        "sourceId": "186016",
        "key": "netease:186016",
        "title": "晴天",
        "artist": "周杰伦",
        "album": "叶惠美",
        "albumArtist": "",
        "year": 2003,
        "track": 3,
        "score": 13.2,
        "cover": null,
        "hasLyrics": true,
        "durationMs": null
      }
    ]
  },
  "errors": {},
  "elapsedMs": 11,
  "cache": {"hit": false, "ageMs": 0},
  "code": 200,
  "msg": "success"
}
```

**错误**

| HTTP | 机器码 | 触发 |
| --- | --- | --- |
| 400 | `invalid_key` | `key` 不是对象；`key` 的标题/艺人/专辑都为空；`mode`、`cachePolicy`、`limitPerSource`、`timeoutMs`、`parallelSources` 取值非法 |
| 403 | — | 缺少或错误的密钥 |
| 429 | `client_throttled` | 同一检索键 60 秒内第 4 次带 `excludeIds` 的请求；单 IP 超过每分钟额度；音源队列已满 |
| 429 | `upstream_cooldown` / `upstream_rate_limited` | 音源处于冷却期或上游限流，`retryAfterMs` 给出等待时间 |
| 502 | `upstream_error` | 音源请求失败、超时，或使用了未知/被禁用的音源 |

单音源失败只写进 `errors`，整体仍是 200。下面是指定未知音源时的真实响应（`elapsedMs` 为 0）：

```json
{
  "groups": {},
  "errors": {
    "nope": {
      "code": "upstream_error",
      "message": "unknown source",
      "retryable": true,
      "source": "nope",
      "requestId": "req_1a2786dd2bda38c71"
    }
  },
  "elapsedMs": 0,
  "cache": {"hit": false, "ageMs": 0}
}
```

### 5.2 POST /api/v1/scrape/resolve

已知 `source` + `sourceId`，补全封面与歌词。

**请求体**

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `items` | array | 是 | 非空，最多 20 项 |
| `items[].source` | string | 是 | 音源 id |
| `items[].sourceId` | string | 是 | 音源侧 id |
| `items[].want` | array | 否 | 默认 `["cover","lyrics"]`，可只取其一 |
| `items[].size` | string | 否 | 封面尺寸 `orig` / `300` / `512` |
| `items[].inline` | bool | 否 | 歌词是否内联返回，默认 `true` |

**响应 200**

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `items[]` | array | 每项含 `source`、`sourceId`，按需含 `cover`、`lyrics`、`hasLyrics` |

- `cover`：`imageId`、`url`、`size`、`mime`、`cached`、`width`、`height`，失败时是 `{error: {...}}`。
- `lyrics`：`format`（`lrc` / `plain` / `unknown`）、`text`、`cached`，失败时是 `{error: {...}}`。
- 单项失败不改变整体状态码，错误写在对应项里。

```sh
curl -s -H 'X-API-Key: change-me' -H 'content-type: application/json' \
  -d '{"items":[{"source":"netease","sourceId":"186016","want":["cover","lyrics"]}]}' \
  http://localhost:8385/api/v1/scrape/resolve
```

**响应（顶层）**

```json
{
  "items": [
    {
      "source": "netease",
      "sourceId": "186016",
      "cover": {"error": {"code": "invalid_image", "message": "candidate has no cover"}},
      "lyrics": {"format": "lrc", "text": "[00:01.00]故事的小黄花\n[00:05.00]从出生那年就飘着", "cached": false},
      "hasLyrics": true
    }
  ],
  "code": 200,
  "msg": "success"
}
```

**错误**：400 `invalid_key`（`items` 为空、超过 20 项或元素不是对象），403（无密钥）。

## 6. 批量任务

一次提交多条检索，服务异步执行；客户端按「创建 → 轮询 → 取结果 / 取消」使用。

### 6.1 生命周期

```text
POST /scrape/batch ──202──> queued ──> running ──> done
                                    │            ├──> failed
                                    └─ cancel ──> cancelled
```

- 创建后任务可能先在 `queued` 停留最多约 3 秒（随机启动延迟），随后进入 `running`。
- `done`、`failed`、`cancelled` 是终态，终态的 `nextPollAfterMs` 为 `0`。
- 取消 `queued` 任务立即变 `cancelled`；取消 `running` 任务只是请求停止，状态在条目处理告警后变为 `cancelled`，期间仍可轮询。
- 服务重启后进行中的任务回到 `queued` 并继续，已完成的条目不会重查。

### 6.2 POST /api/v1/scrape/batch

**请求体**

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `items` | array | 是 | 非空，最多 500 项 |
| `items[].itemId` | string | 否 | 缺省为 `item_<序号>`（从 1 开始），同批内不可重复 |
| `items[].key` | object | 是 | 与 5.1 的 `key` 相同 |
| `idempotencyKey` | string | 否 | 相同值再次提交时返回已存在的任务，不重复创建 |
| `options` | object | 否 | 执行选项，见下表 |

`options` 字段：

| 字段 | 类型 | 默认 | 取值与限制 |
| --- | --- | --- | --- |
| `sources` | array/string | 全部音源 | 只查指定音源 |
| `mode` | string | `first` | 原样传给检索 |
| `limitPerSource` | int | `5` | 1..10 |
| `excludeIds` | array/string | 无 | 排除候选 |
| `concurrency` | int | `2` | 1..4，同时处理的条目数 |
| `concurrencyPerSource` | int | `1` | 1..2 |
| `delayMs` | int | `350` | 0..10000，条目之间的基础间隔 |
| `includeCover` | bool | `false` | 为每条结果补封面 |
| `includeLyrics` | bool | `false` | 为每条结果补歌词 |
| `score` | bool | `true` | 是否计算匹配分 |
| `stopOnRateLimit` | bool | `true` | 遇到上游限流时等待后重试一次，并把音源记入 `rateLimitedSources` |

```sh
curl -s -H 'X-API-Key: change-me' -H 'content-type: application/json' \
  -d '{"items":[{"itemId":"t1","key":{"title":"晴天","artist":"周杰伦"}},{"key":{"title":"七里香","filename":"周杰伦 - 七里香.flac"}}],"options":{"includeLyrics":true,"delayMs":0}}' \
  http://localhost:8385/api/v1/scrape/batch
```

**响应 202**

```json
{
  "jobId": "job_1a27867aea62c09e858",
  "status": "queued",
  "total": 2,
  "pollAfterMs": 1000,
  "statusUrl": "http://127.0.0.1:18173/api/v1/jobs/job_1a27867aea62c09e858",
  "resultsUrl": "http://127.0.0.1:18173/api/v1/jobs/job_1a27867aea62c09e858/results",
  "code": 202,
  "msg": "accepted"
}
```

`statusUrl` / `resultsUrl` 由 `BASE_URL`（或请求的 Host）拼接，可直接使用。

**错误**

| HTTP | 机器码 | 触发 |
| --- | --- | --- |
| 400 | `invalid_key` | `items` 为空、超过 500 项、`itemId` 重复、某元素的 `key` 不是对象、选项越界 |
| 403 | — | 缺少或错误的密钥 |
| 413 | `too_large` | 请求体超过 1 MiB |
| 429 | `client_throttled` | 单 IP 超过每分钟额度 |

### 6.3 GET /api/v1/jobs/{jobId}

**路径参数**：`jobId`，创建时返回的 id。

**响应 200**

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `id` / `jobId` | string | 同一个任务 id |
| `status` | string | `queued` / `running` / `done` / `failed` / `cancelled` |
| `total` | int | 条目总数 |
| `done` | int | 已处理条目数 |
| `succeeded` | int | 有候选的条目数 |
| `empty` | int | 无候选的条目数 |
| `failed` | int | 处理失败的条目数 |
| `createdAt` | int | 创建时间，Unix 毫秒 |
| `startedAt` | int? | 开始时间，Unix 毫秒，未开始为 `null` |
| `finishedAt` | int? | 结束时间，Unix 毫秒，未结束为 `null` |
| `nextPollAfterMs` | int | 建议下次轮询间隔；终态为 `0` |
| `rateLimitedSources` | array | 本次任务遇到限流的音源 id |
| `options` | object | 创建时生效的选项（含默认值） |
| `errors` | array | 最多 20 条失败/空结果条目：`{itemId, code, message, ...}` |
| `sourceErrors` | object | 音源 id → 音源级错误 `{code, message, retryAfterMs?}` |
| `job` | object | 与上述字段相同的副本 |

注意顶层同时平铺了这份状态和 `job` 子对象，两者内容一致。

```sh
curl -s -H 'X-API-Key: change-me' http://localhost:8385/api/v1/jobs/job_1a27867aea62c09e858
```

**响应（顶层，节选）**

```json
{
  "id": "job_1a27867aea62c09e858",
  "jobId": "job_1a27867aea62c09e858",
  "status": "done",
  "total": 2,
  "done": 2,
  "succeeded": 2,
  "empty": 0,
  "failed": 0,
  "createdAt": 1797316390566,
  "startedAt": 1797316391246,
  "finishedAt": 1797316391276,
  "nextPollAfterMs": 0,
  "rateLimitedSources": [],
  "options": {"sources": [], "mode": "first", "limitPerSource": 5, "excludeIds": [], "concurrency": 2, "concurrencyPerSource": 1, "delayMs": 0, "includeCover": false, "includeLyrics": true, "score": true, "stopOnRateLimit": true},
  "errors": [],
  "sourceErrors": {},
  "code": 200,
  "msg": "success"
}
```

示例省略了 `job` 子对象，它的内容与上面的顶层字段完全相同。

`errors` 元素：失败条目形如 `{"itemId":"item_3","code":"upstream_error","message":"search timed out","source":"qq"}`；空结果为 `{"itemId":"item_4","code":"empty_results","message":"no candidates"}`。

**错误**：403（无密钥），404 `not_found`（`job not found`）。

### 6.4 GET /api/v1/jobs/{jobId}/results

**查询参数**

| 参数 | 类型 | 默认 | 取值 |
| --- | --- | --- | --- |
| `offset` | int | `0` | 0..100000 |
| `limit` | int | `20` | 1..100 |

**响应 200**

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `jobId` | string | 任务 id |
| `status` | string | 任务状态 |
| `total` | int | 条目总数 |
| `done` | int | 已处理数 |
| `offset` / `limit` | int | 生效的分页参数 |
| `items[]` | array | 见下 |

`items[]` 每项：`itemId`、`status`（`pending` / `ok` / `empty` / `failed`）、`error`（失败时）、`groups`（音源 → 候选数组）、`best`（最佳候选）、`cover`（`includeCover: true` 时）、`lyrics`（`includeLyrics: true` 时）。

`best` 与 `groups` 中的候选字段与 5.1 相同，且始终附带 `upstreamCoverUrl`。`cover` 形如 `{imageId, url, size, mime, cached, bytesBase64?}`，失败时为 `{error: {...}}`；`lyrics` 形如 `{source, sourceId, format, text, translated, fetchedAt, cache}`。

```sh
curl -s -H 'X-API-Key: change-me' \
  'http://localhost:8385/api/v1/jobs/job_1a27867aea62c09e858/results?offset=0&limit=20'
```

**响应（顶层，节选）**

```json
{
  "jobId": "job_1a27867aea62c09e858",
  "status": "done",
  "total": 2,
  "done": 2,
  "offset": 0,
  "limit": 20,
  "items": [
    {
      "itemId": "t1",
      "status": "ok",
      "groups": {"netease": [{"source": "netease", "sourceId": "186016", "key": "netease:186016", "title": "晴天", "artist": "周杰伦", "album": "叶惠美", "albumArtist": "", "year": 2003, "track": 3, "score": 13.2, "cover": null, "hasLyrics": true, "durationMs": null}]},
      "best": {"source": "netease", "sourceId": "186016", "key": "netease:186016", "title": "晴天", "artist": "周杰伦", "album": "叶惠美", "albumArtist": "", "year": 2003, "track": 3, "score": 13.2, "cover": null, "hasLyrics": true, "durationMs": null},
      "lyrics": {"source": "netease", "sourceId": "186016", "format": "lrc", "text": "[00:01.00]故事的小黄花\n[00:05.00]从出生那年就飘着", "translated": null, "fetchedAt": 1797316391262, "cache": {"hit": false, "ageMs": 0}}
    }
  ],
  "code": 200,
  "msg": "success"
}
```

**错误**：403（无密钥），404 `not_found`（`job not found`）。

### 6.5 POST /api/v1/jobs/{jobId}/cancel

**响应 202**

```json
{
  "job": {
    "id": "job_1a2786dd25b71992635",
    "jobId": "job_1a2786dd25b71992635",
    "status": "cancelled",
    "total": 1,
    "done": 0,
    "succeeded": 0,
    "empty": 0,
    "failed": 0,
    "createdAt": 1797316792923,
    "startedAt": null,
    "finishedAt": 1797316792969,
    "nextPollAfterMs": 0,
    "rateLimitedSources": [],
    "options": {"sources": [], "mode": "first", "limitPerSource": 5, "excludeIds": [], "concurrency": 2, "concurrencyPerSource": 1, "delayMs": 5000, "includeCover": false, "includeLyrics": false, "score": true, "stopOnRateLimit": true},
    "errors": [],
    "sourceErrors": {}
  },
  "code": 202,
  "msg": "accepted"
}
```

对已终态的任务再次取消，返回当前状态，不做修改。

```sh
curl -s -X POST -H 'X-API-Key: change-me' \
  http://localhost:8385/api/v1/jobs/job_1a27867aea62c09e858/cancel
```

**错误**：403（无密钥），404 `not_found`（`job not found`）。

### 6.6 GET /api/v1/jobs

任务列表，按创建时间倒序。

| 参数 | 类型 | 默认 | 取值 |
| --- | --- | --- | --- |
| `limit` | int | `20` | 1..100 |
| `offset` | int | `0` | 0..100000 |
| `status` | string | 无 | `queued` / `running` / `done` / `failed` / `cancelled` |

**响应 200**：`jobs`（状态对象数组，字段同 6.3）、`limit`、`offset`。

```sh
curl -s -H 'X-API-Key: change-me' 'http://localhost:8385/api/v1/jobs?limit=1&status=cancelled'
```

```json
{
  "jobs": [
    {
      "id": "job_1a2786dd25b71992635",
      "jobId": "job_1a2786dd25b71992635",
      "status": "cancelled",
      "total": 1,
      "done": 0,
      "succeeded": 0,
      "empty": 0,
      "failed": 0,
      "createdAt": 1797316792923,
      "startedAt": null,
      "finishedAt": 1797316792969,
      "nextPollAfterMs": 0,
      "rateLimitedSources": [],
      "options": {"sources": [], "mode": "first", "limitPerSource": 5, "excludeIds": [], "concurrency": 2, "concurrencyPerSource": 1, "delayMs": 5000, "includeCover": false, "includeLyrics": false, "score": true, "stopOnRateLimit": true},
      "errors": [],
      "sourceErrors": {}
    }
  ],
  "limit": 1,
  "offset": 0,
  "code": 200,
  "msg": "success"
}
```

**错误**：400（`limit`/`offset` 非法时被夹到边界，不报错），403（无密钥），404 `not_found`（`unknown job status: xxx`）。

## 7. 封面图片

### GET / HEAD /api/v1/images/{imageId}

返回缓存的封面二进制。`imageId` 来自候选的 `cover.imageId`。

| 参数 | 类型 | 默认 | 取值 |
| --- | --- | --- | --- |
| `size` | string | `300` | `orig`、`300`、`512` |

| 响应头 | 说明 |
| --- | --- |
| `content-type` | `image/jpeg` 或 `image/png` |
| `cache-control` | `public, max-age=31536000, immutable` |
| `etag` | 原图哈希，可用于条件请求 |
| `x-image-source` | 音源 id |
| `access-control-allow-origin` | `*` |

请求带 `If-None-Match` 且与 `etag` 相同时返回 `304 Not Modified`（无响应体）。`HEAD` 返回同样的响应头与空体。

```sh
curl -s -o cover.jpg -D - -H 'X-API-Key: change-me' \
  'http://localhost:8385/api/v1/images/img_0123456789abcdef?size=300'
```

**错误**

| HTTP | 机器码 | 触发 |
| --- | --- | --- |
| 400 | `invalid_size` | `size` 不是 `orig`、`300`、`512` |
| 403 | — | 缺少或错误的密钥 |
| 404 | `not_found` | 图片未缓存（先调用检索或 resolve 让服务抓取） |

封面 url 一经返回就不会变化，适合长期缓存；换尺寸改 `size` 参数即可。

## 8. 歌词

### 8.1 GET /api/v1/lyrics

| 参数 | 类型 | 必填 | 默认 | 说明 |
| --- | --- | --- | --- | --- |
| `source` | string | 是 | — | 音源 id |
| `sourceId` | string | 是 | — | 音源侧 id |
| `inline` | bool | 否 | `true` | `false` 时 `text` 与 `translated` 返回 `null` |
| `refresh` | bool | 否 | `false` | 跳过缓存重新抓取 |

**响应 200（有歌词）**

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `requestId` | string | 请求 id |
| `hasLyrics` | bool | `true` |
| `source` / `sourceId` | string | 回显 |
| `format` | string | 含 `[` 判为 `lrc`，空文本为 `unknown`，其余 `plain` |
| `text` | string? | LRC 原文，`inline=false` 时为 `null` |
| `translated` | string? | 翻译，通常为 `null` |
| `fetchedAt` | int | 抓取时间，Unix 毫秒 |
| `cache` | object | `{hit, ageMs}`，命中时带 `expiresAt` |

```sh
curl -s -H 'X-API-Key: change-me' \
  'http://localhost:8385/api/v1/lyrics?source=netease&sourceId=186016'
```

```json
{
  "requestId": "req_1a27867ef07dfb055",
  "hasLyrics": true,
  "source": "netease",
  "sourceId": "186016",
  "format": "lrc",
  "text": "[00:01.00]故事的小黄花\n[00:05.00]从出生那年就飘着",
  "translated": null,
  "fetchedAt": 1797316391262,
  "cache": {"hit": true, "ageMs": 0},
  "code": 200,
  "msg": "success"
}
```

**无歌词不是错误**，返回 `hasLyrics: false` 与 `lyrics: null`：

```json
{"requestId": "req_...", "source": "qq", "sourceId": "0039MnYb0qxYhV", "lyrics": null, "hasLyrics": false, "code": 200, "msg": "success"}
```

**错误**：400 `invalid_key`（缺 `source` 或 `sourceId`），403（无密钥），429（上游限流/冷却），404 `not_found`（`unknown or disabled source: xxx`）。

### 8.2 POST /api/v1/lyrics/batch

| 字段 | 类型 | 必填 | 默认 | 说明 |
| --- | --- | --- | --- | --- |
| `items` | array | 是 | — | 非空，最多 50 项 |
| `items[].source` | string | 是 | — | 音源 id |
| `items[].sourceId` | string | 是 | — | 音源侧 id |
| `inline` | bool | 否 | `true` | 只接受布尔值，其他类型视为 `true` |
| `refresh` | bool | 否 | `false` | 只接受布尔值 |

**响应 200**：`items[]`，成功项 `{source, sourceId, lyrics, hasLyrics}`，失败项 `{source, sourceId, error}`。

```sh
curl -s -H 'X-API-Key: change-me' -H 'content-type: application/json' \
  -d '{"items":[{"source":"netease","sourceId":"186016"}]}' \
  http://localhost:8385/api/v1/lyrics/batch
```

```json
{
  "items": [
    {"source": "netease", "sourceId": "186016", "lyrics": {"source": "netease", "sourceId": "186016", "format": "lrc", "text": "[00:01.00]故事的小黄花\n[00:05.00]从出生那年就飘着", "translated": null, "fetchedAt": 1797316391262, "cache": {"hit": true, "ageMs": 0}}, "hasLyrics": true}
  ],
  "code": 200,
  "msg": "success"
}
```

**错误**：400 `invalid_key`（`items` 为空、超过 50 项、元素缺 `source`/`sourceId`），403（无密钥）。

## 9. 登录会话

### 9.1 POST /api/auth/login

公开接口，用密钥换取会话 Cookie。请求体可以是 JSON，也可以是表单编码。

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `key` | string | 是 | 密钥 |
| `remember` | bool | 否 | `true` 时另发 30 天的长期 Cookie |

```sh
curl -s -i -H 'content-type: application/json' \
  -d '{"key":"change-me","remember":true}' \
  http://localhost:8385/api/auth/login
```

**响应 200**

```http
set-cookie: lain_scrape_session=1797359622882.1ca6a114...; Path=/; HttpOnly; SameSite=Lax; Max-Age=43200
set-cookie: lain_scrape_remember=1799908422886.ae0edefc...; Path=/; HttpOnly; SameSite=Lax; Max-Age=2592000
```

```json
{"code": 200, "msg": "success", "body": {"authenticated": true}, "authenticated": true}
```

**错误**：400 `invalid_key`（`key` 为空、请求体不是合法 JSON），401（`invalid api key`，无 `error` 对象）。

### 9.2 GET /api/auth/login

固定返回 400，提示使用 POST：

```json
{"code": 400, "msg": "use POST to sign in", "body": null, "error": {"code": "invalid_key", "message": "use POST to sign in", "retryable": false, "requestId": "req_1a278682d10596f92"}, "requestId": "req_1a278682d10596f92"}
```

### 9.3 POST | GET /api/auth/logout

清除两个 Cookie 并撤销当前会话。

```json
{"code": 200, "msg": "success", "body": {"authenticated": false}, "authenticated": false}
```

### 9.4 GET /api/auth/session

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `authenticated` | bool | 当前请求是否已认证 |
| `via` | string | 仅认证时出现：`header`、`bearer`、`query`、`cookie` |

```sh
curl -s -b cookies.txt http://localhost:8385/api/auth/session
```

```json
{"authenticated": true, "via": "cookie", "code": 200, "msg": "success", "body": {"authenticated": true, "via": "cookie"}}
```

## 10. 错误码

| HTTP | 机器码 | 触发条件 |
| --- | --- | --- |
| 400 | `invalid_key` | 请求体不是合法 JSON 或不是对象；`key`/`items` 缺失或类型错误；`items` 为空或超过上限；`itemId` 重复；选项取值越界；`source`/`sourceId` 缺失；登录 `key` 为空或 GET 调用登录 |
| 400 | `invalid_size` | 图片 `size` 不是 `orig`、`300`、`512` |
| 401 | `unauthorized` | 登录时密钥错误（当前以裸响应返回 401，无 `error` 对象） |
| 403 | — | 受保护路径缺少或携带错误密钥；响应为 `{code:403,msg:"invalid api key",body:null}`，无机器码 |
| 404 | `not_found` | `jobId` 不存在；图片未缓存；歌词音源未知或被禁用；任务列表按未知 `status` 过滤 |
| 413 | `too_large` | JSON 请求体超过 1 MiB；上游图片超过 `IMAGE_MAX_BYTES`（默认 5 MiB） |
| 429 | `client_throttled` | 单 IP 超过每分钟请求额度；同一检索键 60 秒内第 4 次「换一批」；音源队列已满 |
| 429 | `upstream_rate_limited` | 上游返回 429 |
| 429 | `upstream_cooldown` | 音源连续失败后处于冷却期，`retryAfterMs` 给出剩余时间 |
| 502 | `upstream_error` | 上游请求失败、超时；检索时指定了未知或被禁用的音源 |
| 502 | `invalid_image` | 封面字节不是 JPEG/PNG、无法解码，或候选没有封面 |
| 500 | `internal` | 未预期的服务端故障 |

`empty_results`（`no candidates`）只出现在任务条目的 `errors[]` 与结果条目的 `error` 中，不是 HTTP 错误；对应 HTTP 状态映射为 200。

重试策略：`retryable: true` 且带 `retryAfterMs` 时按该时间等待；429 的响应头 `retry-after` 给出整秒版本。

## 11. 客户端接入要点

### 11.1 轮询

- 创建任务后按返回的 `pollAfterMs`（1000 毫秒）开始轮询，之后用任务状态的 `nextPollAfterMs`：非终态 1000 毫秒，终态 `0`（停止轮询）。
- 不要在同一个任务上并发轮询；一次只有一个轮询请求在途。
- 轮询任务状态时不要同时拉结果页，等 `status` 为终态再取结果。

### 11.2 数据保留

- 任务与结果持久化在 SQLite，服务重启后仍在；进行中的任务恢复执行。
- 服务不删除历史任务，也没有按时间清理，任务记录可长期读取；结果条目按 `offset`/`limit` 分页，单页最多 100 条。
- 任务列表默认按创建时间倒序，`limit` 最大 100。

### 11.3 批量上限

| 接口 | 上限 |
| --- | --- |
| `POST /api/v1/scrape/batch` | 每批 500 条 |
| `POST /api/v1/scrape/resolve` | 每次 20 条 |
| `POST /api/v1/lyrics/batch` | 每次 50 条 |
| `GET /api/v1/jobs` / `.../results` | `limit` 1..100 |
| `POST /api/v1/scrape/search` | `limitPerSource` 1..10 |
| 任务执行 | `concurrency` 1..4，`concurrencyPerSource` 1..2，`delayMs` 0..10000 |

超过上限直接 400，不会截断后执行。

### 11.4 频率限制

单 IP 每分钟 600 次请求（`RATE_LIMIT_PER_MINUTE` 可调），仅 `/api/*` 计入；超限返回 429 与 `retry-after`。页面与静态资源不计入。

音源侧还有独立预算，超限时该音源进入冷却，错误里带 `retryAfterMs`：

| 音源 | 搜索 | 详情 | 歌词 | 封面 | 并发（搜索/详情） |
| --- | --- | --- | --- | --- | --- |
| `netease` | 12/分钟，突发 3 | 40/分钟 | 40/分钟 | 30/分钟 | 1 / 4 |
| `qq` | 12/分钟，突发 3 | 20/分钟 | 20/分钟 | 15/分钟 | 1 / 1 |

同一音源的请求之间还有约 250 毫秒的最小间隔与少量随机抖动。批量任务默认按 350 毫秒间隔逐条执行，每 100 条暂停 3 至 8 秒；任务启动前有最多约 3 秒的随机延迟。

### 11.5 超时

| 环节 | 默认 | 说明 |
| --- | --- | --- |
| 单次上游请求 | 8000 毫秒 | `NETEASE_TIMEOUT_MS` / `QQ_TIMEOUT_MS` 可调 |
| 检索请求 | 上游默认 | `options.timeoutMs` 1..60000 覆盖本次 |
| 批量条目 | 同上 | 条目检索各自计时 |

客户端建议把同步检索的超时设为 30 秒以上，批量任务按「创建即返回」处理，不要在一次请求里等待任务完成。

### 11.6 缓存

- 检索结果：命中时 `cache.hit` 为 `true`，`ageMs` 为年龄；`cachePolicy: "refresh"` 可强制重查。
- 歌词：默认缓存 30 天，空结果也缓存；`refresh=true` 可跳过。
- 封面：URL 不变且响应可长期缓存，客户端按 `etag` 做条件请求即可。
- 想「换一批」时用 `excludeIds` 传入已展示的候选，同一检索键 60 秒内最多 3 次带排除的请求。

### 11.7 幂等

- 检索是只读的，重试安全。
- 批量任务建议带 `idempotencyKey`：相同值重复提交返回同一个 `jobId`，不会创建第二个任务。
- 取消是幂等的：对终态任务重复取消返回当前状态。
