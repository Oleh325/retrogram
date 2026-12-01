'use strict';

// One chat: messages as bubbles (oldest at the top), an "Older messages"
// button, and the send bar (fixed to the bottom on iOS 6).
// With JavaScript (public/app.js), older messages are added to the top of
// the same list, and sending doesn't reload the page. Without it, the links
// and the form still work with full page loads.
//
// Grouping follows Telegram Desktop: a message attaches to the previous one
// when both are normal (not service) messages from the same sender, on the
// same day, less than 15 minutes apart. Attached messages sit close together;
// a new group starts with a bigger gap. In a group, the sender's name shows
// on the first bubble, and the tail and (in group chats) the avatar on the last.

const { html, raw, esc, csrfField, layout } = require('./html');
const { contentText, serviceText } = require('./content');
const { timeOfDay, dayLabel, dayKey } = require('./time');
const { avatar, savedMessagesAvatar, colorIndex, chatPhoto, fileUrl } = require('./avatar');
const icons = require('./icons');

const ATTACH_SECONDS = 900; // Telegram Desktop's kAttachMessageToPreviousSecondsDelta

function multiline(text) {
  return raw(esc(text).replace(/\r?\n/g, '<br>'));
}

// Groups show sender names and avatars; private chats and channels don't.
function showsSenders(chat) {
  const t = chat.type ? chat.type._ : '';
  return t === 'chatTypeBasicGroup' || (t === 'chatTypeSupergroup' && !chat.type.is_channel);
}

function isService(m) {
  return contentText(m.content) === null;
}

function sameSender(a, b) {
  const x = a.sender_id;
  const y = b.sender_id;
  if (!x || !y || x._ !== y._) return false;
  return x._ === 'messageSenderUser' ? x.user_id === y.user_id : x.chat_id === y.chat_id;
}

// Does message m attach to the message before it?
function attached(prev, m) {
  return !!prev && !!m && !isService(prev) && !isService(m) &&
    sameSender(prev, m) && prev.is_outgoing === m.is_outgoing &&
    Math.abs(m.date - prev.date) < ATTACH_SECONDS &&
    dayKey(prev.date) === dayKey(m.date);
}

function senderKey(m) {
  return m.sender_id ? (m.sender_id.user_id || m.sender_id.chat_id) : 0;
}

// Clock while sending, "!" if it failed, one tick when sent, two when read.
// No ticks in Saved Messages (pos.saved).
function status(chat, m, saved) {
  if (!m.is_outgoing) return '';
  if (m.sending_state) {
    return m.sending_state._ === 'messageSendingStateFailed'
      ? html`<span class="failed" title="Not sent">!</span>`
      : html`<span class="clock" title="Sending"></span>`;
  }
  if (saved) return '';
  const read = m.id <= (chat.last_read_outbox_message_id || 0);
  return html`<span class="ticks${read ? ' read' : ''}"></span>`;
}

// Photos: shown at their aspect ratio within PHOTO_MAX_W x PHOTO_MAX_H, with
// the size reserved up front (so the page doesn't jump when they load). Until
// tapped, they show Telegram's tiny inline preview (minithumbnail) and "Tap to
// load"; app.js then loads the version for the bubble (data-src, about 2x the
// shown width for Retina) and opens the largest one (data-full) full screen.
// Without JavaScript the link opens the largest version.
const PHOTO_MAX_W = 230;
const PHOTO_MAX_H = 300;
const PHOTO_MIN_W = 120;
const PHOTO_SHOW_PX = 460; // pixels wanted for the shown size on a Retina screen

function photoBlock(content) {
  const sizes = ((content.photo && content.photo.sizes) || [])
    .filter(function (s) { return s.photo && s.width > 0 && s.height > 0; })
    .sort(function (a, b) { return a.width - b.width; });
  if (!sizes.length) return null;
  const big = sizes[sizes.length - 1];
  const shown = sizes.find(function (s) { return s.width >= PHOTO_SHOW_PX; }) || big;
  let w = PHOTO_MAX_W;
  let h = Math.round(w * big.height / big.width);
  if (h > PHOTO_MAX_H) {
    h = PHOTO_MAX_H;
    w = Math.max(PHOTO_MIN_W, Math.round(h * big.width / big.height));
  }
  const mini = content.photo.minithumbnail;
  const style = 'width:' + w + 'px;height:' + h + 'px' +
    (mini ? ';background-image:url(data:image/jpeg;base64,' + mini.data + ')' : '');
  return {
    width: w,
    markup: html`<a class="photo" href="${fileUrl(big.photo)}" data-src="${fileUrl(shown.photo)}" data-full="${fileUrl(big.photo)}" style="${style}"><span class="tap">Tap to load</span></a>`
  };
}

function bubble(m, chat, peers, pos) {
  const out = m.is_outgoing;
  const groupAvatars = pos.withSenders && !out;
  const classes = ['msg', out ? 'out' : 'in'];
  if (pos.first) classes.push('first');
  if (pos.last) classes.push('last');
  if (groupAvatars) classes.push('with-avatar');
  // Only while still sending (the page polls faster then); failed stays failed.
  if (m.sending_state && m.sending_state._ === 'messageSendingStatePending') classes.push('pending');

  const fwd = m.forward_info ? peers.forwardedFrom(m) : '';
  const photo = m.content._ === 'messagePhoto' ? photoBlock(m.content) : null;
  const text = photo ? (m.content.caption ? m.content.caption.text : '') : contentText(m.content);
  // A photo bubble is as wide as the photo, so captions wrap under it.
  const bubbleClass = 'bubble' + (photo ? ' media' + (text ? '' : ' media-only') : '');
  const bubbleStyle = photo ? 'max-width:' + (photo.width + 6) + 'px' : '';
  return html`<li class="${classes.join(' ')}">
${groupAvatars && pos.last ? avatar(peers.senderName(m), peers.senderAccent(m), senderKey(m), 'small', peers.senderPhoto(m)) : ''}
<div class="${bubbleClass}"${bubbleStyle ? html` style="${bubbleStyle}"` : ''}>
${pos.withSenders && pos.first && !out ? html`<span class="from n${colorIndex(peers.senderAccent(m), senderKey(m))}">${peers.senderName(m)}</span>` : ''}
${m.forward_info ? html`<span class="fwd">Forwarded from ${fwd ? html`<b>${fwd}</b>` : 'a hidden user'}</span>` : ''}
${photo ? photo.markup : ''}${text ? html`<span class="text">${multiline(text)}</span>` : ''}<span class="meta">${m.edit_date ? 'edited ' : ''}${timeOfDay(m.date)}${status(chat, m, pos.saved)}</span>
</div>
</li>`;
}

// Just the message list markup: used in the page and by the poller.
// peers: the session's Telegram client (senderName, senderAccent, forwardedFrom).
// opts.next: the message right after the last one, if it's already on the
// page (for older batches), so the last bubble knows whether it ends a group.
function messageItems(chat, messages, peers, opts) {
  opts = opts || {};
  if (!messages.length) return html`<li class="empty"><span>No messages here yet.</span></li>`;
  const withSenders = showsSenders(chat);
  const saved = peers.isSavedMessages(chat);
  const parts = [];
  let lastDay = null;
  messages.forEach(function (m, i) {
    const day = dayKey(m.date);
    if (day !== lastDay) {
      parts.push(html`<li class="day" data-day="${day}"><span>${dayLabel(m.date)}</span></li>`);
      lastDay = day;
    }
    if (isService(m)) {
      parts.push(html`<li class="service"><span>${serviceText(m.content, peers.senderName(m))}</span></li>`);
      return;
    }
    parts.push(bubble(m, chat, peers, {
      first: !attached(messages[i - 1], m),
      last: !attached(m, i + 1 < messages.length ? messages[i + 1] : opts.next),
      withSenders: withSenders,
      saved: saved
    }));
  });
  return html`${parts}`;
}

// opts: { platform, csrf, chat, messages, peers, version, olderId, isLatest, error, draft }
//   olderId: id of the oldest message shown, if there may be older ones
//   isLatest: showing the newest messages (live updates, sticks to the bottom)
function chatPage(opts) {
  const chat = opts.chat;
  const peers = opts.peers;
  const saved = peers.isSavedMessages(chat);
  const title = saved ? 'Saved Messages' : (chat.title || 'Deleted account');
  const oldest = opts.messages.length ? opts.messages[0].id : '';
  const live = opts.isLatest
    ? html`id="live" data-poll="/chat/${chat.id}/messages" data-version="${opts.version}" data-stick="1" data-oldest="${oldest}"`
    : '';
  return layout({
    title: title,
    platform: opts.platform,
    bodyClass: 'chat-page',
    back: { href: '/chats', label: 'Chats' },
    action: { href: opts.isLatest ? '#bottom' : '/chat/' + chat.id + '#bottom', label: 'Latest', id: 'latest' },
    right: saved ? savedMessagesAvatar('small') : avatar(chat.title, chat.accent_color_id, chat.id, 'small', chatPhoto(chat)),
    scripts: opts.isLatest ? ['/static/app.js'] : [],
    body: html`
${opts.olderId ? html`<p class="more" id="older-wrap"><a href="/chat/${chat.id}?before=${opts.olderId}" id="older">Older messages</a></p>` : ''}
<ul class="messages" ${live}>${messageItems(chat, opts.messages, peers)}</ul>
${opts.isLatest ? '' : html`<p class="more"><a href="/chat/${chat.id}#bottom">Latest messages</a></p>`}
<div class="compose-spacer"></div>
${opts.isLatest ? html`<a href="#bottom" id="jump" class="jump" aria-label="Jump to the latest message"><span class="chevron"></span></a>` : ''}
<form method="post" action="/chat/${chat.id}/send" class="compose" id="compose">
  ${csrfField(opts.csrf)}
  <p class="error" id="send-error"${opts.error ? '' : html` style="display:none"`}>${opts.error || ''}</p>
  <div class="row">
    <input type="text" name="text" id="compose-text" class="text-input" maxlength="4096" autocomplete="off" placeholder="Message" value="${opts.draft || ''}">
    <button type="submit" class="send" id="send" title="Send" aria-label="Send">${icons.send}</button>
  </div>
</form>
<a name="bottom" id="bottom"></a>`
  });
}

module.exports = { chatPage, messageItems, attached };
