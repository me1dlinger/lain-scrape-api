# lain-scrape-api

[![Docker Hub](https://img.shields.io/docker/v/meidlinger1024/lain-scrape-api?logo=docker&label=docker%20hub&color=2496ED)](https://hub.docker.com/repository/docker/meidlinger1024/lain-scrape-api/general)
[![License](https://img.shields.io/badge/license-GPL--3.0-green)](LICENSE)

[简体中文](README.md)

Metadata scraping for a music library: search NetEase Cloud Music and QQ Music by title, artist, album or filename, then fetch covers and lyrics.

## Features

- Search both sources and group candidates by source with a match score.
- Infer title, artist, album and track number from the filename and directory.
- Cache covers in original, `300` and `512` sizes; return lyrics as LRC text.
- Asynchronous batch jobs: create, poll and cancel; jobs and results live in SQLite, and unfinished items requeue after a restart.
- Request log with path, status, duration and redacted query parameters.
- Pages check the login session on the server; page scripts never store the API key.

## Quick start

### Docker

```sh
docker run -d --name lain-scrape-api \
  -p 8385:8385 \
  -e API_KEY=change-me \
  -v "$PWD/lain-scrape-data:/app/data" \
  --restart unless-stopped \
  meidlinger1024/lain-scrape-api:latest
```

Open <http://localhost:8385> and log in with `API_KEY`.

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

### From source

```sh
dart pub get
dart run bin/lain_scrape_api.dart
```

The host needs `libsqlite3.so.0`.

## Pages

| Path | Contents |
| --- | --- |
| `/` | Search candidates, covers and lyrics |
| `/jobs` | Batch jobs and source status |
| `/logs` | Request log |
| `/docs` | Integration manual ([docs/API.md](docs/API.md)) |
| `/docs?raw=1` | Raw Markdown |
| `/health` | Liveness check |

Every page except `/health` and static assets checks the login cookie first; without one, the server returns the login page and never the page shell.

## API

The full integration manual is [docs/API.md](docs/API.md): authentication, parameters, request examples, success payloads and error codes. The table below is only an overview.

| Method | Path | Contents |
| --- | --- | --- |
| GET | `/health` | Liveness check, public |
| GET | `/api/v1/health` | Version, uptime, source state, cache and job counts |
| GET | `/api/v1/sources` | Per-source runtime state and budget |
| POST | `/api/v1/scrape/search` | Search candidates with a `ScrapeKey` |
| POST | `/api/v1/scrape/resolve` | Resolve cover and lyrics by `source` + `sourceId` |
| POST | `/api/v1/scrape/batch` | Create an asynchronous batch job |
| GET | `/api/v1/jobs` | Job list with `status`, `limit`, `offset` |
| GET | `/api/v1/jobs/{id}` | Job progress |
| GET | `/api/v1/jobs/{id}/results` | Job results |
| POST | `/api/v1/jobs/{id}/cancel` | Cancel a job |
| GET, HEAD | `/api/v1/images/{imageId}` | Cached image, `size=orig\|300\|512` |
| GET | `/api/v1/lyrics` | Lyrics for one entry |
| POST | `/api/v1/lyrics/batch` | Lyrics for several entries |
| GET | `/api/v1/stats` | Request, upstream, cache and job counters |
| GET | `/api/logs` | Request log query |

Batch job flow: `POST /api/v1/scrape/batch` returns `202` and a `jobId`; poll `GET /api/v1/jobs/{id}` for progress, then read `GET /api/v1/jobs/{id}/results`. Job states are `queued`, `running`, `done`, `failed` and `cancelled`.

Responses use the `{code, msg, body}` envelope, and successful payloads also expose their protocol fields at the top level. Errors add an `error` object:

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

## Authentication

The key is read from the `API_KEY` environment variable, then `[api] api_key` in `config.conf`, then the default `admin@scrape`.

- API clients: `X-API-Key`, `Authorization: Bearer`, `?api_key=` or the login cookie.
- Browser pages: `POST /api/auth/login` verifies the key and sets `lain_scrape_session` for 12 hours. With remember enabled it also sets `lain_scrape_remember` for 30 days and renews the session automatically.
- Logout: `POST /api/auth/logout` clears both cookies and revokes the current session immediately.
- Public paths: `/health`, `/assets/*`, `/favicon.svg`, `/api/auth/*`; every other `/api/v1/*` path and `/api/logs` requires the key.

## Configuration

Environment variables override `config.conf`, which overrides built-in defaults. `CONFIG_FILE` sets the config path, defaulting to `./config.conf`; `CONFIG_PATH` is accepted as an alias. The file is INI; see [config.conf.example](config.conf.example).

| Variable | Default | Description |
| --- | --- | --- |
| `PORT` | `8385` | Listen port |
| `DATA_DIR` | `./data` | SQLite, log and image cache directory |
| `API_KEY` | `admin@scrape` | Key shared by the API and the pages |
| `CONFIG_FILE` | `config.conf` | Config file path |
| `RATE_LIMIT_PER_MINUTE` | `600` | Requests per IP per minute |
| `LOG_RETENTION_DAYS` | `30` | Request log retention |
| `BASE_URL` | empty | Public origin for image links; empty derives it per request |

Per-source settings:

| Variable | NetEase default | QQ default | Description |
| --- | --- | --- | --- |
| `NETEASE_ENABLED` / `QQ_ENABLED` | `true` | `true` | Enable the source |
| `NETEASE_TIMEOUT_MS` / `QQ_TIMEOUT_MS` | `8000` | `8000` | Upstream timeout |
| `NETEASE_PROXY` / `QQ_PROXY` | empty | empty | HTTP proxy for the source |
| `NETEASE_SEARCH_PER_MINUTE` / `QQ_SEARCH_PER_MINUTE` | `12` | `12` | Search token rate |
| `NETEASE_SEARCH_BURST` / `QQ_SEARCH_BURST` | `3` | `3` | Search token bucket size |
| `NETEASE_DETAIL_PER_MINUTE` / `QQ_DETAIL_PER_MINUTE` | `40` | `20` | Detail token rate |
| `NETEASE_LYRIC_PER_MINUTE` / `QQ_LYRIC_PER_MINUTE` | `40` | `20` | Lyric token rate |
| `NETEASE_COVER_PER_MINUTE` / `QQ_COVER_PER_MINUTE` | `30` | `15` | Cover token rate |
| `NETEASE_CONCURRENCY` / `QQ_CONCURRENCY` | `1` | `1` | Search concurrency |
| `NETEASE_DETAIL_CONCURRENCY` / `QQ_DETAIL_CONCURRENCY` | `4` | `1` | Detail concurrency |

Jobs, cache and images:

| Variable | Default | Description |
| --- | --- | --- |
| `JOBS_START_DELAY_MAX_MS` | `3000` | Maximum random delay before a job starts |
| `JOBS_DELAY_MS` | `350` | Base delay between items |
| `JOBS_JITTER_MS` | `200` | Random jitter added to the item delay |
| `JOBS_CHUNK_PAUSE_MIN_MS` | `3000` | Minimum pause between chunks |
| `JOBS_CHUNK_PAUSE_MAX_MS` | `8000` | Maximum pause between chunks |
| `JOBS_QUEUE_LIMIT` | `200` | Queued job limit |
| `CACHE_SEARCH_TTL_MS` | `86400000` | Search result cache lifetime |
| `CACHE_NEGATIVE_TTL_MS` | `600000` | Empty search cache lifetime |
| `CACHE_DETAIL_TTL_MS` | `604800000` | Detail cache lifetime |
| `CACHE_LYRICS_TTL_MS` | `2592000000` | Lyrics cache lifetime |
| `CACHE_EMPTY_LYRICS_TTL_MS` | `86400000` | Missing lyrics cache lifetime |
| `CACHE_CANDIDATES_TTL_MS` | `21600000` | Candidate list cache lifetime |
| `IMAGE_CACHE_LIMIT_BYTES` | `2147483648` | Image disk cache limit |
| `IMAGE_MAX_BYTES` | `5242880` | Single image size limit |

## Build and release

A `v*` tag triggers the workflow: `dart analyze --fatal-infos` and `dart test` run first, then `dart compile exe` runs on `linux/amd64` and `linux/arm64` runners, and the multi-arch image is built and pushed to `meidlinger1024/lain-scrape-api` tagged with the full version and `latest`. The repository needs the `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` secrets.

The image is based on `debian:bookworm-slim` and contains the precompiled binary, `README.md`, `docs/` and `config.conf.example`; it needs `libsqlite3.so.0` at runtime, and `/app/data` is the persistent volume. The workflow can also be started manually from the Actions page.

```sh
git tag v1.0.1
git push origin v1.0.1
```

## Development

```sh
dart pub get
dart analyze --fatal-infos
dart test
dart compile exe bin/lain_scrape_api.dart -o build/lain_scrape_api-amd64
```

Tests use an offline upstream and fixed fixtures; they never reach the network.

## License

This project is GPL-3.0; see [LICENSE](LICENSE).
