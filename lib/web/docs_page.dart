import 'dart:convert';

import 'theme.dart';

/// The documentation page served at `/docs`.
///
/// The Markdown source lives in `docs/API.md` and is embedded into the page, so
/// switching between a rendered article and the raw Markdown is instant and
/// works offline. `/docs?raw=1` still serves `text/markdown` for clients that
/// want the source.
String renderDocsPage({
  required String markdown,
  required String version,
  required int indexEntries,
}) {
  return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#f5f5f7" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">
<title>接口文档 · Lain Scrape</title>
<link rel="icon" href="/assets/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
${renderHeader(active: 'docs', trailing: '''
  <span class="status-pill"><span class="dot"></span>v${_escape(version)}</span>
''')}
<main class="container container-wide">
  <section class="docs-hero">
    <h1>接口文档</h1>
    <p>搜索、抓取、封面与歌词接口。</p>
  </section>

  <div class="docs-toolbar">
    <div class="segmented" id="docs-mode" role="tablist" aria-label="文档视图">
      <button type="button" class="active" data-mode="render">${uiIcon('eye')}预览</button>
      <button type="button" data-mode="source">${uiIcon('code')}Markdown</button>
    </div>
    <div class="toolbar-right">
      <button class="btn btn-secondary btn-sm" type="button" id="copy-markdown">
        ${uiIcon('copy')}<span>复制 Markdown</span>
      </button>
      <a class="btn btn-ghost btn-sm" href="/docs?raw=1" target="_blank" rel="noopener">
        ${uiIcon('external')}<span>原始文件</span>
      </a>
    </div>
  </div>

  <div class="docs-layout" id="docs-layout">
    <aside class="docs-toc" aria-label="目录">
      <p class="docs-toc-title">目录</p>
      <nav class="docs-toc-list" id="docs-toc"></nav>
    </aside>
    <div class="docs-content">
      <article class="markdown-body" id="docs-rendered"></article>
      <pre class="markdown-source" id="docs-source-view" hidden></pre>
    </div>
  </div>
</main>
${renderFooter()}
<div class="toast-stack" id="toast-stack"></div>
<script type="application/json" id="docs-source">${_jsonForScript(markdown)}</script>
<script>window.LAIN_DOCS = ${_jsonForScript({'version': version, 'indexEntries': indexEntries})};</script>
<script src="/assets/app.js"></script>
<script src="/assets/docs.js"></script>
</body>
</html>
''';
}

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _jsonForScript(Object? value) =>
    jsonEncode(value).replaceAll('<', r'\u003c').replaceAll('>', r'\u003e');

/// Page script, served as `/assets/docs.js`.
///
/// A small Markdown renderer: headings, tables, fenced code, lists, quotes,
/// links and inline marks are all the API document needs, and it avoids a
/// runtime dependency on a Markdown library.
String get docsJs => r'''
(function () {
  'use strict';
  const L = window.Lain;
  const { $, $$, escapeHtml, toast, copyText } = L;
  const source = JSON.parse($('#docs-source').textContent || '""').replace(/\r\n?/g, '\n');
  const rendered = $('#docs-rendered');
  const rawView = $('#docs-source-view');
  const toc = $('#docs-toc');
  const layout = $('#docs-layout');
  let mode = 'render';

  function escapeAttr(value) {
    return escapeHtml(value).replace(/`/g, '&#96;');
  }

  function slugify(text) {
    return String(text)
      .toLowerCase()
      .replace(/<[^>]*>/g, '')
      .replace(/[^\p{L}\p{N}\s-]/gu, '')
      .trim()
      .replace(/\s/g, '-');
  }

  function inline(text) {
    const codes = [];
    let value = String(text).replace(/`([^`]+)`/g, (_, code) => {
      codes.push(code);
      return '\u0000CODE' + (codes.length - 1) + '\u0000';
    });
    value = escapeHtml(value);
    value = value.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (match, label, url) => {
      const external = /^https?:\/\//i.test(url);
      return '<a href="' + escapeAttr(url) + '"' +
        (external ? ' target="_blank" rel="noopener"' : '') + '>' + label + '</a>';
    });
    value = value.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    value = value.replace(/(^|[^*])\*([^*\n]+)\*(?!\*)/g, '$1<em>$2</em>');
    value = value.replace(/\u0000CODE(\d+)\u0000/g, (_, index) =>
      '<code>' + escapeHtml(codes[Number(index)]) + '</code>');
    return value;
  }

  function codeBlock(language, body) {
    const lang = language || 'text';
    return '<div class="code-block"><div class="code-head"><span class="code-lang">' +
      escapeHtml(lang) + '</span><button class="code-copy" type="button" data-code-copy>复制</button></div>' +
      '<pre><code>' + escapeHtml(body) + '</code></pre></div>';
  }

  function splitRow(line) {
    let value = line.trim();
    if (value.startsWith('|')) value = value.slice(1);
    if (value.endsWith('|')) value = value.slice(0, -1);
    return value.split('|').map((cell) => cell.trim());
  }

  function isTableSeparator(line) {
    return /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line);
  }

  function renderTable(lines, start) {
    const header = splitRow(lines[start]);
    const separator = splitRow(lines[start + 1]);
    const aligns = separator.map((cell) => {
      const left = cell.startsWith(':');
      const right = cell.endsWith(':');
      return left && right ? 'center' : right ? 'right' : left ? 'left' : '';
    });
    let index = start + 2;
    const rows = [];
    while (index < lines.length && lines[index].trim() && lines[index].includes('|')) {
      rows.push(splitRow(lines[index]));
      index++;
    }
    const cell = (tag, value, columnIndex) => {
      const align = aligns[columnIndex];
      return '<' + tag + (align ? ' style="text-align:' + align + '"' : '') + '>' + inline(value) + '</' + tag + '>';
    };
    let html = '<table><thead><tr>';
    header.forEach((value, columnIndex) => { html += cell('th', value, columnIndex); });
    html += '</tr></thead><tbody>';
    rows.forEach((row) => {
      html += '<tr>';
      header.forEach((_, columnIndex) => { html += cell('td', row[columnIndex] || '', columnIndex); });
      html += '</tr>';
    });
    html += '</tbody></table>';
    return { html, next: index };
  }

  function isBlockStart(lines, index) {
    const line = lines[index];
    if (!line.trim()) return true;
    if (/^\s*```/.test(line)) return true;
    if (/^\s{0,3}#{1,6}\s+/.test(line)) return true;
    if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) return true;
    if (/^\s*>/.test(line)) return true;
    if (/^\s*(?:[-*+]|\d+\.)\s+/.test(line)) return true;
    if (line.includes('|') && index + 1 < lines.length && isTableSeparator(lines[index + 1])) return true;
    return false;
  }

  function renderMarkdown(text) {
    const lines = text.split('\n');
    const headings = [];
    let html = '';
    let index = 0;
    while (index < lines.length) {
      const line = lines[index];
      if (!line.trim()) { index++; continue; }

      const fence = line.match(/^\s*```\s*([^\s`]*)\s*$/);
      if (fence) {
        const language = fence[1] || '';
        const body = [];
        index++;
        while (index < lines.length && !/^\s*```\s*$/.test(lines[index])) {
          body.push(lines[index]);
          index++;
        }
        index++;
        html += codeBlock(language, body.join('\n'));
        continue;
      }

      const heading = line.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/);
      if (heading) {
        const level = heading[1].length;
        const title = heading[2].trim();
        const id = slugify(title);
        headings.push({ level, id, title });
        html += '<h' + level + ' id="' + escapeAttr(id) + '"><span class="heading-text">' + inline(title) +
          '</span><a class="heading-anchor" href="#' + escapeAttr(id) + '" aria-hidden="true">#</a></h' + level + '>';
        index++;
        continue;
      }

      if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
        html += '<hr>';
        index++;
        continue;
      }

      if (line.includes('|') && index + 1 < lines.length && isTableSeparator(lines[index + 1])) {
        const table = renderTable(lines, index);
        html += table.html;
        index = table.next;
        continue;
      }

      if (/^\s*>/.test(line)) {
        const quote = [];
        while (index < lines.length && /^\s*>/.test(lines[index])) {
          quote.push(lines[index].replace(/^\s*>\s?/, ''));
          index++;
        }
        html += '<blockquote><p>' + inline(quote.join(' ')) + '</p></blockquote>';
        continue;
      }

      if (/^\s*(?:[-*+]|\d+\.)\s+/.test(line)) {
        const ordered = /^\s*\d+\./.test(line);
        const items = [];
        while (index < lines.length) {
          const item = lines[index].match(/^\s*(?:[-*+]|\d+\.)\s+(.*)$/);
          if (!item) break;
          let body = item[1].trim();
          index++;
          while (index < lines.length && lines[index].trim() && !isBlockStart(lines, index)) {
            body += ' ' + lines[index].trim();
            index++;
          }
          items.push(body);
        }
        html += '<' + (ordered ? 'ol' : 'ul') + '>' +
          items.map((item) => '<li>' + inline(item) + '</li>').join('') +
          '</' + (ordered ? 'ol' : 'ul') + '>';
        continue;
      }

      const paragraph = [];
      while (index < lines.length && !isBlockStart(lines, index)) {
        paragraph.push(lines[index].trim());
        index++;
      }
      if (paragraph.length) {
        html += '<p>' + inline(paragraph.join(' ')) + '</p>';
      } else {
        index++;
      }
    }
    return { html, headings };
  }

  function buildToc(headings) {
    const useful = headings.filter((heading) => heading.level === 2 || heading.level === 3);
    toc.innerHTML = useful.map((heading) =>
      '<a class="depth-' + heading.level + '" href="#' + escapeAttr(heading.id) + '" data-target="' +
      escapeAttr(heading.id) + '">' + escapeHtml(heading.title) + '</a>').join('');
  }

  function applyMode(next) {
    mode = next;
    $$('#docs-mode button').forEach((button) => button.classList.toggle('active', button.dataset.mode === next));
    if (next === 'source') {
      rawView.textContent = source;
      rawView.hidden = false;
      rendered.hidden = true;
      layout.classList.add('source-mode');
      toc.parentElement.hidden = true;
    } else {
      rawView.hidden = true;
      rendered.hidden = false;
      layout.classList.remove('source-mode');
      toc.parentElement.hidden = false;
    }
  }

  try {
    const result = renderMarkdown(source);
    rendered.innerHTML = result.html;
    buildToc(result.headings);
  } catch (error) {
    rendered.innerHTML = '<p style="color:var(--danger)">Markdown 渲染失败：' + escapeHtml(error.message) + '</p>';
  }

  $('#docs-mode').addEventListener('click', (event) => {
    const button = event.target.closest('[data-mode]');
    if (button) applyMode(button.dataset.mode);
  });
  $('#copy-markdown').addEventListener('click', async () => {
    const ok = await copyText(source);
    toast(ok ? '已复制 Markdown 原文' : '复制失败', ok ? 'success' : 'error');
  });
  rendered.addEventListener('click', async (event) => {
    const button = event.target.closest('[data-code-copy]');
    if (!button) return;
    const code = button.closest('.code-block').querySelector('code');
    if (!code) return;
    const ok = await copyText(code.textContent);
    toast(ok ? '已复制代码' : '复制失败', ok ? 'success' : 'error');
  });

  // Keep the table of contents in sync with the article.
  const headingNodes = $$('#docs-rendered h2, #docs-rendered h3');
  const links = $$('#docs-toc a');
  function updateActiveToc() {
    if (mode !== 'render' || !headingNodes.length) return;
    let active = null;
    const threshold = 150;
    for (const heading of headingNodes) {
      if (heading.getBoundingClientRect().top <= threshold) active = heading.id;
      else break;
    }
    links.forEach((link) => link.classList.toggle('active', link.dataset.target === active));
  }
  let ticking = false;
  window.addEventListener('scroll', () => {
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => { ticking = false; updateActiveToc(); });
  }, { passive: true });
  updateActiveToc();

  // Turn literal Markdown link targets into real smooth anchors.
  rendered.addEventListener('click', (event) => {
    const anchor = event.target.closest('a[href^="#"]');
    if (!anchor) return;
    const id = anchor.getAttribute('href').slice(1);
    const target = document.getElementById(id);
    if (!target) return;
    event.preventDefault();
    target.scrollIntoView({ behavior: 'smooth', block: 'start' });
    history.replaceState(null, '', '#' + id);
  });

  // Deep links open in the rendered view at the right heading.
  if (location.hash) {
    const target = document.getElementById(location.hash.slice(1));
    if (target) setTimeout(() => target.scrollIntoView({ block: 'start' }), 120);
  }
})();
''';
