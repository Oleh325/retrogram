'use strict';

// Escaping and the page layout. Views are plain functions that return
// strings, and every value from a user or Telegram goes through esc().

const fs = require('node:fs');
const path = require('node:path');
const { VERSION } = require('../version');

const PUBLIC_DIR = path.join(__dirname, '..', '..', 'public');

// URL of a file in public/ with its last-modified time in the query string:
// any change gives a new URL, so phones fetch it right away and can cache
// each version for a long time.
function asset(url) {
  let stamp = VERSION;
  try {
    stamp = Math.floor(fs.statSync(path.join(PUBLIC_DIR, url.replace(/^\/static\//, ''))).mtimeMs).toString(36);
  } catch (e) { /* keep the app version */ }
  return url + '?v=' + stamp;
}

function esc(value) {
  return String(value == null ? '' : value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Tagged template: interpolated values are escaped unless wrapped in raw().
function html(strings) {
  let out = strings[0];
  for (let i = 1; i < arguments.length; i++) {
    const v = arguments[i];
    out += (v && v.__raw !== undefined ? v.__raw : Array.isArray(v) ? v.map(rawOf).join('') : esc(v));
    out += strings[i];
  }
  return raw(out);
}

function rawOf(v) {
  return v && v.__raw !== undefined ? v.__raw : esc(v);
}

function raw(s) {
  return { __raw: String(s), toString: function () { return this.__raw; } };
}

function csrfField(token) {
  return html`<input type="hidden" name="_csrf" value="${token}">`;
}

// opts: { title, platform, body, scripts?: [paths], back?: { href, label },
//         action?: { href, label, id } (header text button on the right, iOS 3 only),
//         right?: raw markup for the right of the header (e.g. an avatar),
//         left?: raw markup for the left of the header (instead of back),
//         after?: raw markup after the content (e.g. the sidebar),
//         subtitle?: second line under the title (chat status), bodyClass?: string, footer?: bool,
//         titleHref?: the title (and the right-hand picture) link here (chat info) }
// Tells the server the phone's time zone (views/time.js, 1.0.2): its UTC
// offset (minutes east) at the start of 2013 (Telegram began in August
// 2013, so no message is older), then every change up to a year ahead
// (daylight saving), found week by week and then to the second. Done once
// a day (remembered in localStorage; private browsing has none, so then on
// every page): about 1,500 offset lookups. ES5 (Safari 6).
const TZ_SCRIPT = '<script type="text/javascript">(function () {' +
  'var n = new Date().getTime(), day = String(Math.floor(n / 864e5) - new Date().getTimezoneOffset());' +
  'try { if (localStorage.rgTzDay === day && /(^|; )rg_tz=/.test(document.cookie)) return; } catch (e) {}' +
  'function o(t) { return -new Date(t).getTimezoneOffset(); }' +
  'var W = 6048e5, s = Date.UTC(2013, 0, 1), p = o(s), v = (s / 1e3) + "." + p;' +
  'for (var t = s + W; t <= n + 31556952e3; t += W) {' +
  'var q = o(t); if (q === p) continue;' +
  'var a = t - W, b = t;' +
  'while (b - a > 1e3) { var m = Math.floor((a + b) / 2e3) * 1e3; if (m <= a) break; if (o(m) === p) a = m; else b = m; }' +
  'v += "_" + (b / 1e3) + "." + q; p = q; }' +
  'document.cookie = "rg_tz=" + v + "; path=/; max-age=31536000; secure; samesite=lax";' +
  'try { localStorage.rgTzDay = day; } catch (e) {}' +
  '})();</script>';

function layout(opts) {
  const scripts = (opts.scripts || []).map(function (src) {
    return html`<script type="text/javascript" src="${asset(src)}"></script>`;
  });
  return '<!DOCTYPE html>\n' + html`<html class="${opts.platform}">
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8">
<meta name="referrer" content="never">
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
<title>${opts.title} - Retrogram</title>
<link rel="stylesheet" type="text/css" href="${asset('/static/style.css')}">
${raw(TZ_SCRIPT)}
</head>
<body class="${opts.bodyClass || ''}" ontouchstart="">
<div id="header">${opts.back ? html`<a href="${opts.back.href}" class="back"><span>${opts.back.label}</span></a>` : ''}${opts.left || ''}${opts.subtitle !== undefined ? html`<h1 class="with-sub${opts.subtitle ? '' : ' no-sub'}">${opts.titleHref ? html`<a href="${opts.titleHref}" class="h-link">` : ''}<span class="h-title">${opts.title}</span><span class="h-sub" id="chat-status">${opts.subtitle}</span>${opts.titleHref ? html`</a>` : ''}</h1>` : html`<h1>${opts.title}</h1>`}${opts.action ? html`<a href="${opts.action.href}" class="action" id="${opts.action.id || ''}">${opts.action.label}</a>` : ''}${opts.right ? html`<span class="header-right">${opts.titleHref ? html`<a href="${opts.titleHref}">${opts.right}</a>` : opts.right}</span>` : ''}</div>
<div id="content">
${opts.body}
</div>
${opts.after || ''}
${opts.footer ? html`<div id="footer">Retrogram ${VERSION}</div>` : ''}
${scripts}
</body>
</html>
`.__raw;
}

module.exports = { esc, html, raw, csrfField, layout };
