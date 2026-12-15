import '../shared/service_info.dart';
import 'logs_view.dart';
import 'theme.dart';

String renderSearchPage() => _shell(
  active: 'home',
  title: '搜索',
  body: '''
<main class="container">
  <section class="hero">
    <h1>搜索抓取</h1>
    <p class="lede">按标题、艺术家或专辑检索，选择候选后查看封面与歌词。</p>
  </section>

  <form class="search-card" id="scrape-form" autocomplete="off">
    <div class="search-field">
      <label class="field">
        <span class="field-label">标题</span>
        <input class="input" id="key-title" name="title" placeholder="歌名" />
      </label>
      <label class="field">
        <span class="field-label">艺术家</span>
        <input class="input" id="key-artist" name="artist" placeholder="可选" />
      </label>
      <label class="field">
        <span class="field-label">专辑</span>
        <input class="input" id="key-album" name="album" placeholder="可选" />
      </label>
    </div>
    <div class="search-options">
      <div class="source-switch" role="group" aria-label="音源">
        <label class="source-badge source-ncm"><input type="checkbox" value="netease" checked><span class="badge-box"></span>网易云</label>
        <label class="source-badge source-qq"><input type="checkbox" value="qq" checked><span class="badge-box"></span>QQ 音乐</label>
      </div>
      <label class="select-wrap">
        <select class="field-select" id="key-limit" aria-label="每源数量">
          <option value="3">每源 3 首</option>
          <option value="5" selected>每源 5 首</option>
          <option value="10">每源 10 首</option>
        </select>
        ${uiIcon('chevron')}
      </label>
      <label class="switch"><input type="checkbox" id="key-refresh"><span class="switch-track"><span class="switch-thumb"></span></span><span class="switch-label">跳过缓存</span></label>
      <button class="btn btn-primary" type="submit" id="search-submit">搜索</button>
    </div>
    <p class="search-hints">标题留空时，会用文件名或目录推断；至少填写一项。</p>
  </form>

  <div id="search-status" class="section-meta" aria-live="polite"></div>
  <div id="search-errors"></div>
  <section class="results-grid" id="search-results" aria-label="搜索结果"></section>

  <section class="panel" id="detail-panel" hidden>
    <div class="panel-head">
      <div>
        <h2 class="section-head" id="detail-title">候选详情</h2>
        <p class="section-meta" id="detail-meta"></p>
      </div>
      <button class="btn btn-quiet btn-sm" type="button" id="detail-close">收起</button>
    </div>
    <div class="detail-grid" id="detail-body"></div>
  </section>
</main>
<script>
(function () {
  const L = window.Lain;
  const form = L.\$('#scrape-form');
  const results = L.\$('#search-results');
  const status = L.\$('#search-status');
  const errors = L.\$('#search-errors');
  const detail = L.\$('#detail-panel');
  const detailBody = L.\$('#detail-body');
  const detailTitle = L.\$('#detail-title');
  const detailMeta = L.\$('#detail-meta');
  let selected = null;

  L.\$('#detail-close').addEventListener('click', () => { detail.hidden = true; });

  form.addEventListener('submit', (event) => {
    event.preventDefault();
    run();
  });

  async function run() {
    const sources = L.\$\$('.source-switch input:checked').map((input) => input.value);
    if (!sources.length) {
      L.toast('至少选择一个音源');
      return;
    }
    const payload = {
      key: {
        title: L.\$('#key-title').value.trim(),
        artist: L.\$('#key-artist').value.trim(),
        album: L.\$('#key-album').value.trim()
      },
      options: {
        sources: sources,
        mode: 'all',
        limitPerSource: Number(L.\$('#key-limit').value),
        cachePolicy: L.\$('#key-refresh').checked ? 'refresh' : 'default'
      }
    };
    L.\$('#search-submit').disabled = true;
    status.textContent = '搜索中…';
    errors.innerHTML = '';
    try {
      const data = await L.requestJSON('/api/v1/scrape/search', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(payload)
      });
      render(data);
    } catch (error) {
      status.textContent = '';
      errors.innerHTML = '<div class="empty-state"><p class="empty-icon">!</p><p>' + L.escapeHtml(error.message || '搜索失败') + '</p></div>';
    } finally {
      L.\$('#search-submit').disabled = false;
    }
  }

  function render(data) {
    selected = data;
    const groups = data.groups || {};
    const failures = data.errors || {};
    const count = Object.values(groups).reduce((sum, list) => sum + list.length, 0);
    const parts = ['关键词 ' + data.normalizedKeyword, count + ' 个候选', data.elapsedMs + ' ms'];
    if (data.cache && data.cache.hit) parts.push('缓存命中');
    status.textContent = parts.join(' · ');

    errors.innerHTML = Object.entries(failures).map(([source, failure]) => {
      const label = L.sourceLabel(source);
      return '<div class="panel"><div class="panel-head"><strong>' + L.escapeHtml(label) + '</strong>' +
        '<span class="status-pill failed">' + L.escapeHtml(failure.code || 'error') + '</span></div>' +
        '<p class="section-meta">' + L.escapeHtml(failure.message || '上游请求失败') + '</p></div>';
    }).join('');

    const cards = [];
    for (const [source, list] of Object.entries(groups)) {
      for (const candidate of list) {
        const cover = candidate.cover && candidate.cover.thumbUrl
          ? '<img class="card-cover" src="' + L.escapeHtml(candidate.cover.thumbUrl) + '" alt="" loading="lazy" onerror="this.hidden=true" />'
          : '<div class="card-cover card-cover-empty">' + L.escapeHtml(L.initials(candidate.title)) + '</div>';
        const album = [candidate.album, candidate.year].filter(Boolean).join(' · ');
        cards.push(
          '<article class="result-card" data-source="' + L.escapeHtml(candidate.source) + '" data-id="' + L.escapeHtml(candidate.sourceId) + '" tabindex="0" role="button">' +
          '<div class="card-top">' + cover +
          '<div class="card-body"><h3 class="card-title">' + L.escapeHtml(candidate.title || '未知标题') + '</h3>' +
          '<p class="card-artists">' + L.escapeHtml(candidate.artist || '未知艺术家') + '</p>' +
          '<p class="card-album">' + L.escapeHtml(album) + '</p></div></div>' +
          '<div class="card-actions">' +
          '<span class="source-badge source-' + (candidate.source === 'netease' ? 'ncm' : 'qq') + '">' + L.escapeHtml(L.sourceLabel(candidate.source)) + '</span>' +
          '<span class="chip">' + Math.round(candidate.score || 0) + ' 分</span>' +
          (candidate.hasLyrics ? '<span class="chip">歌词</span>' : '') +
          '</div></article>'
        );
      }
    }
    results.innerHTML = cards.join('') || '<div class="empty-state"><p class="empty-icon">?</p><p>没有找到候选。换个关键词，或检查音源状态。</p></div>';
    for (const card of L.\$\$('.result-card', results)) {
      card.addEventListener('click', () => openDetail(card.dataset.source, card.dataset.id));
      card.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' || event.key === ' ') openDetail(card.dataset.source, card.dataset.id);
      });
    }
  }

  async function openDetail(source, sourceId) {
    if (!selected) return;
    const group = (selected.groups || {})[source] || [];
    const candidate = group.find((item) => item.sourceId === sourceId);
    detail.hidden = false;
    detailTitle.textContent = candidate ? candidate.title : sourceId;
    const bits = candidate ? [candidate.artist, candidate.album, candidate.year].filter(Boolean).join(' · ') : '';
    detailMeta.textContent = bits + ' · ' + L.sourceLabel(source) + ' · ' + sourceId;
    detailBody.innerHTML = '<p class="section-meta">加载封面与歌词…</p>';
    try {
      const data = await L.requestJSON('/api/v1/scrape/resolve', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          items: [{ source: source, sourceId: sourceId, want: ['cover', 'lyrics'], cover: { size: '300', inline: false }, lyrics: { inline: true } }]
        })
      });
      const item = (data.items || [])[0] || {};
      const cover = item.cover || {};
      const lyrics = item.lyrics || {};
      const art = cover.imageId
        ? '<img class="detail-cover" src="/api/v1/images/' + encodeURIComponent(cover.imageId) + '?size=300" alt="封面" onerror="this.hidden=true" />'
        : '<div class="detail-cover card-cover-empty">无封面</div>';
      const lyricText = lyrics.text
        ? '<pre class="lyric-text">' + L.escapeHtml(lyrics.text) + '</pre>'
        : '<p class="section-meta">' + L.escapeHtml((lyrics.error && lyrics.error.message) || '暂无歌词') + '</p>';
      detailBody.innerHTML = '<div class="detail-art">' + art + '</div><div class="detail-lyrics"><div class="row-between"><strong>歌词</strong><span class="chip">' + L.escapeHtml(lyrics.format || 'unknown') + '</span></div>' + lyricText + '</div>';
    } catch (error) {
      detailBody.innerHTML = '<p class="section-meta">' + L.escapeHtml(error.message || '详情加载失败') + '</p>';
    }
  }
})();
</script>
''',
);

String renderJobsPage() => _shell(
  active: 'jobs',
  title: '任务',
  body: '''
<main class="container">
  <section class="hero">
    <h1>批量任务</h1>
    <p class="lede">批量抓取在后台执行；这里显示进度、逐源状态与取消操作。</p>
  </section>

  <section class="panel">
    <div class="panel-head">
      <h2 class="section-head">任务列表</h2>
      <button class="btn btn-secondary btn-sm" type="button" id="jobs-refresh">刷新</button>
    </div>
    <div id="jobs-table" class="table-wrap" aria-live="polite"></div>
  </section>

  <section class="panel">
    <div class="panel-head"><h2 class="section-head">音源状态</h2><span class="section-meta" id="sources-meta"></span></div>
    <div id="sources-grid" class="stat-grid"></div>
  </section>
</main>
<script>
(function () {
  const L = window.Lain;
  const table = L.\$('#jobs-table');
  const sourcesGrid = L.\$('#sources-grid');
  const sourcesMeta = L.\$('#sources-meta');
  let timer = null;

  L.\$('#jobs-refresh').addEventListener('click', () => load());

  function statusClass(status) {
    return status === 'running' || status === 'queued' ? 'running' : (status === 'done' ? 'success' : 'failed');
  }

  async function load() {
    try {
      const data = await L.requestJSON('/api/v1/jobs?limit=50');
      renderJobs(data.jobs || []);
      const active = (data.jobs || []).some((job) => job.status === 'running' || job.status === 'queued');
      schedule(active ? 2000 : 10000);
    } catch (error) {
      table.innerHTML = '<p class="section-meta">' + L.escapeHtml(error.message || '任务加载失败') + '</p>';
      schedule(10000);
    }
    loadSources();
  }

  function schedule(delay) {
    if (timer) clearTimeout(timer);
    timer = setTimeout(load, delay);
  }

  function renderJobs(jobs) {
    if (!jobs.length) {
      table.innerHTML = '<div class="empty-state"><p class="empty-icon">·</p><p>还没有批量任务。通过 <code>POST /api/v1/scrape/batch</code> 创建。</p></div>';
      return;
    }
    const rows = jobs.map((job) => {
      const percent = job.total ? Math.round((job.done / job.total) * 100) : 0;
      const terminal = job.status === 'done' || job.status === 'failed' || job.status === 'cancelled';
      return '<tr>' +
        '<td class="mono">' + L.escapeHtml(job.jobId) + '</td>' +
        '<td><span class="job-pill ' + statusClass(job.status) + '">' + L.escapeHtml(job.status) + '</span></td>' +
        '<td><div class="progress"><span style="width:' + percent + '%"></span></div><span class="section-meta">' + job.done + '/' + job.total + '</span></td>' +
        '<td class="mono">' + job.succeeded + ' / ' + job.empty + ' / ' + job.failed + '</td>' +
        '<td>' + (job.rateLimitedSources && job.rateLimitedSources.length ? L.escapeHtml(job.rateLimitedSources.join(', ')) : '—') + '</td>' +
        '<td>' + (terminal ? '—' : '<button class="btn btn-quiet btn-sm" type="button" data-cancel="' + L.escapeHtml(job.jobId) + '">取消</button>') + '</td>' +
        '</tr>';
    }).join('');
    table.innerHTML = '<table class="table"><thead><tr><th>任务</th><th>状态</th><th>进度</th><th>成功 / 空 / 失败</th><th>限流源</th><th></th></tr></thead><tbody>' + rows + '</tbody></table>';
    for (const button of L.\$\$('[data-cancel]', table)) {
      button.addEventListener('click', async () => {
        button.disabled = true;
        try {
          await L.requestJSON('/api/v1/jobs/' + encodeURIComponent(button.dataset.cancel) + '/cancel', { method: 'POST' });
          L.toast('已请求取消');
        } catch (error) {
          L.toast(error.message || '取消失败');
        }
        load();
      });
    }
  }

  async function loadSources() {
    try {
      const data = await L.requestJSON('/api/v1/sources');
      const list = data.sources || [];
      sourcesMeta.textContent = list.length + ' 个音源';
      sourcesGrid.innerHTML = list.map((source) => {
        const cooldown = source.cooldownUntil ? ' · 冷却至 ' + L.formatDate(source.cooldownUntil) : '';
        return '<div class="stat-card"><p class="stat-label">' + L.escapeHtml(source.displayName || source.id) + '</p>' +
          '<p class="stat-value"><span class="status-pill ' + (source.state === 'ok' ? 'success' : 'failed') + '">' + L.escapeHtml(source.state) + '</span></p>' +
          '<p class="stat-sub">' + source.reqPerMinute + ' 次/分 · 队列 ' + (source.queueDepth || 0) + cooldown + '</p></div>';
      }).join('') || '<p class="section-meta">没有配置音源。</p>';
    } catch (error) {
      sourcesMeta.textContent = '状态不可用';
    }
  }

  load();
})();
</script>
''',
);

String renderLogsPage() => _shell(
  active: 'logs',
  title: '日志',
  body: '''
<main class="container container-wide">
  <section class="hero">
    <h1>请求日志</h1>
    <p class="lede">仅记录接口请求的路径、状态与耗时，不记录请求体。</p>
  </section>
  ${logsPanel()}
</main>
<script>
window.LAIN_LOGS = { endpoint: '/api/logs', prefix: 'log' };
</script>
<script src="/assets/logs.js"></script>
''',
);

String _shell({
  required String active,
  required String title,
  required String body,
}) => '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#f5f5f7" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">
<title>${_escape(title)} · $serviceTitle</title>
<link rel="icon" href="/assets/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/app.css">
<script src="/assets/app.js"></script>
<style>
.card-cover{width:64px;height:64px;border-radius:10px;object-fit:cover;flex:none;background:rgba(0,0,0,.06)}
.card-cover-empty{display:flex;align-items:center;justify-content:center;font-weight:600;color:var(--muted,#86868b)}
.card-body{min-width:0}
.detail-grid{display:grid;grid-template-columns:220px minmax(0,1fr);gap:24px}
.detail-cover{width:220px;height:220px;border-radius:14px;object-fit:cover;background:rgba(0,0,0,.06)}
.lyric-text{margin:12px 0 0;max-height:420px;overflow:auto;white-space:pre-wrap;font:13px/1.7 ui-monospace,SFMono-Regular,Menlo,monospace;color:inherit}
@media(max-width:720px){.detail-grid{grid-template-columns:1fr}.detail-cover{width:100%;height:auto;aspect-ratio:1}}
</style>
</head>
<body>
${renderHeader(active: active, trailing: '<span class="status-pill"><span class="dot"></span>v$serviceVersion</span>')}
$body
${renderFooter()}
</body>
</html>
''';

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
