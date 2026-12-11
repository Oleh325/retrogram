'use strict';

// The chat list. Each row: avatar, title (+ mute icon), time (+ read ticks
// for our own last message), a one-line preview ("Alice: hi" in groups,
// "You: hi" for our own), and the unread badge (blue, or gray when the chat
// is muted) or a pin for pinned chats.

const { html, raw, layout } = require('./html');
const { previewText, contentText, mediaPreview } = require('./content');
const { shortLabel } = require('./time');
const { avatar, savedMessagesAvatar, chatPhoto, fileUrl } = require('./avatar');
const icons = require('./icons');
const { sidebar, menuButton } = require('./menu');

const crypto = require('node:crypto');

const PREVIEW_MAX = 80;

function shorten(s) {
  s = String(s).replace(/\s+/g, ' ').trim();
  return s.length > PREVIEW_MAX ? s.slice(0, PREVIEW_MAX - 1) + '…' : s;
}

function isGroup(chat) {
  const t = chat.type ? chat.type._ : '';
  return t === 'chatTypeBasicGroup' || (t === 'chatTypeSupergroup' && !chat.type.is_channel);
}

function isService(msg) {
  return !!(msg && msg.content) && contentText(msg.content) === null;
}

// Ticks for our own message: one when sent, two when read. None in Saved
// Messages, where there's nobody else to read them.
function ticks(chat, msg, saved) {
  if (!msg || !msg.is_outgoing || msg.sending_state || saved) return '';
  const read = msg.id <= (chat.last_read_outbox_message_id || 0);
  return html`<span class="ticks${read ? ' read' : ''}"></span>`;
}

// Who wrote the last message, for the preview: "You" for our own messages
// (except in Saved Messages and channels), the first name in groups.
function previewAuthor(chat, msg, peers, saved) {
  if (!msg || saved || isService(msg)) return '';
  const isChannel = chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel;
  if (msg.is_outgoing) return isChannel ? '' : 'You';
  return isGroup(chat) ? peers.senderName(msg).split(' ')[0] : '';
}

// The preview text, with a small thumbnail for photos and videos.
// peers: for the sender's name in service messages ("Alice joined the group").
function previewBody(msg, peers) {
  const media = mediaPreview(msg);
  const who = peers && isService(msg) ? (msg.is_outgoing ? 'You' : peers.senderName(msg)) : '';
  const channel = !!(msg.chat_id && peers && peers.getChat && (function (c) {
    return c && c.type && c.type._ === 'chatTypeSupergroup' && c.type.is_channel;
  })(peers.getChat(msg.chat_id)));
  if (!media) return shorten(previewText(msg, who, peers, { channel: channel }));
  const url = fileUrl(media.file);
  const style = media.mini ? 'background-image:url(data:image/jpeg;base64,' + media.mini.data + ')' : '';
  return html`<span class="thumb${media.round ? ' round' : ''}"${style ? html` style="${style}"` : ''}>${url
    ? html`<img src="${url}" alt="" onerror="this.parentNode.removeChild(this)">`
    : ''}</span>${shorten(media.text)}`;
}

// A row's badges as one group (0.9.5): the unread count, @, ♥, or the pin
// when there's nothing unread. The group sits at a fixed place on the
// right of the row, its badges level with each other: as separate floats
// beside the preview they ended up at different heights on iOS 6 (the ♥
// higher, and all of them higher next to a long message). room: the width
// it takes, kept free at the end of the preview's lines.
function badgeGroup(count, muted, mention, reaction, pinned) {
  // Left to right like Telegram: ♥, @, then the count at the right edge.
  const parts = [];
  let room = 0;
  if (reaction) {
    parts.push(html`<span class="badge reaction">${raw('&nbsp;')}</span>`);
    room += 24;
  }
  if (mention) {
    parts.push(html`<span class="badge mention">@</span>`);
    room += 24;
  }
  if (count !== '') {
    parts.push(html`<span class="badge${muted ? ' muted' : ''}">${count}</span>`);
    room += Math.max(20, 10 + 8 * String(count).length) + 4;
  }
  if (!parts.length && pinned) {
    parts.push(html`<span class="pinned">${icons.pin}</span>`);
    room += 22;
  }
  if (!parts.length) return { markup: '', room: 0 };
  return { markup: html`<span class="badges">${parts}</span>`, room: room + 4 };
}

// peers: the session's Telegram client (isMuted, isSavedMessages, senderName,
// isPinnedIn). key: the list shown, for its pins (each list has its own;
// default the main list).
// A forum's last message's topic (1.4.3): its own line above "Who: text".
function topicLine(chat, peers) {
  const name = peers.lastTopicName ? peers.lastTopicName(chat) : '';
  return name ? html`<span class="topic-name">${name}</span><br>` : '';
}

function chatRow(chat, peers, key) {
  const msg = chat.last_message;
  const saved = peers.isSavedMessages(chat);
  const title = saved ? 'Saved Messages' : (chat.title || 'Deleted account');
  const muted = peers.isMuted(chat);
  const who = previewAuthor(chat, msg, peers, saved);
  // (A forum's counts come from its topics: peers.listCounts.)
  const counts = peers.listCounts ? peers.listCounts(chat)
    : { unread: chat.unread_count, mentions: chat.unread_mention_count, reactions: chat.unread_reaction_count };
  const unread = counts.unread;
  const count = unread > 999 ? '999+' : unread;
  // A draft (0.9.7) replaces the preview, like Telegram ("Draft: ...").
  const draft = peers.draftOf ? peers.draftOf(chat) : null;
  const badges = badgeGroup(unread > 0 ? count : '', muted, counts.mentions > 0,
    counts.reactions > 0, peers.isPinnedIn(chat, key || 'chatListMain'));
  const inner = html`<a href="/chat/${chat.id}#bottom">
${saved ? savedMessagesAvatar() : avatar(chat.title, chat.accent_color_id, chat.id, '', chatPhoto(chat))}${!saved && peers.isOnline(chat) ? html`<span class="online-dot"></span>` : ''}
<span class="row-body">
<span class="row-top"><span class="time">${ticks(chat, msg, saved)}${shortLabel(msg && msg.date)}</span><span class="title">${title}${muted ? icons.mute : ''}</span></span>
${badges.markup}<span class="row-bottom"><span class="preview"${badges.room ? html` style="padding-right:${badges.room}px"` : ''}>${draft
    ? html`<span class="draft">Draft: </span>${shorten(draft.text)}`
    : msg ? html`${topicLine(chat, peers)}${who ? html`<span class="who">${who}: </span>` : ''}${previewBody(msg, peers)}`
      // No last message (1.1.1: e.g. a public group found by search that
      // we haven't joined): its header line instead (members, last seen).
      : peers.chatSubtitle ? peers.chatSubtitle(chat) : ''}</span></span>
</span>
</a>`;
  // data-sig: a short fingerprint of the row, so app.js can tell whether a
  // row changed without comparing the rows' HTML (slow on old phones).
  const sig = crypto.createHash('md5').update(inner.__raw).digest('hex').slice(0, 10);
  return html`<li class="chat" data-key="${chat.id}" data-sig="${sig}">${inner}</li>`;
}

// The search bar at the top of the chat list (and of /search).
function searchBar(query) {
  return html`<form class="searchbar" action="/search" method="get" id="search-form">
<a href="/chats" class="search-cancel" id="search-cancel">Cancel</a>
<div class="search-field"><span class="search-icon"></span><input type="search" name="q" id="search-input" value="${query || ''}" placeholder="Search" autocomplete="off" autocorrect="off" autocapitalize="off"></div>
</form>`;
}

// Just the list markup: used in the page and by the poller.
// archive: tg.archiveSummary() on the main list (an "Archived chats" row on
// top when there are archived chats), or null. archiveHidden: the row is
// collapsed (app.js opens it when the list is pulled down at the top).
// key: the list shown.
function chatListItems(chats, loaded, peers, archive, key, archiveHidden) {
  const top = archive && archive.count ? archiveRow(archive, archiveHidden) : '';
  if (chats.length === 0) {
    return html`${top}<li class="empty">${loaded ? 'No chats here.' : 'Loading chats...'}</li>`;
  }
  return html`${top}${chatRows(chats, peers, key)}`;
}

// hidden: Archived chats is hidden (held and "Hide"): collapsed until the
// list is pulled down at the top, and data-hidden tells the hold sheet to
// offer Unhide.
function archiveRow(archive, hidden) {
  const inner = html`<a href="/chats?list=archive">
<span class="avatar archive-avatar"><span class="archive-box"></span></span>
<span class="row-body">
<span class="row-top"><span class="title">Archived chats</span></span>
<span class="row-bottom">${archive.unread ? html`<span class="badge muted">${archive.unread}</span>` : ''}<span class="preview">${archive.names.join(', ')}</span></span>
</span>
</a>`;
  const sig = crypto.createHash('md5').update(inner.__raw).digest('hex').slice(0, 10);
  return html`<li class="chat archive-row${hidden ? ' collapsed' : ''}" data-key="archive" data-sig="${sig}${hidden ? 'h' : ''}"${hidden ? html` data-hidden="1"` : ''}>${inner}</li>`;
}

// Just rows (no empty state): for appending more chats when scrolling.
function chatRows(chats, peers, key) {
  return html`${chats.map(function (c) { return chatRow(c, peers, key); })}`;
}

// The chat list page: the ☰ menu (sidebar with profile, version, log out),
// the search bar, folder tabs (All, then your folders), search results
// (shown instead of the list while searching), and the live list.
// data-count is how many chats the page shows; app.js asks for more when
// scrolling near the bottom (data-more). Holding a chat opens a sheet
// (archive, folders). opts.list: { key, query } (main, archive or a folder).
function chatsPage(opts) {
  const list = opts.list || { key: 'chatListMain', query: '' };
  const inArchive = list.key === 'chatListArchive';
  const poll = '/chats/list' + (list.query ? '?' + list.query : '');
  const tabs = !inArchive && opts.folders && opts.folders.length
    ? html`<div class="folder-tabs"><a href="/chats" class="${list.key === 'chatListMain' ? 'on' : ''}">All</a>${opts.folders.map(function (f) {
      return html`<a href="/chats?folder=${f.id}" class="${list.key === 'folder:' + f.id ? 'on' : ''}">${f.name}</a>`;
    })}</div>`
    : '';
  return layout({
    title: inArchive ? 'Archived chats' : 'Chats',
    platform: opts.platform,
    bodyClass: 'list-page',
    left: inArchive ? '' : menuButton(),
    back: inArchive ? { href: '/chats', label: 'Chats' } : null,
    scripts: ['/static/viewer.js', '/static/app.js'],
    body: html`
${inArchive ? '' : searchBar('')}
${tabs}
<ul id="search-results" class="list chats" style="display:none"></ul>
<ul id="live" class="list chats" data-poll="${poll}" data-version="${opts.version}" data-count="${opts.chats.length}" data-more="${opts.hasMore ? '1' : ''}" data-csrf="${opts.csrf}"${opts.list && list.query ? html` data-list="${list.query}"` : ''}${opts.at ? html` data-at="${opts.at}"` : ''}>${chatListItems(opts.chats, opts.loaded, opts.peers, opts.archive, list.key, opts.archiveHidden)}</ul>
${!opts.chats.length && /^folder:/.test(list.key) ? html`<p class="group-note center">This folder is empty. Hold a chat in All to add it, or edit the folder from the menu.</p>` : ''}`,
    after: inArchive ? '' : sidebar(opts.me, opts.csrf, opts.gate)
  });
}

module.exports = { chatsPage, chatListItems, chatRows, chatRow, searchBar, previewBody, previewAuthor, ticks, badgeGroup };
