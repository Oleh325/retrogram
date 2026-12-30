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
const { contentText, serviceText, serviceOpts, previewText, mediaPreview } = require('./content');
const { timeOfDay, dayLabel, dayKey } = require('./time');
const { avatar, savedMessagesAvatar, colorIndex, chatPhoto, fileUrl } = require('./avatar');
const icons = require('./icons');
const { formatText } = require('./entities');
const { mediaBlock } = require('./media');
const { stickerBlock, animatedEmojiBlock } = require('./stickers');
const { pollBlock } = require('./poll');
const { linkPreviewData } = require('./linkpreview');
const { emojiImage } = require('../emoji');

const crypto = require('node:crypto');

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

// The info page of a message's sender (0.9.3: tapping a sender's picture or
// name in a group or in comments): a person's, or a channel's / group's
// when it posted as itself.
// back: the page to return to (the chat, with its topic / thread), so the
// info page's Back goes there and not to the person's own chat.
function senderInfo(m, back) {
  const s = m.sender_id || {};
  const url = s._ === 'messageSenderChat' ? '/chat/' + s.chat_id + '/info' : '/user/' + (s.user_id || 0) + '/info';
  return url + (back ? '?back=' + encodeURIComponent(back) : '');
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
// tapped, they show Telegram's tiny inline preview (minithumbnail) and a
// download button (a circle with an arrow, like Telegram); app.js then loads
// the version for the bubble (data-src, about 2x the shown width for Retina)
// and opens the largest one (data-full) full screen. Each photo, also in an
// album, loads on its own.
// Loaded photos are set as a cropped background (iOS 6 has no object-fit).
// Without JavaScript the link opens the largest version.
const PHOTO_MAX_W = 230;
const PHOTO_MAX_H = 300;
const PHOTO_MIN_W = 120;
const PHOTO_SHOW_PX = 460; // pixels wanted for the shown size on a Retina screen

function miniStyle(mini) {
  return mini ? ';background-image:url(data:image/jpeg;base64,' + mini.data + ')' : '';
}

// Telegram already has this file on the server (downloaded before, by a
// tap or auto-download): the page can show it without waiting for a tap.
function isDownloaded(file) {
  return !!(file && file.local && file.local.is_downloading_completed);
}

// What a photo or video shows: { ratio, mini, src, full, video, cached }
// or null. cached: the shown size is already downloaded.
function mediaInfo(content) {
  if (content._ === 'messagePhoto') {
    const sizes = ((content.photo && content.photo.sizes) || [])
      .filter(function (s) { return s.photo && s.width > 0 && s.height > 0; })
      .sort(function (a, b) { return a.width - b.width; });
    if (!sizes.length) return null;
    const big = sizes[sizes.length - 1];
    const shown = sizes.find(function (s) { return s.width >= PHOTO_SHOW_PX; }) || big;
    return {
      ratio: big.width / big.height,
      mini: content.photo.minithumbnail,
      src: fileUrl(shown.photo),
      full: fileUrl(big.photo),
      video: false,
      cached: isDownloaded(shown.photo),
      spoiler: !!content.has_spoiler
    };
  }
  if (content._ === 'messageVideo' && content.video) {
    // Videos can't play yet: the tile shows the video's preview image.
    const v = content.video;
    const thumb = v.thumbnail && v.thumbnail.format && v.thumbnail.format._ === 'thumbnailFormatJpeg' ? v.thumbnail : null;
    const w = v.width || (thumb && thumb.width) || 16;
    const h = v.height || (thumb && thumb.height) || 9;
    return {
      ratio: w / h,
      mini: v.minithumbnail,
      src: thumb ? fileUrl(thumb.file) : '',
      full: thumb ? fileUrl(thumb.file) : '',
      video: true,
      cached: !!thumb && isDownloaded(thumb.file),
      spoiler: !!content.has_spoiler
    };
  }
  return null;
}

function downloadButton() {
  return html`<span class="dl">${icons.download}</span>`;
}

// 1.13.0: a photo or video sent with a spoiler: covered (dots on the dark
// blurry minithumbnail) until a tap; app.js doesn't load it meanwhile.
function spoilerCover() {
  return html`<span class="sp-cover"></span>`;
}

// data-msg (the message id) lets the viewer find the photo among the chat's
// photos, for the counter and swiping.
function photoBlock(m) {
  const content = m.content;
  const info = mediaInfo(content);
  if (!info || content._ !== 'messagePhoto') return null;
  let w = PHOTO_MAX_W;
  let h = Math.round(w / info.ratio);
  if (h > PHOTO_MAX_H) {
    h = PHOTO_MAX_H;
    w = Math.max(PHOTO_MIN_W, Math.round(h * info.ratio));
  }
  const style = 'width:' + w + 'px;height:' + h + 'px' + miniStyle(info.mini);
  return {
    width: w,
    markup: html`<a class="photo${info.spoiler ? ' spoiler' : ''}" href="${info.full}" data-src="${info.src}" data-full="${info.full}" data-msg="${m.id}"${info.cached ? html` data-cached="1"` : ''} style="${style}">${downloadButton()}${info.spoiler ? spoilerCover() : ''}</a>`
  };
}

// Albums (several photos/videos sent as one message, sharing a
// media_album_id) are a grid in one bubble: rows of 1-3 tiles, each row as
// tall as it needs to be to fill the width with its tiles' aspect ratios.
const ALBUM_ROWS = { 2: [2], 3: [1, 2], 4: [2, 2], 5: [2, 3], 6: [3, 3], 7: [2, 2, 3], 8: [2, 3, 3], 9: [3, 3, 3], 10: [2, 2, 3, 3] };
const ALBUM_GAP = 2;
const ROW_MIN_H = 70;
const ROW_MAX_H = 230;

function albumBlock(msgs) {
  const items = msgs.map(function (m) {
    const info = mediaInfo(m.content);
    if (info) {
      info.msg = info.video ? '' : String(m.id);
      // Video tiles play (0.8.0): the file comes from /media/<chat>/<msg>.
      info.play = info.video ? '/media/' + m.chat_id + '/' + m.id : '';
      info.playReady = info.video && m.content.video && m.content.video.video &&
        m.content.video.video.local && m.content.video.video.local.is_downloading_completed;
    }
    return info;
  });
  if (items.some(function (i) { return !i; })) return null;
  const pattern = ALBUM_ROWS[items.length] || ALBUM_ROWS[10];
  const rows = [];
  let at = 0;
  pattern.forEach(function (count) {
    if (at < items.length) rows.push(items.slice(at, at += count));
  });
  while (at < items.length) rows.push(items.slice(at, at += 3)); // more than 10: rows of 3

  let total = 0;
  const rowMarkup = rows.map(function (row) {
    const free = PHOTO_MAX_W - ALBUM_GAP * (row.length - 1);
    const ratios = row.reduce(function (sum, i) { return sum + Math.min(Math.max(i.ratio, 0.5), 2); }, 0);
    const h = Math.round(Math.min(ROW_MAX_H, Math.max(ROW_MIN_H, free / ratios)));
    let left = free;
    const tiles = row.map(function (item, k) {
      // Widths follow the aspect ratios; the last tile takes what's left.
      const w = k === row.length - 1 ? left : Math.round(free * Math.min(Math.max(item.ratio, 0.5), 2) / ratios);
      left -= w;
      const style = 'width:' + w + 'px;height:' + h + 'px' + (k ? ';margin-left:' + ALBUM_GAP + 'px' : '') + miniStyle(item.mini);
      return html`<a class="photo tile${item.video ? ' video' : ''}${item.spoiler ? ' spoiler' : ''}" href="${item.full || '#'}" data-src="${item.src}" data-full="${item.full}" data-msg="${item.msg}"${item.cached ? html` data-cached="1"` : ''}${item.play ? html` data-media="${item.play}" data-kind="video"${item.playReady ? html` data-ready="1"` : ''}` : ''} style="${style}">${item.src ? downloadButton() : ''}${item.spoiler ? spoilerCover() : ''}</a>`;
    });
    total += h;
    return html`<div class="album-row">${tiles}</div>`;
  });
  total += ALBUM_GAP * (rows.length - 1);
  return {
    width: PHOTO_MAX_W,
    markup: html`<div class="album" style="width:${PHOTO_MAX_W}px;height:${total}px">${rowMarkup}</div>`
  };
}

function isAlbumItem(m) {
  return !!m.media_album_id && m.media_album_id !== '0' &&
    (m.content._ === 'messagePhoto' || m.content._ === 'messageVideo');
}

// Splits messages into units: a single message, or all items of an album
// (consecutive messages with the same media_album_id), shown as one bubble.
function toUnits(messages) {
  const units = [];
  messages.forEach(function (m) {
    const prev = units[units.length - 1];
    if (prev && isAlbumItem(m) && prev.album === m.media_album_id) {
      prev.msgs.push(m);
    } else {
      units.push({ album: isAlbumItem(m) ? m.media_album_id : null, msgs: [m] });
    }
  });
  return units;
}

// One-line description of a message, for reply quotes and the pinned banner.
function quoteText(m) {
  const media = mediaPreview(m);
  // (1.7.1: a file is just its name, no "[File]".)
  const text = media ? media.text : previewText(m);
  return String(m.content && m.content._ === 'messageDocument' ? String(text).replace(/^\[File\]\s*/, '') : text)
    .replace(/\s+/g, ' ').trim();
}

// The pinned bar under the header (1.2.0): the newest pin; app.js steps
// through the others (data-pins: [[id, text], ...] newest first): a tap
// goes to the pin shown and then shows the one before it, scrolling shows
// the closest pin above the middle of the screen. The pin icon opens
// /chat/:id/pinned.
// In-chat search (1.4.0), in the pinned bar's place while a search result
// is open (?q=): "N of M" (app.js), ▲ to the older match, ▼ to the newer,
// ✕ to leave. Without JavaScript its line opens the results again.
function searchStrip(chat, query, q, qa) {
  const results = '/chat/' + chat.id + '/search?q=' + encodeURIComponent(query) + qa;
  return html`<div class="pinned-bar search-strip" id="search-strip" data-q="${query}" data-chat="${chat.id}" data-tq="${qa}">
<a class="pinned-main" id="search-results" href="${results}"><span class="pinned-title">${query}</span><span class="pinned-text" id="search-count">Show the results</span></a>
<a class="search-step" id="search-older" href="${results}" aria-label="Older">${icons.chevronUp}</a><a class="search-step" id="search-newer" href="${results}" aria-label="Newer">${icons.chevronDown}</a><a class="search-close" href="/chat/${chat.id}${q}" aria-label="Close">&#215;</a>
</div>`;
}

function pinnedBar(chat, pinned, pins, query) {
  const list = pins.length ? pins : [pinned];
  const data = JSON.stringify(list.slice(0, 300).map(function (m) { return [m.id, quoteText(m).slice(0, 100)]; }));
  return html`<div class="pinned-bar" id="pinned-bar" data-pins="${data}"><a class="pinned-main" id="pinned-main" href="/chat/${chat.id}?at=${pinned.id}" data-reply="${pinned.id}"><span class="pinned-title">Pinned message<span class="pinned-num" id="pinned-num">${list.length > 1 ? ' #' + list.length : ''}</span></span><span class="pinned-text" id="pinned-text">${quoteText(pinned)}</span></a><a class="pinned-all" href="/chat/${chat.id}/pinned${query ? '?' + query : ''}" aria-label="All pinned messages">${icons.pinList}</a></div>`;
}

// The Pinned page (1.2.0): a chat's pinned messages as bubbles, oldest
// first, each with Go to message under it. list: tg.pinnedMessages().
function pinnedPage(platform, chat, list, peers, replies) {
  const msgs = list.slice().reverse();
  const groups = [];
  msgs.forEach(function (m) {
    const prev = groups[groups.length - 1];
    if (prev && m.media_album_id && m.media_album_id !== '0' && prev.album === m.media_album_id) prev.msgs.push(m);
    else groups.push({ album: m.media_album_id, msgs: [m] });
  });
  const rows = groups.map(function (g) {
    return html`<div class="scheduled-item">
<ul class="messages">${messageItems(chat, g.msgs, peers, { back: '/chat/' + chat.id + '/pinned', replies: replies })}</ul>
<div class="scheduled-actions"><a class="button secondary" href="/chat/${chat.id}?at=${g.msgs[0].id}">Go to message</a></div>
</div>`;
  });
  return layout({
    title: list.length > 1 ? list.length + ' Pinned Messages' : 'Pinned',
    platform: platform,
    bodyClass: 'chat-page scheduled-page pinned-page',
    back: { href: '/chat/' + chat.id + '#bottom', label: 'Back' },
    scripts: ['/static/scheduled.js'],
    body: html`${rows.length ? rows : html`<p class="group-note center">No pinned messages.</p>`}`
  });
}

// The quote at the top of a reply: the replied message's sender and a line
// of it. Tapping it jumps to that message (app.js scrolls to it if it's on
// the page; the link opens the chat around it otherwise).
function replyQuote(m, chat, peers, replies) {
  const r = m.reply_to;
  if (!r || r._ !== 'messageReplyToMessage') return '';
  if (r.chat_id && r.chat_id !== chat.id) {
    // A reply to a message in another chat: no jumping there.
    const from = r.origin ? peers.forwardedFrom({ forward_info: { origin: r.origin } }) : '';
    const other = peers.getChat ? peers.getChat(r.chat_id) : null;
    const quoted = r.quote && r.quote.text && r.quote.text.text ? r.quote.text.text.replace(/\s+/g, ' ').trim().slice(0, 100) : '';
    const inner = html`<span class="reply-name">${from || (other && other.title) || 'Reply'}</span><span class="reply-text">${quoted ? '\u201c' + quoted + '\u201d' : (r.content ? contentText(r.content) || '' : '') || 'Message'}</span>`;
    // (1.13.0) Known chat and message: the quote opens that chat there.
    return other && r.message_id
      ? html`<a class="reply" href="/chat/${r.chat_id}?at=${r.message_id}">${inner}</a>`
      : html`<span class="reply">${inner}</span>`;
  }
  const target = replies ? replies.get(r.message_id) : undefined;
  if (!target) {
    return target === null
      ? html`<span class="reply"><span class="reply-text">Deleted message</span></span>`
      : '';
  }
  return html`<a class="reply" href="/chat/${chat.id}?at=${target.id}" data-reply="${target.id}"><span class="reply-name n${colorIndex(peers.senderAccent(target), senderKey(target))}">${peers.senderName(target)}</span><span class="reply-text">${quoteText(target)}</span></a>`;
}

// Width the time (and "edited", ticks) takes in the bubble's corner, in px
// at 11px Helvetica, plus a gap. The text ends with a spacer this wide.
// noTicks: Saved Messages and channels (no read ticks there).
function metaWidth(edited, m, noTicks, chat, views) {
  let w = 28; // "12:34"
  if (views) w += 14 + views.length * 6 + 4; // the eye, "1.2K "
  if (edited) w += 36; // "edited "
  const sign = signature(m);
  if (sign) w += Array.from(sign).length * 6 + 6; // "Name " (about 6 px a character)
  if (m.is_outgoing && !noTicks) {
    if (m.sending_state) w += m.sending_state._ === 'messageSendingStateFailed' ? 15 : 11;
    else w += m.id <= (chat.last_read_outbox_message_id || 0) ? 18 : 14;
  }
  return w + 6;
}

// 1.22.4: a channel post's views, shortened like Telegram's (1.2K, 12K,
// 3.4M), or '' when Telegram doesn't count them.
function viewCount(m, channel) {
  const n = channel && m.interaction_info ? m.interaction_info.view_count || 0 : 0;
  if (n <= 0) return '';
  const short = function (v, unit) { return (v < 10 ? (Math.floor(v * 10) / 10).toString() : String(Math.floor(v))) + unit; };
  if (n < 1000) return String(n);
  if (n < 1000000) return short(n / 1000, 'K');
  return short(n / 1000000, 'M');
}

// A channel post's author signature (channels that sign posts), shortened.
function signature(m) {
  const s = String(m.author_signature || '').trim();
  return s.length > 24 ? s.slice(0, 23) + '…' : s;
}

// One bubble for a unit. The header (sender, "Forwarded from") comes from
// the first message, the time and ticks from the last, and an album's
// caption from whichever item has one.
function bubble(unit, chat, peers, pos) {
  const head = unit.msgs[0];
  const m = unit.msgs[unit.msgs.length - 1];
  // In a channel every post is on the left, also our own (like Telegram).
  const out = m.is_outgoing && !pos.channel;
  const noTicks = pos.saved || pos.channel;
  const groupAvatars = pos.withSenders && !out;
  const classes = ['msg', out ? 'out' : 'in'];
  if (pos.first) classes.push('first');
  if (pos.last) classes.push('last');
  if (groupAvatars) classes.push('with-avatar');
  // Only while still sending (the page polls faster then); failed stays failed.
  if (unit.msgs.some(function (x) { return x.sending_state && x.sending_state._ === 'messageSendingStatePending'; })) {
    classes.push('pending');
  }
  if (pos.highlight && unit.msgs.some(function (x) { return x.id === pos.highlight; })) classes.push('highlight');
  // id and data-ids let app.js find a message (jumping to replies) and act
  // on the whole unit (an album's actions cover all its items).
  const ids = unit.msgs.map(function (x) { return x.id; }).join(',');

  const fwd = head.forward_info ? peers.forwardedFrom(head) : '';
  let media = null;
  let text;
  let formatted = null; // Telegram formatted text (entities), if any
  let inline = ''; // voice / music player or file row (views/media.js)
  if (unit.msgs.length > 1) {
    media = albumBlock(unit.msgs);
    const withCaption = unit.msgs.find(function (x) { return x.content.caption && x.content.caption.text; });
    formatted = withCaption ? withCaption.content.caption : null;
    text = formatted ? formatted.text : '';
  } else if (m.content._ === 'messageSticker') {
    // A sticker (1.1.0): the picture without a bubble.
    media = stickerBlock(m);
    text = '';
  } else if (m.content._ === 'messageAnimatedEmoji' && (media = animatedEmojiBlock(m))) {
    // One animated emoji (1.5.0): big, like a sticker.
    text = '';
  } else if (m.content._ === 'messagePoll' && m.content.poll) {
    // A poll or quiz (1.9.0): its block instead of text.
    inline = pollBlock(m, chat);
    text = '';
  } else if (m.content._ === 'messagePhoto') {
    media = photoBlock(m);
    formatted = m.content.caption && m.content.caption.text ? m.content.caption : null;
    text = formatted ? formatted.text : '';
  } else {
    // Videos, GIFs and video messages show like photos; voice messages,
    // music and files are a player / file row at the top of a text bubble.
    const block = mediaBlock(m);
    if (block) {
      formatted = m.content.caption && m.content.caption.text ? m.content.caption : null;
      text = formatted ? formatted.text : '';
      if (block.visual) media = block;
      else inline = block.markup;
    }
  }
  if (!media && !inline) {
    if (unit.msgs.length === 1 && m.content._ === 'messageText') formatted = m.content.text;
    text = unit.msgs.map(function (x) { return contentText(x.content); }).join('\n');
  }
  // A photo bubble is as wide as the photo, so captions wrap under it.
  const comments = pos.comments ? commentsBar(chat, unit) : pos.viewReply ? viewReplyBar(chat, unit) : '';
  const edited = unit.msgs.some(function (x) { return x.edit_date; });
  const views = viewCount(m, pos.channel);
  const metaW = metaWidth(edited, m, noTicks, chat, views);
  // Reactions: a row of pills at the bottom of the bubble, leaving room on
  // the right for the time (which then sits on the row instead of the text).
  const reactions = reactionsRow(unit, metaW);
  const preview = !media && !inline && unit.msgs.length === 1 ? linkPreviewBlock(m.content) : '';
  const fromLine = pos.withSenders && pos.first && !out;
  const quote = pos.hideReplyTo && head.reply_to && head.reply_to.message_id === pos.hideReplyTo ? '' : replyQuote(head, chat, peers, pos.replies);
  // Like Telegram, a photo's corners are round only where it meets the
  // bubble's edge: small where something sits above it (sender name,
  // "Forwarded from", a reply) or below it (a caption, the comments bar).
  const mediaEdges = media && !media.round
    ? (fromLine || head.forward_info || quote ? ' media-below' : '') + (text || comments || reactions ? ' media-above' : '')
    : '';
  const bubbleClass = media && media.sticker ? 'bubble sticker-bubble' + (reactions ? ' has-reactions' : '') + (fromLine || head.forward_info || quote ? ' with-head' : '') : 'bubble' + (media ? ' media' + (text || reactions ? '' : ' media-only') + (media.round ? ' round' : '') + mediaEdges : '') +
    (inline ? (m.content._ === 'messagePoll' ? ' with-poll' : ' with-player' + (text ? '' : ' player-only')) : '') + (comments ? ' has-comments' : '') + (reactions ? ' has-reactions' : '') + (preview ? ' has-preview' : '');
  const sign = signature(m);
  // Exactly as wide as the photo (the bubble's 3 px padding comes on top),
  // so the gap around it is the same on every side; a caption wraps under
  // it. (max-width: width + 6 let a long caption make the right gap 9 px.)
  const bubbleStyle = media ? 'width:' + media.width + 'px;max-width:none' : '';
  // data-mention: an unread mention of us (or, 0.9.5, new reactions to our
  // message), marked read once it's on screen.
  const mention = unit.msgs.some(function (x) {
    return x.contains_unread_mention || (x.unread_reactions && x.unread_reactions.length);
  });
  return html`<li class="${classes.join(' ')}" id="m${head.id}" data-ids="${ids}"${mention ? html` data-mention="1"` : ''}>
${groupAvatars && pos.last ? html`<a href="${senderInfo(m, pos.back)}" class="sender-pic">${avatar(peers.senderName(m), peers.senderAccent(m), senderKey(m), 'small', peers.senderPhoto(m))}</a>` : ''}
<div class="${bubbleClass}"${bubbleStyle ? html` style="${bubbleStyle}"` : ''}>
${fromLine ? html`<a href="${senderInfo(head, pos.back)}" class="from n${colorIndex(peers.senderAccent(head), senderKey(head))}">${peers.senderName(head)}</a>` : ''}
${head.forward_info ? html`<span class="fwd">Forwarded from ${fwd ? html`<b>${fwd}</b>` : 'a hidden user'}</span>` : ''}
${quote}
${media ? media.markup : ''}${inline}${text ? html`<span class="text">${formatted ? formatText(formatted, { tagBase: '/chat/' + chat.id + '/search?q=' }) : multiline(text)}${reactions || preview ? '' : html`<span class="meta-space" style="width:${metaW}px"></span>`}</span>` : ''}${preview}${reactions}<span class="meta">${views ? html`<span class="views">${icons.eye}${views}</span> ` : ''}${sign ? html`<span class="sign">${sign}</span> ` : ''}${edited ? 'edited ' : ''}${timeOfDay(m.date)}${status(chat, m, noTicks)}</span>${comments}
</div>
</li>`;
}

// 1.12.0: a link preview under the text (site, title, description, a
// small picture at the right or a big one below); opens the link.
function linkPreviewBlock(content) {
  const d = linkPreviewData(content);
  if (!d || !/^https?:\/\//i.test(d.url)) return '';
  const p = d.photo;
  const src = p ? fileUrl(p.file) : '';
  const thumb = p && !p.big && src ? html`<span class="lp-thumb" style="background-image:url(${src})"></span>` : '';
  const big = p && p.big && src
    ? html`<span class="lp-photo" style="padding-bottom:${Math.min(100, Math.round(p.h / p.w * 100))}%;background-image:url(${src})"></span>` : '';
  return html`<a class="link-preview" href="${d.url}" target="_blank">${thumb}${d.site ? html`<b class="lp-site">${d.site}</b>` : ''}${d.title ? html`<b class="lp-title">${d.title}</b>` : ''}${d.text ? html`<span class="lp-text">${d.text}</span>` : ''}${big}</a>`;
}

// A unit's reactions as pills: emoji and count, ours highlighted (a tap
// toggles ours: app.js). Custom-emoji reactions show as a diamond and paid
// ones as a star (they can't be shown yet), not tappable. metaW: room left
// at the end for the time.
function reactionsRow(unit, metaW) {
  const m = unit.msgs.find(function (x) {
    return x.interaction_info && x.interaction_info.reactions && x.interaction_info.reactions.reactions &&
      x.interaction_info.reactions.reactions.length;
  });
  if (!m) return '';
  const pills = m.interaction_info.reactions.reactions.map(function (r) {
    const n = r.total_count > 999 ? Math.floor(r.total_count / 1000) + 'K' : String(r.total_count);
    if (r.type._ === 'reactionTypeEmoji') {
      // Telegram's reaction pictures, also for emoji iOS 6 has (emoji.js).
      return html`<a href="#" class="reaction${r.is_chosen ? ' chosen' : ''}" data-react="${r.type.emoji}" data-msg="${m.id}">${raw(emojiImage(r.type.emoji))}<span class="count">${n}</span></a>`;
    }
    return html`<span class="reaction other">${r.type._ === 'reactionTypePaid' ? '⭐' : '◆'}<span class="count">${n}</span></span>`;
  });
  // Pills wrap only when there are too many for a line; the time takes the
  // end of the last line (a spacer as wide as it, like after text).
  return html`<span class="reactions">${pills}<span class="meta-space" style="width:${metaW}px"></span></span>`;
}

// "N comments", the bottom part of a channel post's bubble (like Telegram)
// when its comments are on (Telegram gives it reply_info then): opens the
// post's discussion thread.
function commentsBar(chat, unit) {
  const m = unit.msgs.find(function (x) { return x.interaction_info && x.interaction_info.reply_info; });
  if (!m) return '';
  const n = m.interaction_info.reply_info.reply_count;
  return html`<a class="comments-bar" href="/chat/${chat.id}/comments/${m.id}">${icons.comment}<span>${n ? n + (n === 1 ? ' comment' : ' comments') : 'Leave a comment'}</span><span class="chevron-right"></span></a>`;
}

// (1.17.0) A reply in the Replies chat: "View in chat" opens its comments
// at it (/chat/:id/view/:mid), in the comments bar's place.
function viewReplyBar(chat, unit) {
  const m = unit.msgs[0];
  if (!m.forward_info || !m.forward_info.source || !m.forward_info.source.message_id) return '';
  return html`<a class="comments-bar" href="/chat/${chat.id}/view/${m.id}">${icons.comment}<span>View in chat</span><span class="chevron-right"></span></a>`;
}

// Just the message list markup: used in the page and by the poller.
// peers: the session's Telegram client (senderName, senderAccent, forwardedFrom).
// opts.next: the message right after the last one, if it's already on the
// page (for older batches), so the last bubble knows whether it ends a group.
// opts.prev: the message right before the first one (newer batches).
// opts.replies: Map of replied-to messages (tg.replyTargets).
// opts.highlight: id of a message to highlight (opened at that message).
// opts.unreadAfter: last read message id: an "Unread messages" line goes
// before the first incoming message after it (0: no line).
// opts.noComments: no "N comments" links (the post atop its own comments).
// opts.asChannel: drawn like channel posts (that post, in the discussion group).
// opts.back: this page (with its topic / thread query), for "Back" on the
// info pages that sender names and pictures open (default: the chat).
// opts.hideReplyTo: no reply quote for replies to this message (comments
// reply to their post, which is already shown above them).
function messageItems(chat, messages, peers, opts) {
  opts = opts || {};
  const isChannel = chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel;
  if (!messages.length) return keyed('empty', html`<li class="empty"><span>${opts.empty || 'No messages here yet.'}</span></li>`);
  const withSenders = showsSenders(chat);
  const saved = peers.isSavedMessages(chat);
  const units = toUnits(messages);
  const parts = [];
  // opts.prev: the message right before these, already on the page (newer
  // batches, 0.9.4): its day needs no new date line, and the first bubble
  // may continue its group.
  let lastDay = opts.prev ? dayKey(opts.prev.date) : null;
  let unreadShown = !opts.unreadAfter;
  units.forEach(function (unit, i) {
    const first = unit.msgs[0];
    const last = unit.msgs[unit.msgs.length - 1];
    const day = dayKey(first.date);
    if (day !== lastDay) {
      parts.push(keyed('d' + day, html`<li class="day" data-day="${day}"><span>${dayLabel(first.date)}</span></li>`));
      lastDay = day;
    }
    if (isService(first)) {
      // The name at the start links to that person's info (0.9.3).
      const who = peers.senderName(first);
      const said = serviceText(first.content, who, peers, serviceOpts(first, { channel: isChannel }));
      parts.push(keyed('s' + first.id, html`<li class="service"><span>${who && said.indexOf(who) === 0
        ? html`<a href="${senderInfo(first, opts.back || '/chat/' + chat.id)}" class="service-who">${who}</a>${said.slice(who.length)}`
        : said}</span></li>`));
      return;
    }
    if (!unreadShown && !first.is_outgoing && first.id > opts.unreadAfter) {
      unreadShown = true;
      parts.push(keyed('unread', html`<li class="unread-line" id="unread-line"><span>Unread messages</span></li>`));
    }
    const prevUnit = units[i - 1];
    const nextUnit = units[i + 1];
    parts.push(keyed('m' + first.id, bubble(unit, chat, peers, {
      first: !attached(prevUnit ? prevUnit.msgs[prevUnit.msgs.length - 1] : opts.prev, first),
      last: !attached(last, nextUnit ? nextUnit.msgs[0] : opts.next),
      withSenders: withSenders,
      saved: saved,
      replies: opts.replies,
      highlight: opts.highlight,
      comments: isChannel && !opts.noComments,
      viewReply: !!(peers && peers.isRepliesChat && peers.isRepliesChat(chat)),
      channel: isChannel || !!opts.asChannel,
      hideReplyTo: opts.hideReplyTo,
      back: opts.back || '/chat/' + chat.id
    })));
  });
  return html`${parts}`;
}

// Adds data-key and data-sig (a fingerprint of the item) to a list item, so
// app.js can update a chat by replacing only the items that changed (like
// the chat list). Without them every refresh rebuilt every message.
function keyed(key, item) {
  const markup = item.__raw;
  const sig = crypto.createHash('md5').update(markup).digest('hex').slice(0, 10);
  return raw(markup.replace(/^<li /, '<li data-key="' + esc(key) + '" data-sig="' + sig + '" '));
}

// opts: { platform, csrf, chat, messages, peers, version, olderId, isLatest,
//         aroundId, replies, pinned, error, draft }
//   olderId: id of the oldest message shown, if there may be older ones
//   isLatest: showing the newest messages (live updates, sticks to the bottom)
//   aroundId: opened at this message (replies, pinned banner): highlighted,
//             scrolled to, no live updates (the ↓ button goes to the latest)
//   autoLimits: { video, other } bytes when auto-download is on (data-auto:
//               app.js downloads smaller media by itself), else null
//   newestId: the newest message shown, when there are newer ones (around
//             pages, comments from the first): loaded while scrolling down
//   fromStart: a post's comments from the first one (not live until the
//              newest is loaded)
//   gotoId: opened at this message, but the page reaches the newest one, so
//           it's a normal live page, highlighted and scrolled there
//   pinned: the chat's pinned message, for the banner under the header
//   subtitle: the header's second line (tg.chatSubtitle), updated by polls
//   mentions: unread mentions of us: an @ button jumps to the oldest
//   unreadAfter: where the "Unread messages" line goes (see messageItems)
//   readOnly: { text, join, mute } when we can't post here (tg.postBlock):
//             the send bar shows the reason (and a Join button) instead; in
//             channels you only read (mute), a Mute/Unmute button like Telegram
//   muted: the chat's notifications are muted (for that button)
//   forward: { from, ids, title, preview } to forward from here (with an
//            optional comment typed in the box), or null
//   thread: a forum topic or a post's comments, or null: { query
//           ('topic=<id>' / 'thread=<root>&from=<channel>', added to every
//           link and request of the page), title, subtitle, back: { href,
//           label }, root: markup of the post atop its comments }
// "2 scheduled messages" (the link above the message box, 0.9.5).
function scheduledLabel(n) {
  return n === 1 ? '1 scheduled message' : (n || 0) + ' scheduled messages';
}

// A chat's scheduled messages (0.9.5), drawn like the chat: each one as
// its bubble (photos, albums, files as usual), dated by when it will be
// sent (TDLib gives scheduled messages no date of their own), with Send now
// and Delete under it (plain forms). public/scheduled.js shows the photos.
// list: tg.scheduledMessages().
function scheduledPage(platform, csrf, chat, list, peers, message, error) {
  // Albums stay together: the messages of one album share a block.
  const groups = [];
  list.forEach(function (m) {
    const at = m.scheduling_state && m.scheduling_state.send_date || 0;
    const shown = Object.assign({}, m, { date: at || m.date });
    const prev = groups[groups.length - 1];
    if (prev && m.media_album_id && m.media_album_id !== '0' && prev.album === m.media_album_id) {
      prev.msgs.push(shown);
    } else {
      groups.push({ album: m.media_album_id, msgs: [shown] });
    }
  });
  const rows = groups.map(function (g) {
    const ids = g.msgs.map(function (m) { return m.id; });
    return html`<div class="scheduled-item">
<ul class="messages">${messageItems(chat, g.msgs, peers, { back: '/chat/' + chat.id + '/scheduled' })}</ul>
<div class="scheduled-actions">
  <form method="post" action="/chat/${chat.id}/scheduled/${ids[0]}/send">${csrfField(csrf)}<input type="hidden" name="ids" value="${ids.join(',')}"><button type="submit" class="button secondary">Send now</button></form>
  <form method="post" action="/chat/${chat.id}/scheduled/${ids[0]}/delete">${csrfField(csrf)}<input type="hidden" name="ids" value="${ids.join(',')}"><button type="submit" class="button danger">Delete</button></form>
</div>
</div>`;
  });
  return layout({
    title: 'Scheduled',
    platform: platform,
    bodyClass: 'chat-page scheduled-page',
    back: { href: '/chat/' + chat.id + '#bottom', label: 'Back' },
    scripts: ['/static/scheduled.js'],
    body: html`
${message ? html`<p class="group-message saved">${message}</p>` : ''}
${error ? html`<p class="group-message error">${error}</p>` : ''}
${rows.length ? rows : html`<p class="group-note center">No scheduled messages.</p>`}`
  });
}

// Sending photos and videos without JavaScript: a plain multipart form.
// query: the thread's query ('topic=5'...), error: what went wrong.
function attachPage(platform, csrf, chat, query, error) {
  const q = query ? '?' + query : '';
  return layout({
    title: 'Send photos',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chat/' + chat.id + q + '#bottom', label: 'Back' },
    body: html`
${error ? html`<p class="group-message error">${error}</p>` : ''}
<form method="post" action="/chat/${chat.id}/attach${q}" enctype="multipart/form-data">
  ${csrfField(csrf)}
  <p class="group-title">Photos and videos (up to 10)</p>
  <div class="group fields"><input type="file" name="files" accept="image/*,video/*" multiple></div>
  <p class="group-title">Caption</p>
  <div class="group fields"><input type="text" name="caption" maxlength="1024" placeholder="Add a caption (optional)"></div>
  <div class="actions"><button type="submit" class="button">Send</button></div>
</form>
<p class="group-title">Or</p>
<div class="group"><a class="item" href="/chat/${chat.id}/poll${q}">Create a poll</a></div>`
  });
}

function chatPage(opts) {
  const chat = opts.chat;
  const peers = opts.peers;
  const saved = peers.isSavedMessages(chat);
  const thread = opts.thread || null;
  const q = thread ? '?' + thread.query : '';      // for links without a query
  const qa = thread ? '&' + thread.query : '';     // for links with one
  const title = thread ? thread.title : saved ? 'Saved Messages' : (chat.title || 'Deleted account');
  const oldest = opts.messages.length ? opts.messages[0].id : '';
  const threadAttr = html`${thread ? html` data-thread="${thread.query}"` : ''}${opts.autoLimits ? html` data-auto="${opts.autoLimits.video},${opts.autoLimits.other}"` : ''}`;
  // data-newest (0.9.4): the page doesn't reach the newest message yet;
  // app.js loads newer ones while scrolling down and goes live at the end.
  const newestAttr = opts.newestId ? html` data-newest="${opts.newestId}"` : '';
  const live = opts.isLatest
    ? html`id="live" data-poll="/chat/${chat.id}/messages" data-version="${opts.version}" data-stick="1" data-oldest="${oldest}" data-unread="${opts.unreadAfter || ''}"${threadAttr}${opts.gotoId ? html` data-goto="${opts.gotoId}"` : ''}`
    : opts.aroundId
      ? html`id="live" data-poll="/chat/${chat.id}/messages" data-stick="1" data-oldest="${oldest}" data-around="${opts.aroundId}"${threadAttr}${newestAttr}`
      : opts.fromStart
        ? html`id="live" data-poll="/chat/${chat.id}/messages" data-stick="1" data-oldest="${oldest}"${threadAttr}${newestAttr}`
        : '';
  const scripted = opts.isLatest || !!opts.aroundId || !!opts.fromStart;
  // The newest messages (comments started from the first: ?latest=1).
  const latestHref = '/chat/' + chat.id + (thread ? '?' + thread.query + '&latest=1' : '') + '#bottom';
  const pinned = opts.pinned;
  const fwd = opts.forward;
  // A reply set up from elsewhere (the info page's viewer): { id, title, text }.
  const rep = !fwd && opts.reply ? opts.reply : null;
  const strip = fwd ? { title: fwd.title, text: fwd.preview } : rep;
  return layout({
    title: title,
    subtitle: thread ? thread.subtitle : opts.subtitle || '',
    platform: opts.platform,
    bodyClass: 'chat-page' + (pinned || opts.search ? ' has-pinned' : '') + (strip ? ' compose-extra' : '') +
      (opts.readOnly && opts.readOnly.join ? ' compose-tall' : ''),
    back: thread ? thread.back : { href: opts.backHref || '/chats', label: 'Chats' },
    // The title and picture open the chat's info (a topic: the group's).
    titleHref: thread && thread.root ? null : '/chat/' + chat.id + '/info',
    right: saved ? savedMessagesAvatar('small') : avatar(chat.title, chat.accent_color_id, chat.id, 'small', chatPhoto(chat)),
    scripts: scripted ? ['/static/viewer.js', '/static/app.js'] : [],
    body: html`
${opts.search ? searchStrip(chat, opts.search, q, qa) : pinned ? pinnedBar(chat, pinned, opts.pins || [], thread && thread.topic ? thread.query : '') : ''}
${thread && thread.root ? html`<ul class="messages thread-root">${thread.root}</ul><p class="thread-start" id="thread-start"${opts.messages.length ? '' : html` style="display:none"`}>Comments</p>` : ''}
${opts.olderId ? html`<p class="more" id="older-wrap"><a href="/chat/${chat.id}?before=${opts.olderId}${qa}" id="older">Older messages</a></p>` : ''}
<ul class="messages" ${live}>${messageItems(chat, opts.messages, peers, { replies: opts.replies, unreadAfter: opts.unreadAfter, empty: thread && thread.root ? 'No comments yet.' : '', hideReplyTo: thread && thread.rootId, highlight: opts.aroundId || opts.gotoId, back: '/chat/' + chat.id + q })}</ul>
${opts.isLatest ? '' : html`<p class="more" id="latest-wrap"><a href="${latestHref}">Latest messages</a></p>`}
<div class="compose-spacer"></div>
${opts.isLatest ? html`<a href="#bottom" id="jump" class="jump" aria-label="Jump to the latest message"><span class="chevron"></span></a>` : ''}
${opts.isLatest && (!thread || thread.topic) ? html`<a href="#" id="mention-jump" class="mention-jump${opts.mentions ? ' show' : ''}" aria-label="Jump to a mention of you">@</a>` : ''}
${opts.isLatest && (!thread || thread.topic) ? html`<a href="#" id="reaction-jump" class="reaction-jump${opts.reactions ? ' show' : ''}${opts.mentions ? ' above' : ''}" aria-label="Jump to a new reaction">${icons.heart}</a>` : ''}
${opts.aroundId || opts.fromStart ? html`<a href="${latestHref}" id="jump" class="jump show" aria-label="Jump to the latest message"><span class="chevron"></span></a>` : ''}
${opts.readOnly && opts.readOnly.mute ? html`<form method="post" action="/chat/${chat.id}/mute" class="compose readonly" id="compose">
  ${csrfField(opts.csrf)}
  <input type="hidden" name="mute" id="mute-value" value="${opts.muted ? '0' : '1'}">
  <button type="submit" class="mute-toggle" id="mute-toggle">${opts.muted ? 'Unmute' : 'Mute'}</button>
</form>` : opts.readOnly ? html`<form method="post" action="/chat/${chat.id}/join${q}" class="compose readonly" id="compose">
  ${csrfField(opts.csrf)}
  <span class="readonly-text">${opts.readOnly.text}</span>
  ${opts.readOnly.join ? html`<button type="submit" class="button join">Join</button>` : ''}
</form>` : html`<form method="post" action="/chat/${chat.id}/send${q}" class="compose" id="compose">
  ${csrfField(opts.csrf)}
  <p class="error" id="send-error"${opts.error ? '' : html` style="display:none"`}>${opts.error || ''}</p>
  <div class="compose-mode" id="compose-mode"${strip ? '' : html` style="display:none"`}><a href="${strip ? '/chat/' + chat.id + q + '#bottom' : '#'}" class="compose-cancel" id="compose-cancel" aria-label="Cancel">&#215;</a><span class="compose-title" id="compose-title">${strip ? strip.title : ''}</span><span class="compose-text" id="compose-mode-text">${strip ? strip.text : ''}</span></div>
  <input type="hidden" name="reply_to" id="compose-reply" value="${rep ? rep.id : ''}">
  <input type="hidden" name="edit" id="compose-edit" value="">
  <input type="hidden" name="fwd_from" id="compose-fwd-from" value="${fwd ? fwd.from : ''}">
  <input type="hidden" name="fwd_ids" id="compose-fwd-ids" value="${fwd ? fwd.ids.join(',') : ''}">
  <input type="hidden" name="media" id="compose-media" value="">
  <input type="hidden" name="schedule" id="compose-schedule" value="">
  <a href="/chat/${chat.id}/scheduled" class="scheduled-link" id="scheduled-link"${opts.scheduled ? '' : html` style="display:none"`}>${icons.clock}<span id="scheduled-count">${scheduledLabel(opts.scheduled)}</span></a>
  <div class="schedule-row" id="schedule-row" style="display:none">
    <span class="schedule-label">Send at</span><input type="datetime-local" id="schedule-at">
    <a href="#" class="compose-cancel" id="schedule-cancel" aria-label="Cancel">&#215;</a>
  </div>
  <div class="attach-strip" id="attach-strip" style="display:none"></div>
  <div class="mention-suggest" id="mention-suggest" style="display:none"${showsSenders(chat) ? html` data-group="1"` : ''}></div>
  <div class="row">
    <span class="attach" id="attach-camera"><a href="/chat/${chat.id}/attach${q}" aria-label="Take a photo or video">${icons.camera}</a></span>
    <span class="attach" id="attach"><a href="/chat/${chat.id}/attach${q}" aria-label="Send photos or videos from the library">${icons.clip}</a></span>
    <input type="text" name="text" id="compose-text" class="text-input" maxlength="4096" autocomplete="off" placeholder="Message" value="${opts.draft || ''}">
    <a href="/chat/${chat.id}/stickers${q}" class="sticker-open" id="sticker-open" aria-label="Stickers and GIFs">${icons.sticker}</a>
    <button type="submit" class="send" id="send" title="Send" aria-label="Send">${icons.send}</button>
  </div>
</form>`}
<a name="bottom" id="bottom"></a>`
  });
}

module.exports = { chatPage, attachPage, scheduledPage, pinnedPage, messageItems, attached, mediaInfo };
