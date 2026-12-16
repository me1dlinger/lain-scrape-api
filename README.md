# lain-scrape-api

[![Docker Hub](https://img.shields.io/docker/v/meidlinger1024/lain-scrape-api?logo=docker&label=docker%20hub&color=2496ED)](https://hub.docker.com/repository/docker/meidlinger1024/lain-scrape-api/general)
[![License](https://img.shields.io/badge/license-GPL--3.0-green)](LICENSE)

[English](README.en.md)

面向音乐库整理的元数据抓取服务：按标题、艺人、专辑或文件名检索网易云音乐与 QQ 音乐的候选，并取回封面和歌词。

## 功能

- 网易云音乐与 QQ 音乐双源检索，候选按来源分组并给出匹配分。
- 从文件名与目录推断标题、艺人、专辑与音轨号。
- 封面缓存，支持原图、`300` 与 `512` 三种尺寸；歌词按 LRC 原文取回。
- 异步批处理任务：创建、轮询、取消，任务与结果写入 SQLite，重启后未完成条目重新排队。
- 请求日志记录路径、状态、耗时与脱敏后的查询参数。
- 页面在服务端校验登录会话，页面脚本不保存 API 密钥。

## 快速开始

### Docker

```sh
docker run -d --name lain-scrape-api \
  -p 8385:8385 \
  -e API_KEY=change-me \
  -v "$PWD/lain-scrape-data:/app/data" \
  --restart unless-stopped \
  meidlinger1024/lain-scrape-api:latest
```

打开 <http://localhost:8385>，用 `API_KEY` 登录。

### Docker Compose

```yaml
services:
  lain-scrape-api:
    image: meidlinger1024/lain-scrape-api:latest
    container_name: lain-scrape-api
    ports:
      - "8385:8385"
    environment:
      PORT: "8385"
      DATA_DIR: /app/data
      API_KEY: change-me
      RATE_LIMIT_PER_MINUTE: "600"
    volumes:
      - ./lain-scrape-data:/app/data
    restart: unless-stopped
```

### 源码

```sh
dart pub get
dart run bin/lain_scrape_api.dart
```

系统需提供 `libsqlite3.so.0`。

## 页面

| 路径 | 说明 |
| --- | --- |
| `/` | 搜索候选、查看封面与歌词 |
| `/jobs` | 批处理任务与音源状态 |
| `/logs` | 请求日志 |
| `/docs` | 接口手册（[docs/API.md](docs/API.md)） |
| `/docs?raw=1` | 原始 Markdown |
| `/health` | 存活检查 |

除 `/health` 与静态资源外，所有页面都先校验登录 Cookie；未登录时服务端直接返回登录页，不会返回页面外壳。

## API

完整的集成手册见 [docs/API.md](docs/API.md)：鉴权、参数、请求示例、成功响应与错误码。下表只是速览。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/health` | 存活检查，公开 |
| GET | `/api/v1/health` | 版本、运行时间、各源状态、缓存与任务计数 |
| GET | `/api/v1/sources` | 各源运行状态与预算 |
| POST | `/api/v1/scrape/search` | 按 `ScrapeKey` 检索候选 |
| POST | `/api/v1/scrape/resolve` | 按 `source` + `sourceId` 解析封面与歌词 |
| POST | `/api/v1/scrape/batch` | 创建异步批处理任务 |
| GET | `/api/v1/jobs` | 任务列表，支持 `status`、`limit`、`offset` |
| GET | `/api/v1/jobs/{id}` | 任务进度 |
| GET | `/api/v1/jobs/{id}/results` | 任务结果 |
| POST | `/api/v1/jobs/{id}/cancel` | 取消任务 |
| GET, HEAD | `/api/v1/images/{imageId}` | 读取缓存图片，`size=orig\|300\|512` |
| GET | `/api/v1/lyrics` | 读取单个条目的歌词 |
| POST | `/api/v1/lyrics/batch` | 批量读取歌词 |
| GET | `/api/v1/stats` | 请求、上游、缓存与任务计数 |
| GET | `/api/logs` | 请求日志查询 |

批量任务：`POST /api/v1/scrape/batch` 返回 `202` 与 `jobId`，轮询 `GET /api/v1/jobs/{id}` 查看进度，再用 `GET /api/v1/jobs/{id}/results` 读取结果。任务状态为 `queued`、`running`、`done`、`failed` 或 `cancelled`。

响应使用 `{code, msg, body}` 外层，成功时同时把协议字段放在顶层。错误响应额外带 `error`：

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
  },
  "requestId": "req_..."
}
```

```sh
curl -s -H 'X-API-Key: admin@scrape' \
  -H 'content-type: application/json' \
  -d '{"key":{"title":"晴天","artist":"周杰伦"}}' \
  http://localhost:8385/api/v1/scrape/search
```

## 鉴权

密钥读取顺序：环境变量 `API_KEY` > `config.conf` 的 `[api] api_key` > 默认值 `admin@scrape`。

- API 调用：`X-API-Key`、`Authorization: Bearer`、查询参数 `?api_key=` 或登录 Cookie。
- 浏览器页面：`POST /api/auth/login` 校验密钥，签发 `lain_scrape_session`，有效期 12 小时；勾选保持登录时另发 `lain_scrape_remember`，有效期 30 天，并自动续期会话。
- 退出登录：`POST /api/auth/logout`，清除两个 Cookie 并立即撤销当前会话。
- 公开路径：`/health`、`/assets/*`、`/favicon.svg`、`/api/auth/*`；其余 `/api/v1/*` 与 `/api/logs` 需要密钥。

## 配置

环境变量 > `config.conf` > 内置默认值。`CONFIG_FILE` 指定配置文件路径，默认 `./config.conf`；兼容 `CONFIG_PATH`。配置文件为 INI，示例见 [config.conf.example](config.conf.example)。

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `PORT` | `8385` | 监听端口 |
| `DATA_DIR` | `./data` | SQLite、日志与图片缓存目录 |
| `API_KEY` | `admin@scrape` | 接口与页面共用的密钥 |
| `CONFIG_FILE` | `config.conf` | 配置文件路径 |
| `RATE_LIMIT_PER_MINUTE` | `600` | 单 IP 每分钟请求上限 |
| `LOG_RETENTION_DAYS` | `30` | 请求日志保留天数 |
| `BASE_URL` | 空 | 生成图片链接的公开地址；空则按请求推导 |

每个音源可单独配置：

| 环境变量 | 网易云默认 | QQ 默认 | 说明 |
| --- | --- | --- | --- |
| `NETEASE_ENABLED` / `QQ_ENABLED` | `true` | `true` | 是否启用该源 |
| `NETEASE_TIMEOUT_MS` / `QQ_TIMEOUT_MS` | `8000` | `8000` | 单次上游超时 |
| `NETEASE_PROXY` / `QQ_PROXY` | 空 | 空 | 该源的 HTTP 代理 |
| `NETEASE_SEARCH_PER_MINUTE` / `QQ_SEARCH_PER_MINUTE` | `12` | `12` | 搜索令牌桶速率 |
| `NETEASE_SEARCH_BURST` / `QQ_SEARCH_BURST` | `3` | `3` | 搜索令牌桶容量 |
| `NETEASE_DETAIL_PER_MINUTE` / `QQ_DETAIL_PER_MINUTE` | `40` | `20` | 详情令牌桶速率 |
| `NETEASE_LYRIC_PER_MINUTE` / `QQ_LYRIC_PER_MINUTE` | `40` | `20` | 歌词令牌桶速率 |
| `NETEASE_COVER_PER_MINUTE` / `QQ_COVER_PER_MINUTE` | `30` | `15` | 封面令牌桶速率 |
| `NETEASE_CONCURRENCY` / `QQ_CONCURRENCY` | `1` | `1` | 搜索并发 |
| `NETEASE_DETAIL_CONCURRENCY` / `QQ_DETAIL_CONCURRENCY` | `4` | `1` | 详情并发 |

任务、缓存与图片：

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `JOBS_START_DELAY_MAX_MS` | `3000` | 任务启动前的最大随机延迟 |
| `JOBS_DELAY_MS` | `350` | 条目之间的基础间隔 |
| `JOBS_JITTER_MS` | `200` | 条目间隔的随机抖动 |
| `JOBS_CHUNK_PAUSE_MIN_MS` | `3000` | 分块之间的最小暂停 |
| `JOBS_CHUNK_PAUSE_MAX_MS` | `8000` | 分块之间的最大暂停 |
| `JOBS_QUEUE_LIMIT` | `200` | 排队任务上限 |
| `CACHE_SEARCH_TTL_MS` | `86400000` | 搜索结果缓存有效期 |
| `CACHE_NEGATIVE_TTL_MS` | `600000` | 空搜索结果缓存有效期 |
| `CACHE_DETAIL_TTL_MS` | `604800000` | 详情缓存有效期 |
| `CACHE_LYRICS_TTL_MS` | `2592000000` | 歌词缓存有效期 |
| `CACHE_EMPTY_LYRICS_TTL_MS` | `86400000` | 无歌词结果缓存有效期 |
| `CACHE_CANDIDATES_TTL_MS` | `21600000` | 候选列表缓存有效期 |
| `IMAGE_CACHE_LIMIT_BYTES` | `2147483648` | 图片磁盘缓存上限 |
| `IMAGE_MAX_BYTES` | `5242880` | 单张图片大小上限 |

## 构建与发布

推送 `v*` 标签触发 workflow：先运行 `dart analyze --fatal-infos` 与 `dart test`，再分别在 `linux/amd64`、`linux/arm64` 运行器上执行 `dart compile exe`，最后构建并推送多架构镜像到 `meidlinger1024/lain-scrape-api`，标签为完整版本号与 `latest`。仓库需要 Secrets `DOCKERHUB_USERNAME` 与 `DOCKERHUB_TOKEN`。

镜像基于 `debian:bookworm-slim`，包含预编译二进制、`README.md`、`docs/` 与 `config.conf.example`，运行时需要 `libsqlite3.so.0`；持久化卷为 `/app/data`。也可在 Actions 页面手动触发。

```sh
git tag v1.0.2
git push origin v1.0.2
```

## 开发

```sh
dart pub get
dart analyze --fatal-infos
dart test
dart compile exe bin/lain_scrape_api.dart -o build/lain_scrape_api-amd64
```

测试使用离线上游与固定夹具，不访问公网。

## 许可

本项目使用 GPL-3.0，见 [LICENSE](LICENSE)。
