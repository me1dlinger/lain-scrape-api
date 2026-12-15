/// Browser helpers shared by `/`, `/admin` and `/docs`.
///
/// Served as `/assets/app.js`. Everything is plain ES2020: no bundler, no
/// dependency, and it works on the plain-HTTP LAN address the service usually
/// runs on (clipboard falls back to `execCommand` there).
String get appJs => r'''
(function () {
  'use strict';

  const ICONS = {
    copy: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="11" height="11" rx="2.5"/><path d="M15 9V6.5A2.5 2.5 0 0 0 12.5 4h-6A2.5 2.5 0 0 0 4 6.5v6A2.5 2.5 0 0 0 6.5 15H9"/></svg>',
    download: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11"/><path d="m7.5 10.5 4.5 4.5 4.5-4.5"/><path d="M5 19h14"/></svg>',
    play: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5.5v13a1 1 0 0 0 1.53.85l10-6.5a1 1 0 0 0 0-1.7l-10-6.5A1 1 0 0 0 8 5.5Z"/></svg>',
    pause: '<svg viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1.5"/><rect x="14" y="5" width="4" height="14" rx="1.5"/></svg>',
    close: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="m6 6 12 12M18 6 6 18"/></svg>',
    check: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m4.5 12.5 5 5 10-11"/></svg>',
    alert: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4 2.8 20h18.4L12 4Z"/><path d="M12 9v5"/><path d="M12 17.4v.1"/></svg>',
    info: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M12 11v5"/><path d="M12 7.6v.1"/></svg>',
    external: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M14 4h6v6"/><path d="M20 4 11 13"/><path d="M18 14v4.5a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4.5"/></svg>',
    arrow: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m14 7 5 5-5 5"/></svg>',
    search: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.6-3.6"/></svg>',
    music: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18V5l10-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="16" cy="16" r="3"/></svg>',
    refresh: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M20 11a8 8 0 1 0-2.34 5.66"/><path d="M20 4v7h-7"/></svg>',
    server: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3.5" y="4" width="17" height="6.5" rx="2"/><rect x="3.5" y="13.5" width="17" height="6.5" rx="2"/><path d="M7 7.2h.01M7 16.7h.01"/></svg>',
    clock: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/></svg>',
    close2: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="m6 6 12 12M18 6 6 18"/></svg>'
  };

  const $ = (selector, root) => (root || document).querySelector(selector);
  const $$ = (selector, root) => Array.from((root || document).querySelectorAll(selector));

  function escapeHtml(value) {
    return String(value == null ? '' : value).replace(/[&<>"']/g, (char) => (
      { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]
    ));
  }

  function formatNumber(value) {
    const number = Number(value);
    return Number.isFinite(number) ? number.toLocaleString('zh-CN') : '—';
  }

  function formatBytes(value) {
    const bytes = Number(value);
    if (!Number.isFinite(bytes) || bytes < 0) return '—';
    if (bytes < 1024) return bytes + ' B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    let size = bytes / 1024;
    let unit = 0;
    while (size >= 1024 && unit < units.length - 1) { size /= 1024; unit++; }
    return size.toFixed(size >= 100 ? 0 : 1) + ' ' + units[unit];
  }

  const dateFormatter = new Intl.DateTimeFormat('zh-CN', { dateStyle: 'medium', timeStyle: 'medium' });
  const shortFormatter = new Intl.DateTimeFormat('zh-CN', { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });

  function toDate(value) {
    if (!value) return null;
    const date = value instanceof Date ? value : new Date(value);
    return Number.isNaN(date.getTime()) ? null : date;
  }

  function formatDate(value) {
    const date = toDate(value);
    return date ? dateFormatter.format(date) : '—';
  }

  function formatDateShort(value) {
    const date = toDate(value);
    return date ? shortFormatter.format(date) : '—';
  }

  function relativeTime(value) {
    const date = toDate(value);
    if (!date) return '—';
    const diff = Date.now() - date.getTime();
    const abs = Math.abs(diff);
    if (abs < 45000) return diff >= 0 ? '刚刚' : '即将';
    const units = [
      [86400000 * 365, '年'], [86400000 * 30, '个月'], [86400000, '天'],
      [3600000, '小时'], [60000, '分钟']
    ];
    for (const [ms, label] of units) {
      if (abs >= ms) {
        const amount = Math.floor(abs / ms);
        return diff >= 0 ? amount + ' ' + label + '前' : '约 ' + amount + ' ' + label + '后';
      }
    }
    return diff >= 0 ? '刚刚' : '即将';
  }

  function formatDuration(seconds) {
    const total = Math.max(0, Math.round(Number(seconds) || 0));
    const hours = Math.floor(total / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    const secs = total % 60;
    if (hours > 0) return hours + ':' + String(minutes).padStart(2, '0') + ':' + String(secs).padStart(2, '0');
    return minutes + ':' + String(secs).padStart(2, '0');
  }

  function formatUptime(seconds) {
    const total = Math.max(0, Math.floor(Number(seconds) || 0));
    const days = Math.floor(total / 86400);
    const hours = Math.floor((total % 86400) / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    if (days > 0) return days + ' 天 ' + hours + ' 小时';
    if (hours > 0) return hours + ' 小时 ' + minutes + ' 分钟';
    return minutes + ' 分钟';
  }

  function toast(message, tone, detail) {
    const stack = $('#toast-stack') || (() => {
      const node = document.createElement('div');
      node.id = 'toast-stack';
      node.className = 'toast-stack';
      document.body.appendChild(node);
      return node;
    })();
    const icon = tone === 'error' ? ICONS.alert : tone === 'info' ? ICONS.info : ICONS.check;
    const item = document.createElement('div');
    item.className = 'toast ' + (tone || 'success');
    item.innerHTML = icon + '<span>' + escapeHtml(message) + '</span>';
    if (detail) item.title = detail;
    stack.appendChild(item);
    setTimeout(() => {
      item.classList.add('leaving');
      setTimeout(() => item.remove(), 240);
    }, tone === 'error' ? 4600 : 2600);
  }

  async function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(text);
        return true;
      } catch (_) { /* fall through to the textarea path */ }
    }
    const area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.top = '-1000px';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.focus();
    area.select();
    area.setSelectionRange(0, area.value.length);
    let copied = false;
    try { copied = document.execCommand('copy'); } catch (_) { copied = false; }
    area.remove();
    return copied;
  }

  function downloadText(text, filename, mime) {
    const blob = new Blob([text], { type: mime || 'application/ttml+xml;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = filename;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    setTimeout(() => URL.revokeObjectURL(url), 4000);
  }

  function downloadFilename(item, ext) {
    const title = item && item.title ? item.title : 'lyrics';
    const artists = item && item.artists && item.artists.length ? ' - ' + item.artists.join(', ') : '';
    const safe = (title + artists).replace(/[\\/:*?"<>|\u0000-\u001f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120);
    return (safe || 'lyrics') + '.' + (ext || 'ttml');
  }

  function buildQuery(path, params) {
    const url = new URL(path, location.origin);
    if (params) {
      for (const [key, value] of Object.entries(params)) {
        if (value !== null && value !== undefined && String(value).trim() !== '') {
          url.searchParams.set(key, String(value).trim());
        }
      }
    }
    return url.pathname + url.search;
  }

  async function requestJSON(path, options, params) {
    const response = await fetch(buildQuery(path, params), {
      credentials: 'same-origin',
      ...(options || {})
    });
    let payload = null;
    try {
      payload = await response.json();
    } catch (_) {
      const error = new Error('服务返回了非 JSON 响应（HTTP ' + response.status + '）');
      error.status = response.status;
      throw error;
    }
    if (!payload || typeof payload.code !== 'number') {
      const error = new Error('响应格式异常');
      error.status = response.status;
      throw error;
    }
    if (payload.code !== 200 && payload.code !== 202) {
      const error = new Error(payload.msg || '请求失败');
      error.code = payload.code;
      error.status = response.status;
      throw error;
    }
    return payload.body;
  }

  async function fetchTTML(item, token) {
    const url = buildQuery('/api/ttml/' + encodeURIComponent(item.source) + '/' + encodeURIComponent(item.ttmlId), token ? { token } : null);
    const response = await fetch(url, { credentials: 'same-origin' });
    if (!response.ok) {
      let message = 'TTML 获取失败（HTTP ' + response.status + '）';
      try {
        const payload = await response.json();
        if (payload && payload.msg) message = payload.msg;
      } catch (_) { /* plain text or empty body */ }
      const error = new Error(message);
      error.status = response.status;
      throw error;
    }
    return response.text();
  }

  const MATCH_LABELS = {
    'source-id': '音源 ID 精确',
    'source-id-other': '跨音源 ID',
    'title-exact': '歌名精确',
    'title-prefix': '歌名前缀',
    'title-contains': '歌名包含',
    'artist-exact': '艺人精确',
    'artist-contains': '艺人匹配',
    'query': '关键词',
    'query-tokens': '分词命中'
  };

  function formatMatch(value) {
    if (!value) return '匹配';
    return String(value).split('+').map((part) => MATCH_LABELS[part] || part).join(' · ');
  }

  const SOURCE_LABELS = { netease: 'NetEase', ncm: 'NetEase', qq: 'QQ Music', am: 'Apple Music', spotify: 'Spotify' };
  const SOURCE_SHORT = { netease: '网易云', ncm: '网易云', qq: 'QQ', am: 'Apple', spotify: 'Spotify' };

  function sourceLabel(source) { return SOURCE_LABELS[source] || source; }
  function sourceShort(source) { return SOURCE_SHORT[source] || source; }

  function debounce(fn, wait) {
    let timer = null;
    return function () {
      const args = arguments;
      clearTimeout(timer);
      timer = setTimeout(() => fn.apply(null, args), wait);
    };
  }

  function clamp(value, min, max) {
    return Math.min(max, Math.max(min, value));
  }

  function initials(text) {
    const value = String(text || '').trim();
    if (!value) return '?';
    return value.slice(0, 2).toUpperCase();
  }

  function initDropdowns(root) {
    var scope = root || document;
    Array.prototype.forEach.call(scope.querySelectorAll('[data-dropdown]'), function (box) {
      if (box.getAttribute('data-bound') === '1') return;
      box.setAttribute('data-bound', '1');
      var trigger = box.querySelector('.dropdown-trigger');
      var menu = box.querySelector('.dropdown-menu');
      var input = box.querySelector('input[type="hidden"]');
      var label = box.querySelector('.dropdown-label');
      if (!trigger || !menu || !input || !label) return;

      function closeMenu() {
        box.classList.remove('open');
        menu.hidden = true;
        trigger.setAttribute('aria-expanded', 'false');
      }

      function openMenu() {
        Array.prototype.forEach.call(document.querySelectorAll('[data-dropdown].open'), function (other) {
          if (other === box) return;
          other.classList.remove('open');
          var m = other.querySelector('.dropdown-menu');
          if (m) m.hidden = true;
        });
        box.classList.add('open');
        menu.hidden = false;
        trigger.setAttribute('aria-expanded', 'true');
      }

      trigger.addEventListener('click', function (event) {
        event.stopPropagation();
        if (box.classList.contains('open')) closeMenu(); else openMenu();
      });

      menu.addEventListener('click', function (event) {
        var option = event.target.closest ? event.target.closest('.dropdown-option') : null;
        if (!option) return;
        var next = option.getAttribute('data-value') || '';
        input.value = next;
        label.textContent = option.textContent;
        Array.prototype.forEach.call(menu.querySelectorAll('.dropdown-option'), function (item) {
          var active = item === option;
          item.classList.toggle('active', active);
          item.setAttribute('aria-selected', active ? 'true' : 'false');
        });
        closeMenu();
        input.dispatchEvent(new Event('change', { bubbles: true }));
      });

      trigger.addEventListener('keydown', function (event) {
        if (event.key === 'ArrowDown' || event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          openMenu();
        } else if (event.key === 'Escape') {
          closeMenu();
        }
      });
    });
  }

  function closeDropdowns() {
    Array.prototype.forEach.call(document.querySelectorAll('[data-dropdown].open'), function (box) {
      box.classList.remove('open');
      var menu = box.querySelector('.dropdown-menu');
      if (menu) menu.hidden = true;
    });
  }

  document.addEventListener('click', closeDropdowns);
  document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape') closeDropdowns();
  });

  function confirmDialog(options) {
    options = options || {};
    return new Promise(function (resolve) {
      var wrap = document.createElement('div');
      wrap.className = 'dialog-backdrop';
      wrap.innerHTML = '<div class="dialog" role="dialog" aria-modal="true" aria-labelledby="lain-dialog-title">' +
        '<div class="dialog-icon">' + (ICONS.alert || '') + '</div>' +
        '<h3 id="lain-dialog-title">' + escapeHtml(options.title || '确认操作') + '</h3>' +
        (options.message ? '<p>' + escapeHtml(options.message) + '</p>' : '') +
        '<div class="dialog-actions">' +
        '<button class="btn btn-quiet" type="button" data-act="cancel">' +
        escapeHtml(options.cancelLabel || '取消') + '</button>' +
        '<button class="btn btn-danger" type="button" data-act="ok">' +
        escapeHtml(options.confirmLabel || '确定') + '</button>' +
        '</div></div>';
      document.body.appendChild(wrap);
      requestAnimationFrame(function () { wrap.classList.add('open'); });
      function finish(value) {
        wrap.classList.remove('open');
        document.removeEventListener('keydown', onKey);
        setTimeout(function () { wrap.remove(); }, 200);
        resolve(value);
      }
      function onKey(event) {
        if (event.key === 'Escape') finish(false);
      }
      wrap.addEventListener('click', function (event) {
        if (event.target === wrap) { finish(false); return; }
        var act = event.target.closest ? event.target.closest('[data-act]') : null;
        if (act) finish(act.getAttribute('data-act') === 'ok');
      });
      document.addEventListener('keydown', onKey);
      var ok = wrap.querySelector('[data-act="ok"]');
      if (ok) ok.focus();
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () { initDropdowns(document); });
  } else {
    initDropdowns(document);
  }

  window.Lain = {
    ICONS, $, $$, escapeHtml, formatNumber, formatBytes, formatDate, formatDateShort,
    relativeTime, formatDuration, formatUptime, toast, copyText, downloadText,
    downloadFilename, buildQuery, requestJSON, fetchTTML, formatMatch, sourceLabel,
    sourceShort, debounce, clamp, initials, initDropdowns, confirmDialog, confirm: confirmDialog
  };
})();
''';
