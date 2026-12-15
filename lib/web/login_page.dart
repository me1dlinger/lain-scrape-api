import 'dart:convert';

import '../shared/service_info.dart';
import 'theme.dart';

/// The gate shown instead of a page when the browser has no valid session.
///
/// It is rendered server-side: a visitor without a session sees the login card
/// on the first paint, never a flash of the app shell followed by a redirect.
/// Signing in posts to `/api/auth/login`, which answers with a signed HttpOnly
/// cookie, so the key is never kept in JavaScript storage.
String renderLoginPage({String? error, String returnTo = '/'}) {
  final target = _safeReturnTo(returnTo);
  final message = error == null ? '' : '<span>${_escape(error)}</span>';
  return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<title>登录 · $serviceTitle</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
<main class="login-wrap">
  <section class="login-card">
    <div class="login-mark">${uiIcon('lock')}</div>
    <h1>访问密钥</h1>
    <form class="login-form" id="login-form" novalidate>
      <label class="field">
        <span class="field-label">API 密钥</span>
        <input class="input" id="api-key" type="password" autocomplete="current-password"
               spellcheck="false" autocapitalize="off" aria-describedby="login-error" autofocus>
      </label>
      <label class="switch login-remember">
        <input type="checkbox" id="remember" checked>
        <span class="switch-track"><span class="switch-thumb"></span></span>
        <span>保持登录</span>
      </label>
      <div class="login-error" id="login-error" role="alert">$message</div>
      <button class="btn btn-primary" id="login-button" type="submit">继续</button>
    </form>
  </section>
</main>
<script>
(function () {
  'use strict';
  var form = document.getElementById('login-form');
  var input = document.getElementById('api-key');
  var errorEl = document.getElementById('login-error');
  var button = document.getElementById('login-button');
  var card = document.querySelector('.login-card');
  var target = ${_jsonString(target)};
  var busy = false;

  form.addEventListener('submit', function (event) {
    event.preventDefault();
    if (busy) return;
    var key = input.value.trim();
    if (!key) {
      errorEl.textContent = '请输入 API 密钥';
      input.focus();
      return;
    }
    busy = true;
    button.disabled = true;
    errorEl.textContent = '';
    button.textContent = '验证中…';
    fetch('/api/auth/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      credentials: 'same-origin',
      body: JSON.stringify({ key: key, remember: document.getElementById('remember').checked })
    }).then(function (response) {
      if (response.ok) {
        location.replace(target);
        return;
      }
      return response.json().catch(function () { return {}; }).then(function (data) {
        throw new Error((data && data.msg) || '密钥不正确');
      });
    }).catch(function (error) {
      busy = false;
      button.disabled = false;
      button.textContent = '继续';
      errorEl.textContent = error && error.message ? error.message : '无法连接服务';
      card.classList.remove('shake');
      void card.offsetWidth;
      card.classList.add('shake');
      input.select();
    });
  });
})();
</script>
</body>
</html>
''';
}

/// Only same-origin paths survive; anything else falls back to the home page,
/// so a crafted `?next=` cannot turn the login form into an open redirect.
String _safeReturnTo(String value) {
  final trimmed = value.trim();
  if (trimmed.startsWith('/') && !trimmed.startsWith('//')) {
    return trimmed;
  }
  return '/';
}

/// A JSON string literal that is also safe inside a `<script>` block: `<`,
/// `>` and `&` become escapes, so a value cannot close the tag.
String _jsonString(String value) => jsonEncode(value)
    .replaceAll('<', r'\u003c')
    .replaceAll('>', r'\u003e')
    .replaceAll('&', r'\u0026');

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
