'use strict';

const { html, csrfField, layout } = require('./html');
const { previewText } = require('./content');
const { shortLabel } = require('./time');

const PREVIEW_MAX = 80;

function shorten(s) {
  s = String(s).replace(/\s+/g, ' ').trim();
  return s.length > PREVIEW_MAX ? s.slice(0, PREVIEW_MAX - 1) + '…' : s;
}

// Just the list markup: used in the page and by the poller.
function chatListItems(chats, loaded) {
  if (chats.length === 0) {
    return html`<li class="empty">${loaded ? 'No chats.' : 'Loading chats...'}</li>`;
  }
  return html`${chats.map(function (c) {
    const msg = c.last_message;
    return html`<li class="chat"><a href="/chat/${c.id}#bottom">
<span class="time">${shortLabel(msg && msg.date)}</span>
${c.unread_count > 0 ? html`<span class="badge">${c.unread_count > 999 ? '999+' : c.unread_count}</span>` : ''}
<span class="title">${c.title || 'Deleted account'}</span>
<span class="preview">${shorten(previewText(msg))}</span>
</a></li>`;
  })}`;
}

function chatsPage(platform, csrf, chats, loaded, version, gate) {
  return layout({
    title: 'Chats',
    platform: platform,
    footer: true,
    scripts: ['/static/app.js'],
    body: html`
<ul id="live" class="list" data-poll="/chats/list" data-version="${version}">${chatListItems(chats, loaded)}</ul>
<form method="post" action="/tg/logout" class="panel subtle" onsubmit="return confirm('Log out? Your session will be deleted from this server.');">
  ${csrfField(csrf)}
  <input type="submit" class="button danger" value="Log out">
</form>
${gate ? html`<form method="post" action="/lock" class="panel subtle">
  ${csrfField(csrf)}
  <input type="submit" class="button secondary" value="Lock Retrogram">
</form>` : ''}`
  });
}

module.exports = { chatsPage, chatListItems };
