/// The shared look of every page the server renders.
///
/// It is one stylesheet served from `/assets/app.css`, so `/`, `/admin` and
/// `/docs` stay visually identical without a build step or a CSS framework.
/// The language is deliberately close to Apple's: system typography, generous
/// radii, translucent chrome and a single blue accent. No HTML control is left
/// in its browser default skin.
library;
import '../shared/service_info.dart';

String get appCss => r'''
:root {
  color-scheme: light dark;
  --font-sans: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text",
    "Helvetica Neue", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif;
  --font-mono: ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, monospace;
  --bg: #f5f5f7;
  --bg-deep: #ececef;
  --panel: #ffffff;
  --panel-soft: #fbfbfd;
  --panel-muted: rgba(0, 0, 0, 0.035);
  --text: #1d1d1f;
  --text-secondary: #6e6e73;
  --text-tertiary: #86868b;
  --line: rgba(0, 0, 0, 0.08);
  --line-strong: rgba(0, 0, 0, 0.16);
  --accent: #0071e3;
  --accent-hover: #0077ed;
  --accent-weak: rgba(0, 113, 227, 0.1);
  --accent-ring: rgba(0, 113, 227, 0.18);
  --success: #34c759;
  --success-weak: rgba(52, 199, 89, 0.12);
  --warning: #ff9f0a;
  --warning-weak: rgba(255, 159, 10, 0.14);
  --danger: #ff3b30;
  --danger-weak: rgba(255, 59, 48, 0.1);
  --code-bg: #1c1c1e;
  --code-text: #f2f2f7;
  --sheet-shadow: 0 32px 90px rgba(0, 0, 0, 0.28);
  --card-shadow: 0 1px 2px rgba(0, 0, 0, 0.04), 0 14px 34px rgba(0, 0, 0, 0.06);
  --card-shadow-hover: 0 2px 4px rgba(0, 0, 0, 0.04), 0 24px 60px rgba(0, 0, 0, 0.12);
  --radius-xl: 28px;
  --radius-lg: 20px;
  --radius-md: 14px;
  --radius-sm: 10px;
  --header-bg: rgba(251, 251, 253, 0.76);
  --stage-bg: #1c1c1e;
  --stage-text: #f5f5f7;
  --ease: cubic-bezier(0.22, 0.8, 0.24, 1);
}

@media (prefers-color-scheme: dark) {
  :root {
    --bg: #000000;
    --bg-deep: #0b0b0d;
    --panel: #1c1c1e;
    --panel-soft: #171719;
    --panel-muted: rgba(255, 255, 255, 0.06);
    --text: #f5f5f7;
    --text-secondary: #a1a1a6;
    --text-tertiary: #8e8e93;
    --line: rgba(255, 255, 255, 0.1);
    --line-strong: rgba(255, 255, 255, 0.2);
    --accent: #0a84ff;
    --accent-hover: #409cff;
    --accent-weak: rgba(10, 132, 255, 0.16);
    --accent-ring: rgba(10, 132, 255, 0.3);
    --success: #30d158;
    --success-weak: rgba(48, 209, 88, 0.16);
    --warning: #ffd60a;
    --warning-weak: rgba(255, 214, 10, 0.14);
    --danger: #ff453a;
    --danger-weak: rgba(255, 69, 58, 0.16);
    --code-bg: #111113;
    --sheet-shadow: 0 32px 100px rgba(0, 0, 0, 0.7);
    --card-shadow: 0 1px 2px rgba(0, 0, 0, 0.5), 0 16px 40px rgba(0, 0, 0, 0.36);
    --card-shadow-hover: 0 2px 6px rgba(0, 0, 0, 0.5), 0 28px 70px rgba(0, 0, 0, 0.5);
    --header-bg: rgba(22, 22, 24, 0.78);
  }
}

*, *::before, *::after { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; scroll-behavior: smooth; }
body {
  margin: 0;
  min-height: 100vh;
  background: var(--bg);
  color: var(--text);
  font-family: var(--font-sans);
  font-size: 15px;
  line-height: 1.55;
  -webkit-font-smoothing: antialiased;
  -moz-osx-font-smoothing: grayscale;
  text-rendering: optimizeLegibility;
}
::selection { background: var(--accent); color: #fff; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
button, input, select, textarea { font: inherit; color: inherit; }
button { cursor: pointer; }
img, svg { display: block; max-width: 100%; }
[hidden] { display: none !important; }

.container { position: relative; z-index: 1; width: 100%; max-width: 1120px; margin: 0 auto; padding: 0 24px; }
.container-wide { max-width: 1200px; }
.page-pad { padding-top: 48px; padding-bottom: 96px; }

/* ---------- chrome ---------- */
.site-header {
  position: sticky;
  top: 0;
  z-index: 60;
  background: var(--header-bg);
  border-bottom: 1px solid var(--line);
  -webkit-backdrop-filter: saturate(180%) blur(22px);
  backdrop-filter: saturate(180%) blur(22px);
}
.header-inner {
  width: 100%;
  max-width: 1200px;
  margin: 0 auto;
  padding: 0 24px;
  height: 62px;
  display: flex;
  align-items: center;
  gap: 22px;
}
.brand { display: inline-flex; align-items: center; gap: 11px; color: var(--text); text-decoration: none; }
.brand:hover { text-decoration: none; }
.brand-mark {
  width: 34px;
  height: 34px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  color: #fff;
  background: var(--accent);
  box-shadow: 0 6px 16px rgba(0, 113, 227, 0.24);
}
.brand-mark svg { width: 18px; height: 18px; }
.brand-text { display: flex; flex-direction: column; line-height: 1.15; }
.brand-text strong { font-size: 15px; font-weight: 650; letter-spacing: -0.01em; }
.brand-text span { font-size: 10.5px; color: var(--text-tertiary); letter-spacing: 0.08em; text-transform: uppercase; }
.nav-tabs {
  display: flex;
  align-items: center;
  gap: 2px;
  padding: 3px;
  border-radius: 999px;
  background: var(--panel-muted);
}
.nav-tab {
  appearance: none;
  border: 0;
  border-radius: 999px;
  padding: 7px 15px;
  background: transparent;
  color: var(--text-secondary);
  font-size: 13.5px;
  font-weight: 550;
  text-decoration: none;
  transition: background 0.2s var(--ease), color 0.2s var(--ease), box-shadow 0.2s var(--ease);
}
.nav-tab:hover { color: var(--text); text-decoration: none; }
.nav-tab.active {
  background: var(--panel);
  color: var(--text);
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.1), 0 0 0 1px rgba(0, 0, 0, 0.02);
}
.header-spacer { flex: 1; }
.header-actions { display: flex; align-items: center; gap: 10px; }
.status-pill {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 7px 12px;
  border-radius: 999px;
  background: var(--panel-muted);
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 550;
  white-space: nowrap;
}
.status-pill .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--success); box-shadow: 0 0 0 3px var(--success-weak); }
.status-pill.warn .dot { background: var(--warning); box-shadow: 0 0 0 3px var(--warning-weak); }
.status-pill.bad .dot { background: var(--danger); box-shadow: 0 0 0 3px var(--danger-weak); }
.status-pill.plain { background: transparent; }
.status-pill .pill-divider { width: 1px; height: 12px; background: var(--line-strong); }

/* ---------- buttons ---------- */
.btn {
  appearance: none;
  border: 0;
  border-radius: 999px;
  padding: 11px 20px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  background: var(--panel-muted);
  color: var(--text);
  font-size: 14px;
  font-weight: 600;
  letter-spacing: -0.005em;
  white-space: nowrap;
  transition: transform 0.18s var(--ease), background 0.18s var(--ease), box-shadow 0.18s var(--ease), opacity 0.18s;
}
.btn svg { width: 16px; height: 16px; }
.btn:hover { transform: translateY(-1px); }
.btn:active { transform: scale(0.98); }
.btn:disabled { opacity: 0.45; cursor: default; transform: none; }
.btn-primary {
  background: var(--accent);
  color: #fff;
  box-shadow: 0 1px 2px rgba(0, 113, 227, 0.32), 0 8px 20px rgba(0, 113, 227, 0.18);
}
.btn-primary:hover { background: var(--accent-hover); }
.btn-secondary { background: var(--panel-muted); color: var(--text); }
.btn-secondary:hover { background: rgba(0, 0, 0, 0.07); }
@media (prefers-color-scheme: dark) { .btn-secondary:hover { background: rgba(255, 255, 255, 0.1); } }
.btn-ghost { background: transparent; border: 1px solid var(--line-strong); }
.btn-ghost:hover { background: var(--panel-muted); }
.btn-danger { background: var(--danger-weak); color: var(--danger); }
.btn-sm { padding: 8px 14px; font-size: 12.5px; }
.btn-icon {
  width: 34px;
  height: 34px;
  padding: 0;
  border-radius: 10px;
  display: inline-grid;
  place-items: center;
  background: transparent;
  border: 1px solid var(--line);
  color: var(--text-secondary);
  transition: background 0.18s, color 0.18s, border-color 0.18s, transform 0.18s;
}
.btn-icon:hover { background: var(--panel-muted); color: var(--text); border-color: var(--line-strong); transform: translateY(-1px); }
.btn-icon svg { width: 17px; height: 17px; }
.btn-icon.solid { background: var(--panel-muted); border-color: transparent; }

/* ---------- form controls ---------- */
.field { display: flex; flex-direction: column; gap: 7px; min-width: 0; }
.field-label { font-size: 11.5px; font-weight: 600; color: var(--text-tertiary); letter-spacing: 0.02em; }
.input, .field-input, .field-select {
  appearance: none;
  -webkit-appearance: none;
  width: 100%;
  min-width: 0;
  border: 1px solid var(--line);
  border-radius: 12px;
  background: var(--panel-soft);
  color: var(--text);
  padding: 11px 13px;
  font-size: 14px;
  line-height: 1.4;
  outline: none;
  transition: border-color 0.18s, box-shadow 0.18s, background 0.18s;
}
.input::placeholder, .field-input::placeholder { color: var(--text-tertiary); }
.input:hover, .field-input:hover, .field-select:hover { border-color: var(--line-strong); }
.input:focus, .field-input:focus, .field-select:focus {
  border-color: var(--accent);
  background: var(--panel);
  box-shadow: 0 0 0 4px var(--accent-weak);
}
.select-wrap { position: relative; display: block; }
.select-wrap svg {
  position: absolute;
  right: 12px;
  top: 50%;
  width: 14px;
  height: 14px;
  transform: translateY(-50%);
  pointer-events: none;
  color: var(--text-tertiary);
}
.select-wrap .field-select { padding-right: 34px; }
.search-field {
  display: flex;
  align-items: center;
  gap: 11px;
  padding: 7px 7px 7px 16px;
  border: 1px solid var(--line);
  border-radius: 16px;
  background: var(--panel-soft);
  transition: border-color 0.2s, box-shadow 0.2s, background 0.2s;
}
.search-field:focus-within { border-color: var(--accent); background: var(--panel); box-shadow: 0 0 0 4px var(--accent-weak); }
.search-field > svg { width: 19px; height: 19px; flex: none; color: var(--text-tertiary); }
.search-field input {
  appearance: none;
  flex: 1;
  min-width: 0;
  border: 0;
  outline: 0;
  background: transparent;
  font-size: 17px;
  letter-spacing: -0.01em;
  padding: 9px 0;
}
.search-field input::placeholder { color: var(--text-tertiary); }
input[type="search"]::-webkit-search-cancel-button,
input[type="search"]::-webkit-search-decoration {
  -webkit-appearance: none;
  appearance: none;
}
kbd {
  display: inline-grid;
  place-items: center;
  min-width: 22px;
  height: 22px;
  padding: 0 5px;
  border-radius: 6px;
  border: 1px solid var(--line);
  background: var(--panel);
  color: var(--text-tertiary);
  font: 11px/1 var(--font-mono);
}
.segmented {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding: 3px;
  border-radius: 12px;
  background: var(--panel-muted);
  max-width: 100%;
  overflow: auto;
  scrollbar-width: none;
}
.segmented::-webkit-scrollbar { display: none; }
.segmented button svg {
  width: 14px;
  height: 14px;
  display: inline-block;
  vertical-align: -2px;
  margin-right: 5px;
}
.segmented button {
  appearance: none;
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  border-radius: 9px;
  padding: 7px 12px;
  font-size: 12.5px;
  font-weight: 550;
  white-space: nowrap;
  transition: background 0.18s, color 0.18s, box-shadow 0.18s;
}
.segmented button:hover { color: var(--text); }
.segmented button.active {
  background: var(--panel);
  color: var(--text);
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.1), 0 0 0 1px rgba(0, 0, 0, 0.02);
}
.dropdown { position: relative; }
.dropdown-trigger {
  appearance: none;
  width: 100%;
  display: inline-flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  min-height: 38px;
  padding: 9px 12px;
  border: 1px solid var(--line);
  border-radius: 12px;
  background: var(--panel-soft);
  color: var(--text);
  font: inherit;
  font-size: 13px;
  text-align: left;
  cursor: pointer;
  transition: border-color 0.18s, box-shadow 0.18s, background 0.18s;
}
.dropdown-trigger:hover { border-color: var(--line-strong); }
.dropdown-trigger:focus-visible { border-color: var(--accent); box-shadow: 0 0 0 4px var(--accent-weak); outline: none; }
.dropdown-trigger svg { width: 13px; height: 13px; flex: none; color: var(--text-tertiary); transition: transform 0.18s var(--ease); }
.dropdown.open .dropdown-trigger svg { transform: rotate(180deg); }
.dropdown-label { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dropdown-menu {
  position: absolute;
  top: calc(100% + 6px);
  left: 0;
  z-index: 80;
  min-width: 100%;
  padding: 5px;
  border: 1px solid var(--line);
  border-radius: 12px;
  background: var(--panel);
  box-shadow: var(--sheet-shadow);
  max-height: 260px;
  overflow: auto;
}
.dropdown.open .dropdown-menu { display: block; }
.dropdown-option {
  appearance: none;
  display: block;
  width: 100%;
  padding: 8px 10px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: var(--text);
  font: inherit;
  font-size: 12.5px;
  text-align: left;
  white-space: nowrap;
  cursor: pointer;
}
.dropdown-option:hover { background: var(--panel-muted); }
.dropdown-option.active { background: var(--accent-weak); color: var(--accent); font-weight: 600; }
.field .dropdown { width: 100%; }
.log-filters .dropdown { flex: 0 0 auto; }
.log-filters .dropdown-trigger { min-width: 118px; }
.switch { display: inline-flex; align-items: center; gap: 10px; cursor: pointer; user-select: none; }
.switch input { position: absolute; opacity: 0; width: 1px; height: 1px; }
.switch-track {
  position: relative;
  width: 46px;
  height: 28px;
  border-radius: 999px;
  background: rgba(120, 120, 128, 0.24);
  transition: background 0.22s var(--ease);
  flex: none;
}
.switch-thumb {
  position: absolute;
  top: 3px;
  left: 3px;
  width: 22px;
  height: 22px;
  border-radius: 50%;
  background: #fff;
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.25);
  transition: transform 0.22s var(--ease);
}
.switch input:checked + .switch-track { background: var(--success); }
.switch input:checked + .switch-track .switch-thumb { transform: translateX(18px); }
.switch input:focus-visible + .switch-track { box-shadow: 0 0 0 4px var(--accent-weak); }
.switch-label { font-size: 13px; color: var(--text-secondary); }

/* ---------- hero / search ---------- */
.hero { padding: 62px 0 34px; text-align: center; }
.hero h1 {
  margin: 0 0 16px;
  font-size: clamp(34px, 5.4vw, 56px);
  line-height: 1.08;
  letter-spacing: -0.035em;
  font-weight: 700;
}
.lede {
  margin: 0 auto 34px;
  max-width: 620px;
  color: var(--text-secondary);
  font-size: clamp(15px, 1.6vw, 18px);
  line-height: 1.55;
  letter-spacing: -0.005em;
}
.search-card {
  max-width: 860px;
  margin: 0 auto;
  padding: 14px;
  border-radius: var(--radius-xl);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--card-shadow);
  text-align: left;
}
.search-options {
  display: flex;
  align-items: flex-end;
  gap: 12px;
  flex-wrap: wrap;
  margin-top: 12px;
}
.search-options .grow { flex: 1 1 220px; min-width: 160px; }
.search-options .id-field { flex: 0 1 210px; }
.search-options .token-field { flex: 0 1 240px; }
.search-options .dropdown-compact { flex: 0 0 auto; }
.search-options .dropdown-compact .dropdown-trigger { width: auto; min-width: 0; }
.search-options .dropdown-compact .dropdown-menu { min-width: 100%; }
.search-hints {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 12px;
  flex-wrap: wrap;
  margin-top: 12px;
  padding: 0 2px;
  color: var(--text-tertiary);
  font-size: 12px;
}
.link-btn {
  appearance: none;
  border: 0;
  background: none;
  padding: 0;
  color: var(--accent);
  font-size: 12px;
  font-weight: 550;
  text-decoration: none;
}
.link-btn:hover { text-decoration: underline; }
.suggestions { display: flex; align-items: center; justify-content: center; gap: 8px; flex-wrap: wrap; margin: 22px auto 0; max-width: 760px; }
.suggestions span { color: var(--text-tertiary); font-size: 12px; }
.index-meta {
  display: flex;
  align-items: center;
  justify-content: center;
  flex-wrap: wrap;
  gap: 7px 18px;
  margin-top: 20px;
  color: var(--text-tertiary);
  font-size: 11.5px;
}
.meta-item { display: inline-flex; align-items: center; gap: 6px; }
.meta-item strong { color: var(--text-secondary); font-weight: 600; font-variant-numeric: tabular-nums; }
.meta-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--text-tertiary); }
.meta-dot.source-ncm { background: #e60026; }
.meta-dot.source-qq { background: #31c27c; }
.meta-dot.source-am { background: #fa2d48; }
.meta-dot.source-spotify { background: #1db954; }
.chip {
  appearance: none;
  border: 1px solid var(--line);
  background: var(--panel);
  color: var(--text-secondary);
  border-radius: 999px;
  padding: 6px 12px;
  font-size: 12px;
  font-weight: 500;
  transition: border-color 0.18s, color 0.18s, background 0.18s, transform 0.18s;
}
.chip:hover { border-color: var(--accent); color: var(--accent); background: var(--accent-weak); transform: translateY(-1px); }

/* ---------- section heading ---------- */
.section-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 14px;
  flex-wrap: wrap;
  margin: 24px 0 18px;
}
.section-head h2 { margin: 0; font-size: 22px; font-weight: 680; letter-spacing: -0.02em; }
.section-meta { color: var(--text-secondary); font-size: 13px; }
.section-meta strong { color: var(--text); font-weight: 600; }
.results-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 16px; }
.load-more-row { display: flex; justify-content: center; margin: 26px 0 0; }

/* ---------- result cards ---------- */
.result-card {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 13px;
  padding: 20px 20px 18px;
  border-radius: var(--radius-lg);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--card-shadow);
  animation: rise 0.5s var(--ease) both;
  transition: transform 0.25s var(--ease), box-shadow 0.25s var(--ease), border-color 0.25s;
}
.result-card.no-animation { animation: none; }
.result-card:hover {
  transform: translateY(-3px);
  box-shadow: var(--card-shadow-hover);
  border-color: rgba(0, 113, 227, 0.24);
}
@keyframes rise { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: translateY(0); } }
.card-top { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; }
.source-switch { display: flex; align-items: center; gap: 5px; flex-wrap: wrap; }
.source-badge {
  appearance: none;
  border: 0;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 9px;
  border-radius: 999px;
  font-family: inherit;
  font-size: 11px;
  font-weight: 650;
  letter-spacing: 0.01em;
  background: var(--panel-muted);
  color: var(--text-secondary);
  transition: box-shadow 0.18s var(--ease), background 0.18s var(--ease);
}
.source-badge.active { box-shadow: inset 0 0 0 1.5px currentColor; }
.source-badge:not(button) { cursor: default; }
.source-badge svg { width: 12px; height: 12px; }
.source-badge.ncm { background: rgba(230, 0, 38, 0.1); color: #d60024; }
.source-badge.qq { background: rgba(49, 194, 124, 0.12); color: #1b9e5f; }
.source-badge.am { background: rgba(250, 45, 72, 0.1); color: #e52743; }
.source-badge.spotify { background: rgba(29, 185, 84, 0.12); color: #169c46; }
@media (prefers-color-scheme: dark) {
  .source-badge.ncm { color: #ff6b81; }
  .source-badge.qq { color: #4ade80; }
  .source-badge.am { color: #ff7a8c; }
  .source-badge.spotify { color: #4ade80; }
}
.match-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 9px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 550;
  color: var(--text-tertiary);
  background: var(--panel-muted);
  white-space: nowrap;
}
.card-title {
  margin: 0;
  font-size: 20px;
  line-height: 1.2;
  font-weight: 650;
  letter-spacing: -0.02em;
  overflow: hidden;
  text-overflow: ellipsis;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
}
.card-artists { margin: -4px 0 0; color: var(--text); font-size: 13.5px; font-weight: 500; }
.card-album { margin: -8px 0 0; color: var(--text-tertiary); font-size: 12.5px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.id-row { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.id-chip {
  appearance: none;
  border: 1px solid var(--line);
  background: var(--panel-soft);
  border-radius: 7px;
  padding: 3px 7px;
  font-family: var(--font-mono);
  font-size: 10.5px;
  color: var(--text-secondary);
  transition: border-color 0.18s, color 0.18s, background 0.18s;
}
.id-chip b { font-family: var(--font-sans); font-weight: 600; color: var(--text-tertiary); margin-right: 3px; }
.id-chip:hover { border-color: var(--accent); color: var(--accent); background: var(--accent-weak); }
.card-actions { display: flex; align-items: center; gap: 8px; margin-top: 2px; }
.card-actions .btn { flex: 1; }
.card-actions .btn-icon { flex: none; }
.card-footnote { display: flex; align-items: center; justify-content: space-between; gap: 8px; color: var(--text-tertiary); font-size: 11px; }
.path-text { font-family: var(--font-mono); font-size: 10.5px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 62%; }

/* ---------- empty / skeleton ---------- */
.empty-state {
  margin: 12px 0 0;
  padding: 52px 28px;
  border: 1px dashed var(--line-strong);
  border-radius: var(--radius-xl);
  background: var(--panel-soft);
  text-align: center;
}
.empty-icon {
  width: 54px;
  height: 54px;
  margin: 0 auto 14px;
  border-radius: 16px;
  display: grid;
  place-items: center;
  background: var(--panel-muted);
  color: var(--text-secondary);
}
.empty-icon svg { width: 26px; height: 26px; }
.empty-state h3 { margin: 0 0 6px; font-size: 16px; font-weight: 600; }
.empty-state p { margin: 0 auto; max-width: 460px; color: var(--text-secondary); font-size: 13px; }
.skeleton-card {
  height: 226px;
  border-radius: var(--radius-lg);
  border: 1px solid var(--line);
  background: var(--panel-soft);
  animation: pulse 1.4s ease-in-out infinite;
}
@keyframes pulse { 0%, 100% { opacity: 0.55; } 50% { opacity: 1; } }

/* ---------- sheet / preview ---------- */
.sheet-backdrop {
  position: fixed;
  inset: 0;
  z-index: 100;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px;
  background: rgba(0, 0, 0, 0.34);
  -webkit-backdrop-filter: blur(14px) saturate(120%);
  backdrop-filter: blur(14px) saturate(120%);
  opacity: 0;
  visibility: hidden;
  transition: opacity 0.28s var(--ease), visibility 0.28s;
}
.sheet-backdrop.open { opacity: 1; visibility: visible; }
.sheet {
  width: min(980px, 100%);
  max-height: min(88vh, 920px);
  display: flex;
  flex-direction: column;
  border-radius: var(--radius-xl);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--sheet-shadow);
  overflow: hidden;
  transform: translateY(18px) scale(0.985);
  transition: transform 0.34s var(--ease);
}
.sheet-backdrop.open .sheet { transform: translateY(0) scale(1); }
.sheet-head {
  display: flex;
  align-items: flex-start;
  gap: 16px;
  padding: 20px 22px 16px;
  border-bottom: 1px solid var(--line);
}
.sheet-heading { flex: 1; min-width: 0; }
.sheet-kicker { display: flex; align-items: center; gap: 8px; margin-bottom: 5px; }
.sheet-title { margin: 0; font-size: 21px; line-height: 1.2; font-weight: 680; letter-spacing: -0.02em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.sheet-sub { margin: 3px 0 0; color: var(--text-secondary); font-size: 12.5px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.sheet-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 12px 22px;
  border-bottom: 1px solid var(--line);
  background: var(--panel-soft);
}
.sheet-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.sheet-body { flex: 1; min-height: 0; overflow: auto; position: relative; }
.sheet-loading { display: grid; place-items: center; min-height: 330px; color: var(--text-secondary); font-size: 13px; gap: 14px; }
.spinner {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  border: 2.5px solid var(--line-strong);
  border-top-color: var(--accent);
  animation: spin 0.8s linear infinite;
}
@keyframes spin { to { transform: rotate(360deg); } }
.raw-view { padding: 18px 22px 24px; }
.raw-meta { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; margin-bottom: 10px; color: var(--text-tertiary); font-size: 11.5px; }
.raw-meta .dotsep { width: 3px; height: 3px; border-radius: 50%; background: var(--text-tertiary); }
.raw-code {
  margin: 0;
  padding: 18px;
  border-radius: var(--radius-md);
  background: var(--code-bg);
  color: var(--code-text);
  font: 12px/1.65 var(--font-mono);
  white-space: pre-wrap;
  word-break: break-word;
  max-height: 58vh;
  overflow: auto;
  tab-size: 2;
}
.visual-view { padding: 18px 18px 22px; }
#sheet-visual { padding: 18px; }
#sheet-visual .lyric-stage { border: 1px solid rgba(255, 255, 255, 0.06); }
.lyric-stage {
  border-radius: var(--radius-lg);
  background: var(--stage-bg);
  color: var(--stage-text);
  overflow: hidden;
  display: flex;
  flex-direction: column;
  height: min(64vh, 620px);
  min-height: 420px;
}
.stage-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 14px; padding: 20px 22px 8px; }
.stage-title { margin: 0; font-size: 24px; font-weight: 700; letter-spacing: -0.02em; }
.stage-artist { margin: 3px 0 0; color: rgba(255, 255, 255, 0.6); font-size: 13px; }
.stage-badge { display: inline-flex; align-items: center; gap: 6px; padding: 5px 10px; border-radius: 999px; background: rgba(255, 255, 255, 0.1); color: rgba(255, 255, 255, 0.72); font-size: 10.5px; font-weight: 600; white-space: nowrap; }
.lyrics-scroller {
  position: relative;
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 32px 28px 48px;
  scroll-behavior: smooth;
  scrollbar-width: thin;
  scrollbar-color: rgba(255, 255, 255, 0.18) transparent;
}
.lyrics-scroller::-webkit-scrollbar { width: 6px; }
.lyrics-scroller::-webkit-scrollbar-thumb { background: rgba(255, 255, 255, 0.16); border-radius: 999px; }
.lyric-line {
  padding: 10px 0;
  cursor: pointer;
  border-radius: 12px;
  transition: opacity 0.3s, transform 0.3s;
  opacity: 0.34;
}
.lyric-line:hover { opacity: 0.7; }
.lyric-line.active { opacity: 1; transform: translateY(-2px); }
.lyric-line.sung { opacity: 0.5; }
.lyric-main { margin: 0; font-size: clamp(19px, 2.4vw, 27px); line-height: 1.5; font-weight: 700; letter-spacing: -0.01em; }
.word { color: rgba(255, 255, 255, 0.4); transition: color 0.12s linear; }
.lyric-line.sung .word, .word.sung { color: rgba(255, 255, 255, 0.9); }
.word.active { color: #fff; }
.lyric-line.active .word { color: rgba(255, 255, 255, 0.55); }
.lyric-line.active .word.sung { color: rgba(255, 255, 255, 0.95); }
.lyric-line.active .word.active { color: #fff; }
.lyric-sub { margin: 3px 0 0; color: rgba(255, 255, 255, 0.42); font-size: 13px; font-weight: 500; line-height: 1.45; }
.lyric-roman { margin: 1px 0 0; color: rgba(255, 255, 255, 0.32); font-size: 11.5px; font-style: italic; }
.stage-player {
  display: flex;
  align-items: center;
  gap: 13px;
  padding: 14px 20px 18px;
  background: rgba(0, 0, 0, 0.2);
}
.play-btn {
  width: 44px;
  height: 44px;
  flex: none;
  border: 0;
  border-radius: 50%;
  display: grid;
  place-items: center;
  background: #fff;
  color: #111;
  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.3);
  transition: transform 0.18s var(--ease), background 0.18s;
}
.play-btn:hover { transform: scale(1.05); }
.play-btn svg { width: 18px; height: 18px; }
.time { color: rgba(255, 255, 255, 0.55); font: 11px/1 var(--font-mono); min-width: 36px; text-align: center; }
.scrub {
  appearance: none;
  -webkit-appearance: none;
  flex: 1;
  height: 4px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.2);
  outline: none;
  cursor: pointer;
}
.scrub::-webkit-slider-thumb {
  appearance: none;
  -webkit-appearance: none;
  width: 13px;
  height: 13px;
  border-radius: 50%;
  background: #fff;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.35);
}
.scrub::-moz-range-thumb { width: 13px; height: 13px; border: 0; border-radius: 50%; background: #fff; }
.stage-empty { padding: 60px 28px; text-align: center; color: rgba(255, 255, 255, 0.5); font-size: 13px; }

/* ---------- toast / dialog ---------- */
.toast-stack { position: fixed; left: 50%; bottom: 28px; transform: translateX(-50%); z-index: 200; display: flex; flex-direction: column; gap: 8px; align-items: center; pointer-events: none; width: min(92vw, 460px); }
.toast {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 11px 16px;
  border-radius: 999px;
  background: rgba(28, 28, 30, 0.92);
  color: #fff;
  font-size: 13px;
  font-weight: 500;
  box-shadow: 0 14px 34px rgba(0, 0, 0, 0.24);
  -webkit-backdrop-filter: blur(18px);
  backdrop-filter: blur(18px);
  animation: toast-in 0.28s var(--ease) both;
  max-width: 100%;
}
.toast svg { width: 15px; height: 15px; flex: none; }
.toast.success svg { color: #30d158; }
.toast.error svg { color: #ff453a; }
.toast.info svg { color: #64d2ff; }
.toast.leaving { animation: toast-out 0.22s var(--ease) both; }
@keyframes toast-in { from { opacity: 0; transform: translateY(10px) scale(0.97); } to { opacity: 1; transform: translateY(0) scale(1); } }
@keyframes toast-out { to { opacity: 0; transform: translateY(8px) scale(0.98); } }

.dialog-backdrop {
  position: fixed;
  inset: 0;
  z-index: 120;
  display: grid;
  place-items: center;
  padding: 24px;
  background: rgba(0, 0, 0, 0.32);
  -webkit-backdrop-filter: blur(12px);
  backdrop-filter: blur(12px);
  opacity: 0;
  visibility: hidden;
  transition: opacity 0.24s, visibility 0.24s;
}
.dialog-backdrop.open { opacity: 1; visibility: visible; }
.dialog {
  width: min(420px, 100%);
  padding: 24px;
  border-radius: 24px;
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--sheet-shadow);
  transform: scale(0.97);
  transition: transform 0.24s var(--ease);
}
.dialog-backdrop.open .dialog { transform: scale(1); }
.dialog-icon { width: 46px; height: 46px; border-radius: 14px; display: grid; place-items: center; background: var(--warning-weak); color: var(--warning); margin-bottom: 14px; }
.dialog-icon svg { width: 23px; height: 23px; }
.dialog h3 { margin: 0 0 7px; font-size: 17px; font-weight: 650; letter-spacing: -0.01em; }
.dialog p { margin: 0 0 20px; color: var(--text-secondary); font-size: 13px; line-height: 1.55; }
.dialog-actions { display: flex; gap: 9px; justify-content: flex-end; }

/* ---------- admin ---------- */
.admin-hero { display: flex; align-items: flex-end; justify-content: space-between; gap: 20px; flex-wrap: wrap; padding: 46px 0 24px; }
.admin-hero h1 { margin: 0 0 6px; font-size: clamp(30px, 4vw, 42px); line-height: 1.06; letter-spacing: -0.03em; font-weight: 700; }
.admin-hero p { margin: 0; color: var(--text-secondary); font-size: 13.5px; }
.admin-actions { display: flex; align-items: center; gap: 9px; flex-wrap: wrap; }
.stat-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 14px; margin-bottom: 18px; }
.stat-card {
  padding: 18px 18px 16px;
  border-radius: var(--radius-lg);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--card-shadow);
  min-width: 0;
}
.stat-label { display: flex; align-items: center; gap: 6px; color: var(--text-tertiary); font-size: 11.5px; font-weight: 600; letter-spacing: 0.01em; }
.stat-label svg { width: 13px; height: 13px; }
.stat-value { margin: 9px 0 3px; font-size: clamp(24px, 3vw, 32px); line-height: 1.1; font-weight: 680; letter-spacing: -0.03em; font-variant-numeric: tabular-nums; }
.stat-sub { color: var(--text-tertiary); font-size: 11.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.admin-grid { display: grid; grid-template-columns: minmax(0, 1.15fr) minmax(0, 0.85fr); gap: 18px; align-items: stretch; }
.admin-grid + .admin-grid { margin-top: 18px; }
.panel {
  padding: 20px 22px;
  border-radius: var(--radius-lg);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--card-shadow);
  min-width: 0;
}
.panel-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-bottom: 14px; }
.panel-head h2 { margin: 0; font-size: 15px; font-weight: 650; letter-spacing: -0.01em; }
.panel-head .hint { color: var(--text-tertiary); font-size: 11.5px; }
.info-list { display: flex; flex-direction: column; }
.info-row { display: flex; align-items: baseline; justify-content: space-between; gap: 16px; padding: 9px 0; border-bottom: 1px solid var(--line); font-size: 12.5px; }
.info-row:last-child { border-bottom: 0; }
.info-key { color: var(--text-tertiary); flex: none; }
.info-val { text-align: right; color: var(--text); font-family: var(--font-mono); font-size: 11.5px; word-break: break-all; min-width: 0; }
.info-val.sans { font-family: var(--font-sans); font-size: 12.5px; }
.info-val .muted { color: var(--text-tertiary); }
.info-val a { font-family: var(--font-sans); }
.job-banner {
  display: flex;
  align-items: center;
  gap: 13px;
  padding: 14px 16px;
  border-radius: var(--radius-md);
  background: var(--panel-soft);
  border: 1px solid var(--line);
  margin-bottom: 12px;
}
.job-icon { width: 36px; height: 36px; border-radius: 11px; display: grid; place-items: center; flex: none; background: var(--panel-muted); color: var(--text-secondary); }
.job-icon svg { width: 18px; height: 18px; }
.job-icon.running { background: var(--accent-weak); color: var(--accent); }
.job-icon.running svg { animation: spin 1.2s linear infinite; }
.job-icon.success { background: var(--success-weak); color: var(--success); }
.job-icon.failed { background: var(--danger-weak); color: var(--danger); }
.job-copy { flex: 1; min-width: 0; }
.job-title { font-size: 13px; font-weight: 600; }
.job-sub { color: var(--text-tertiary); font-size: 11.5px; margin-top: 2px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.job-pill { display: inline-flex; align-items: center; gap: 5px; padding: 4px 9px; border-radius: 999px; font-size: 10.5px; font-weight: 600; background: var(--panel-muted); color: var(--text-secondary); white-space: nowrap; }
.job-pill.running { background: var(--accent-weak); color: var(--accent); }
.job-pill.success { background: var(--success-weak); color: var(--success); }
.job-pill.failed { background: var(--danger-weak); color: var(--danger); }
.progress { height: 5px; border-radius: 999px; background: var(--panel-muted); overflow: hidden; margin: 2px 0 14px; }
.progress span { display: block; height: 100%; border-radius: 999px; background: var(--accent); width: 35%; transition: width 0.4s var(--ease); }
.progress.indeterminate span { animation: progress-slide 1.25s var(--ease) infinite; }
@keyframes progress-slide { from { transform: translateX(-110%); } to { transform: translateX(320%); } }
.source-bars { display: flex; flex-direction: column; gap: 11px; }
.source-bar { display: grid; grid-template-columns: 88px minmax(0, 1fr) 64px; align-items: center; gap: 12px; }
.source-bar .name { font-size: 12px; font-weight: 550; color: var(--text-secondary); }
.source-bar .track { height: 7px; border-radius: 999px; background: var(--panel-muted); overflow: hidden; }
.source-bar .fill { height: 100%; border-radius: 999px; background: var(--accent); transition: width 0.5s var(--ease); }
.source-bar .count { font: 11px/1 var(--font-mono); color: var(--text-tertiary); text-align: right; }
.schedule-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; margin-bottom: 14px; }
.schedule-toggle { grid-column: 1 / -1; flex-direction: row; align-items: center; justify-content: space-between; }
.schedule-source-field { grid-column: span 2; }
.schedule-actions { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; padding-top: 4px; }
.schedule-next { color: var(--text-tertiary); font-size: 11.5px; }
.schedule-next strong { color: var(--text); font-weight: 600; }
.panel-note { margin: 0; padding-top: 12px; color: var(--text-tertiary); font-size: 11.5px; line-height: 1.5; border-top: 1px solid var(--line); }
.log-panel { margin-top: 18px; }
.log-filters { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; margin-bottom: 12px; }
.log-filters .input { flex: 1 1 220px; min-width: 160px; }
.log-filters .select-wrap { flex: 0 0 auto; }
.log-filters .field-select { min-width: 118px; padding: 9px 32px 9px 12px; }
.log-table-wrap { overflow: auto; border: 1px solid var(--line); border-radius: var(--radius-md); }
.log-table { width: 100%; min-width: 720px; border-collapse: separate; border-spacing: 0; font-size: 12px; }
.log-table th {
  position: sticky;
  top: 0;
  z-index: 1;
  padding: 9px 12px;
  text-align: left;
  font-size: 10.5px;
  font-weight: 650;
  letter-spacing: 0.03em;
  color: var(--text-tertiary);
  background: var(--panel-soft);
  border-bottom: 1px solid var(--line);
  white-space: nowrap;
}
.log-table td { padding: 9px 12px; border-bottom: 1px solid var(--line); vertical-align: top; }
.log-table tbody tr:last-child td { border-bottom: 0; }
.log-table tbody tr:hover td { background: var(--panel-muted); }
.log-time { color: var(--text-secondary); white-space: nowrap; font: 11px/1.45 var(--font-mono); }
.log-method { color: var(--text-secondary); font: 10.5px/1.4 var(--font-mono); font-weight: 650; }
.log-path { color: var(--text); font: 11px/1.45 var(--font-mono); word-break: break-all; }
.log-query { display: block; max-width: 520px; margin-top: 2px; color: var(--text-tertiary); font: 10px/1.4 var(--font-mono); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.log-ip { color: var(--text-secondary); font: 11px/1.45 var(--font-mono); white-space: nowrap; }
.log-status { display: inline-flex; align-items: center; padding: 3px 7px; border-radius: 999px; font: 10.5px/1.3 var(--font-mono); font-weight: 650; }
.log-status.ok { background: var(--success-weak); color: var(--success); }
.log-status.bad { background: var(--danger-weak); color: var(--danger); }
.log-duration { color: var(--text-secondary); font: 11px/1.45 var(--font-mono); white-space: nowrap; }
.log-duration.slow { color: var(--warning); }
.log-empty { padding: 34px 16px !important; color: var(--text-tertiary); text-align: center; }
.log-footer { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin-top: 12px; color: var(--text-tertiary); font-size: 11.5px; }
.log-pager { display: flex; gap: 8px; }
.admin-footer { display: flex; align-items: center; justify-content: space-between; gap: 14px; flex-wrap: wrap; margin-top: 24px; color: var(--text-tertiary); font-size: 11.5px; }
.live-dot { display: inline-block; width: 6px; height: 6px; border-radius: 50%; background: var(--success); margin-right: 6px; box-shadow: 0 0 0 3px var(--success-weak); }

/* login */
.login-wrap { position: relative; z-index: 1; min-height: calc(100vh - 62px); display: grid; place-items: center; padding: 48px 24px; }
.login-card {
  width: min(430px, 100%);
  padding: 34px 32px 28px;
  border-radius: var(--radius-xl);
  background: var(--panel);
  border: 1px solid var(--line);
  box-shadow: var(--shadow-sheet, var(--card-shadow));
  text-align: center;
}
.login-mark { width: 54px; height: 54px; margin: 0 auto 18px; border-radius: 16px; display: grid; place-items: center; color: #fff; background: var(--accent); box-shadow: 0 10px 26px rgba(0, 113, 227, 0.24); }
.login-mark svg { width: 25px; height: 25px; }
.login-card h1 { margin: 0 0 20px; font-size: 24px; font-weight: 680; letter-spacing: -0.02em; }
.login-form { display: flex; flex-direction: column; gap: 12px; text-align: left; }
.login-form .input { padding: 13px 14px; font-size: 15px; }
.login-error { min-height: 18px; color: var(--danger); font-size: 12px; padding: 0 2px; }
.shake { animation: shake 0.36s var(--ease); }
@keyframes shake { 20%, 60% { transform: translateX(-5px); } 40%, 80% { transform: translateX(5px); } }

/* ---------- docs ---------- */
.docs-hero { padding: 46px 0 26px; }
.docs-hero h1 { margin: 0 0 8px; font-size: clamp(30px, 4.4vw, 46px); line-height: 1.06; letter-spacing: -0.032em; font-weight: 700; }
.docs-hero p { margin: 0; max-width: 640px; color: var(--text-secondary); font-size: 14px; }
.docs-toolbar {
  position: sticky;
  top: 62px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 12px 0;
  margin-bottom: 18px;
  background: var(--bg);
  border-bottom: 1px solid var(--line);
}
.docs-toolbar .toolbar-right { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.docs-layout { display: grid; grid-template-columns: 220px minmax(0, 1fr); gap: 46px; align-items: start; padding-bottom: 90px; }
.docs-layout.source-mode { grid-template-columns: minmax(0, 1fr); }
.docs-toc { position: sticky; top: 132px; max-height: calc(100vh - 160px); overflow: auto; padding-right: 8px; scrollbar-width: thin; }
.docs-toc-title { margin: 0 0 10px; color: var(--text-tertiary); font-size: 10.5px; font-weight: 700; letter-spacing: 0.08em; text-transform: uppercase; }
.docs-toc-list { display: flex; flex-direction: column; gap: 1px; border-left: 1px solid var(--line); }
.docs-toc-list a { display: block; padding: 5px 0 5px 13px; color: var(--text-secondary); font-size: 12px; line-height: 1.4; text-decoration: none; border-left: 2px solid transparent; margin-left: -1px; transition: color 0.18s, border-color 0.18s; }
.docs-toc-list a:hover { color: var(--text); }
.docs-toc-list a.active { color: var(--accent); border-left-color: var(--accent); font-weight: 550; }
.docs-toc-list a.depth-3 { padding-left: 24px; font-size: 11.5px; color: var(--text-tertiary); }
.docs-toc-list a.depth-3.active { color: var(--accent); }
.docs-content { min-width: 0; }
.markdown-body { color: var(--text); font-size: 15px; line-height: 1.75; letter-spacing: -0.003em; }
.markdown-body > :first-child { margin-top: 0; }
.markdown-body h1 { margin: 0 0 22px; font-size: 34px; line-height: 1.12; letter-spacing: -0.03em; font-weight: 700; }
.markdown-body h2 { margin: 46px 0 14px; padding-top: 8px; font-size: 25px; line-height: 1.2; letter-spacing: -0.022em; font-weight: 680; scroll-margin-top: 130px; }
.markdown-body h3 { margin: 30px 0 10px; font-size: 18px; line-height: 1.3; letter-spacing: -0.01em; font-weight: 650; scroll-margin-top: 130px; }
.markdown-body h4 { margin: 24px 0 8px; font-size: 15.5px; font-weight: 650; scroll-margin-top: 130px; }
.markdown-body p { margin: 0 0 14px; color: var(--text); }
.markdown-body ul, .markdown-body ol { margin: 0 0 16px; padding-left: 24px; }
.markdown-body li { margin: 4px 0; padding-left: 2px; }
.markdown-body li::marker { color: var(--text-tertiary); }
.markdown-body strong { font-weight: 650; }
.markdown-body a { color: var(--accent); text-underline-offset: 2px; }
.markdown-body hr { border: 0; height: 1px; background: var(--line); margin: 34px 0; }
.markdown-body blockquote { margin: 18px 0; padding: 13px 18px; border-left: 3px solid var(--accent); border-radius: 0 12px 12px 0; background: var(--accent-weak); color: var(--text-secondary); }
.markdown-body blockquote p:last-child { margin-bottom: 0; }
.markdown-body code { font-family: var(--font-mono); font-size: 0.88em; padding: 2px 5px; border-radius: 5px; background: var(--panel-muted); color: var(--text); }
.markdown-body .code-block { margin: 18px 0 22px; border-radius: var(--radius-md); overflow: hidden; background: var(--code-bg); border: 1px solid rgba(255, 255, 255, 0.04); }
.markdown-body .code-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 8px 12px 8px 14px; border-bottom: 1px solid rgba(255, 255, 255, 0.07); }
.markdown-body .code-lang { color: rgba(255, 255, 255, 0.44); font: 10.5px/1 var(--font-mono); letter-spacing: 0.06em; text-transform: uppercase; }
.markdown-body .code-copy { appearance: none; border: 0; background: rgba(255, 255, 255, 0.08); color: rgba(255, 255, 255, 0.65); border-radius: 6px; padding: 4px 8px; font-size: 10.5px; font-weight: 550; }
.markdown-body .code-copy:hover { background: rgba(255, 255, 255, 0.14); color: #fff; }
.markdown-body .code-block pre { margin: 0; padding: 14px 16px 16px; overflow: auto; color: var(--code-text); font: 12px/1.65 var(--font-mono); }
.markdown-body .code-block code { padding: 0; background: none; color: inherit; font-size: inherit; }
.markdown-body table { width: 100%; border-collapse: separate; border-spacing: 0; margin: 18px 0 24px; border: 1px solid var(--line); border-radius: var(--radius-md); overflow: hidden; font-size: 13px; }
.markdown-body thead th { background: var(--panel-soft); color: var(--text-secondary); font-weight: 600; text-align: left; font-size: 11.5px; letter-spacing: 0.01em; }
.markdown-body th, .markdown-body td { padding: 9px 13px; border-bottom: 1px solid var(--line); vertical-align: top; }
.markdown-body tbody tr:last-child td { border-bottom: 0; }
.markdown-body tbody tr:nth-child(even) td { background: rgba(0, 0, 0, 0.012); }
@media (prefers-color-scheme: dark) { .markdown-body tbody tr:nth-child(even) td { background: rgba(255, 255, 255, 0.02); } }
.markdown-body table code { white-space: nowrap; }
.markdown-body .heading-anchor { margin-left: 8px; opacity: 0; color: var(--text-tertiary); font-weight: 400; text-decoration: none; }
.markdown-body h2:hover .heading-anchor, .markdown-body h3:hover .heading-anchor { opacity: 1; }
.markdown-source {
  margin: 0;
  padding: 24px;
  border-radius: var(--radius-lg);
  background: var(--code-bg);
  color: var(--code-text);
  font: 12.5px/1.7 var(--font-mono);
  white-space: pre-wrap;
  word-break: break-word;
  border: 1px solid rgba(255, 255, 255, 0.05);
}

/* ---------- footer ---------- */
.site-footer {
  position: relative;
  z-index: 1;
  border-top: 1px solid var(--line);
  padding: 26px 0 34px;
  color: var(--text-tertiary);
  font-size: 11.5px;
}
.footer-inner { display: flex; align-items: center; justify-content: space-between; gap: 14px; flex-wrap: wrap; }
.footer-links { display: flex; align-items: center; gap: 16px; flex-wrap: wrap; }
.footer-links a { color: var(--text-tertiary); }
.footer-links a:hover { color: var(--text); }

/* ---------- responsive ---------- */
@media (max-width: 980px) {
  .results-grid { grid-template-columns: minmax(0, 1fr); }
  .stat-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .admin-grid { grid-template-columns: minmax(0, 1fr); }
  .docs-layout { grid-template-columns: minmax(0, 1fr); gap: 20px; }
  .docs-toc { position: static; max-height: none; display: none; }
}
@media (max-width: 720px) {
  .header-inner { padding: 0 16px; gap: 10px; height: 58px; }
  .brand-text span { display: none; }
  .nav-tab { padding: 7px 10px; font-size: 12px; }
  .header-actions .status-pill { display: none; }
  .container { padding: 0 18px; }
  .page-pad { padding-top: 30px; padding-bottom: 70px; }
  .hero { padding: 38px 0 22px; }
  .hero h1 { font-size: 40px; }
  .search-card { border-radius: 22px; padding: 11px; }
  .search-field { padding-left: 13px; }
  .search-field input { font-size: 16px; }
  .search-field kbd { display: none; }
  .search-options { gap: 10px; }
  .search-options .id-field, .search-options .token-field { flex: 1 1 100%; }
  .section-head { margin-top: 18px; }
  .result-card { padding: 18px; border-radius: 18px; }
  .sheet-backdrop { padding: 0; align-items: flex-end; }
  .sheet { width: 100%; max-height: 94vh; height: 94vh; border-radius: 24px 24px 0 0; border-bottom: 0; }
  .sheet-head { padding: 16px 16px 12px; }
  .sheet-title { font-size: 18px; }
  .sheet-toolbar { padding: 10px 16px; }
  .sheet-toolbar .segmented { flex: 1; }
  .sheet-toolbar .segmented button { flex: 1; }
  .sheet-actions .btn span { display: none; }
  .sheet-actions .btn { padding: 9px 12px; }
  .raw-view { padding: 14px 14px 20px; }
  .visual-view { padding: 12px; }
  #sheet-visual { padding: 12px; min-height: 100%; display: flex; flex-direction: column; }
  #sheet-visual .lyric-stage { flex: 1; height: auto; min-height: 0; }
  #sheet-visual .lyrics-scroller { flex: 1; min-height: 0; height: auto; }
  .lyrics-scroller { padding: 24px 18px 36px; height: 320px; }
  .stage-head { padding: 16px 16px 6px; }
  .stage-title { font-size: 20px; }
  .stage-player { padding: 12px 14px 16px; }
  .docs-toolbar { top: 58px; }
  .admin-hero { padding-top: 32px; }
  .stat-grid { gap: 10px; }
  .stat-card { padding: 15px; }
  .panel { padding: 17px; }
  .schedule-grid { grid-template-columns: minmax(0, 1fr); }
  .schedule-source-field { grid-column: 1 / -1; }
  .login-card { padding: 28px 22px 24px; }
  .info-row { flex-direction: column; gap: 2px; }
  .info-val { text-align: left; }
  .markdown-body h2 { font-size: 22px; }
  .markdown-body table { display: block; overflow-x: auto; white-space: nowrap; }
}
@media (max-width: 460px) {
  .nav-tab { padding: 6px 8px; }
  .brand-text strong { font-size: 13.5px; }
  .stat-grid { grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); }
  .stat-value { font-size: 24px; }
  .toast-stack { bottom: 18px; }
}
@media (prefers-reduced-motion: reduce) {
  html { scroll-behavior: auto; }
  *, *::before, *::after { animation-duration: 0.001ms !important; animation-iteration-count: 1 !important; transition-duration: 0.001ms !important; }
}

/* ---------- kit: login + shared surfaces ---------- */
.login-remember { display: flex; align-items: center; gap: 8px; font-size: 12.5px; color: var(--text-secondary); padding: 2px; cursor: pointer; }
.panel-head .hint { text-align: right; }
.stack { display: grid; gap: 16px; }
.row-between { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
.btn svg { width: 14px; height: 14px; }
.btn-quiet { background: var(--panel-soft); border: 1px solid var(--line); color: var(--text-secondary); }
.btn-quiet:hover { border-color: var(--line-strong); color: var(--text); }
.btn:disabled { opacity: 0.45; cursor: not-allowed; }
.kv-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; }
.kv { padding: 12px 14px; border-radius: var(--radius-md); background: var(--panel-soft); border: 1px solid var(--line); }
.kv dt { margin: 0 0 4px; font-size: 11px; font-weight: 600; letter-spacing: 0.02em; color: var(--text-tertiary); }
.kv dd { margin: 0; font-size: 13.5px; font-weight: 550; color: var(--text); overflow-wrap: anywhere; }
.mono { font-family: var(--font-mono); }
.muted { color: var(--text-tertiary); }

/* ---------- form controls: source badges ---------- */
.source-badge { position: relative; }
.source-badge input { position: absolute; opacity: 0; width: 1px; height: 1px; }
.badge-box { width: 14px; height: 14px; border: 1.5px solid currentColor; border-radius: 4px; display: inline-flex; align-items: center; justify-content: center; opacity: 0.6; transition: background 0.16s, opacity 0.16s; flex: none; }
.badge-box::after { content: ""; width: 8px; height: 4px; border-left: 2px solid #fff; border-bottom: 2px solid #fff; transform: rotate(-45deg) scale(0.6); opacity: 0; transition: opacity 0.12s, transform 0.12s; margin-top: -2px; }
.source-badge input:checked + .badge-box { background: currentColor; opacity: 1; }
.source-badge input:checked + .badge-box::after { opacity: 1; transform: rotate(-45deg) scale(1); }
.source-badge input:focus-visible + .badge-box { box-shadow: 0 0 0 3px var(--accent-weak); }
''';

/// A tiny icon set. Keeping the paths inline means no icon font, no CDN and no
/// flash of missing glyphs.
const Map<String, String> uiIcons = {
  'search':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.6-3.6"/></svg>',
  'music':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18V5l10-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="16" cy="16" r="3"/></svg>',
  'play':
      '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M8 5.5v13a1 1 0 0 0 1.53.85l10-6.5a1 1 0 0 0 0-1.7l-10-6.5A1 1 0 0 0 8 5.5Z"/></svg>',
  'pause':
      '<svg viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1.5"/><rect x="14" y="5" width="4" height="14" rx="1.5"/></svg>',
  'copy':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="11" height="11" rx="2.5"/><path d="M15 9V6.5A2.5 2.5 0 0 0 12.5 4h-6A2.5 2.5 0 0 0 4 6.5v6A2.5 2.5 0 0 0 6.5 15H9"/></svg>',
  'download':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11"/><path d="m7.5 10.5 4.5 4.5 4.5-4.5"/><path d="M5 19h14"/></svg>',
  'close':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="m6 6 12 12M18 6 6 18"/></svg>',
  'chevron':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m6 9 6 6 6-6"/></svg>',
  'check':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m4.5 12.5 5 5 10-11"/></svg>',
  'alert':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4 2.8 20h18.4L12 4Z"/><path d="M12 9v5"/><path d="M12 17.4v.1"/></svg>',
  'info':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M12 11v5"/><path d="M12 7.6v.1"/></svg>',
  'lock':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect x="4.5" y="10" width="15" height="10.5" rx="3"/><path d="M8 10V7.5a4 4 0 0 1 8 0V10"/><path d="M12 14v2.5"/></svg>',
  'refresh':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M20 11a8 8 0 1 0-2.34 5.66"/><path d="M20 4v7h-7"/></svg>',
  'database':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="5.5" rx="8" ry="3"/><path d="M4 5.5v6c0 1.66 3.58 3 8 3s8-1.34 8-3v-6"/><path d="M4 11.5v6c0 1.66 3.58 3 8 3s8-1.34 8-3v-6"/></svg>',
  'layers':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m12 3 9 5-9 5-9-5 9-5Z"/><path d="m3 13 9 5 9-5"/></svg>',
  'clock':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/></svg>',
  'server':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3.5" y="4" width="17" height="6.5" rx="2"/><rect x="3.5" y="13.5" width="17" height="6.5" rx="2"/><path d="M7 7.2h.01M7 16.7h.01"/></svg>',
  'logout':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M14 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2v-2"/><path d="M9 12h11"/><path d="m17 8.5 3.5 3.5-3.5 3.5"/></svg>',
  'external':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M14 4h6v6"/><path d="M20 4 11 13"/><path d="M18 14v4.5a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4.5"/></svg>',
  'code':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m8.5 7.5-4 4.5 4 4.5"/><path d="m15.5 7.5 4 4.5-4 4.5"/></svg>',
  'eye':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"/><circle cx="12" cy="12" r="3"/></svg>',
  'sparkle':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v4M12 17v4M3 12h4M17 12h4"/><path d="m6.3 6.3 2.4 2.4M15.3 15.3l2.4 2.4M17.7 6.3l-2.4 2.4M8.7 15.3l-2.4 2.4"/></svg>',
  'arrow':
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m14 7 5 5-5 5"/></svg>',
};

String uiIcon(String name) => uiIcons[name] ?? '';

/// One navigation entry. Each service declares its own [navTabs].
class NavTab {
  const NavTab(this.key, this.href, this.label);

  final String key;
  final String href;
  final String label;
}

/// EDIT PER SERVICE: navigation tabs, in display order. Keys are matched
/// against the `active` argument of [renderHeader].
const List<NavTab> navTabs = [
  NavTab('home', '/', '搜索'),
  NavTab('jobs', '/jobs', '任务'),
  NavTab('docs', '/docs', '文档'),
  NavTab('logs', '/logs', '日志'),
];

String renderHeader({required String active, String trailing = ''}) {
  final tabs = navTabs.map((tab) {
    final selected = tab.key == active;
    return '<a class="nav-tab${selected ? ' active' : ''}" href="${tab.href}"'
        '${selected ? ' aria-current="page"' : ''}>${tab.label}</a>';
  }).join();

  return '''
<header class="site-header">
  <div class="header-inner">
    <a class="brand" href="/" aria-label="$serviceTitle API">
      <span class="brand-mark">
        <svg viewBox="0 0 64 64" fill="none" aria-hidden="true">
          <g stroke="currentColor" stroke-width="5" stroke-linecap="round" stroke-linejoin="round">
            <path d="M16 37v6.5a4.5 4.5 0 0 0 4.5 4.5h23a4.5 4.5 0 0 0 4.5-4.5V37"/>
            <path d="M32 16v16"/>
            <path d="M24.5 25.5l7.5 7.5 7.5-7.5"/>
          </g>
        </svg>
      </span>
      <span class="brand-text"><strong>$serviceTitle</strong><span>$serviceSubtitle</span></span>
    </a>
    <nav class="nav-tabs" aria-label="主导航">$tabs</nav>
    <div class="header-spacer"></div>
    <div class="header-actions">$trailing</div>
  </div>
</header>
''';
}

String renderFooter() => '''
<footer class="site-footer">
  <div class="container footer-inner">
    <span>$serviceTitle · $serviceVersion</span>
    <nav class="footer-links" aria-label="页脚链接">
      <a href="/docs">接口文档</a>
      <a href="/health">运行状态</a>
    </nav>
  </div>
</footer>
''';

/// Served as `/assets/favicon.svg`.
const String faviconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
  <rect width="64" height="64" rx="16" fill="#0071e3"/>
  <g fill="none" stroke="#fff" stroke-width="4.4" stroke-linecap="round" stroke-linejoin="round">
    <path d="M16 37v6.5a4.5 4.5 0 0 0 4.5 4.5h23a4.5 4.5 0 0 0 4.5-4.5V37"/>
    <path d="M32 16v16"/>
    <path d="M24.5 25.5l7.5 7.5 7.5-7.5"/>
  </g>
</svg>
''';

