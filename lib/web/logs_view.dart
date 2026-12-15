import 'theme.dart';

/// Request-log panel: filters, table and pager.
///
/// Shared by every service so the console reads the same everywhere. The
/// markup pairs with [logsJs], which is served as `/assets/logs.js`; the page
/// only has to drop [logsPanel] into its layout and declare
/// `window.LAIN_LOGS = { endpoint: '/api/logs', prefix: 'log' }` before loading
/// the script.
String logsPanel({String idPrefix = 'log', String title = '请求日志'}) {
  String field(String name, String label, Map<String, String> options) {
    final items = options.entries
        .map((entry) =>
            '<option value="${_escape(entry.key)}">${_escape(entry.value)}</option>')
        .join();
    return '''
<label class="select-wrap">
  <select class="field-select" id="$idPrefix-$name" aria-label="$label">$items</select>
  ${uiIcon('chevron')}
</label>''';
  }

  final status = field('status', '状态码', const {
    '': '全部状态',
    '2xx': '2xx',
    '3xx': '3xx',
    '4xx': '4xx',
    '5xx': '5xx',
  });
  final method = field('method', '方法', const {
    '': '全部方法',
    'GET': 'GET',
    'POST': 'POST',
    'PUT': 'PUT',
    'DELETE': 'DELETE',
  });
  final window = field('window', '时间范围', const {
    '60': '近 1 小时',
    '1440': '近 24 小时',
    '10080': '近 7 天',
  });

  return '''
<section class="panel log-panel" aria-label="$title">
  <div class="panel-head">
    <h2>$title</h2>
    <span class="hint" id="$idPrefix-summary">—</span>
  </div>
  <div class="log-filters">
    <input class="input" id="$idPrefix-q" type="search" placeholder="路径或 IP"
           autocomplete="off" aria-label="搜索路径或 IP">
    $status
    $method
    $window
    <button class="btn btn-quiet" id="$idPrefix-refresh" type="button">${uiIcon('refresh')}<span>刷新</span></button>
  </div>
  <div class="log-table-wrap">
    <table class="log-table">
      <thead>
        <tr><th>时间</th><th>方法</th><th>接口</th><th>IP</th><th>状态</th><th>耗时</th></tr>
      </thead>
      <tbody id="$idPrefix-rows"></tbody>
    </table>
  </div>
  <div class="log-footer">
    <span id="$idPrefix-count">—</span>
    <div class="log-pager">
      <button class="btn btn-quiet" id="$idPrefix-prev" type="button" disabled>上一页</button>
      <button class="btn btn-quiet" id="$idPrefix-next" type="button" disabled>下一页</button>
    </div>
  </div>
</section>
''';
}

/// Client half of [logsPanel]; served as `/assets/logs.js`.
///
/// Reloads every 5 s while the tab is visible, keeps the current page and
/// filters during refresh, and never blocks a first paint (the table renders
/// as soon as the first response lands).
String get logsJs => r'''
(function () {
  'use strict';
  var L = window.Lain;
  if (!L) return;
  var cfg = window.LAIN_LOGS || {};
  var prefix = cfg.prefix || 'log';
  var endpoint = cfg.endpoint || '/api/logs';
  var PAGE = 50;
  var state = { offset: 0, total: 0, loading: false, timer: null };

  function el(name) { return document.getElementById(prefix + '-' + name); }
  var nodes = {
    q: el('q'), status: el('status'), method: el('method'), window: el('window'),
    refresh: el('refresh'), summary: el('summary'), rows: el('rows'),
    count: el('count'), prev: el('prev'), next: el('next')
  };
  if (!nodes.rows) return;

  function decodedQuery(raw) {
    if (!raw) return '';
    var value = String(raw).trim();
    if (!value) return '';
    try { return decodeURIComponent(value.replace(/\+/g, ' ')); } catch (error) { return value; }
  }

  function params() {
    var query = { limit: PAGE, offset: state.offset };
    var q = nodes.q.value.trim();
    if (q) query.q = q;
    if (nodes.status.value) query.status = nodes.status.value;
    if (nodes.method.value) query.method = nodes.method.value;
    var minutes = Number(nodes.window.value);
    if (minutes) query.since = new Date(Date.now() - minutes * 60000).toISOString();
    return query;
  }

  function render(data) {
    var items = Array.isArray(data.items) ? data.items : [];
    var summary = data.summary || {};
    var total = Number(data.total) || 0;
    state.total = total;
    if (data.enabled === false) {
      nodes.summary.textContent = '未启用';
      nodes.rows.innerHTML = '<tr><td class="log-empty" colspan="6">请求日志未启用</td></tr>';
      nodes.count.textContent = '未启用';
      nodes.prev.disabled = true;
      nodes.next.disabled = true;
      return;
    }
    nodes.summary.textContent = total
      ? '共 ' + L.formatNumber(total) + ' 条 · 成功率 ' + Number(summary.successRate || 0) + '% · 平均 ' +
        Math.round(Number(summary.avgDurationMs || 0)) + ' ms'
      : '共 0 条';
    if (!items.length) {
      nodes.rows.innerHTML = '<tr><td class="log-empty" colspan="6">没有匹配的请求</td></tr>';
    } else {
      nodes.rows.innerHTML = items.map(function (item) {
        var ok = item.ok === true;
        var duration = Number(item.durationMs) || 0;
        var readable = decodedQuery(item.query);
        var query = readable
          ? '<span class="log-query" title="' + L.escapeHtml(readable) + '">?' + L.escapeHtml(readable) + '</span>'
          : '';
        return '<tr>' +
          '<td class="log-time">' + L.escapeHtml(L.formatDateShort(item.createdAt)) + '</td>' +
          '<td class="log-method">' + L.escapeHtml(item.method || '') + '</td>' +
          '<td><span class="log-path">' + L.escapeHtml(item.path || '') + '</span>' + query + '</td>' +
          '<td class="log-ip">' + L.escapeHtml(item.ip || '') + '</td>' +
          '<td><span class="log-status ' + (ok ? 'ok' : 'bad') + '">' + L.escapeHtml(String(item.status)) + '</span></td>' +
          '<td class="log-duration' + (duration > 1000 ? ' slow' : '') + '">' + L.formatNumber(duration) + ' ms</td>' +
          '</tr>';
      }).join('');
    }
    var start = total === 0 ? 0 : state.offset + 1;
    var end = Math.min(state.offset + PAGE, total);
    nodes.count.textContent = total
      ? '第 ' + L.formatNumber(start) + '–' + L.formatNumber(end) + ' 条 / 共 ' + L.formatNumber(total) + ' 条'
      : '共 0 条';
    nodes.prev.disabled = state.offset <= 0;
    nodes.next.disabled = state.offset + PAGE >= total;
  }

  function load() {
    if (state.loading) return;
    state.loading = true;
    L.requestJSON(endpoint, null, params()).then(render).catch(function (error) {
      if (error && (error.status === 401 || error.status === 403)) {
        nodes.summary.textContent = '登录已过期';
        L.toast('登录已过期', 'error');
        setTimeout(function () { location.reload(); }, 800);
        return;
      }
      nodes.summary.textContent = '读取失败';
      L.toast((error && error.message) || '请求日志读取失败', 'error');
    }).then(function () {
      state.loading = false;
    });
  }

  function reset() {
    state.offset = 0;
    load();
  }

  nodes.q.addEventListener('input', L.debounce(reset, 240));
  [nodes.status, nodes.method, nodes.window].forEach(function (node) {
    if (node) node.addEventListener('change', reset);
  });
  nodes.refresh.addEventListener('click', reset);
  nodes.prev.addEventListener('click', function () {
    state.offset = Math.max(0, state.offset - PAGE);
    load();
  });
  nodes.next.addEventListener('click', function () {
    if (state.offset + PAGE < state.total) { state.offset += PAGE; load(); }
  });

  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) load();
  });

  load();
  state.timer = setInterval(function () {
    if (!document.hidden && !state.loading) load();
  }, 5000);
})();
''';

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
