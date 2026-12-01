'use strict';

// Search results for the chat list: matching chats (by name), then matching
// messages from all chats. A message opens its chat at that message.
// The same markup is the XHR fragment (search as you type) and part of the
// /search page (without JavaScript).

const { html, raw, esc, layout } = require('./html');
const { previewText, mediaPreview } = require('./content');
const { shortLabel } = require('./time');
const { avatar, savedMessagesAvatar, chatPhoto } = require('./avatar');
const { chatRow, searchBar } = require('./chats');

const SNIPPET = 90;

function messageLine(m) {
  const media = mediaPreview(m);
  return String(media ? media.text : previewText(m)).replace(/\s+/g, ' ').trim();
}

// The part of `text` around the first match, with the matches in bold.
function snippet(text, query) {
  const lower = text.toLowerCase();
  const q = query.toLowerCase();
  let start = 0;
  const at = q ? lower.indexOf(q) : -1;
  if (at > 30) start = at - 30;
  let part = text.slice(start, start + SNIPPET);
  const prefix = start > 0 ? '…' : '';
  const suffix = start + SNIPPET < text.length ? '…' : '';
  if (!q) return esc(prefix + part + suffix);
  let out = '';
  let i = 0;
  const partLower = part.toLowerCase();
  for (let j = partLower.indexOf(q); j !== -1; j = partLower.indexOf(q, i)) {
    out += esc(part.slice(i, j)) + '<b>' + esc(part.slice(j, j + q.length)) + '</b>';
    i = j + q.length;
  }
  out += esc(part.slice(i));
  return esc(prefix) + out + esc(suffix);
}

function messageRow(m, chat, peers, query) {
  const saved = peers.isSavedMessages(chat);
  const who = m.is_outgoing ? 'You' : peers.senderName(m).split(' ')[0];
  const showWho = m.is_outgoing || (chat.type && chat.type._ !== 'chatTypePrivate');
  return html`<li class="chat result"><a href="/chat/${chat.id}?at=${m.id}">
${saved ? savedMessagesAvatar() : avatar(chat.title, chat.accent_color_id, chat.id, '', chatPhoto(chat))}
<span class="row-body">
<span class="row-top"><span class="time">${shortLabel(m.date)}</span><span class="title">${saved ? 'Saved Messages' : (chat.title || 'Deleted account')}</span></span>
<span class="row-bottom"><span class="preview">${showWho ? html`<span class="who">${who}: </span>` : ''}${raw(snippet(messageLine(m), query))}</span></span>
</span>
</a></li>`;
}

// Rows for one page of message results, plus "More results" if there are more.
function messageRows(found, query, peers, getChat) {
  const rows = found.messages.map(function (m) {
    const chat = getChat(m.chat_id);
    return chat ? messageRow(m, chat, peers, query) : '';
  });
  const more = found.nextOffset
    ? html`<li class="more-results"><a href="/search?q=${encodeURIComponent(query)}&amp;offset=${encodeURIComponent(found.nextOffset)}" data-offset="${found.nextOffset}">More results</a></li>`
    : '';
  return html`${rows}${more}`;
}

// The whole result list: chats, then messages.
function searchResults(query, chats, found, peers, getChat) {
  if (!chats.length && !found.messages.length) {
    return html`<li class="empty">Nothing found for “${query}”.</li>`;
  }
  return html`
${chats.length ? html`<li class="section">Chats</li>${chats.map(function (c) { return chatRow(c, peers); })}` : ''}
${found.messages.length ? html`<li class="section">Messages</li>${messageRows(found, query, peers, getChat)}` : ''}`;
}

// The /search page, without JavaScript.
function searchPage(platform, query, resultsMarkup) {
  return layout({
    title: 'Search',
    platform: platform,
    bodyClass: 'list-page',
    back: { href: '/chats', label: 'Chats' },
    body: html`${searchBar(query)}<ul class="list chats">${resultsMarkup}</ul>`
  });
}

module.exports = { searchResults, messageRows, searchPage };
