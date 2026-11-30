'use strict';

const { html, csrfField, layout } = require('./html');

const PREVIEW_MAX = 80;

function preview(msg) {
  if (!msg || !msg.content) return '';
  const c = msg.content;
  const caption = c.caption && c.caption.text ? ' ' + c.caption.text : '';
  switch (c._) {
    case 'messageText': return c.text.text;
    case 'messagePhoto': return '[Photo]' + caption;
    case 'messageVideo': return '[Video]' + caption;
    case 'messageAnimation': return '[GIF]' + caption;
    case 'messageDocument': return '[File] ' + (c.document ? c.document.file_name : '') + caption;
    case 'messageAudio': return '[Audio]' + caption;
    case 'messageVoiceNote': return '[Voice message]';
    case 'messageVideoNote': return '[Video message]';
    case 'messageSticker': return '[Sticker] ' + (c.sticker ? c.sticker.emoji : '');
    case 'messageContact': return '[Contact]';
    case 'messageLocation': return '[Location]';
    case 'messageVenue': return '[Venue]';
    case 'messagePoll': return '[Poll] ' + (c.poll && c.poll.question ? c.poll.question.text : '');
    case 'messageCall': return '[Call]';
    default: return '[Message]';
  }
}

function shorten(s) {
  s = String(s).replace(/\s+/g, ' ').trim();
  return s.length > PREVIEW_MAX ? s.slice(0, PREVIEW_MAX - 1) + '…' : s;
}

function timeLabel(unix) {
  if (!unix) return '';
  const d = new Date(unix * 1000);
  const now = new Date();
  const pad = function (n) { return n < 10 ? '0' + n : String(n); };
  if (d.toDateString() === now.toDateString()) return pad(d.getHours()) + ':' + pad(d.getMinutes());
  return pad(d.getDate()) + '.' + pad(d.getMonth() + 1) + (d.getFullYear() === now.getFullYear() ? '' : '.' + String(d.getFullYear()).slice(2));
}

// Just the list markup: used in the page and by the poller.
function chatListItems(chats, loaded) {
  if (chats.length === 0) {
    return html`<li class="empty">${loaded ? 'No chats.' : 'Loading chats...'}</li>`;
  }
  return html`${chats.map(function (c) {
    const msg = c.last_message;
    return html`<li class="chat">
<span class="time">${timeLabel(msg && msg.date)}</span>
${c.unread_count > 0 ? html`<span class="badge">${c.unread_count > 999 ? '999+' : c.unread_count}</span>` : ''}
<span class="title">${c.title || 'Deleted account'}</span>
<span class="preview">${shorten(preview(msg))}</span>
</li>`;
  })}`;
}

function chatsPage(platform, csrf, chats, loaded, version, gate) {
  return layout({
    title: 'Chats',
    platform: platform,
    scripts: ['/static/app.js'],
    body: html`
<ul id="chat-list" class="list" data-poll="/chats/list" data-version="${version}">${chatListItems(chats, loaded)}</ul>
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
