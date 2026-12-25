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
const { isTag } = require('../tgutil');

const SNIPPET = 90;

// 1.22.0: where else a hashtag can be looked for: all chats, public posts.
// scope: the one shown ('chat', 'all' or 'public').
function tagScopes(query, scope, chatSearch) {
  const q = encodeURIComponent(query);
  const one = function (key, label, href) {
    return key === scope ? html`<b>${label}</b>` : html`<a href="${href}">${label}</a>`;
  };
  return html`<li class="search-scopes">${chatSearch ? html`${one('chat', 'This chat', chatSearch)} · ` : ''}${one('all', 'All chats', '/search?q=' + q)} · ${one('public', 'Public posts', '/search?q=' + q + '&scope=public')}</li>`;
}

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
function messageRows(found, query, peers, getChat, scope) {
  const rows = found.messages.map(function (m) {
    const chat = getChat(m.chat_id);
    return chat ? messageRow(m, chat, peers, query) : '';
  });
  const more = found.nextOffset
    ? html`<li class="more-results"><a href="/search?q=${encodeURIComponent(query)}${scope === 'public' ? '&scope=public' : ''}&amp;offset=${encodeURIComponent(found.nextOffset)}" data-offset="${found.nextOffset}">More results</a></li>`
    : '';
  return html`${rows}${more}`;
}

// The whole result list: chats, then messages.
function searchResults(query, chats, found, peers, getChat, scope) {
  const scopes = isTag(query) ? tagScopes(query, scope || 'all') : '';
  if (!chats.length && !found.messages.length) {
    return html`${scopes}<li class="empty">Nothing found for “${query}”.</li>`;
  }
  return html`${scopes}
${chats.length ? html`<li class="section">Chats</li>${chats.map(function (c) { return chatRow(c, peers); })}` : ''}
${found.messages.length ? html`<li class="section">${scope === 'public' ? 'Public posts' : 'Messages'}</li>${messageRows(found, query, peers, getChat, scope)}` : ''}`;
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

// ---- Search in one chat (1.4.0) ----

// The found messages of one chat: the sender's picture and name, when, and
// the match in bold. base: the chat's link (with its topic / thread); a
// row opens it at the message with ?q=, so the chat can step through.
function chatResultRows(chat, found, query, peers, base, searchBase, first) {
  const scopes = first && isTag(query) ? tagScopes(query, 'chat', searchBase) : '';
  if (!found.messages.length) return html`${scopes}<li class="empty">${query ? html`Nothing found for “${query}”.` : 'Type to search the messages here.'}</li>`;
  const join = base.indexOf('?') === -1 ? '?' : '&';
  const rows = found.messages.map(function (m) {
    const who = m.is_outgoing ? 'You' : peers.senderName(m);
    const key = m.sender_id ? (m.sender_id.user_id || m.sender_id.chat_id) : 0;
    return html`<li class="chat result"><a href="${base + join + 'at=' + m.id + '&q=' + encodeURIComponent(query)}">
${avatar(who, peers.senderAccent(m), key, '', m.is_outgoing ? null : peers.senderPhoto(m))}
<span class="row-body">
<span class="row-top"><span class="time">${shortLabel(m.date)}</span><span class="title">${who}</span></span>
<span class="row-bottom"><span class="preview">${raw(snippet(messageLine(m), query))}</span></span>
</span>
</a></li>`;
  });
  const more = found.next
    ? html`<li class="more-results"><a href="${searchBase + '&after=' + found.next}" id="chat-search-more" data-after="${found.next}">More results</a></li>`
    : '';
  return html`${scopes}${rows}${more}`;
}

// The /chat/:id/search page: a search box (search as you type with
// JavaScript, chatsearch.js) and the results. fields: the thread's query
// (kept as hidden fields: a GET form drops its action's query).
function chatSearchPage(platform, chat, title, query, total, rowsMarkup, back, fields) {
  const hidden = Object.keys(fields).map(function (k) { return html`<input type="hidden" name="${k}" value="${fields[k]}">`; });
  return layout({
    title: 'Search',
    subtitle: title,
    platform: platform,
    bodyClass: 'list-page chat-search-page',
    back: { href: back, label: 'Back' },
    scripts: ['/static/chatsearch.js'],
    body: html`<form class="searchbar" action="/chat/${chat.id}/search" method="get" id="chat-search-form">
<a href="${back}" class="search-cancel">Cancel</a>
<div class="search-field"><span class="search-icon"></span><input type="search" name="q" id="chat-search-input" value="${query}" placeholder="Search messages" autocomplete="off" autocorrect="off" autocapitalize="off"></div>${hidden}
</form>
<p class="group-note" id="chat-search-total"${query ? '' : html` style="display:none"`}>${total ? total + (total === 1 ? ' message' : ' messages') : ''}</p>
<ul class="list chats" id="chat-search-results">${rowsMarkup}</ul>`
  });
}

module.exports = { searchResults, messageRows, searchPage, chatResultRows, chatSearchPage, messageLine };
