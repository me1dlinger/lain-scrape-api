# lain-scrape-api 协议 v1

独立刮削服务的设计文档。目标：把 App 内置的「NetEase / QQ 音乐标签与封面刮削」整体搬到自建服务，App 只发查询、收结果、写文件。本文档同时是**现有客户端实现的完整说明**（供服务对齐行为）与**服务端接口规范**（可直接据此实现）。

- 状态：草案 v1，尚未实现服务端，App 侧尚未对接。
- 关联文档：`docs/lain-cover-api.md`（车机封面按「艺术家+专辑」缓存的独立服务，与本服务的图片代理是两套东西，见附录 B）。
- 协议版本：路径前缀 `/api/v1`；服务端升级不改变 v1 语义，新增字段只增不改。

---

## 0. 目标与非目标

### 0.1 目标

1. 行为等价：把 `lib/base/services/metadata_scraper.dart` 的查询、候选、打分、封面、歌词行为搬到服务端，返回字段能让 App 直接替换现有 `MetadataProvider` 实现。
2. 抗封禁：集中做请求调度、缓存、退避、熔断、代理池，避免上游（`music.163.com`、`u.y.qq.com`、`c.y.qq.com`、`y.gtimg.cn`）对出口 IP 限流或封禁。
3. 可指定源、可并行：支持只查某个源、按优先级查、双源并行、批量并行。
4. 图片与文本都走服务：候选封面返回**服务自己的稳定 URL**（可加 ETag/尺寸变体），歌词返回纯文本，客户端不再直连上游图片域名。
5. 可观测、可回滚：健康、来源状态、预算、缓存命中、任务进度、错误码全部可查。

### 0.2 非目标

- 不写音频文件标签（文件在手机上，写入仍由 App 的 `writeSongTags` 通过 `audio_tags_lofty` FFI 完成）。
- 不做「按艺术家+专辑缓存车机封面」这件事（那是 `lain-cover-api`）。
- 不做账号体系、不做版权内容分发；只做个人音乐库的元数据辅助。
- 不做移动端 UI。

---

## 1. 术语与键归一化

### 1.1 ScrapeKey

一次刮削的输入键，来自 App 的 `MetadataQuery`：

```json
{
  "title": "月蚀",
  "artist": "莫文蔚",
  "album": "十二楼的莫文蔚",
  "track": 3,
  "year": 2000,
  "filename": "莫文蔚 - 月蚀.flac",
  "directory": "十二楼的莫文蔚",
  "excludeIds": ["netease:123456", "qq:004abcDEF"]
}
```

字段都可空。App 侧的补全规则（`buildMetadataQuery`，`metadata_scraper.dart:77-134`）**服务端必须复刻**，因为它是「标签缺失时仍能搜到」的关键：

1. 显式覆盖值（用户在手填字段里改过的）优先。
2. 否则用文件标签。
3. 标题为空：若文件名含 `" - "`，按**第一个** `" - "` 切成 `Artist - Title`，取后者为标题；否则用去扩展名的文件名。
4. 艺术家为空：用**祖父目录名**（`song.path` 的 `../..`）。
5. 专辑为空：用**父目录名**。
6. 曲目为空：文件名开头 `^(\d{1,3})[.\-_ ]` 的数字。
7. 年份为空：留空。

### 1.2 检索关键词

`keyword = 非空(title, artist, album) 用 "|" 连接`（`metadata_scraper.dart:59-67`）。例：

- 三元齐全：`月蚀|莫文蔚|十二楼的莫文蔚`
- 只有标题：`月蚀`

服务端收到 `query.keyword` 时直接用；收到分字段时按上面规则拼。`keyword` 只用于上游搜索，不落日志明文（见 §8.6）。

### 1.3 文本归一化（打分用）

`normalizeMetadataText`（`metadata_scraper.dart:303-318`）：

1. 全角 ASCII（U+FF01–U+FF5E）折成半角；
2. `trim`；
3. 转小写；
4. 连续空白折叠为单个空格。

不处理：简体/繁体、罗马字、`feat.`、括号内版本标记、`&` 与 `and`。**服务端 v1 保持一致**；这些增强放到 v2（见 §11.3）。

---

## 2. 通用约定

### 2.1 Base URL 与鉴权

- Base URL：部署时确定，例如 `https://scrape.example.com`；App 配置项 `scrapeApi.baseUrl`。
- 鉴权：`Authorization: Bearer <token>`。同一实例用单一 token（个人使用），不区分用户；如需多端区分，用 `X-Client-Id`（可选，仅用于统计与配额分组）。
- 所有接口支持 `Accept: application/json`；图片接口除外（见 §4.7）。
- 建议只监听内网 / WireGuard，若暴露公网必须 HTTPS + token + 限流。

### 2.2 幂等与并发

- 搜索是只读的，天然幂等；同参数短时间内的并发请求由服务端 **single-flight 合并**（§6.4）。
- 批量任务用 `idempotencyKey`（客户端生成 UUID）去重：相同 key 24h 内返回第一次创建的 `jobId`。
- 客户端禁止对同一个 `ScrapeKey` 并发发起两次「换一批」（会打穿缓存）。

### 2.3 时间与缓存

- 所有时间字段用 Unix 毫秒（`startedAt`、`finishedAt`、`cooldownUntil`）。
- 缓存语义统一用 `cache: {"hit": true, "ageMs": 1234, "expiresAt": 1766000000000}` 表达。

### 2.4 错误响应

```json
{
  "error": {
    "code": "upstream_rate_limited",
    "message": "netease is rate limiting this egress; retry after 2026-12-15T10:40:00Z",
    "retryable": true,
    "retryAfterMs": 120000,
    "source": "netease",
    "requestId": "req_01HX..."
  }
}
```

错误码全集见 §10。HTTP 状态：参数错 400，鉴权 401，无此资源 404，上游限流 429，上游故障 502，自身故障 500。

### 2.5 限流响应头

所有响应带：

```
X-RateLimit-Limit: 120
X-RateLimit-Remaining: 87
X-RateLimit-Reset: 1766000060000
X-Request-Id: req_01HX...
```

超限返回 429 + `Retry-After`（秒）。

---

## 3. 数据模型

### 3.1 ScrapeSource

```json
{
  "id": "netease",
  "displayName": "网易云音乐",
  "enabled": true,
  "state": "ok",
  "reqPerMinute": 12,
  "inFlight": 0,
  "cooldownUntil": null,
  "consecutiveFailures": 0,
  "lastLatencyMs": 320,
  "lastError": null,
  "hasLyrics": true,
  "hasCover": true
}
```

`state`: `ok` | `degraded` | `cooldown` | `disabled`。

### 3.2 ScrapeCandidate

与 App 的 `ScrapedCandidate` 一一对应：

```json
{
  "source": "netease",
  "sourceId": "123456",
  "key": "netease:123456",
  "title": "月蚀",
  "artist": "莫文蔚",
  "album": "十二楼的莫文蔚",
  "albumArtist": "莫文蔚",
  "year": 2000,
  "track": 3,
  "score": 34,
  "cover": {
    "imageId": "img_7f3a0c",
    "url": "https://scrape.example.com/api/v1/images/img_7f3a0c",
    "thumbUrl": "https://scrape.example.com/api/v1/images/img_7f3a0c?size=300",
    "width": 300,
    "height": 300,
    "cached": true,
    "mime": "image/jpeg"
  },
  "hasLyrics": true,
  "durationMs": 258000
}
```

- `score`：服务端按 §5.3 的权重算好（与 App 相同），客户端可直接用；也允许 `options.score = false` 拿原始候选由客户端自己算。
- `cover` 可为 `null`（无封面）。`cover.imageId` 是服务端图片存储 id（内容哈希派生），`url` 指向 §4.7。
- `hasLyrics` 只是「这个源存在歌词」的标记，真正取歌词走 §4.9。
- 不返回上游原始封面 URL（避免客户端绕过缓存直连上游）。若确需，`options.includeUpstreamUrl = true` 时以 `upstreamCoverUrl` 返回，仅供调试。

### 3.3 Lyrics

```json
{
  "source": "netease",
  "sourceId": "123456",
  "format": "lrc",
  "text": "[00:12.30] 月蚀\n...",
  "translated": "[00:12.30] Eclipse\n...",
  "fetchedAt": 1766000000000,
  "cache": {"hit": true, "ageMs": 60000, "expiresAt": 1768592000000}
}
```

`format`: `lrc` | `plain` | `unknown`；`translated` 可空；`text` 原样返回（上游是 base64 时服务端解码后返回明文）。

### 3.4 批量任务

```json
{
  "jobId": "job_01HX...",
  "status": "running",
  "total": 40,
  "done": 12,
  "succeeded": 10,
  "empty": 1,
  "failed": 1,
  "startedAt": 1766000000000,
  "finishedAt": null,
  "options": {"sources": ["netease"], "mode": "first", "concurrency": 2},
  "bytes": {"imagesFetched": 3, "imagesCached": 8}
}
```

`status`: `queued` | `running` | `done` | `failed` | `cancelled`。

---

## 4. 接口

### 4.1 `GET /api/v1/health`

无鉴权（或仅内网）。返回服务与各源状态：

```json
{
  "ok": true,
  "version": "1.0.0",
  "uptimeMs": 86400000,
  "sources": [ { "id": "netease", "state": "ok", "cooldownUntil": null, "inFlight": 0 }, ... ],
  "cache": {"searchEntries": 12034, "imageEntries": 4021, "lyricsEntries": 3302, "bytes": 812345678},
  "budget": {"netease": {"usedLastMinute": 3, "limit": 12}, "qq": {"usedLastMinute": 0, "limit": 12}}
}
```

同时作为 `GET /api/v1/sources` 的轻量替代。

### 4.2 `POST /api/v1/scrape/search` — 单首搜索

请求：

```json
{
  "key": {
    "title": "月蚀", "artist": "莫文蔚", "album": "十二楼的莫文蔚",
    "track": 3, "year": 2000,
    "filename": "莫文蔚 - 月蚀.flac", "directory": "十二楼的莫文蔚"
  },
  "options": {
    "sources": ["netease"],          // 省略 = ["netease","qq"]
    "mode": "first",                 // first | all
    "parallelSources": false,        // true 时 sources 并发查询
    "sourcePriority": ["netease", "qq"],
    "limitPerSource": 5,             // 默认 5，范围 1..10
    "excludeIds": ["netease:123456"],
    "score": true,
    "includeUpstreamUrl": false,
    "timeoutMs": 8000,
    "cachePolicy": "default"         // default | refresh
  }
}
```

响应：

```json
{
  "requestId": "req_01HX...",
  "key": {"title": "月蚀", "artist": "莫文蔚", "album": "十二楼的莫文蔚", "track": 3, "year": 2000},
  "normalizedKeyword": "月蚀|莫文蔚|十二楼的莫文蔚",
  "groups": {
    "netease": [ /* ScrapeCandidate[]，按 score 降序 */ ]
  },
  "errors": {},
  "elapsedMs": 412,
  "cache": {"hit": false, "ageMs": 0, "expiresAt": 1766086400000}
}
```

语义（与 App 的 `MetadataScraper.search` 对齐）：

- `mode = "first"`（默认）：按 `sourcePriority` **顺序**查询，某源返回 ≥1 条即停止；与 App 现在完全一致（NetEase 优先，命中就不查 QQ）。
- `mode = "all"`：查所有 `sources`，每个源最多 `limitPerSource` 条（App 的 `allSources: true`，用于歌词搜索）。
- `parallelSources = true` 时 `mode` 视为 `all`，但各源并发发出，先完成先返回的候选也照常聚合；总耗时不叠加。**注意**：并发会增加上游请求速率，排队策略仍受 §6 约束。
- `excludeIds` 是「换一批」的排除列表：服务端在打分时对命中项加 -1000 并过滤（同 App）。因为上游每批仍返回自己的 top-N，排除只影响过滤后的条数；若过滤后不足，允许服务端主动扩大内部 limit（默认最多 20）后重筛一次。
- 上游返回 0 条不是错误：`groups` 里没有该源键，`errors` 可空；`cache` 会记录负缓存（§6.3）。
- 单个源失败不影响其他源；失败写 `errors[sourceId]`：`{"code":"upstream_rate_limited","message":"..."}`。

**缓存命中**时直接返回同一结构，`cache.hit = true`；不消耗上游预算。

### 4.3 `POST /api/v1/scrape/batch` — 批量创建任务

App 的批量页（`metadata_batch_deck_page.dart`）与补全页（`metadata_completion_page.dart`）都改成「提交任务 + 轮询/SSE」。

请求：

```json
{
  "idempotencyKey": "4c5f6a52-...",
  "items": [
    {"itemId": "s1", "key": {"title": "...", "artist": "...", "album": "...", "track": 1, "year": 2000, "filename": "...", "directory": "..."}},
    {"itemId": "s2", "key": {"title": "...", "...": "..."}}
  ],
  "options": {
    "sources": ["netease", "qq"],
    "mode": "first",
    "parallelSources": false,
    "sourcePriority": ["netease", "qq"],
    "concurrency": 2,             // 任务内并行处理多少首，默认 2，范围 1..4
    "concurrencyPerSource": 1,    // 每个源同时最多几个请求，默认 1
    "delayMs": 350,               // 每首之间的最小间隔（另加 0..200 抖动）
    "limitPerSource": 5,
    "includeCover": false,        // true 时顺带把每首第一个候选的封面字节落到图片缓存
    "includeLyrics": false,
    "score": true,
    "stopOnRateLimit": true       // 遇 429/403 时暂停整个任务而非把该项标记失败
  }
}
```

响应 `202 Accepted`：

```json
{
  "jobId": "job_01HX...",
  "status": "queued",
  "total": 40,
  "pollAfterMs": 800,
  "statusUrl": "/api/v1/jobs/job_01HX...",
  "resultsUrl": "/api/v1/jobs/job_01HX.../results"
}
```

### 4.4 `GET /api/v1/jobs/{jobId}` — 任务状态

```json
{
  "jobId": "job_01HX...",
  "status": "running",
  "total": 40, "done": 12, "succeeded": 10, "empty": 1, "failed": 1,
  "startedAt": 1766000000000, "finishedAt": null,
  "nextPollAfterMs": 1000,
  "rateLimitedSources": ["netease"],
  "errors": [{"itemId": "s7", "code": "empty_results", "message": "no candidates"}]
}
```

- 客户端建议轮询间隔：`nextPollAfterMs`（服务端按进度动态给 500–5000ms）。
- 可选 `GET /api/v1/jobs/{jobId}/events`（SSE）：事件 `progress`、`item`、`done`；客户端连不上可退回轮询。

### 4.5 `GET /api/v1/jobs/{jobId}/results` — 分页取结果

参数：`offset`（默认 0）、`limit`（默认 20，最大 100）、`include=cover,lyrics`（可选，按需附字节内容）。

```json
{
  "jobId": "job_01HX...",
  "offset": 0,
  "limit": 20,
  "total": 40,
  "items": [
    {
      "itemId": "s1",
      "status": "ok",             // ok | empty | failed | pending
      "groups": {"netease": [ /* ScrapeCandidate[] */ ]},
      "best": { /* 最高分候选或 null */ },
      "cover": {"imageId": "...", "url": "...", "bytesBase64": "..."},
      "lyrics": {"format": "lrc", "text": "..."},
      "error": null
    }
  ]
}
```

`bytesBase64` 只在 `include=cover` 且 `options.includeCover = true` 时出现；默认只给 `url`，由 App 自己 GET（走客户端连接缓存，省服务端内存）。

### 4.6 `POST /api/v1/jobs/{jobId}/cancel`

`202`，已完成的项保留；`status` 变 `cancelled`。已开始的单条上游请求不可中断，但不再发新请求。

### 4.7 `GET /api/v1/images/{imageId}` — 封面图片响应

**这是「封面图片怎么响应」的答案**：不走 base64 内联（大、且客户端难以进图片缓存），走稳定 URL + 磁盘缓存 + 尺寸变体。

```
GET /api/v1/images/{imageId}?size=300
Accept: image/jpeg
```

- `size`: `orig`（上游原图）| `300`（默认，300×300 或等比）| `512`。服务端只存 `orig` 与按需生成的 `300`/`512` 变体；`size` 非法返回 400 `invalid_size`。
- 响应头：
  - `Content-Type: image/jpeg`
  - `ETag: "sha256:9f2c..."`
  - `Cache-Control: public, max-age=31536000, immutable`
  - `X-Image-Source: netease`
  - `Content-Length`
- 条件请求：`If-None-Match` 命中返回 `304`。
- `HEAD` 支持，客户端可先探大小。
- 失败：图片未缓存且上游取不到 → `404 not_found`（不会 502 重试；客户端无需重试超过一次）。
- **不 302 跳转到上游**，避免暴露上游、避免客户端直连被限流。
- 图片内容校验：JPEG（`FF D8 FF`）或 PNG 签名、≤ 5 MiB，与 App 的 `isValidCoverBytes` 一致；不合格直接拒绝入库并返回 `502 invalid_image`。

图片 id 规则：`img_` + `sha256(upstreamUrl + source)[:16]`。这样同一张图不同批次命中同一 id，天然去重；`sourceId` 与 `imageId` 的映射另存索引（§8.3）。

### 4.8 `POST /api/v1/scrape/resolve` — 按候选补全封面/歌词

App 选中候选后需要「封面字节 + 歌词」，一次请求拿全，避免客户端拼接多个请求：

```json
{
  "items": [
    {"source": "netease", "sourceId": "123456", "want": ["cover", "lyrics"]}
  ],
  "cover": {"size": 512, "inline": false},
  "lyrics": {"inline": false}
}
```

响应：

```json
{
  "items": [
    {
      "source": "netease", "sourceId": "123456",
      "cover": {"imageId": "...", "url": "...", "size": 512, "mime": "image/jpeg", "cached": true},
      "lyrics": {"format": "lrc", "text": "...", "cached": false},
      "error": null
    }
  ]
}
```

`inline: true` 时 `cover.bytesBase64`、`lyrics.text` 直接内联（客户端少一次往返；适合单曲弹窗的 Apply）。

### 4.9 歌词接口

单条：`GET /api/v1/lyrics?source=netease&sourceId=123456&inline=true` → §3.3 结构。

批量：`POST /api/v1/lyrics/batch`，body `{"items":[{"source","sourceId"}], "inline":true}` → `{"items":[Lyrics|null]}`。

语义：

- 服务端缓存 30 天（歌词几乎不变），命中不耗上游预算。
- NetEase：`GET https://music.163.com/api/song/lyric?id=<id>&lv=-1&kv=-1&tv=-1`，取 `lrc.lyric`（翻译取 `tlyric.lyric`）。
- QQ：`GET https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=<id>&format=json&nobase64=1&g_tk=5381`，取 `lyric`；文本不含 `[` 时尝试 base64 解码（与 App 一致）。
- 空歌词返回 `lyrics: null` 且 `hasLyrics=false`，不算错误。

### 4.10 `GET /api/v1/stats` — 运行统计

```json
{
  "since": 1766000000000,
  "requests": {"search": 1203, "batchItems": 880, "images": 4021, "lyrics": 3302},
  "upstream": {"netease": {"requests": 900, "403": 2, "429": 0, "avgLatencyMs": 280}, "qq": {"requests": 120, "403": 0}},
  "cache": {"search": {"hits": 700, "misses": 300}, "images": {"hits": 3900, "misses": 121}},
  "jobs": {"running": 1, "queued": 0, "doneLast24h": 12}
}
```

---

## 5. 现有客户端实现逻辑（服务端需对齐的行为）

本节是「现在的详细实现逻辑」，来自代码核对，行号指当前仓库。

### 5.1 文件与职责

| 文件 | 职责 |
| --- | --- |
| `lib/base/services/metadata_scraper.dart`（957 行） | 查询构造、打分、两个 Provider、门面 `MetadataScraper` |
| `lib/base/services/metadata_write.dart`（295 行） | 写盘（FFI）、快照/撤销、封面校验 |
| `lib/base/widgets/metadata_scrape_dialog.dart`（663 行） | 单曲刮削弹窗 |
| `lib/base/widgets/metadata_batch_deck_page.dart`（585 行） | 选中歌曲后的批量卡片页 |
| `lib/base/widgets/metadata_completion_page.dart`（700 行） | 全库「元数据补全」批量页 |
| `lib/base/widgets/scrape_candidate_card.dart` / `scrape_candidate_deck.dart` | 候选卡片与旋转卡组 |
| `lib/base/data/scrape_deck.dart` / `scrape_selection.dart` | 环绕索引、最优候选选择 |

### 5.2 Provider 接口

```dart
abstract class MetadataProvider {
  String get id;            // 'netease' | 'qq'
  String get displayName;
  Future<List<ScrapedCandidate>> search(MetadataQuery query);
  Future<Uint8List?> fetchCoverBytes(ScrapedCandidate candidate);
  Future<String?> fetchLyrics(ScrapedCandidate candidate);
}
```

`RateLimitException` 用于把 403 变成「限流」而非普通错误。

### 5.3 打分（`scoreCandidate`，`metadata_scraper.dart:338-355`）

权重：标题 10、艺术家 8、专辑 6、曲目 5、年份 4。

文本项 `_textScore(k, c, w)`：

| 情况 | 得分 |
| --- | --- |
| `normalize(k) == normalize(c)` | `+w` |
| `k.contains(c) || c.contains(k)` | `+0.5w` |
| 候选为空 | `-0.8w` |
| 其他 | `-0.8w` |

曲目：双方都非空时比较——相等 `+5`，否则 `-4`（`-5 × 0.8`）；任一方为空不加减。
年份：双方都非空时比较——相等 `+4`，否则 `-3`（`-4 × 0.75`）；任一方为空不加减。
`excludeIds` 命中：`-1000`。

排序：`score` 降序，同分保留上游返回顺序（稳定排序）；每个 provider 截断到 **5** 条可见候选。

**服务端必须同分同序**，否则 App 的「第一张卡 = 最高分」会漂移。

### 5.4 门面行为（`metadata_scraper.dart:885-955`）

```dart
providers = [NetEaseProvider(), QqMusicProvider()];
Future<MetadataScrapeResult> search(MetadataQuery query, {bool allSources = false}) async {
  for (final provider in providers) {
    if (!allSources && groups.values.any((l) => l.isNotEmpty)) break; // 首个命中即停
    final found = await provider.search(query);
    // score + 排序 + excludeIds 过滤 + take(5)
    if (visible.isNotEmpty) groups[provider.id] = visible;
  }
  // errors 收集，不抛出
}
```

调用点：批量卡片页/补全页/单曲弹窗都走默认（`first`）；仅 `lyric_search_dialog.dart:78` 用 `allSources: true`。服务端 `mode=first` 对应默认，`mode=all` 对应后者。

### 5.5 上游请求清单（精确到参数）

#### NetEase（provider id `netease`）

搜索（顺序 fallback）：

1. `GET https://music.163.com/api/cloudsearch/pc`
   - query: `s=<keyword>`, `type=1`, `limit=20`, `offset=0`
2. 若网络错误或响应 `code != 200`：`GET https://music.163.com/api/search/get`，同参数。

解析 `result.songs[]`：

- `id`、`name`
- `ar[].name` 用 `/` 连接（缺失回退 `artist` / `albumArtist`）
- `al.name`、`al.picUrl`（`http://` → `https://`）
- `al.publishTime`（毫秒时间戳 → 年份）
- `no`（曲目号）

详情补全（**仅 NetEase 有**）：对每个候选 `GET https://music.163.com/api/song/detail/?id=<id>&ids=[<id>]`，最多 20 个，`Pool(6)` 并发，补 `albumArtist`、年份、专辑名。失败则保留未补全候选。

封面：`GET <candidate.coverUrl>`（即 `al.picUrl`）取字节。
歌词：`GET https://music.163.com/api/song/lyric?id=<id>&lv=-1&kv=-1&tv=-1`，取 `lrc.lyric`。

HTTP 403 → `RateLimitException('NetEase is limiting requests')`。

#### QQ（provider id `qq`）

1. `POST https://u.y.qq.com/cgi-bin/musicu.fcg`
   body：
   ```json
   {"req_1":{"method":"DoSearchForQQMusicDesktop","module":"music.search.SearchCgiService",
             "param":{"grp":1,"num_per_page":20,"page_num":1,"query":"<keyword>","search_type":0}}}
   ```
   解析 `req_1.data.body.song.list[]`：`mid`、`name`、`singer[].name` 用 `/` 连接、`album.name`、`album.mid`、`index_album`（>0 才当曲目号）、`time_public`（秒 → 年份）、`albummid`。
2. 若为空：`GET https://shc.y.qq.com/soso/fcgi-bin/search_for_qq_cp?w=<keyword>&p=1&n=20&format=json`，解析 `data.song.list[]`：`songmid`、`songname`、`singer[]`、`albummid`、`pubtime`（无曲目号）。

封面：`https://y.gtimg.cn/music/photo_new/T002R300x300M000<albumMid>.jpg`。
歌词：`GET https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=<mid>&format=json&nobase64=1&g_tk=5381`，取 `lyric`；无 `[` 时 base64 解码。

HTTP 403 → `RateLimitException('QQ Music is limiting requests')`。

#### HTTP 客户端细节

- Dio：`connectTimeout` 10s、`receiveTimeout` 10s、`ResponseType.plain`。
- UA：`Mozilla/5.0 (Linux; Android 14) ... Chrome/120.0.0.0 Mobile Safari/537.36`。
- Referer：NetEase `https://music.163.com/`，QQ `https://y.qq.com/`。
- JSONP：截取首个 `(` 到末个 `)` 后 `jsonDecode`。
- 无重试、无 cookie jar、无代理。

### 5.6 单曲弹窗流程（`metadata_scrape_dialog.dart`）

1. `initState`：用 `buildMetadataQuery(song)` 填 5 个输入框（标题/艺术家/专辑/曲目/年份），`addPostFrameCallback` 自动 `_search()`。
2. `_search()`：`Loader.busy` 时提示并返回；否则 `MetadataScraper.instance.search(_query)`（默认 first），失败 `showCenterMessage('$e')`；成功后 `_deckRevision++` 并选第一张卡。
3. 用户可改 5 个字段（改完点「搜索」或回车重搜）、切换 fillEmpty/overwrite、`writeCoverToo`（默认开）/`writeLyricsToo`（默认关）。
4. 「换一批」（`_nextBatch`）：把该源当前候选的 `sourceId` 全加入排除集，**绕过门面直接调 provider**，自己重新打分排序、再 `take(5)`；组内空了显示「没有更多结果」。
5. Apply（长按卡片或按钮）：`captureSongMetadata` 快照 → `mergeScrapedTags` → 若 commit 封面则 `fetchCoverBytes`（**再下载一次**，不复用预览字节）→ `isValidCoverBytes` → 若 commit 歌词则 `fetchLyrics` → `writeSongTags` → 成功记单步 `scrapeUndo`。
6. 预览卡片封面：卡片自己 `fetchCoverBytes` 一次（按 `candidate.key` 去重），失败再 `Image.network` 兜底（**又一次直连上游**）。

### 5.7 批量流程

- **卡片式批量页**：打开即自动开始，逐首串行 `search`（first），无并发、无延时、无重试；「应用全部最佳」= 每首 `candidates.first`；长按卡片直接应用；可停止（仅在两首之间生效）。
- **元数据补全页**：`_batchSearch` 串行 search → 复核对话框（只写文本标签，不写封面/歌词；预选阈值 `score >= 18`）→ 逐首 `writeSongTags` → 单步撤销。
- 两页都是内存态，关闭即丢；无任何结果缓存。

### 5.8 写盘（`metadata_write.dart`）

`writeSongTags({song, title, artist, album, albumArtist, genre, lyrics, year, track, disc, pictureBytes, lyricsChanged, deletePicture, exactNumbers})` → FFI `writeMetadata`（`audio_tags_lofty`；WebDAV 传 headers，Rust 侧做 ranged GET + 整文件 PUT）。

成功后副作用：更新 `song.modified`、删缓存音频、重解析歌词、`library.updateMetadata`、封面变更时 `invalidateCoverFile` 否则 `picture.reset()`、清 image cache、`computeColor`、当前曲颜色/主题、`artistAlbumManager.updateArtistAlbum()`、notifier++、`layersManager.updateBackground()`。

撤销：`captureSongMetadata` 快照（含旧封面字节、`hadCover`），`ScrapeUndo` 为**单步全局**（`record` 覆盖），进程内、重启即失。封面校验：JPEG/PNG 且 ≤ 5 MiB。

### 5.9 现状缺口（正是服务端要解决的）

| 缺口 | 后果 |
| --- | --- |
| 无结果缓存（内存/磁盘都没有） | 同一首歌重开弹窗/重进批量页 = 全量重打上游 |
| 无按源限速/延时/退避 | 连续切歌/批量页 = 秒级几十个请求 |
| 无 429 处理，403 只转错误文本 | 候选非空时 403 完全不可见，用户以为「没有更多」 |
| 门面 first-hit 串行 | QQ 几乎不被使用；NetEase 单点承压 |
| NetEase 每条 search 附带 ≤20 个 detail 请求（Pool 6） | 单次搜索放大 20 倍请求量，是被 ban 的主要来源 |
| 封面预览与应用各下一次 + `Image.network` 兜底直连 | 单曲最多 3 次图片请求，且客户端直连图片域名 |
| 无代理/无出口轮换 | 一旦出口 IP 被限，整个功能瘫痪 |

---

## 6. 防 ban 策略（服务端核心）

原则：**像人、像浏览器、少请求、可等待**。上游没有公开配额，按经验保守取值，全部可配置（`config.yaml` 的 `rate` 段）。

### 6.1 每源令牌桶（默认）

| 源 | 搜索请求 | detail/歌词 | 封面下载 | 并发上限 |
| --- | --- | --- | --- | --- |
| netease | 12 / 分钟，突发 3 | 40 / 分钟 | 30 / 分钟 | search 1，detail 4 |
| qq | 12 / 分钟，突发 3 | 20 / 分钟 | 15 / 分钟 | 1 |

- 全局最小请求间隔：同源相邻两个上游请求 ≥ 250ms，并叠加 `0–200ms` 随机抖动（避免固定节拍特征）。
- 每源独立队列（FIFO + 优先级：`interactive` 单首查询 > `job` 批量项）；队列长度上限 200，超出返回 429 服务自身限流。
- `interactive` 单首查询独占一个「预留槽」，保证用户点开弹窗不会被批量任务饿死。

### 6.2 退避与熔断

- 连续失败计数（网络错误、5xx、`code != 200`）≥ 3 → `state=degraded`，间隔 ×2。
- 连续 403/429 ≥ 2 → `cooldown`：
  - 冷却时长 `60s × 2^(n-2)`，上限 1h；
  - 冷却期内该源的新请求直接返回 `upstream_cooldown`（不排队、不打上游）；
  - 冷却结束先发 1 个 `half-open` 探测（用最便宜的搜索请求），成功恢复 `ok`，失败加倍冷却。
- 单次请求最多重试 1 次（仅网络错误/5xx，且换 fallback 端点）；403/429 **绝不立即重试**。
- 若响应带 `Retry-After`，以其为准（上限 1h）。

### 6.3 缓存（最重要的抗封手段）

| 类型 | 键 | TTL | 说明 |
| --- | --- | --- | --- |
| 搜索结果 | `search:{source}:{sha256(normalizedKeyword)}` | 24h | 正/负都缓存；负缓存 10min |
| detail 补全 | `detail:{source}:{sourceId}` | 7d | 榜单/专辑信息变动慢 |
| 歌词 | `lyrics:{source}:{sourceId}` | 30d | 空结果也缓存 24h |
| 封面字节 | `image:{imageId}` | 永久（LRU 上限） | 内容哈希去重；默认磁盘上限 2GiB |
| 候选列表（按 query） | `candidates:{keyHash}:{sources}` | 6h | 与 exclude 无关；exclude 在命中后本地过滤 |

- 命中缓存不消耗令牌桶；`cachePolicy=refresh` 强制跳过（仍受预算限制）。
- 批量任务对相同 `key` 去重：同一任务内重复键只查一次，结果复用。
- 单飞（single-flight）：同键并发请求只发一个上游，其余等待同一 future。

### 6.4 出口与代理

- 支持 `egress` 配置：
  - `direct`（默认）；
  - `proxyPool`：HTTP/SOCKS5 列表，按源绑定的**粘性会话**（同一源固定一个出口 IP 10–30 分钟），避免同一 cookie 特征跳 IP；
  - `proxyMode: sticky | rotate-on-cooldown`（默认后者：只在冷却/换源时切换）。
- 每个出口单独维护令牌桶与熔断状态；某出口被限只影响该出口。
- 不再使用 App 的移动 UA 伪装成「手机」是可选的：服务端更建议用**普通桌面 Chrome UA** + 正确 `Accept-Language: zh-CN`；两条链路不要混用。

### 6.5 批量任务节奏

- 任务级 `concurrency` 默认 2（同时处理 2 首），但**同源在飞请求 ≤ 1**（`concurrencyPerSource`）。
- 每首之间 `delayMs` 默认 350 + 抖动；任务启动前 0–3s 随机延迟（避免用户一开批量页就 40 连发）。
- `stopOnRateLimit`（默认 true）：一旦某源进入冷却，暂停任务（`status` 仍 `running`，`rateLimitedSources` 标出），冷却结束自动续跑；客户端显示「上游限流，暂停中」。
- 大批量（>100 首）自动分块：每 20 首插入 3–8s 长停顿。

### 6.6 观测告警

- 连续 403/429、冷却时长、预算耗尽、队列积压、缓存命中率低于 60% 时写 warn 日志并可挂 webhook。
- `/api/v1/health` 暴露每源 `consecutiveFailures`、`cooldownUntil`、`usedLastMinute`，App 可在「源全部冷却」时直接隐藏刮削入口并提示「稍后再试」。

---

## 7. 指定刮削源与并行刮削

### 7.1 请求级指定

- `options.sources`：本次只查哪些源（默认全部启用的源）。
- `options.sourcePriority`：顺序模式下的尝试顺序（默认 `["netease","qq"]`）。
- `options.mode`：
  - `first`：顺序、首个有结果即停（与现 App 默认一致，最省预算）；
  - `all`：全部源都查，结果按源分组返回（现 App 的歌词搜索用法）。
- `options.parallelSources`：仅在需要「快」时打开；打开后各源并发，但受 §6.1 每源并发上限约束。

### 7.2 服务端配置级

`config.yaml` 可禁用某源（`sources.qq.enabled=false`）、改优先级、改每源预算；请求里的 `sources` 只能缩小不能扩大（禁止客户端绕过禁用）。

### 7.3 并行模型（三层）

| 层 | 参数 | 默认 | 上限 | 说明 |
| --- | --- | --- | --- | --- |
| 源间 | `parallelSources` | false | — | 不同源同时发，互不影响预算 |
| 任务内歌曲 | `concurrency` | 2 | 4 | 批量任务同时处理几首 |
| 源内请求 | `concurrencyPerSource` | 1 | 4（detail 专用 4） | 同源在飞请求数 |

注意：`concurrency × concurrencyPerSource` 是总在飞请求上界，服务端会再压一次（每源令牌桶）。客户端不要原子的把 `concurrency` 调到 4 以上；那只会换来 429。

### 7.4 手动「换一批」

客户端把当前候选的 `sourceId` 放进 `excludeIds` 再发同 `key` 的搜索：

- 服务端**先查缓存**（`candidates:{keyHash}` 不含 exclude），命中则本地过滤；
- 过滤后不足 `limitPerSource` 且缓存未覆盖「上游下一批」时，才允许发一次上游请求（仍受预算）；
- 同一 `key` 的连续「换一批」超过 3 次/分钟 → 返回 429 `client_throttled`（防用户狂点）。

---

## 8. 服务端实现建议

### 8.1 技术栈与模块

- 语言不限；建议 TypeScript（Fastify/Express）或 Go（标准库 + chi），单二进制、单容器。
- 模块：

```
src/
  server/         路由、鉴权、错误中间件、限流中间件
  scheduler/      令牌桶、队列、优先级、抖动、熔断
  providers/      netease.ts / qq.ts（上游协议、解析、fallback）
  normalize/      key 补全、文本归一化、keyword 拼接
  scoring/        与 App 同权的打分与稳定排序
  cache/          search/detail/lyrics/image 四类缓存（SQLite + 磁盘）
  images/         imageId 派生、下载、校验、尺寸变体、ETag
  jobs/           批量任务、去重、进度、取消、SSE
  config/         YAML 加载与校验
  metrics/        Prometheus / stats
```

### 8.2 存储

- SQLite（WAL）存索引与元数据：`searches(key_hash, source, payload, created_at, expires_at)`、`details`、`lyrics`、`images(image_id, source, upstream_url, bytes_path, mime, size, created_at)`、`jobs`、`job_items`。
- 图片字节按 `data/images/<h[0:2]>/<imageId>_<size>.jpg` 存放（`orig` / `300` / `512`）。
- 进程重启后可恢复任务：`jobs` 表存 `payload`，启动时把 `running` 标记为 `queued` 并重跑未完成项（已完成的项直接读结果）。

### 8.3 图片 id 映射

`imageId = 'img_' + sha256(upstreamUrl.encode + '|' + source).hex[:16]`。同一 `(source, sourceId)` 可能对应多张图（换封面），以 `images` 表记录「source+sourceId → 最新 imageId」用于 `resolve` 的快速路径。

### 8.4 配置样例

```yaml
listen: 0.0.0.0:8080
publicBaseUrl: https://scrape.example.com
auth:
  tokens: ["change-me"]
database: /data/lain-scrape/scrape.db
images:
  dir: /data/lain-scrape/images
  maxBytes: 5MiB
  variants: [300, 512]
  cacheLimitBytes: 2GiB
sources:
  netease: {enabled: true, priority: 0}
  qq: {enabled: true, priority: 1}
rate:
  minGapMs: 250
  jitterMs: 200
  netease: {searchPerMinute: 12, burst: 3, detailPerMinute: 40, detailConcurrency: 4}
  qq: {searchPerMinute: 12, burst: 3, lyricPerMinute: 20, concurrency: 1}
cache:
  searchTtlMs: 86400000
  negativeTtlMs: 600000
  detailTtlMs: 604800000
  lyricsTtlMs: 2592000000
jobs:
  defaultConcurrency: 2
  maxConcurrency: 4
  queueLimit: 200
egress:
  mode: direct        # direct | proxyPool
  proxies: []
```

### 8.5 部署

- Docker 单容器 + 卷 `/data`；`HEALTHCHECK` 调 `/api/v1/health`。
- 必须放在**稳定出口**上（家宽可能被上游拉黑；VPS 也可能）。如已有一个被限的出口，先用低预算试探（§6.1 的 1/3），确认无 403 再提高。
- 只对内网/WireGuard 开放；公网暴露必须 TLS + token + 客户端 IP 白名单。

### 8.6 日志与隐私

- 请求日志：`requestId, endpoint, keyHash, sources, cacheHit, elapsedMs, upstreamRequests, status`。
- **不打印明文 keyword、标题、艺术家**（音乐库是隐私）；需要排障时用 `keyHash` + 临时 debug 开关。
- 上游原始响应体只在 debug 模式下存最近 N 条（环形缓冲，进程内存）。

---

## 9. App 侧对接流程（实现服务后）

1. 新增 `lib/base/services/scrape_api.dart`：`ScrapeApiClient(baseUrl, token)`，方法 `search(key, options)`、`createJob(items, options)`、`getJob(id)`、`getResults(id, offset, limit)`、`resolve(items)`、`imageUrl(imageId, size)`。
2. `MetadataProvider` 的两个实现替换为：
   - `ApiSearchProvider`：`search` 调 `/scrape/search`，把 `ScrapeCandidate` 映射回 App 的 `ScrapedCandidate`（`coverUrl` 填 `imageUrl(imageId)`，`coverBytes` 留空）；
   - 封面/歌词：`fetchCoverBytes` 用 `imageUrl` 的 Dio GET（可进图片缓存），`fetchLyrics` 调 `/lyrics`。
3. 保留 App 侧打分与 `ScrapeWriteMode`、`writeSongTags`、`scrapeUndo` —— 写文件必须在本地。
4. 批量页改为：提交任务 → 轮询 `getJob`（`nextPollAfterMs`）→ 进度条 → `getResults` 分页拿卡片；「应用全部最佳」逻辑不变。
5. 单曲弹窗：打开 → `search`（interactive 队列）→ 换一批用 `excludeIds`；Apply 先 `resolve(inline:true)` 再写盘。
6. 降级与模式切换：保留内置直连实现（`NetEaseProvider`/`QqMusicProvider`）作为兜底，用户可在设置里选择「内置 / 外置服务」并填地址与 token；外置不可达（连接超时/5xx）时提示「刮削服务不可用」，由用户决定是否临时切回内置。两种模式共用同一套 `MetadataProvider` 接口，单位置切换不影响其余逻辑。
7. 配置入口：设置 → 音乐源和服务 → 刮削服务地址/Token（本地源可见），连通性测试调 `/health`。

---

## 10. 错误码

| code | HTTP | 含义 | 客户端动作 |
| --- | --- | --- | --- |
| `invalid_key` | 400 | key 所有字段为空 | 提示补标签 |
| `invalid_size` | 400 | 图片 size 非法 | 用默认 300 |
| `invalid_image` | 502 | 上游图片非 JPEG/PNG 或 >5MiB | 跳过封面 |
| `too_large` | 413 | 请求体过大 | 分批 |
| `unauthorized` | 401 | token 缺失/错误 | 提示配置 |
| `not_found` | 404 | imageId/jobId 不存在 | 重新搜索 |
| `empty_results` | 200* | 无候选（不是错误，批量项状态 `empty`） | 显示「没有结果」 |
| `upstream_rate_limited` | 429 | 上游 403/429 | 显示「稍后再试」+ `retryAfterMs` |
| `upstream_cooldown` | 429 | 该源冷却中 | 同源禁用，换源或等待 |
| `upstream_error` | 502 | 上游 5xx/解析失败 | 有限重试 1 次 |
| `client_throttled` | 429 | 客户端请求过密（换一批/批量） | 按 `Retry-After` |
| `internal` | 500 | 服务自身错误 | 记录 requestId 上报 |

`empty_results` 在单首接口里表现为 `groups` 为空且 HTTP 200；在批量项上作为 `status: "empty"`。

---

## 11. 测试与验收

### 11.1 服务端单测

- key 补全：`Artist - Title` 文件名、缺艺术家用祖父目录、缺专辑用父目录、曲目前缀、全空 key。
- keyword：空段丢弃、顺序、管道分隔。
- 打分与 App 逐条对齐（用 §5.3 的表格做表驱动测试，含同分稳定排序）。
- 上游解析：NetEase `cloudsearch`/`search`/`detail`/`lyric`、QQ `musicu`/legacy/`lyric` 的 JSON fixture（含 JSONP 包裹、`code != 200`、空列表、base64 歌词）。
- 限速：令牌桶边界、抖动范围、队列优先级（interactive 优先）。
- 熔断：连续 403 → 冷却 → half-open 探测 → 恢复；`Retry-After` 覆盖。
- 缓存：TTL、负缓存、single-flight（并发 10 个同键只发 1 次上游）。
- 图片：id 派生稳定、JPEG/PNG 校验、>5MiB 拒绝、ETag/304、尺寸变体。
- 任务：并发上限、取消、`stopOnRateLimit` 暂停续跑、幂等键去重。

### 11.2 验收清单

- [ ] App 用测试 token 打通 `/health`、单首搜索、换一批、批量任务、图片、歌词。
- [ ] 单首搜索在缓存命中时 < 100ms，冷启动 < 3s。
- [ ] 连续 200 首的批量任务（模拟）不触发上游 403；若触发，任务应自动暂停并在冷却后续跑。
- [ ] 图片地址可在浏览器打开，二次访问 304。
- [ ] 服务重启后未完成任务自动续跑；已完成项不重打上游。
- [ ] 出口 IP 变化只影响对应出口的预算与冷却，不污染全局状态。

### 11.3 后续增强（v2，不进 v1 范围）

- 简繁/罗马字/`feat.` 等归一化增强（与 App 的罗马音能力对齐）。
- 候选相似度学习排序（记录用户最终选中项，做轻量反馈排序）。
- 多出口池自动健康评分与迁移。
- 「专辑整张刮削」批量接口（给一个专辑目录，返回整轨候选）。
- 与 `lain-cover-api` 共享图片存储（同一张封面在车机服务里复用，省磁盘）。

---

## 附录 A：现有上游请求对照表

| 用途 | NetEase | QQ |
| --- | --- | --- |
| 搜索（主） | `GET /api/cloudsearch/pc?s=&type=1&limit=20&offset=0` | `POST u.y.qq.com/cgi-bin/musicu.fcg` (`DoSearchForQQMusicDesktop`) |
| 搜索（备） | `GET /api/search/get` | `GET shc.y.qq.com/soso/fcgi-bin/search_for_qq_cp?w=&p=1&n=20&format=json` |
| 详情补全 | `GET /api/song/detail/?id=&ids=[]` | 无 |
| 歌词 | `GET /api/song/lyric?id=&lv=-1&kv=-1&tv=-1` | `GET c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=&format=json&nobase64=1&g_tk=5381` |
| 封面 | 候选 `al.picUrl` 直取 | `y.gtimg.cn/music/photo_new/T002R300x300M000<albumMid>.jpg` |

## 附录 B：与 lain-cover-api 的边界

| | lain-scrape-api（本文） | lain-cover-api |
| --- | --- | --- |
| 目的 | 元数据/封面/歌词刮削（写标签用） | 车机封面广播（按艺术家+专辑查） |
| 键 | 单曲（标题/艺术家/专辑/曲目…） | 艺术家+专辑（归一化） |
| 存储 | 搜索结果缓存 + 图片缓存 | 封面按 key 永久存 + 200/512 |
| 写入 | 不写入任何东西（App 写文件） | 可覆盖/上传 |
| 关系 | 可把刮削到的封面回填到 cover-api（v2） | 不依赖刮削服务 |
