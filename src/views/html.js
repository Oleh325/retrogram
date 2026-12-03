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
