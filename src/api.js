'use strict';

// The JSON the app gets (1.18.2: from server.js): messages, chats,
// reactions, entities and the other builders.

const tr = require('./lang').t;
const { stickerSources, fitSticker, animatedEmoji } = require('./views/stickers');
const { previewAuthor } = require('./views/chats');
const { mediaInfo } = require('./views/chat');
const { pollData } = require('./views/poll');
const apiFileUrl = require('./views/avatar').fileUrl;
const { linkPreviewData } = require('./views/linkpreview');
const { mediaFile, imageFileUrl } = require('./views/media');
const { emojiUrl, emojiRanges } = require('./emoji');
const { previewText, mediaPreview, contentText, serviceText, serviceOpts } = require('./views/content');
// ---- app 0.5.5: search, links, join, mute ----
// GET /api/v1/search?q=[&offset=]: chats by name (first page only) and
// JSON answers never carry half an emoji (a lone UTF-16 surrogate, left by
// cutting text at a length): JSON.stringify writes it as \udXXX, which is
// valid for browsers but iOS's NSJSONSerialization refuses the whole answer
// (app 0.5.5's search failed on it). It becomes U+FFFD, the same length,
// so entity offsets stay right.
function wellFormed(text) {
  // Whole pairs stay; any surrogate left alone is replaced.
  return text.replace(/[\ud800-\udbff][\udc00-\udfff]|[\ud800-\udfff]/g, function (c) {
    return c.length === 2 ? c : '\ufffd';
  });
}

// 1.13.2: a chat as search shows it (Telegram's look): the name and its
// search line (last seen, members, @name), no date, ticks or badges.
function apiSearchChat(tg, chat) {
  const row = apiChat(tg, chat);
  const sub = tg.searchSubtitle(chat);
  Object.assign(row, {
    preview: sub, sub: sub, who: '', label: 0, topic: '', thumb: null, draft: null, date: 0, out: false, read: false,
    marked: false, unread: 0, mentions: 0, reactions: 0, pinned: false, lastRead: 0,
    compact: true   // (the app's short search row)
  });
  row.emoji = { title: row.emoji ? row.emoji.title : [], who: [], preview: [], draft: [] };
  return row;
}

// The message's text around the first match (like the website's snippet),
// on one line, with "..." where it's cut.
function searchSnippet(m, query) {
  const media = mediaPreview(m);
  const text = String(media ? media.text : previewText(m)).replace(/\s+/g, ' ').trim();
  const at = text.toLowerCase().indexOf(query.toLowerCase());
  let start = at > 30 ? at - 30 : 0;
  let end = Math.min(text.length, start + 120);
  // Not inside an emoji (a surrogate pair).
  if (/[\udc00-\udfff]/.test(text.charAt(start))) start++;
  if (/[\ud800-\udbff]/.test(text.charAt(end - 1))) end--;
  const part = text.slice(start, end);
  return (start > 0 ? '...' : '') + part + (end < text.length ? '...' : '');
}

// A reply's quote (app 0.4.1): the original's sender and a line of it,
// from tg.replyTargets (null = deleted). Replies to other chats don't jump.
function apiReply(tg, chat, m, replies) {
  const r = m.reply_to;
  if (r && r._ !== 'messageReplyToMessage') return null;
  if (!r) return null;
  const quoted = r.quote && r.quote.text && r.quote.text.text ? r.quote.text.text.replace(/\s+/g, ' ').trim().slice(0, 100) : '';
  // Another chat's message (or one Telegram gives no place for: chat and
  // message 0), unless it's one of this chat's we have.
  // (1.18.1: the old basic group of a converted one counts as this chat.)
  const old = tg.oldChatOf(chat.id);
  const same = !r.chat_id || r.chat_id === chat.id || (old && r.chat_id === old);
  const here = r.message_id && same && replies && replies.get(r.message_id);
  if (!here && ((!same) || (!r.message_id && (r.origin || r.content || quoted)))) {
    // (1.13.0) Another chat's message: who wrote it (its origin) or the
    // chat, and the quote or a line of it; no jumping there. (Telegram may
    // not give its id: it was dropped before.)
    const other = tg.getChat(r.chat_id);
    const who = r.origin ? tg.forwardedFrom({ forward_info: { origin: r.origin } }) : '';
    // (A tap opens that chat at it when we know where it is: chat / msg.)
    return { id: 0, name: who || (other ? other.title : '') || tr('Reply'),
      text: quoted ? '\u201c' + quoted + '\u201d' : (r.content ? contentText(r.content) || '' : '') || tr('Message'),
      quote: !!quoted, color: -1,
      // (Can't be opened: a person's message is from a private chat.)
      away: other && r.message_id ? undefined
        : (r.origin && (r.origin._ === 'messageOriginUser' || r.origin._ === 'messageOriginHiddenUser') ? 'private' : 'chat'),
      chat: other && r.message_id ? r.chat_id : undefined, msg: other && r.message_id ? r.message_id : undefined,
      quoteText: r.quote && r.quote.text ? r.quote.text.text.slice(0, 1024) : undefined,
      quotePos: r.quote ? r.quote.position || 0 : undefined };
  }
  if (!r.message_id) return null;
  const target = replies ? replies.get(r.message_id) : undefined;
  if (target === undefined) return null;
  if (!target) return { id: r.message_id, name: '', text: tr('Deleted message'), deleted: true, color: -1 };
  const a = tg.senderAccent(target);
  // (1.15.0) A photo / video's small picture in the quote, like
  // Telegram's; one photo of an album is "Photo", not "Album" (a reply to
  // it is to that photo: the app lights that one up).
  const pv = mediaPreview(target);
  const thumb = pv && (pv.mini || pv.file)
    ? { mini: pv.mini && pv.mini.data ? pv.mini.data : '', src: apiFileUrl(pv.file), round: !!pv.round, spoiler: !!pv.spoiler }
    : undefined;
  const inAlbum = !!(target.media_album_id && target.media_album_id !== '0');
  const c = target.content;
  const caption = c && c.caption && c.caption.text ? c.caption.text.replace(/\s+/g, ' ').trim().slice(0, 100) : '';
  const itemLine = inAlbum && pv && !caption ? (c._ === 'messageVideo' ? tr('Video') : c._ === 'messagePhoto' ? tr('Photo') : '') : '';
  // (1.11.0: a reply quoting a piece shows the piece; 1.13.0: the whole
  // piece and where it starts, highlighted when the quote is tapped.)
  return {
    thumb: thumb,
    quoteText: r.quote && r.quote.text ? r.quote.text.text.slice(0, 1024) : undefined,
    quotePos: r.quote ? r.quote.position || 0 : undefined,
    id: target.id,
    name: tg.senderName(target),
    text: quoted ? '\u201c' + quoted + '\u201d' : itemLine || quoteLine(target),
    quote: !!quoted,
    color: Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1,
    senderId: target.sender_id ? (target.sender_id.user_id || target.sender_id.chat_id || 0) : 0
  };
}

// Formatted text for the app (0.5.5): the website's entities (views/
// entities.js) as { t, o, l } (UTF-16 offsets, like NSString), plus u (a
// link's URL) or user (a mention by id). Unknown kinds are left out.
const ENTITY_KINDS = {
  textEntityTypeBold: 'bold', textEntityTypeItalic: 'italic', textEntityTypeUnderline: 'underline',
  textEntityTypeStrikethrough: 'strike', textEntityTypeCode: 'code', textEntityTypePre: 'pre',
  textEntityTypePreCode: 'pre', textEntityTypeSpoiler: 'spoiler', textEntityTypeBlockQuote: 'quote',
  textEntityTypeExpandableBlockQuote: 'quote', textEntityTypeUrl: 'url', textEntityTypeTextUrl: 'url',
  textEntityTypeEmailAddress: 'email', textEntityTypePhoneNumber: 'phone', textEntityTypeMention: 'mention',
  textEntityTypeMentionName: 'mentionName', textEntityTypeHashtag: 'hashtag', textEntityTypeCashtag: 'hashtag',
  textEntityTypeBotCommand: 'command'
};

// 1.20.0: custom emoji. A picture by the emoji's id (the server makes it
// once for everyone: api-emoji.js); side in pixels, anim = a looping GIF.
function customEmojiUrl(id, anim, side) {
  return '/api/v1/custom-emoji/' + id + '?s=' + side + (anim ? '&m=anim' : '');
}

// The text's emoji ranges with its custom emoji in them: [offset, length,
// picture, 0, id, repaint] (repaint 1: drawn in the text's color, like
// Telegram's text-colored emoji), replacing the plain emoji under them.
function withCustomEmoji(ranges, ft, tg) {
  const ents = ((ft && ft.entities) || []).filter(function (e) {
    return e.type && e.type._ === 'textEntityTypeCustomEmoji' && e.length > 0 && e.offset >= 0;
  }).slice(0, 300);
  if (!ents.length) return ranges;
  const custom = ents.map(function (e) {
    const id = String(e.type.custom_emoji_id);
    const st = tg && tg.customEmojiSticker(id);
    const repaint = st && st.full_type && st.full_type.needs_repainting ? 1 : 0;
    return [e.offset, e.length, customEmojiUrl(id, false, 64), 0, id, repaint];
  });
  const kept = ranges.filter(function (r) {
    return !custom.some(function (c) { return r[0] < c[0] + c[1] && c[0] < r[0] + r[1]; });
  });
  return kept.concat(custom).sort(function (a, b) { return a[0] - b[0]; });
}

// 1.20.2: a list row's preview (the message's text or caption, its spaces
// folded, maybe after a file's name) with the message's custom emoji in
// its emoji ranges: each found in order by its stand-in emoji. Unknown
// stickers are asked for in the background (text-colored ones then come
// right with the next answer).
function previewEmoji(msg, preview, tg) {
  const ranges = emojiRanges(preview);
  const c = msg && msg.content;
  const ft = c && (c._ === 'messageText' ? c.text : c.caption);
  const ents = ((ft && ft.entities) || []).filter(function (e) {
    return e.type && e.type._ === 'textEntityTypeCustomEmoji' && e.length > 0;
  }).sort(function (a, b) { return a.offset - b.offset; }).slice(0, 100);
  if (!ents.length || !preview) return ranges;
  const mapped = [];
  let from = 0;
  ents.forEach(function (e) {
    const stand = ft.text.substr(e.offset, e.length);
    const at = stand ? preview.indexOf(stand, from) : -1;
    if (at < 0) return;
    mapped.push({ offset: at, length: stand.length, type: e.type });
    from = at + stand.length;
  });
  if (tg && tg.loadCustomEmoji) tg.loadCustomEmoji(mapped.map(function (e) { return e.type.custom_emoji_id; })).catch(function () {});
  return withCustomEmoji(ranges, { entities: mapped }, tg);
}

// 1.20.3: where each character of a text lands once its spaces are folded
// (runs of white space -> one space, trimmed): idx[i] for i in 0..length.
function foldIndex(text) {
  const idx = new Array(text.length + 1);
  let out = 0, inRun = false, started = false;
  for (let i = 0; i < text.length; i++) {
    if (/\s/.test(text[i])) {
      if (!started) { idx[i] = 0; continue; }
      if (!inRun) { inRun = true; idx[i] = out; out++; } else idx[i] = out - 1;
    } else {
      inRun = false;
      started = true;
      idx[i] = out;
      out++;
    }
  }
  idx[text.length] = out;
  return idx;
}

const PREVIEW_FORMATS = {
  textEntityTypeBold: 'bold', textEntityTypeItalic: 'italic', textEntityTypeUnderline: 'underline',
  textEntityTypeStrikethrough: 'strike', textEntityTypeSpoiler: 'spoiler', textEntityTypeCode: 'code',
  textEntityTypePre: 'code', textEntityTypePreCode: 'code'
};

// 1.20.3: a list row's formatting, like Telegram's apps: the formatted
// text's bold / italic / underline / strike / code / spoiler moved onto the
// folded preview ([{ t, o, l }]); the text is found in the preview (after
// a file's name, say) by its folded start. Empty when it isn't there.
function previewFormat(ft, preview) {
  if (!ft || !ft.text || !preview) return [];
  const ents = (ft.entities || []).filter(function (e) { return e.type && PREVIEW_FORMATS[e.type._] && e.length > 0; });
  if (!ents.length) return [];
  const idx = foldIndex(ft.text);
  const folded = ft.text.replace(/\s+/g, ' ').trim();
  const base = preview.indexOf(folded.slice(0, Math.min(30, folded.length)));
  if (base < 0) return [];
  const out = [];
  ents.slice(0, 100).forEach(function (e) {
    const a = e.offset, b = Math.min(e.offset + e.length, ft.text.length);
    if (a < 0 || a >= b) return;
    const o = base + idx[a], end = Math.min(base + idx[b], preview.length);
    if (end > o) out.push({ t: PREVIEW_FORMATS[e.type._], o: o, l: end - o });
  });
  return out;
}

// The formatted text a list row's preview comes from (a text, a caption).
function previewSource(msg) {
  const c = msg && msg.content;
  return c ? (c._ === 'messageText' ? c.text : c.caption) || null : null;
}

// A message that is one custom emoji and nothing else: shown big and
// moving (looping, like Telegram's), as the app's animoji; a tap opens
// its pack. Null when its sticker isn't known yet (then it's inline).
function customAnimoji(m, tg) {
  // Telegram sends a lone custom emoji as an animated emoji whose
  // sticker is the custom emoji's: the same, looping, with its pack.
  const ae = m.content._ === 'messageAnimatedEmoji' ? m.content.animated_emoji : null;
  const aes = ae && ae.sticker;
  if (aes && aes.full_type && aes.full_type._ === 'stickerFullTypeCustomEmoji' && aes.full_type.custom_emoji_id) {
    const cid = String(aes.full_type.custom_emoji_id);
    const f = aes.format && aes.format._;
    return {
      w: 120, h: 120, still: customEmojiUrl(cid, false, 300),
      anim: f === 'stickerFormatWebm' || f === 'stickerFormatTgs' ? customEmojiUrl(cid, true, 300) : '',
      emoji: m.content.emoji || aes.emoji || '', loop: true, set: aes.set_id && String(aes.set_id) !== '0' ? String(aes.set_id) : ''
    };
  }
  const ft = m.content._ === 'messageText' ? m.content.text : null;
  if (!ft || !ft.entities || ft.entities.length !== 1) return null;
  const e = ft.entities[0];
  if (!e.type || e.type._ !== 'textEntityTypeCustomEmoji' || ft.text.trim() !== ft.text.substr(e.offset, e.length)) return null;
  const id = String(e.type.custom_emoji_id);
  const st = tg.customEmojiSticker(id);
  if (!st) return null;
  const format = st.format && st.format._;
  const moving = format === 'stickerFormatWebm' || format === 'stickerFormatTgs';
  return {
    w: 120, h: 120, still: customEmojiUrl(id, false, 300), anim: moving ? customEmojiUrl(id, true, 300) : '',
    emoji: st.emoji || '', loop: true, set: st.set_id && String(st.set_id) !== '0' ? String(st.set_id) : ''
  };
}

function apiEntities(ft) {
  if (!ft || !ft.entities || !ft.entities.length) return [];
  const len = (ft.text || '').length;
  return ft.entities.filter(function (e) {
    return ENTITY_KINDS[e.type._] && e.length > 0 && e.offset >= 0 && e.offset + e.length <= len;
  }).map(function (e) {
    const out = { t: ENTITY_KINDS[e.type._], o: e.offset, l: e.length };
    if (e.type._ === 'textEntityTypeUrl') out.u = ft.text.substr(e.offset, e.length);
    if (e.type._ === 'textEntityTypeTextUrl') out.u = String(e.type.url || '');
    if (e.type._ === 'textEntityTypeMentionName') out.user = e.type.user_id;
    return out;
  });
}

// Formatting chosen in the app before sending (1.6.0): `entities` = JSON
// [{ t, o, l, u? }] (UTF-16 offsets into the text as typed, before the
// server trims it: lead = what the trim took off the start). Only these
// kinds, checked and clipped to the text; a link only to http(s) (a bare
// name gets http://, like Telegram's apps). Returns TDLib textEntity objects.
const FORMAT_KINDS = {
  bold: 'textEntityTypeBold', italic: 'textEntityTypeItalic', underline: 'textEntityTypeUnderline',
  strike: 'textEntityTypeStrikethrough', spoiler: 'textEntityTypeSpoiler', code: 'textEntityTypeCode',
  link: 'textEntityTypeTextUrl',
  // 1.20.1: a custom emoji (Telegram Premium), { t: 'emoji', o, l, id }
  emoji: 'textEntityTypeCustomEmoji'
};
function parseFormat(raw, text, lead) {
  if (typeof raw !== 'string' || !raw || raw.length > 20000) return [];
  let list;
  try { list = JSON.parse(raw); } catch (err) { return []; }
  if (!Array.isArray(list)) return [];
  const out = [];
  list.slice(0, 100).forEach(function (e) {
    if (!e || typeof e !== 'object' || !Object.prototype.hasOwnProperty.call(FORMAT_KINDS, e.t)) return;
    let o = Number(e.o) - (lead || 0), l = Number(e.l);
    if (!Number.isInteger(o) || !Number.isInteger(l)) return;
    if (o < 0) { l += o; o = 0; }
    l = Math.min(l, text.length - o);
    if (l <= 0) return;
    const type = { _: FORMAT_KINDS[e.t] };
    if (e.t === 'link') {
      let url = String(e.u || '').trim();
      if (!url || url.length > 2048 || /\s/.test(url)) return;
      if (!/^[a-z][a-z0-9+.-]*:/i.test(url)) url = 'http://' + url;
      if (!/^https?:\/\/[^\/]/i.test(url)) return;
      type.url = url;
    }
    if (e.t === 'emoji') {
      const id = String(e.id || '');
      if (!/^\d{1,20}$/.test(id) || id === '0') return;
      type.custom_emoji_id = id;
    }
    out.push({ _: 'textEntity', offset: o, length: l, type: type });
  });
  return out;
}

// A message's own formatting, for editing it in the app (1.6.0): the
// kinds parseFormat takes (a pre block counts as monospace; links typed
// as text aren't formatting: Telegram finds them again).
function formatOf(ft) {
  const kinds = {
    textEntityTypeBold: 'bold', textEntityTypeItalic: 'italic', textEntityTypeUnderline: 'underline',
    textEntityTypeStrikethrough: 'strike', textEntityTypeSpoiler: 'spoiler', textEntityTypeCode: 'code',
    textEntityTypePre: 'code', textEntityTypePreCode: 'code', textEntityTypeTextUrl: 'link',
    textEntityTypeCustomEmoji: 'emoji'
  };
  if (!ft || !ft.entities) return [];
  const len = (ft.text || '').length;
  return ft.entities.filter(function (e) {
    return kinds[e.type._] && e.length > 0 && e.offset >= 0 && e.offset + e.length <= len;
  }).map(function (e) {
    const out = { t: kinds[e.type._], o: e.offset, l: e.length };
    if (e.type._ === 'textEntityTypeTextUrl') out.u = String(e.type.url || '');
    // (1.20.1: a custom emoji keeps its id and picture while editing)
    if (e.type._ === 'textEntityTypeCustomEmoji') {
      out.id = String(e.type.custom_emoji_id);
      out.pic = customEmojiUrl(out.id, false, 64);
    }
    return out;
  });
}

// 1.20.2: a chat's draft for the app: { text, replyTo, entities } (its
// formatting and custom emoji, as formatOf gives a message's).
function apiDraft(d) {
  if (!d) return null;
  const entities = formatOf(d.ft);
  return { text: d.text, replyTo: d.replyTo, entities: entities.length ? entities : undefined };
}

function apiLinkPreview(content) {
  const d = linkPreviewData(content);
  if (!d) return undefined;
  const out = { url: d.url, site: d.site, title: d.title, text: d.text };
  if (d.photo) out.photo = { src: apiFileUrl(d.photo.file), w: d.photo.w, h: d.photo.h, mini: d.photo.mini, big: d.photo.big };
  return out;
}

// 1.11.0: with tg and the chat, a pill also names who left it (`who`:
// [{ id, chat, photo, name, color }], Telegram's recent senders) when
// there are fewer than 4 reactions in all, and always in private chats.
// (1.20.1) A reaction key's picture: an emoji's, or a custom emoji's
// ('custom:<id>').
function reactionPic(key) {
  const custom = /^custom:(\d{1,20})$/.exec(key || '');
  return custom ? customEmojiUrl(custom[1], false, 64) : emojiUrl(key);
}

function apiReactions(m, tg, chat) {
  const list = m.interaction_info && m.interaction_info.reactions && m.interaction_info.reactions.reactions;
  if (!list || !list.length) return [];
  const total = list.reduce(function (n, r) { return n + (r.total_count || 0); }, 0);
  // (1.14.1: never in channels, which don't say who reacted: ours alone
  // showed there.)
  const faces = !!tg && !isChannelChat(chat) && (total < 4 || (chat && chat.type && chat.type._ === 'chatTypePrivate'));
  // (1.19.1: asked for when Telegram hasn't listed them yet)
  const asked = faces && chat && tg.reactorsOf ? tg.reactorsOf(chat.id, m) : null;
  return list.map(function (r) {
    // (1.20.1: a custom emoji's pill is keyed 'custom:<id>', which /react
    // takes back: tapping it adds the same, like Telegram's)
    const custom = r.type._ === 'reactionTypeCustomEmoji' ? String(r.type.custom_emoji_id) : '';
    if (r.type._ === 'reactionTypeEmoji' || custom) {
      const key = custom ? 'custom:' + custom : r.type.emoji;
      const out = custom
        ? { emoji: key, custom: custom, pic: customEmojiUrl(custom, false, 64), count: r.total_count, chosen: !!r.is_chosen }
        : { emoji: key, pic: emojiUrl(key), count: r.total_count, chosen: !!r.is_chosen };
      let senders = r.recent_sender_ids || [];
      if (asked && asked[key] && asked[key].length > senders.length) senders = asked[key];
      // (A private chat may not list them: ours if chosen, the rest theirs.)
      if (faces && !senders.length && chat && chat.type && chat.type._ === 'chatTypePrivate' && tg.myUserId()) {
        const user = function (id) { return { _: 'messageSenderUser', user_id: id }; };
        senders = [];
        if (r.is_chosen) senders.push(user(tg.myUserId()));
        if (r.total_count > senders.length && chat.type.user_id !== tg.myUserId()) senders.push(user(chat.type.user_id));
      }
      // (1.14.1) Ours as TDLib has it at once (is_chosen), not as
      // Telegram's list of senders has it, which comes seconds later: a
      // pill we just chose showed a count, not our face, and one we took
      // back kept it.
      const myId = tg && tg.myUserId();
      if (faces && myId) {
        const mine = function (sid) { return sid._ === 'messageSenderUser' && sid.user_id === myId; };
        const has = senders.some(mine);
        if (r.is_chosen && !has) senders = [{ _: 'messageSenderUser', user_id: myId }].concat(senders);
        else if (!r.is_chosen && has) senders = senders.filter(function (sid) { return !mine(sid); });
      }
      if (faces && senders.length && senders.length >= r.total_count) {
        out.who = senders.slice(0, 3).map(function (sid) {
          const x = { sender_id: sid };
          const a = tg.senderAccent(x);
          return { id: sid.user_id || sid.chat_id || 0, chat: sid._ === 'messageSenderChat', name: tg.senderName(x),
            photo: apiFileUrl(tg.senderPhoto(x)), color: Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1 };
        });
      }
      return out;
    }
    return { other: r.type._ === 'reactionTypePaid' ? '⭐' : '◆', count: r.total_count };
  });
}

function voiceWaveform(b64) {
  if (!b64 || typeof b64 !== 'string') return [];
  const buf = Buffer.from(b64, 'base64');
  const n = Math.min(Math.floor(buf.length * 8 / 5), 200);
  const out = [];
  for (let i = 0; i < n; i++) {
    const at = Math.floor(i * 5 / 8);
    const two = buf[at] | ((buf[at + 1] || 0) << 8);
    out.push((two >> ((i * 5) % 8)) & 31);
  }
  return out;
}

// (1.5.0) Is it a channel (service messages are worded for one)?
function isChannelChat(chat) {
  return !!(chat && chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel);
}

// Who a forwarded message came from, for the app's tap on the name.
// 1.22.4: forwarded from a channel's post?
function fromChannel(m) {
  return !!(m.forward_info && m.forward_info.origin && m.forward_info.origin._ === 'messageOriginChannel');
}

// 1.22.4: the author's signature shown with a post's time: a channel's
// own post, or in Saved Messages a forward from a channel. Shortened.
function postSignature(m, isChannel, saved) {
  let s = '';
  if (isChannel) s = m.author_signature || '';
  else if (saved && fromChannel(m)) s = m.forward_info.origin.author_signature || '';
  s = String(s).trim();
  if (!s) return undefined;
  return Array.from(s).length > 24 ? Array.from(s).slice(0, 23).join('') + '\u2026' : s;
}

// 1.22.4: { chat, msg } of where a saved forward came from, or undefined.
function forwardSource(f) {
  if (!f) return undefined;
  const src = f.source;
  if (src && src.chat_id && src.message_id) return { chat: src.chat_id, msg: src.message_id };
  const o = f.origin;
  if (o && o._ === 'messageOriginChannel' && o.chat_id && o.message_id) return { chat: o.chat_id, msg: o.message_id };
  return undefined;
}

function fwdOrigin(o) {
  if (!o) return { id: 0, chat: false };
  if (o._ === 'messageOriginUser') return { id: o.sender_user_id, chat: false };
  if (o._ === 'messageOriginChat') return { id: o.sender_chat_id, chat: true };
  if (o._ === 'messageOriginChannel') return { id: o.chat_id, chat: true };
  return { id: 0, chat: false };
}

// 1.10.4: where a service line names people: [{ o, l, id, chat? }]
// (UTF-16 offsets): the sender (not us) and the users the message is
// about (added, removed, ...), each at its first place after the last.
function serviceLinks(tg, m, text) {
  const me = tg.me && tg.me();
  const people = [];
  if (!m.is_outgoing && m.sender_id) {
    people.push({ sender: m.sender_id });
  }
  const c = m.content || {};
  const ids = (c.member_user_ids || []).concat(c.user_id ? [c.user_id] : []);
  ids.forEach(function (id) { people.push({ sender: { _: 'messageSenderUser', user_id: id } }); });
  const out = [];
  let from = 0;
  people.forEach(function (p) {
    const s = p.sender;
    if (s._ === 'messageSenderUser' && me && s.user_id === me.id) return;
    const name = tg.senderName({ sender_id: s }) || '';
    if (!name) return;
    const at = text.indexOf(name, from);
    if (at < 0) return;
    const link = { o: at, l: name.length, id: s.user_id || s.chat_id };
    if (s._ === 'messageSenderChat') link.chat = true;
    out.push(link);
    from = at + name.length;
  });
  return out.length ? out : undefined;
}

// 1.15.0: a message's place: { lat, lon, live (a live location),
// period, heading, title / address (a venue) }, or null.
function locationOf(c) {
  if (!c) return null;
  if (c._ === 'messageLocation' && c.location) return { lat: c.location.latitude, lon: c.location.longitude };
  if (c._ === 'messageLiveLocation' && c.location && c.location.location) {
    return { lat: c.location.location.latitude, lon: c.location.location.longitude, live: true,
      period: c.location.live_period || 0, heading: c.location.heading || 0, left: c.expires_in || 0 };
  }
  if (c._ === 'messageVenue' && c.venue && c.venue.location) {
    return { lat: c.venue.location.latitude, lon: c.venue.location.longitude, title: c.venue.title || '', address: c.venue.address || '' };
  }
  return null;
}

const FOREVER = 0x7FFFFFFF;
const MAP_W = 230, MAP_H = 150;   // (points; the picture is twice that)

// The app's view of a location (1.15.0): a map tile (photo with `map`),
// and the lines under it (venue: title + address; a running live
// location: "Live location" + updated / until).
function apiLocation(chat, m) {
  const loc = locationOf(m.content);
  if (!loc) return null;
  const ll = loc.lat.toFixed(5) + ',' + loc.lon.toFixed(5);
  const until = loc.live ? (loc.period >= FOREVER ? 0 : m.date + loc.period) : -1;
  // (Stopped: Telegram says no time is left, expires_in 0.)
  const running = loc.live && loc.left > 0 && (until === 0 || until > Date.now() / 1000);
  const map = {
    lat: loc.lat, lon: loc.lon, title: loc.title || '', address: loc.address || '',
    live: running || undefined,
    until: running ? until : undefined,   // (0: until it's stopped)
    period: running ? loc.period : undefined,
    updated: running ? m.edit_date || m.date : undefined,
    // (ours and still running: the app can stop it)
    mine: (running && m.is_outgoing) || undefined
  };
  const photo = {
    w: MAP_W * 2, h: MAP_H * 2, mini: '',
    src: '/map/' + chat.id + '/' + m.id + '?ll=' + ll + (running ? '&live=1' : ''),
    full: '', cached: true, msg: m.id, map: map
  };
  let text = '', entities = [];
  if (loc.title) {
    text = loc.title + (loc.address ? '\n' + loc.address : '');
    entities = [{ t: 'bold', o: 0, l: loc.title.length }];
  } else if (running) {
    // (The app draws "updated ..." under it and the time left: updated,
    // until, period.)
    text = tr('Live location');
    entities = [{ t: 'bold', o: 0, l: text.length }];
  }
  return { photo: photo, text: text, entities: entities };
}

// 1.18.0: what goes beside a sender's name in a group (see apiMessage).
function senderTag(tg, chat, m, isChannel) {
  const user = !isChannel && m.sender_id && m.sender_id.user_id;
  if (!user) return undefined;
  const titles = tg.adminTitles(chat);
  const kept = titles ? titles.get(user) : null;   // (null until Telegram answered)
  const tag = !kept ? m.sender_tag || '' : kept.title || (kept.owner ? tr('owner') : tr('admin'));
  return tag || undefined;
}
// 1.18.1: an admin's tag is drawn in their name's color (Telegram's rule).
function senderIsAdmin(tg, chat, m, isChannel) {
  const user = !isChannel && m.sender_id && m.sender_id.user_id;
  const titles = user ? tg.adminTitles(chat) : null;
  return titles && titles.get(user) ? true : undefined;
}

// 1.18.0: a "changed the group photo" line's picture.
function servicePhoto(m) {
  const p = m.content && m.content._ === 'messageChatChangePhoto' ? m.content.photo : null;
  const sizes = p && p.sizes ? p.sizes.slice().sort(function (a, b) { return a.width - b.width; }) : [];
  if (!sizes.length) return undefined;
  const size = sizes.filter(function (z) { return z.width >= 160; })[0] || sizes[sizes.length - 1];
  return { src: apiFileUrl(size.photo), mini: p.minithumbnail ? p.minithumbnail.data : undefined };
}

// 1.18.3: what the menu may offer, from Telegram's properties (tg.loadProps
// first; none known: undefined, and the app asks /msg/:mid as before):
// r reply, x reply in another chat, f forward, p pin / unpin, e edit the
// text, d delete for me, D for everyone, v Seen By, s stop the poll;
// M = ask /msg/:mid (a caption or photo to edit: the album's details).
function canFlags(tg, chat, m, isChannel) {
  const p = tg.propsOf(m);
  if (!p) return undefined;
  const old = m.chat_id && m.chat_id !== chat.id && !isChannel;   // (a converted group's: replied from the supergroup)
  const c = m.content || {};
  const captioned = c._ !== 'messageText' && c.caption !== undefined;
  return (p.can_be_replied || (old && p.can_be_replied_in_another_chat) ? 'r' : '') +
    (p.can_be_replied_in_another_chat ? 'x' : '') + (p.can_be_forwarded ? 'f' : '') + (p.can_be_pinned ? 'p' : '') +
    (p.can_be_edited && c._ === 'messageText' ? 'e' : '') + (captioned && (p.can_be_edited || p.can_edit_media) ? 'M' : '') +
    (p.can_be_deleted_only_for_self ? 'd' : '') + (p.can_be_deleted_for_all_users ? 'D' : '') +
    (p.can_get_viewers ? 'v' : '') + (p.can_be_edited && c._ === 'messagePoll' && c.poll && !c.poll.is_closed ? 's' : '');
}

// 1.21.1: a music or file row's picture (the cover, the file's
// thumbnail): { src, mini, cached }, or undefined.
function rowPicture(played) {
  if (played.kind !== 'audio' && played.kind !== 'file') return undefined;
  const file = played.kind === 'audio' ? played.cover : played.thumb;
  const src = file ? apiFileUrl(file) : '';
  if (!src) return undefined;
  return { src: src, mini: played.mini && played.mini.data ? played.mini.data : '',
    cached: !!(file.local && file.local.is_downloading_completed) };
}

function apiMessage(tg, chat, m, replies) {
  const isChannel = chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel;
  // (1.17.0) A reply in the Replies chat: the comment it copies, whose
  // reactions show here (and a reaction here goes there: /react).
  const source = replies && tg.isRepliesChat(chat) ? replies.get('src:' + m.id) : null;
  const reactFrom = source ? source.message : m;
  const reactChat = source ? tg.getChat(source.chatId) || chat : chat;
  const text = contentText(m.content);
  const sending = m.sending_state ? m.sending_state._ : '';
  // Photos (app 0.3.0): their size, Telegram's tiny inline preview (base64
  // JPEG), the shown size (>= 460 px wide) and the largest, as /file links.
  // Albums (app 0.3.1): items share `album`. Videos (in albums or not) are
  // preview tiles (the video's JPEG thumbnail) until the app plays them.
  const album = m.media_album_id && m.media_album_id !== '0' ? String(m.media_album_id) : '';
  const isPhoto = m.content._ === 'messagePhoto';
  const isVideoTile = m.content._ === 'messageVideo';
  let info = isPhoto || isVideoTile ? mediaInfo(m.content) : null;
  // app 0.8.1: GIFs and video messages are tiles too (their preview).
  const played = mediaFile(m.content);
  if (!info && played && (played.kind === 'gif' || played.kind === 'note') && (played.thumb || played.mini)) {
    info = {
      ratio: played.kind === 'note' ? 1 : (played.width || 16) / (played.height || 9),
      mini: played.mini,
      src: played.thumb ? apiFileUrl(played.thumb) : '',
      full: played.thumb ? apiFileUrl(played.thumb) : '',
      video: true,
      cached: !!(played.thumb && played.thumb.local && played.thumb.local.is_downloading_completed)
    };
  }
  let w = 0, h = 0;
  if (info && isPhoto) {
    const big = m.content.photo.sizes.filter(function (z) { return z.photo && z.width > 0 && z.height > 0; })
      .reduce(function (a, z) { return !a || z.width > a.width ? z : a; }, null);
    if (big) { w = big.width; h = big.height; }
  } else if (info) {
    w = Math.round(1000 * info.ratio); h = 1000;
  }
  const place = apiLocation(chat, m);
  const photo = place ? place.photo : info && w && h ? {
    w: w,
    h: h,
    mini: info.mini && info.mini.data ? info.mini.data : '',
    src: info.src,
    full: info.full,
    cached: !!info.cached,
    video: !!info.video,
    gif: !!(played && played.kind === 'gif'),
    note: !!(played && played.kind === 'note'),
    spoiler: !!m.content.has_spoiler,   // (1.13.0: covered until a tap)
    msg: m.id
  } : null;
  // app 0.8.1: what plays or opens (videos, GIFs, video and voice
  // messages, music, files): /media/<chat>/<msg> like the website's.
  // ready: already downloaded on the server.
  const fileName = played ? String(played.name || '') : '';
  const playable = played ? {
    kind: played.kind,
    url: '/media/' + chat.id + '/' + m.id,
    ready: !!(played.file.local && played.file.local.is_downloading_completed),
    size: played.file.size || played.file.expected_size || 0,
    duration: played.duration || 0,
    name: fileName,
    title: played.title || fileName,
    // 1.16.0, music on the lock screen: song, artist, the cover's picture
    song: played.kind === 'audio' ? played.song : undefined,
    artist: played.kind === 'audio' ? played.artist : undefined,
    cover: played.kind === 'audio' && played.cover ? apiFileUrl(played.cover) || undefined : undefined,
    // 1.21.1: the row's picture: a song's cover (in the play button), a
    // file's thumbnail (instead of its extension's square): { src, mini }
    pic: rowPicture(played),
    // a picture sent as a file: opened in the photo viewer
    image: played.kind === 'file' ? imageFileUrl(m, played) || undefined : undefined,
    ext: ((/\.([A-Za-z0-9]{1,5})$/.exec(fileName) || [])[1] || '').toLowerCase(),
    // app 0.8.2: a voice message's waveform, 0-31 each (Telegram packs
    // them as 5-bit values)
    waveform: played.kind === 'voice' ? voiceWaveform(m.content.voice_note && m.content.voice_note.waveform) : undefined,
    // 1.10.5: the speech as text (Premium's transcription): { text,
    // pending, error }, and whether it can be asked for.
    transcript: transcriptOf(m.content),
    transcribe: (played.kind === 'voice' || played.kind === 'note') && (!!transcriptOf(m.content) || tg.canTranscribe(played.duration)) || undefined,
    // 1.8.0: our voice / video message the other side hasn't played yet
    // (the "not listened" dot; not in channels or Saved Messages).
    // 1.8.0: the file's Telegram id, so the app finds a forward's file
    // it already has.
    uid: (played.file.remote && played.file.remote.unique_id) || undefined,
    // 1.8.0, the Now playing strip: who sent it, in which chat.
    who: played.kind === 'voice' || played.kind === 'note' || played.kind === 'audio' ? (m.is_outgoing ? tr('You') : tg.senderName(m)) : undefined,
    chatTitle: played.kind === 'voice' || played.kind === 'note' || played.kind === 'audio' ? (tg.isSavedMessages(chat) ? tr('Saved Messages') : chat.title || '') : undefined,
    // 1.10.2: also an incoming one we haven't played (`open`: playing it
    // tells the server, POST /opened).
    unheard: (!tg.isSavedMessages(chat) && (!m.is_outgoing || !isChannelChat(chat)) && notOpened(m)) || undefined,
    open: (!m.is_outgoing && !tg.isSavedMessages(chat) && notOpened(m)) || undefined
  } : null;
  // A tile that plays: what it plays, and its corner label (GIF / 0:15).
  if (photo && playable) {
    photo.media = playable;
    const d = Math.round(played.duration || 0);
    photo.label = played.kind === 'gif' ? 'GIF' : d ? Math.floor(d / 60) + ':' + String(d % 60).padStart(2, '0') : '';
  }
  // app 1.1.17: a sticker, drawn without a bubble (fit in 150 x 150):
  // still (PNG), anim (a looping GIF of a video sticker), set (its pack).
  // One that can't be drawn (Lottie without a thumbnail) stays text.
  const st = m.content._ === 'messageSticker' ? m.content.sticker : null;
  const stSrc = st ? stickerSources(st, true) : null;
  const sticker = stSrc && stSrc.still ? Object.assign(fitSticker(st, 150), {
    still: stSrc.still, anim: stSrc.anim, emoji: st.emoji || '',
    set: st.set_id && String(st.set_id) !== '0' ? String(st.set_id) : ''
  }) : null;
  const service = text === null ? serviceText(m.content, m.is_outgoing ? 'You' : tg.senderName(m), tg, serviceOpts(m, { channel: isChannel })).trim() : null;
  return {
    id: m.id,
    date: m.date,
    out: !!m.is_outgoing && !isChannel,
    sticker: sticker,
    sender: tg.senderName(m),
    senderId: m.sender_id ? (m.sender_id.user_id || m.sender_id.chat_id || 0) : 0,
    // app 0.9.8: a chat posting as itself (its info is the chat's)
    senderChat: !!(m.sender_id && m.sender_id.chat_id),
    // 1.6.2: "Forwarded from <fwd>" (ours too: "You" isn't Telegram's way,
    // it names us), 'a hidden user' when Telegram doesn't say.
    fwd: m.forward_info ? (tg.forwardedFrom(m) || 'a hidden user') : undefined,
    // (its info: a person's id, or a chat's with fwdChat; 0 = hidden)
    fwdId: m.forward_info ? fwdOrigin(m.forward_info.origin).id : undefined,
    fwdChat: m.forward_info ? fwdOrigin(m.forward_info.origin).chat : undefined,
    // 1.22.4: in Saved Messages, the original message's date and where it
    // can be opened (the source the forward was saved from, else the
    // channel post it came from)
    fwdDate: m.forward_info && m.forward_info.date && tg.isSavedMessages(chat) ? m.forward_info.date : undefined,
    goTo: tg.isSavedMessages(chat) ? forwardSource(m.forward_info) : undefined,
    // 1.22.4: views of a channel post, also of one forwarded from a
    // channel (Telegram shows them there too), and the post's signature
    // (in Saved Messages from the forward's origin)
    views: (isChannel || fromChannel(m)) && m.interaction_info && m.interaction_info.view_count > 0 ? m.interaction_info.view_count : undefined,
    sign: postSignature(m, isChannel, tg.isSavedMessages(chat)),
    senderColor: (function (a) { return Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1; })(tg.senderAccent(m)),
    // 1.18.0: beside the name in groups: an admin's custom title (or
    // "owner" / "admin"), else the member's tag.
    senderTag: senderTag(tg, chat, m, isChannel), senderAdmin: senderIsAdmin(tg, chat, m, isChannel),
    // 1.18.1: a message of the basic group this supergroup was before
    // (merged into its history; read only).
    fromChat: m.chat_id && m.chat_id !== chat.id && !isChannel ? m.chat_id : undefined,
    // 1.18.3: the menu's choices (canFlags), and whether it's pinned.
    can: canFlags(tg, chat, m, isChannel),
    isPinned: m.is_pinned || undefined,
    text: place ? place.text : sticker || m.content._ === 'messagePoll' ? '' : photo || playable ? (m.content.caption && m.content.caption.text) || '' : (text !== null ? text : ''),
    // 1.9.0: a poll or quiz (views/poll.js pollData)
    poll: m.content._ === 'messagePoll' && m.content.poll ? pollData(m) : undefined,
    // 1.12.0: a link preview { url, site, title, text, photo: { src, w, h,
    // mini, big } }
    link: apiLinkPreview(m.content),
    media: playable,
    senderPhoto: apiFileUrl(tg.senderPhoto(m)),
    photo: photo,
    // (1.12.0: groups of files / music too; the app shows them as one
    // bubble of rows.)
    album: photo || (playable && (m.content._ === 'messageDocument' || m.content._ === 'messageAudio')) ? album : '',
    // 1.5.0: a lone animated emoji, { w, h, still, anim (plays once),
    // emoji }; the app shows it big unless its setting says small (the
    // text is the emoji).
    animoji: customAnimoji(m, tg) || animatedEmoji(m.content) || undefined,
    service: service,
    // 1.18.0: a new group / channel photo, as a circle under the line
    // ({ src, mini }; a tap opens the chat's photos).
    servicePhoto: servicePhoto(m),
    // 1.10.4: the people named in it, tappable in the app.
    serviceLinks: service ? serviceLinks(tg, m, service) : undefined,
    edited: !!m.edit_date && !place,   // (1.15.0: a live location's moves aren't edits)
    state: sending === 'messageSendingStatePending' ? 'sending' : sending === 'messageSendingStateFailed' ? 'failed' : 'sent',
    read: !!m.is_outgoing && chat.last_read_outbox_message_id >= m.id,
    reply: apiReply(tg, chat, m, replies),
    // app 0.7.5: a channel post's "N comments" (-1: none), and messages
    // marked read only once on screen (unread mentions / reactions: /seen).
    comments: isChannel && m.interaction_info && m.interaction_info.reply_info ? m.interaction_info.reply_info.reply_count || 0 : -1,
    unseen: !!(m.contains_unread_mention || hasUnreadReactions(m)),
    // 1.10.4: which (the app lowers that button's count once it's seen).
    unseenMention: m.contains_unread_mention || undefined,
    unseenReaction: hasUnreadReactions(m) || undefined,
    // app 0.9.8: reaction pills { emoji, pic (/emoji link), count, chosen },
    // or { other: ⭐ / ◆, count } for paid and custom-emoji ones
    reactions: apiReactions(reactFrom, tg, reactChat),
    // 1.14.1: pills never show faces here (a channel): the app's instant
    // change doesn't put ours on them either.
    noFaces: isChannelChat(reactChat) || undefined,
    // 1.11.0: Telegram says who reacted (holding a pill lists them).
    whoReacted: !!(reactFrom.interaction_info && reactFrom.interaction_info.reactions && reactFrom.interaction_info.reactions.can_get_added_reactions),
    // 1.17.0: a reply in the Replies chat: "View in Chat" under it opens
    // the comments there (/api/v1/chat/:id/view/:mid).
    viewReply: tg && tg.isRepliesChat(chat) && tg.replySource(m) ? true : undefined,
    entities: place ? place.entities : apiEntities(m.content._ === 'messageText' ? m.content.text : m.content.caption),
    // 1.10.5: the buttons under a bot's message: rows of { text, kind:
    // callback | url | copy | other }.
    buttons: inlineButtons(m),
    // 1.4.4: the text's emoji, [offset, length, picture, old] (UTF-16, like
    // entities); the app draws them as pictures (emojiRanges in emoji.js).
    emoji: sticker ? [] : place ? emojiRanges(place.text)
      : withCustomEmoji(emojiRanges(photo || playable ? (m.content.caption && m.content.caption.text) || '' : (text !== null ? text : '')),
        m.content._ === 'messageText' ? m.content.text : m.content.caption, tg)
  };
}

// ---- app 1.1.17: stickers and GIFs (the website's 1.1.0-1.1.2) ----
// The picker's JSON: the same Telegram calls as /stickers/tabs|list|pack,
// and every item listed is remembered as offered (only those can be sent,
// favorited or saved).

// A sticker for the app: file (its id, to send), src (the grid's picture),
// big / bigAnim (the hold preview), emoji, fav, w / h (its shape).
function apiSticker(st, favs) {
  const small = stickerSources(st, false);
  const big = stickerSources(st, true);
  return {
    kind: 'sticker', file: st.sticker.id, src: small.still, big: big.still, bigAnim: big.anim,
    emoji: st.emoji || '', fav: !!(favs && favs.has(st.sticker.id)), w: st.width || 512, h: st.height || 512
  };
}

// A GIF: file (a saved one, sent by id) or inline ("<query>:<result>", a
// search result), its JPEG preview (or Telegram's tiny one), saved.
function apiGif(a, inline, saved) {
  const t = a.thumbnail;
  const jpeg = t && t.file && t.format && t.format._ === 'thumbnailFormatJpeg';
  return {
    kind: 'gif', file: a.animation.id, inline: inline || '', saved: !!saved,
    preview: jpeg ? apiFileUrl(t.file) : '', mini: a.minithumbnail ? a.minithumbnail.data : '',
    w: a.width || 0, h: a.height || 0,
    // What the panel plays (as the chat's GIFs: RGMedia, ?as=video).
    media: { kind: 'gif', url: '/api/v1/gif/' + a.animation.id + '/' + encodeURIComponent(a.animation.remote.unique_id),
      ready: !!(a.animation.local && a.animation.local.is_downloading_completed), size: a.animation.size || a.animation.expected_size || 0,
      duration: a.duration || 0 }
  };
}

function apiMember(m) {
  return { id: m.id, name: m.name, color: Number.isInteger(m.accent) ? m.accent : -1, photo: apiFileUrl(m.photo), status: m.status,
    role: m.role, title: m.title || undefined, rights: m.rights || undefined, canEdit: m.canEdit || undefined, view: m.view || undefined,
    canRemove: m.canRemove || undefined, date: m.date || undefined, bio: m.bio || undefined,
    canRestrict: m.canRestrict || undefined, permissions: m.permissions || undefined, until: m.until,
    canTransfer: m.canTransfer || undefined };
}

function isGroupChat(chat) {
  const t = chat.type ? chat.type._ : '';
  return t === 'chatTypeBasicGroup' || (t === 'chatTypeSupergroup' && !chat.type.is_channel);
}

// The app's chat list preview (1.6.2): { text, label }, label = how many
// characters at the start name the kind of message (blue): "Photo",
// "Sticker", a file's name...; a caption follows (or replaces it for
// photos and videos, which show their picture).
function listPreview(msg, media) {
  const c = msg.content;
  const cap = c.caption && c.caption.text ? c.caption.text.replace(/\s+/g, ' ').trim() : '';
  if (media) return cap ? { text: cap, label: 0 } : { text: media.text, label: media.text.length };
  if (c._ === 'messageDocument') {
    const name = (c.document && c.document.file_name) || tr('File');
    return { text: cap ? name + ', ' + cap : name, label: name.length };
  }
  const t = contentText(c) || '';
  if (c._ === 'messageSticker') return { text: t, label: t.length };
  const m = /^\[([^\]]+)\]\s*/.exec(t);
  if (!m) return { text: t, label: 0 };
  const rest = t.slice(m[0].length);
  return { text: rest ? m[1] + ', ' + rest : m[1], label: m[1].length };
}

function apiChat(tg, chat, key) {
  const msg = chat.last_message;
  const saved = tg.isSavedMessages(chat);
  const counts = tg.listCounts(chat);
  const draft = tg.draftOf ? tg.draftOf(chat) : null;
  const block = tg.postBlock(chat);
  let preview = '';
  let label = 0;
  let thumb = null;
  if (msg) {
    const media = mediaPreview(msg);
    // A photo / video's small picture before the preview (app 0.3.3).
    if (media && (media.mini || media.file)) {
      thumb = { mini: media.mini && media.mini.data ? media.mini.data : '', src: apiFileUrl(media.file), round: !!media.round };
    }
    const service = contentText(msg.content) === null;
    preview = media ? media.text : previewText(msg, service ? (msg.is_outgoing ? 'You' : tg.senderName(msg)) : '', tg, { channel: isChannelChat(chat) });
    if (!service) {
      const listed = listPreview(msg, media);
      preview = listed.text;
      label = listed.label;
    }
  } else if (tg.chatSubtitle) {
    preview = tg.chatSubtitle(chat);
  }
  preview = String(preview || '').replace(/\s+/g, ' ').trim().slice(0, 200);
  label = Math.min(label, preview.length);
  const title = saved ? tr('Saved Messages') : (chat.title || tr('Deleted account'));
  // 1.6.2: "You:" / "Name:" only in groups, like Telegram (none in
  // private chats or channels).
  const who = msg && isGroupChat(chat) ? previewAuthor(chat, msg, tg, saved) : '';
  const draftText = draft ? String(draft.text || '').replace(/\s+/g, ' ').trim().slice(0, 200) : null;
  return {
    id: chat.id,
    title: title,
    saved: saved,
    replies: tg.isRepliesChat(chat) || undefined,
    group: isGroupChat(chat),
    who: who,
    preview: preview,
    // 1.6.2: the first `label` characters of the preview are a kind of
    // message ("Photo", "Sticker", a file's name), blue in the list; emoji
    // ranges of the title / who / preview / draft (as on messages).
    label: label,
    emoji: { title: emojiRanges(title), who: emojiRanges(who), preview: msg && !draftText ? previewEmoji(msg, preview, tg) : emojiRanges(preview), draft: draftText ? previewEmoji({ content: { _: 'messageText', text: draft.ft } }, draftText, tg) : [] },
    // 1.20.3: the preview's / draft's formatting ([{ t, o, l }])
    format: { preview: msg && !draftText ? previewFormat(previewSource(msg), preview) : [], draft: draftText ? previewFormat(draft.ft, draftText) : [] },
    // 1.4.3: a forum's last message's topic (a line above the preview).
    topic: msg && tg.lastTopicName ? tg.lastTopicName(chat) : '',
    thumb: draft ? null : thumb,
    draft: draftText,
    date: msg ? msg.date : 0,
    out: !!(msg && msg.is_outgoing && !saved),
    read: !!(msg && msg.is_outgoing && chat.last_read_outbox_message_id >= msg.id),
    marked: !!chat.is_marked_as_unread,   // (1.7.1: a blue dot without a count)
    unread: counts.unread || 0,
    mentions: counts.mentions || 0,
    reactions: counts.reactions || 0,
    muted: !!tg.isMuted(chat),
    pinned: !!tg.isPinnedIn(chat, key || 'chatListMain'),
    // app 0.7.5: a forum opens its topic list.
    forum: !!tg.isForum(chat),
    online: !saved && !!tg.isOnline(chat),
    color: chat.accent_color_id,
    photo: saved || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.small : null),
    // app 0.5.6: the chat opens with the right bar (Mute / Join / why not)
    // before its first answer, and knows if its kept messages are current.
    block: block ? block.text : null,
    limits: tg.sendLimits(chat),
    join: !!(block && block.join),
    mute: !!(block && block.mute),
    lastId: msg ? msg.id : 0,
    // app 0.7.5: where its "Unread messages" line goes (0: nothing unread),
    // so the chat opens there at once from what's kept on the phone.
    lastRead: counts.unread > 0 && !tg.isForum(chat) ? chat.last_read_inbox_message_id : 0
  };
}

// 1.10.5: a message's inline keyboard for the app (what a tap does is
// looked up again on the server: POST /button).
function inlineButtons(m) {
  const k = m.reply_markup;
  if (!k || k._ !== 'replyMarkupInlineKeyboard' || !k.rows.length) return undefined;
  const KINDS = { inlineKeyboardButtonTypeCallback: 'callback', inlineKeyboardButtonTypeUrl: 'url', inlineKeyboardButtonTypeCopyText: 'copy' };
  return k.rows.slice(0, 20).map(function (row) {
    return row.slice(0, 8).map(function (b) {
      return { text: String(b.text || '').slice(0, 100), kind: KINDS[b.type && b.type._] || 'other' };
    });
  });
}

// 1.10.5: a voice / video message's transcription, if asked for.
function transcriptOf(content) {
  const media = content && (content.voice_note || content.video_note);
  const r = media && media.speech_recognition_result;
  if (!r) return undefined;
  if (r._ === 'speechRecognitionResultText') return { text: r.text || '' };
  if (r._ === 'speechRecognitionResultPending') return { text: r.partial_text || '', pending: true };
  return { text: '', error: 'Couldn\u2019t recognize the speech.' };
}

// A voice / video message nobody played yet (ours: the other side; theirs: us).
function notOpened(m) {
  return (m.content._ === 'messageVoiceNote' && !m.content.is_listened) || (m.content._ === 'messageVideoNote' && !m.content.is_viewed);
}

// New reactions to our message that we haven't seen (0.9.5): like unread
// mentions, read once on screen.
function hasUnreadReactions(m) {
  return !!(m.unread_reactions && m.unread_reactions.length);
}

function quoteLine(m) {
  const media = mediaPreview(m);
  // (1.7.1: a file is just its name, no "[File]", in pins and quotes.)
  const text = media ? media.text : previewText(m);
  return String(m.content && m.content._ === 'messageDocument' ? String(text).replace(/^\[File\]\s*/, '') : text)
    .replace(/\s+/g, ' ').trim().slice(0, 100);
}

module.exports = {
  MAP_H,
  MAP_W,
  apiChat,
  apiGif,
  customEmojiUrl,
  reactionPic,
  withCustomEmoji,
  previewEmoji,
  previewFormat,
  previewSource,
  apiDraft,
  apiMember,
  apiMessage,
  apiReactions,
  apiSearchChat,
  apiSticker,
  formatOf,
  hasUnreadReactions,
  isChannelChat,
  locationOf,
  parseFormat,
  quoteLine,
  searchSnippet,
  wellFormed
};
