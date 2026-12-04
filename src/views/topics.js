'use strict';

// A forum group's topics (groups "shown as topics"): a list like the chat
// list, each row opening the topic as a chat (/chat/<id>?topic=<topic id>).
// Rows: the topic's icon (a circle in its color with its first letter; "#"
// for General), name (+ a lock when closed), time, last message ("Alice:
// hi"), unread / @ badges or a pin. The list is live: data-poll /topics.

const crypto = require('node:crypto');
const { html, layout } = require('./html');
const { shortLabel } = require('./time');
const { avatar, chatPhoto } = require('./avatar');
const { previewBody, previewAuthor, ticks, badgeGroup } = require('./chats');
const icons = require('./icons');

function topicIcon(info) {
  const color = '#' + ('00000' + (info.icon && info.icon.color ? info.icon.color : 0x6fb9f0).toString(16)).slice(-6);
  const letter = info.is_general ? '#' : (Array.from(info.name || '?')[0] || '?').toUpperCase();
  return html`<span class="avatar topic-icon" style="background-color:${color}">${letter}</span>`;
}

// One topic row. chat: the forum group; topic: TDLib forumTopic.
function topicRow(chat, topic, peers) {
  const info = topic.info;
  const msg = topic.last_message;
  const who = previewAuthor(chat, msg, peers, false);
  const count = topic.unread_count > 999 ? '999+' : topic.unread_count;
  const muted = peers.isMuted(chat);
  const badges = badgeGroup(topic.unread_count > 0 ? count : '', muted, topic.unread_mention_count > 0, topic.unread_reaction_count > 0, topic.is_pinned);
  const inner = html`<a href="/chat/${chat.id}?topic=${info.forum_topic_id}#bottom">
${topicIcon(info)}
<span class="row-body">
<span class="row-top"><span class="time">${ticks(chat, msg, false)}${shortLabel(msg && msg.date)}</span><span class="title">${info.name}${info.is_closed ? icons.lock : ''}</span></span>
${badges.markup}<span class="row-bottom"><span class="preview"${badges.room ? html` style="padding-right:${badges.room}px"` : ''}>${msg ? html`${who ? html`<span class="who">${who}: </span>` : ''}${previewBody(msg, peers)}` : 'No messages yet'}</span></span>
</span>
</a>`;
  const sig = crypto.createHash('md5').update(inner.__raw).digest('hex').slice(0, 10);
  return html`<li class="chat topic" data-key="t${info.forum_topic_id}" data-sig="${sig}">${inner}</li>`;
}

// Hidden topics (a closed General) aren't listed.
function topicRows(chat, topics, peers) {
  const shown = topics.filter(function (t) { return !t.info.is_hidden; });
  if (!shown.length) return html`<li class="empty">No topics here.</li>`;
  return html`${shown.map(function (t) { return topicRow(chat, t, peers); })}`;
}

// opts: { platform, chat, topics, peers, version, subtitle }
function topicsPage(opts) {
  const chat = opts.chat;
  return layout({
    title: chat.title || 'Topics',
    subtitle: opts.subtitle || '',
    platform: opts.platform,
    bodyClass: 'list-page topics-page',
    back: { href: opts.backHref || '/chats', label: 'Chats' },
    titleHref: '/chat/' + chat.id + '/info',
    right: avatar(chat.title, chat.accent_color_id, chat.id, 'small', chatPhoto(chat)),
    scripts: ['/static/viewer.js', '/static/app.js'],
    body: html`<ul id="live" class="list chats" data-poll="/chat/${chat.id}/topics" data-version="${opts.version}">${topicRows(chat, opts.topics, opts.peers)}</ul>`
  });
}

module.exports = { topicsPage, topicRows };
