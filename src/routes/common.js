'use strict';

// What the route files share (1.18.2: from server.js): the Express app,
// the config, sessions and media, and helpers used by several of them.

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const express = require('express');
const config = require('../config');
const appAuthLib = require('../appAuth');
const tr = require('../lang').t;
const sessionsLib = require('../sessions');
const { previewAuthor } = require('../views/chats');
const { messageItems } = require('../views/chat');
const apiFileUrl = require('../views/avatar').fileUrl;
const { UserError } = require('../telegram');
const { messagePage } = require('../views/message');
const { parseCookies } = require('../cookies');
const { createMedia } = require('../media');
const { emojify, emojiRanges } = require('../emoji');
const sharp = require('sharp');
const Busboy = require('busboy');
const { previewText, mediaPreview, contentText } = require('../views/content');
const { apiMessage, apiReactions, hasUnreadReactions, isChannelChat, quoteLine, customEmojiUrl, previewEmoji, apiDraft, previewFormat, previewSource } = require('../api');

const cfg = config.load();
const media = createMedia(cfg);
const gate = cfg.appPassword ? appAuthLib.create(cfg.appPassword) : null;
const sessions = sessionsLib.create(cfg);

const CHAT_LIMIT = 100;
const CHAT_PAGE = 75; // messages when a chat opens (and per no-JS page)
const OLDER_BATCH = 50; // messages per "older messages" batch (fewer round trips)
const PRELOAD_TOPIC = 50; // messages kept ahead for a topic (1.4.4: text, previews and reactions only)
const NEWER_BATCH = 50; // newer messages per batch when scrolling down (0.9.4)
const LIVE_MAX = 500; // most messages a live chat page keeps after loading older ones
const WAIT_PHONE = { _: 'authorizationStateWaitPhoneNumber' };

// ---- App ------------------------------------------------------------------

const app = express();

// Sends HTML, gzipped when the browser accepts it (Safari 6 does): chat
// pages and refreshes are mostly repetitive markup and shrink a lot, which
// matters on slow connections.
// Sends a page or fragment (HTML): newer emoji become pictures (emoji.js),
// gzipped when the phone asks for it.
function send(res, body, status) {
  res.status(status || 200).type('html');
  const text = emojify(String(body));
  if (text.length > 1024 && /\bgzip\b/.test(res.req.get('accept-encoding') || '')) {
    res.set('Content-Encoding', 'gzip');
    res.vary('Accept-Encoding');
    return res.send(zlib.gzipSync(text));
  }
  res.send(text);
}
// The app's chat requests in flight, per session (1.4.4): a preload waits
// while any run, so what's on screen goes first.
const foreground = new Map();   // session key -> chat requests running

// Waits (20 s at most; 1.10.4, was 3 s: a chat opened at start waited
// behind preloads) until none of the session's chat requests run.
async function whenQuiet(session) {
  const key = session && session.key;
  for (let i = 0; i < 100 && key && foreground.get(key) > 0; i++) {
    await new Promise(function (resolve) { setTimeout(resolve, 200); });
  }
}

// The visitor's TDLib client, or null if they haven't started logging in.
function currentClient(req) {
  return sessions.getClient(req.rgSession);
}

const FRIENDLY_ERRORS = {
  MESSAGE_ID_INVALID: 'This message was deleted.',   // (1.22.3: the app then drops it)
  PHONE_NUMBER_INVALID: 'That phone number is not valid.',
  PHONE_NUMBER_BANNED: 'This phone number is banned from Telegram.',
  PHONE_CODE_INVALID: 'Wrong code. Try again.',
  PHONE_CODE_EXPIRED: 'The code has expired. Tap "Start over".',
  PASSWORD_HASH_INVALID: 'Wrong password.',
  FLOOD_WAIT: 'Too many attempts. Wait a while and try again.',
  USERNAME_OCCUPIED: 'That username is taken. Try another one.',
  USERNAME_INVALID: 'That username isn\'t valid: 5–32 characters, a–z, 0–9 and underscores, starting with a letter.',
  USERNAME_NOT_MODIFIED: 'That\'s already your username.',
  FIRSTNAME_INVALID: 'Enter a first name.',
  ABOUT_TOO_LONG: 'The bio is too long.',
  PHOTO_CROP_SIZE_SMALL: 'That photo is too small. Choose a bigger one.',
  IMAGE_PROCESS_FAILED: 'Telegram couldn\'t use that image. Try another photo.',
  CHAT_TITLE_EMPTY: 'Enter a name.',
  CHANNELS_TOO_MUCH: 'You\'re in too many channels and groups to create a new one. Leave some first.',
  USER_RESTRICTED: 'Telegram doesn\'t let this account create groups or channels right now.',
  'maximum number of pinned chats': 'You can\'t pin more chats here. Unpin one first (Telegram allows 5 in All, more with Premium).',
  PINNED_DIALOGS_TOO_MUCH: 'You can\'t pin more chats here. Unpin one first.',
  // 1.18.0: managing groups and channels
  CHAT_ADMIN_REQUIRED: 'You need admin rights for this.',
  RIGHT_FORBIDDEN: 'You can\'t give rights you don\'t have yourself.',
  ADMINS_TOO_MUCH: 'This group has too many admins.',
  USER_NOT_MUTUAL_CONTACT: 'Only mutual contacts can be made admins of a basic group.',
  ADMIN_RANK_INVALID: 'The title can be at most 16 characters, without emoji.',
  CHAT_NOT_MODIFIED: 'Nothing changed.',
  CHAT_ABOUT_NOT_MODIFIED: 'Nothing changed.',
  USER_CHANNELS_TOO_MUCH: 'This person is in too many groups and channels.'
};

function describeError(err) {
  // Our own messages (limits, checks) are already in plain words.
  if (err instanceof UserError) return err.message;
  const msg = (err && err.message) || String(err);
  for (const key of Object.keys(FRIENDLY_ERRORS)) {
    if (msg.indexOf(key) !== -1) return tr(FRIENDLY_ERRORS[key]);
  }
  return tr('Telegram error: %@', msg);
}

// One uploaded photo (multipart: _csrf first, then `photo`), made upright
// and a 640 px square JPEG, then given to apply(path), whose result is the
// JSON answer (1.18.0: shared by profile and group pictures).
function receiveSquarePhoto(req, res, apply) {
  const dir = path.join(req.rgSession.dir, 'uploads');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.readdirSync(dir).forEach(function (name) {
    const f = path.join(dir, name);
    try {
      if (Date.now() - fs.statSync(f).mtimeMs > UPLOAD_KEEP_MS) fs.unlinkSync(f);
    } catch (e) { /* gone already */ }
  });
  let csrfOk = false, problem = '', saving = null, target = '';
  let bb;
  try {
    bb = Busboy({ headers: req.headers, limits: { files: 1, fields: 5, fileSize: PHOTO_UPLOAD_MAX } });
  } catch (err) {
    return res.status(400).json({ error: 'upload', message: tr('The upload failed. Try again.') });
  }
  bb.on('field', function (name, value) {
    if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
  });
  bb.on('file', function (name, file, info) {
    if (!csrfOk || name !== 'photo' || !/^image\/(jpeg|png)$/.test(info.mimeType)) {
      if (csrfOk) problem = tr('Choose a JPEG or PNG photo.');
      file.resume();
      return;
    }
    target = path.join(dir, 'photo-' + Date.now() + '.img');
    const out = fs.createWriteStream(target, { mode: 0o600 });
    file.on('limit', function () { problem = tr('That photo is too big (at most 10 MB).'); });
    saving = new Promise(function (resolve, reject) { out.on('finish', resolve); out.on('error', reject); });
    file.pipe(out);
  });
  bb.on('close', async function () {
    if (!csrfOk) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
    if (saving) await saving.catch(function () { problem = problem || tr('The upload failed. Try again.'); });
    if (problem || !saving) {
      if (target) fs.unlink(target, function () {});
      return res.status(400).json({ error: 'upload', message: problem || tr('Choose a photo first.') });
    }
    const square = target.replace(/\.img$/, '-square.jpg');
    try {
      await sharp(target).rotate().flatten({ background: '#ffffff' })
        .resize(PROFILE_PHOTO, PROFILE_PHOTO, { fit: 'cover' }).jpeg({ quality: 90 }).toFile(square);
    } catch (err) {
      return res.status(400).json({ error: 'upload', message: tr('That file isn\'t a photo Retrogram can read. Try another one.') });
    } finally {
      fs.unlink(target, function () {});
    }
    let answer;
    try {
      answer = await apply(square);
    } catch (err) {
      return res.status(400).json({ error: 'telegram', message: describeError(err) });
    }
    res.json(answer);
  });
  bb.on('error', function () {
    if (!res.headersSent) res.status(400).json({ error: 'upload', message: tr('The upload failed. Try again.') });
  });
  req.pipe(bb);
}

// ---- a chat (app 0.1.0) ----
// GET /api/v1/chat/:id?since=<oldest shown>&v=<version>: the chat's newest
// CHAT_PAGE messages, or with since all from there on (LIVE_MAX at most,
// so older batches the app loaded stay). 204 when v is current. Opening it
// marks the messages read, like the page. Messages are oldest first.
// GET /api/v1/chat/:id/older?before=<id>: the OLDER_BATCH before it.
// POST /api/v1/chat/:id/send (text, since): sends, then answers as GET.

async function apiChatFor(req, res) {
  const tg = await readyClient(req);
  if (!tg) { res.status(401).json({ error: 'login', message: tr('Log in first.') }); return null; }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) { res.status(404).json({ error: 'chat', message: tr('This chat isn\'t available.') }); return null; }
  res.set('Cache-Control', 'no-store');
  return { tg: tg, chat: chat };
}

// The visitor's ready client for an API route without a chat, else a 401
// answer and null (app 1.1.17).
async function apiClient(req, res) {
  const tg = await readyClient(req);
  if (!tg) { res.status(401).json({ error: 'login', message: tr('Log in first.') }); return null; }
  res.set('Cache-Control', 'no-store');
  return tg;
}

// 1.11.0: the reply of a send (reply_to), with quote (+ quote_pos) a
// piece of the message quoted: { id, quote, pos }, checked against the
// message's text (found again if the place is off; left out if it isn't
// there), else the id.
// 1.13.0: reply_chat = the message is in another chat (Reply in Another
// Chat): { id, chat[, quote, pos] }; Telegram checks it may be replied to.
// A code's way: telegram / sms / call / other ('' = none).
function codeVia(type) {
  const t = type ? type._ : '';
  if (!t) return '';
  return /TelegramMessage/.test(t) ? 'telegram' : /Sms/.test(t) ? 'sms' : /Call/.test(t) ? 'call' : 'other';
}

async function replyOf(tg, chat, body) {
  const id = parseId(String(body.reply_to || '')) || 0;
  const quote = String(body.quote || '').slice(0, 1024);
  let other = parseId(String(body.reply_chat || '')) || 0;
  // (1.18.1) A converted group's old message: a reply to the old group's.
  if (!other && id && tg.oldChatOf(chat.id)) {
    const where = await tg.chatOfMessage(chat.id, id);
    if (where !== chat.id) other = where;
  }
  const from = other && other !== chat.id && tg.getChat(other) ? other : 0;
  if (!id || (!quote.trim() && !from)) return id;
  if (!quote.trim()) return { id: id, chat: from };
  const textOf = function (m) {
    const c = m && m.content;
    return c ? (c.text ? c.text.text : c.caption ? c.caption.text : '') : '';
  };
  let target = id;
  let text = textOf(await tg.getMessage(from || chat.id, id));
  // (1.13.0) An album's caption is on one of its photos, not always the
  // one replied to: the quote goes to the photo that has it.
  if (text.indexOf(quote) < 0) {
    const holder = (await tg.albumMessages(from || chat.id, id)).filter(function (m) { return textOf(m).indexOf(quote) >= 0; })[0];
    if (holder) { target = holder.id; text = textOf(holder); }
  }
  let pos = parseInt(body.quote_pos, 10) || 0;
  if (text.substr(pos, quote.length) !== quote) pos = text.indexOf(quote);
  if (from) return pos < 0 ? { id: id, chat: from } : { id: target, chat: from, quote: quote, pos: pos };
  return pos < 0 ? id : { id: target, quote: quote, pos: pos };
}

async function apiChatAnswer(res, tg, chat, since, v, limit, thread, extra) {
  // Version first, so changes made while fetching bring another refresh.
  const version = String(tg.getMessagesVersion(chat.id, thread));
  if (v && v === version) return res.status(204).end();
  res.json(Object.assign(await apiChatData(tg, chat, since, limit || CHAT_PAGE, false, version, thread), extra || {}));
}

// The chat's answer: header, bar, pinned and messages (newest `limit`, or
// all from `since`). peek (app 0.5.6's preload): nothing is marked read and
// the chat isn't opened.
// thread (app 0.7.5): a topic or a post's comments (threadOf), or null.
async function apiChatData(tg, chat, since, limit, peek, version, thread, around) {
  thread = thread || null;
  // The unread line's place, before this answer marks the messages read
  // (read afterwards, the count was already 0: the line never showed).
  // In a topic its own read state; comments have none.
  const readState = thread && thread.topic ? thread.info : thread ? null : chat;
  const lastRead = readState && readState.unread_count > 0 ? readState.last_read_inbox_message_id : 0;
  // (1.14.1) A post's comments start from the first one when there are
  // more than a page, like the website's (0.9.4).
  let fromStart = null;
  if (!since && !peek && thread && thread.root) {
    // (A page like the website's: the app asks for 100, and TDLib takes
    // at most 100, one more than that is asked to see if there are more.)
    const got = await tg.getHistoryAfter(chat.id, thread.root, Math.min(limit, CHAT_PAGE), thread).catch(function () { return null; });
    if (got && got.hasMore) fromStart = got.messages;
  }
  // 1.22.4: opened at a message (around): the messages around it, so the
  // chat shows there at once (the app then pages both ways).
  const aroundPage = around && !since && !peek ? await tg.historyAroundLoaded(chat.id, around, thread).catch(function () { return []; }) : null;
  const messages = aroundPage ? aroundPage : fromStart ? fromStart : since
    ? await tg.getHistorySince(chat.id, since, LIVE_MAX, thread)
    : await tg.getHistory(chat.id, 0, limit, thread).catch(function () { return []; });
  // (1.4.4) Nothing came for a chat or topic that has messages (Telegram
  // slow or failing): no version, so the next poll asks again, instead of
  // "unchanged" for good (a topic stayed empty, without its loader).
  const hasLast = thread && thread.topic ? !!(thread.info && thread.info.last_message) : thread ? false : !!chat.last_message;
  if (!messages.length && hasLast) version = null;
  // (1.8.0) The app's answers mark nothing read: the app reads what comes
  // on screen (readVisible -> /seen), like Telegram. They read the newest
  // messages, so a chat left halfway was all read.
  if (!peek) await tg.viewChat(chat.id);
  const block = postBlockIn(tg, chat, thread);
  const replies = await tg.replyTargets(chat.id, messages);
  if (!peek) await tg.loadProps(messages);   // (1.18.3: the menu's choices on each message)
  tg.fillReactors(chat.id, messages);   // (1.19.1: faces Telegram hasn't listed yet)
  // (1.9.1: a topic's own pins, newest first; none in comments.)
  const topicPins = thread && thread.topic && !peek ? await tg.pinnedMessages(chat.id, thread.topic).catch(function () { return []; }) : null;
  const pinned = topicPins ? topicPins[0] || null : thread ? null : await tg.pinnedMessage(chat.id);
  const pins = topicPins || (pinned && !peek ? await tg.pinnedMessages(chat.id).catch(function () { return []; }) : []);
  const counts = unreadCounts(chat, thread);
  let root = null, title = null, status = null, rootReactions = null;
  if (thread && thread.topic) {
    title = thread.info.info.name;
    status = chat.title || '';
  } else if (thread) {
    // The post atop its comments (all of an album), without its own bar.
    const channel = thread.from ? tg.getChat(thread.from) : null;
    const rootMsgs = since ? [] : await tg.threadRoot(chat.id, thread.root);
    // (1.14.1) The post's reactions are the channel post's, and a reaction
    // here goes there (reactChat / reactMsg): the discussion group's copy
    // has reactions of its own, so ours never reached the channel. On the
    // last item, where the app's merged album takes them from. Polls
    // (since) bring them as rootReactions.
    const post = channel && thread.post ? await tg.getMessage(channel.id, thread.post).catch(function () { return null; }) : null;
    rootReactions = post ? apiReactions(post, tg, channel) : null;
    root = rootMsgs.map(function (m, i) {
      const out = apiMessage(tg, channel || chat, m, replies);
      out.comments = -1;
      out.noFaces = true;
      if (post) {
        out.reactions = i === rootMsgs.length - 1 ? rootReactions : [];
        out.reactChat = channel.id;
        out.reactMsg = post.id;
      }
      return out;
    });
    title = tr('Comments');
    status = channel ? channel.title : (chat.title || '');
  }
  return {
    thread: thread ? thread.query : null,
    // 1.4.4: Premium can have several reactions on a message (the app's
    // instant update then doesn't take back our others).
    premium: !!(tg.me() && tg.me().premium),
    root: root,
    rootReactions: rootReactions,
    // 1.14.1: comments start from the first one when there are more than
    // a page (like the website): newer ones load while scrolling down.
    hasNewer: aroundPage ? (thread ? aroundPage.length > 0 : !!(aroundPage.length && chat.last_message && aroundPage[aroundPage.length - 1].id < chat.last_message.id)) : !!fromStart,
    mentions: counts.mentions,
    reactions: counts.reactions,
    // Where the "Unread messages" line goes: after this message (0: none).
    lastRead: lastRead,
    version: version,
    // The pinned banner (app 0.4.1): the newest pinned message.
    pinned: pinned ? { id: pinned.id, name: tg.senderName(pinned), text: quoteLine(pinned) } : null,
    // 1.2.0: all of them, newest first (the bar steps through them).
    pins: pins.map(function (m) { return { id: m.id, text: quoteLine(m) }; }),
    title: title || (tg.isSavedMessages(chat) ? tr('Saved Messages') : (chat.title || tr('Deleted account'))),
    saved: tg.isSavedMessages(chat),
    replies: tg.isRepliesChat(chat) || undefined,   // (1.17.0: its own drawn picture)
    color: chat.accent_color_id,
    photo: tg.isSavedMessages(chat) || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.small : null),
    status: status !== null ? status : tg.chatSubtitle(chat) || '',
    group: !!(chat.type && (chat.type._ === 'chatTypeBasicGroup' || (chat.type._ === 'chatTypeSupergroup' && !chat.type.is_channel))),
    block: block ? block.text : null,
    limits: tg.sendLimits(chat),   // (1.18.1: what we may not send: the app leaves those out)
    // app 0.5.5: a Join button, or Mute / Unmute in a channel you only read.
    join: !!(block && block.join),
    mute: !!(block && block.mute),
    muted: !!tg.isMuted(chat),
    // 1.9.0: a poll may be sent here (the paperclip's Poll)
    polls: tg.canSendPoll(chat),
    // 1.22.3: the app asks /commands for the box's bot menu
    bots: tg.mayHaveBots(chat) || undefined,
    channel: isChannelChat(chat),
    hasOlder: aroundPage ? aroundPage.length > 0 : !since && !fromStart && messages.length >= limit,
    // 1.22.4: a page around a message (around: its id; hasNewer above)
    around: aroundPage ? around : undefined,
    // app 0.9.8: the chat's draft (not in topics or comments) and how many
    // messages wait to be sent later
    draft: thread ? null : apiDraft(tg.draftOf(chat)),
    scheduled: thread || peek ? 0 : (await tg.scheduledMessages(chat.id)).length,
    // 1.10.5: a bot's reply keyboard (tg.replyKeyboard)
    keyboard: thread ? null : await tg.replyKeyboard(chat),
    // 1.19.0: the chat's own theme / background (tg.chatLook), or null
    look: tg.chatLook(chat),
    messages: messages.map(function (m) { return apiMessage(tg, chat, m, replies); })
  };
}

// A message from the app's outbox (1.3.0) carries client_id: when its
// answer got lost and it comes again, it isn't sent a second time (a
// repeat waits for the first and answers the same). Failures are
// forgotten, so a retry tries again.
function sendOnce(req, fn) {
  const id = String(req.body.client_id || '');
  if (!/^[A-Za-z0-9-]{8,64}$/.test(id)) return fn();
  const s = req.rgSession;
  if (!s.clientSends) s.clientSends = new Map();
  let p = s.clientSends.get(id);
  if (!p) {
    p = fn().catch(function (err) { s.clientSends.delete(id); throw err; });
    s.clientSends.set(id, p);
    while (s.clientSends.size > 300) s.clientSends.delete(s.clientSends.keys().next().value);
  }
  return p;
}

// A forum's topic list for the app (1.4.3: also preloaded with the chats).
async function apiTopics(tg, chat, version) {
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  const muted = !!tg.isMuted(chat);
  return {
    version: version,
    title: chat.title || tr('Topics'),
    status: tg.chatSubtitle(chat) || '',
    topics: topics.filter(function (t) { return !t.info.is_hidden; }).map(row),
    // 1.10.5: topics Telegram hides (a hidden General): the app shows them
    // when the list is pulled down.
    hidden: topics.filter(function (t) { return t.info.is_hidden; }).map(row)
  };
  function row(t) {
      const msg = t.last_message;
      let preview = '';
      if (msg) {
        const media = mediaPreview(msg);
        const service = contentText(msg.content) === null;
        preview = media ? media.text : previewText(msg, service ? (msg.is_outgoing ? 'You' : tg.senderName(msg)) : '', tg, { channel: isChannelChat(chat) });
      }
      const who = msg ? previewAuthor(chat, msg, tg, false) : '';
      const shown = msg ? String(preview || '').replace(/\s+/g, ' ').trim().slice(0, 200) : tr('No messages yet');
      return {
        id: t.info.forum_topic_id,
        name: t.info.name,
        // 1.10.4: emoji ranges like a chat row's (the app's pictures).
        emoji: { title: emojiRanges(t.info.name || ''), who: emojiRanges(who), preview: msg ? previewEmoji(msg, shown, tg) : emojiRanges(shown), draft: [] },
        format: { preview: msg ? previewFormat(previewSource(msg), shown) : [], draft: [] },
        // The topic's icon color (0xRRGGBB), for its round mark.
        iconColor: t.info.icon ? t.info.icon.color : 0x6fb9f0,
        // 1.20.0: its custom emoji icon's picture, before its name
        iconPic: t.info.icon && t.info.icon.custom_emoji_id && String(t.info.icon.custom_emoji_id) !== '0'
          ? customEmojiUrl(String(t.info.icon.custom_emoji_id), false, 64) : undefined,
        general: !!t.info.is_general,
        closed: !!t.info.is_closed,
        pinned: !!t.is_pinned,
        who: who,
        preview: shown,
        date: msg ? msg.date : 0,
        lastId: msg ? msg.id : 0,
        out: !!(msg && msg.is_outgoing),
        read: !!(msg && msg.is_outgoing && chat.last_read_outbox_message_id >= msg.id),
        unread: t.unread_count || 0,
        // 1.6.2: where its "Unread messages" line goes, so the topic opens
        // there at once (like a chat row's).
        lastRead: t.unread_count > 0 ? t.last_read_inbox_message_id || 0 : 0,
        mentions: t.unread_mention_count || 0,
        reactions: t.unread_reaction_count || 0,
        muted: muted
      };
  }
}

// ---- Chats ----------------------------------------------------------------

// The chat list shows CHATS_FIRST chats and grows by CHATS_MORE as the
// user scrolls down (app.js asks /chats/list with a bigger n).
const CHATS_FIRST = 50;
const CHATS_PRELOAD = 40;  // loaded from Telegram ahead of the next batch
const CHATS_MAX = 1000;

// Which chat list a page shows: ?list=archive, ?folder=<id>, else the main
// list. Returns { key (see tg.getChats), query (to repeat in links) }.
// fields: req.query (pages, polls) or req.body (actions from the list).
function chatListOf(fields, tg) {
  if (fields.list === 'archive') return { key: 'chatListArchive', query: 'list=archive' };
  const folder = parseInt(fields.folder, 10);
  if (folder > 0 && tg.getFolders().some(function (f) { return f.id === folder; })) {
    return { key: 'folder:' + folder, query: 'folder=' + folder };
  }
  return { key: 'chatListMain', query: '' };
}

// The chat list last opened on this device (0.9.6): its query ('folder=3',
// 'list=archive' or '' for All), in a cookie, so "Chats" in a chat goes
// back to that list, scrolled to the chat.
const LIST_COOKIE = 'rg_list';

function lastListQuery(req) {
  const v = parseCookies(req)[LIST_COOKIE] || '';
  return /^(list=archive|folder=\d{1,6})$/.test(v) ? v : '';
}

// "Chats" in a chat: back to the last list, at this chat.
function chatsBackHref(req, chat) {
  const q = lastListQuery(req);
  return '/chats?' + (q ? q + '&' : '') + 'at=' + chat.id;
}

// Search: chats by name and messages in all chats. As you type, app.js gets
// just the results (XHR); without JavaScript this is a page. ?offset= is the
// next page of message results ("More results").
const SEARCH_CHATS = 10;
const SEARCH_MESSAGES = 30;

// New profile photo: one JPEG/PNG of at most PHOTO_UPLOAD_MAX, streamed to
// the session's folder (uploads/), then given to TDLib. The CSRF token is
// the form's first field, so it's checked before any file is accepted.
const PHOTO_UPLOAD_MAX = 10 * 1024 * 1024;
const PROFILE_PHOTO = 640; // size of the square profile photo we send
const UPLOAD_KEEP_MS = 60 * 60 * 1000;

// ---- One chat --------------------------------------------------------------

// The visitor's logged-in client, or null.
// (1.10.2) Asking makes us online, except for what the app asks by
// itself (preloads, other accounts' counts, emoji).
const QUIET_PATHS = /^\/(api\/v1\/(unread|preload|emoji|background\/|custom-emoji\/|reactions\/default)|emoji\/)/;
async function readyClient(req) {
  const tg = await currentClient(req);
  if (!tg || !tg.isReady()) return null;
  if (!QUIET_PATHS.test(req.path)) tg.touchOnline();
  refreshCountries(tg);
  return tg;
}

// 1.14.0: Telegram's countries for the app's login screen (a visitor
// there has no Telegram client yet): asked through any visitor's ready
// client once a week, kept in data/countries.json for everyone.
const countries = (function () {
  const kept = { list: null, at: 0, asking: false };
  try {
    const file = JSON.parse(fs.readFileSync(path.join(cfg.dataDir, 'countries.json'), 'utf8'));
    if (Array.isArray(file.countries) && file.countries.length) { kept.list = file.countries; kept.at = file.at || 0; }
  } catch (e) { /* not yet */ }
  return kept;
})();
function refreshCountries(tg) {
  if (countries.asking || Date.now() - countries.at < 7 * 86400 * 1000) return;
  countries.asking = true;
  tg.countries().then(function (list) {
    if (!list.length) return;
    countries.list = list;
    countries.at = Date.now();
    fs.writeFile(path.join(cfg.dataDir, 'countries.json'), JSON.stringify({ at: countries.at, countries: list }), function () {});
  }, function () { countries.at = Date.now() - 6 * 86400 * 1000; })   // (again in a day)
    .then(function () { countries.asking = false; });
}

// TDLib chat ids are integers (negative for groups and channels).
function parseId(value) {
  if (typeof value !== 'string' || !/^-?\d{1,19}$/.test(value)) return null;
  const n = Number(value);
  return Number.isSafeInteger(n) ? n : null;
}

// The messages a page marks as read when it shows them: all but unread
// mentions of us, which wait until they've been on screen (POST /seen), so
// the @ button doesn't vanish just because the chat was opened.
function readableIds(messages) {
  return messages.filter(function (m) { return !m.contains_unread_mention && !hasUnreadReactions(m); })
    .map(function (m) { return m.id; });
}

// The thread a chat page shows, from ?topic= or ?thread=&from=&post= (in
// the page's links, its form actions and its requests): null for the whole
// chat, { topic, info (forumTopic), query } for a forum topic, or { root,
// from (the channel), post (its post), query } for a channel post's comments
// (root: the thread's first message in the discussion group). Passed as is
// to tg's history calls.
// 1.10.4: a topic stays a topic when Telegram can't describe it (or, with
// `quick`, takes over 1.5 s: routes that only need its id): a request in
// a topic used to fall back to the whole group (the @ button found other
// topics' mentions), or wait for getForumTopic (flood waits).
const TOPIC_STUB = { info: { get name() { return tr('Topic'); }, is_closed: false }, unread_count: 0, unread_mention_count: 0, unread_reaction_count: 0,
  last_read_inbox_message_id: 0, last_read_outbox_message_id: 0, last_message: null };

async function threadOf(fields, tg, chat, quick) {
  const topicId = parseInt(fields.topic, 10);
  if (topicId > 0 && tg.isForum(chat)) {
    let timer = null;
    const job = Promise.resolve(tg.forumTopic(chat.id, topicId)).catch(function () { return null; });
    const topic = quick
      ? await Promise.race([job, new Promise(function (resolve) { timer = setTimeout(function () { resolve(null); }, 1500); })]).finally(function () { clearTimeout(timer); })
      : await job;
    return { topic: topicId, info: topic || TOPIC_STUB, query: 'topic=' + topicId };
  }
  const root = parseId(String(fields.thread || ''));
  if (root && root > 0) {
    const from = parseId(String(fields.from || '')) || 0;
    const post = parseId(String(fields.post || '')) || 0;
    return { root: root, from: from, post: post, query: 'thread=' + root + (from ? '&from=' + from : '') + (post ? '&post=' + post : '') };
  }
  return null;
}

// Unread mentions of us and reactions to our messages for the @ and ♥
// buttons: in a topic, the topic's own (1.0.0); in comments, none.
function unreadCounts(chat, thread) {
  if (thread && thread.topic) {
    return { mentions: thread.info.unread_mention_count || 0, reactions: thread.info.unread_reaction_count || 0 };
  }
  if (thread) return { mentions: 0, reactions: 0 };
  return { mentions: chat.unread_mention_count || 0, reactions: chat.unread_reaction_count || 0 };
}

// A chat page's link back to itself (thread included).
function chatHref(chat, thread) {
  return '/chat/' + chat.id + (thread ? '?' + thread.query : '');
}

// Who may post where: in a topic (closed topics too), in comments, or in
// the chat.
function postBlockIn(tg, chat, thread) {
  if (thread && thread.topic) return tg.topicBlock(chat, thread.info);
  if (thread && thread.root) return tg.commentBlock(chat);
  return tg.postBlock(chat);
}

function chatNotFound(res) {
  send(res, messagePage(res.locals.platform, 'Not found', 'This chat is not available.', '/chats', 'Chats'), 404);
}

function isXhr(req) {
  return req.get('x-requested-with') === 'XMLHttpRequest';
}

// Sends the live message list: every message from `since` (the oldest one
// the page has loaded) to the newest, or the newest page if `since` is null.
// Marks the newest ones as read.
// unreadAfter: where the page shows its "Unread messages" line (it stays
// put while the page is open). Also sends the header's second line
// (X-Chat-Status, URL-encoded: names aren't ASCII) and the number of unread
// mentions (X-Mentions).
async function sendLiveList(res, tg, chat, since, unreadAfter, thread) {
  // Version first, so changes made while fetching trigger another refresh.
  const version = tg.getMessagesVersion(chat.id, thread);
  const messages = since
    ? await tg.getHistorySince(chat.id, since, LIVE_MAX, thread)
    : await tg.getHistory(chat.id, 0, CHAT_PAGE, thread);
  await tg.viewChat(chat.id);
  tg.markRead(chat.id, readableIds(messages.slice(-CHAT_PAGE)), thread);
  const replies = await tg.replyTargets(chat.id, messages);
  res.set('X-List-Version', String(version));
  res.set('X-Chat-Status', encodeURIComponent(tg.chatSubtitle(chat)));
  const counts = unreadCounts(chat, thread);
  res.set('X-Mentions', String(counts.mentions));
  res.set('X-Reactions', String(counts.reactions));
  // How many messages are scheduled here (0.9.5: the "N scheduled" link).
  res.set('X-Scheduled', String(thread ? 0 : (await tg.scheduledMessages(chat.id)).length));
  send(res, messageItems(chat, messages, tg, {
    back: chatHref(chat, thread),
    replies: replies, unreadAfter: unreadAfter, empty: thread && thread.root ? tr('No comments yet.') : '',
    hideReplyTo: thread && thread.root
  }).__raw);
}

function stickerTabOf(value) {
  const tab = String(value || 'recent');
  return tab === 'recent' || tab === 'gifs' || tab === 'search' || /^\d{1,20}$/.test(tab) ? tab : 'recent';
}

// ---- Sending photos and videos (0.9.0) ------------------------------------
// The page uploads each picked file on its own (POST /chat/:id/upload, XHR,
// with progress); the server turns it into what Telegram gets (media.js:
// an upright JPEG, or an MP4 with a thumbnail) and answers a token and a
// preview. Sending the message then names the tokens (field `media`), and
// the typed text becomes the caption. Without JavaScript, /chat/:id/attach
// is a plain form doing both at once.
const SEND_PHOTO_MAX = 10 * 1024 * 1024;

// Reads a multipart form: the CSRF token must come first; files are saved
// into the session's outbox as they arrive. Resolves { csrfOk, fields,
// files: [{ path, kind, tooBig }] }.
// One session's waiting uploads may take at most this much disk (1.0.0
// security review: 2 GB videos, ten a form, would otherwise fill it).
const OUTBOX_MAX_BYTES = 4 * 1024 * 1024 * 1024;

function outboxBytes(dir) {
  let total = 0;
  try {
    fs.readdirSync(dir).forEach(function (f) {
      try {
        const p = path.join(dir, f);
        const st = fs.statSync(p);
        // (1.11.0: a file sent as it is lives in a folder of its own.)
        if (st.isDirectory()) fs.readdirSync(p).forEach(function (g) { total += fs.statSync(path.join(p, g)).size; });
        else total += st.size;
      } catch (e) { /* gone */ }
    });
  } catch (e) { /* none yet */ }
  return total;
}

function receiveUploads(req, maxFiles) {
  const dir = path.join(req.rgSession.dir, 'outbox');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  media.cleanOutbox(req.rgSession.dir);
  if (outboxBytes(dir) > OUTBOX_MAX_BYTES) {
    req.resume();
    return Promise.resolve({ csrfOk: true, fields: {}, files: [{ problem: tr('Too many uploads are waiting to be sent. Send or remove some, or try again tomorrow.') }] });
  }
  return new Promise(function (resolve) {
    let csrfOk = false;
    const fields = {};
    const files = [];
    const saving = [];
    const bb = Busboy({ headers: req.headers, defParamCharset: 'utf8', limits: { files: maxFiles, fields: 12, fieldSize: 128 * 1024, fileSize: cfg.sendVideoMaxMb * 1024 * 1024 } });
    bb.on('field', function (name, value) {
      if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
      else fields[name] = value;
    });
    bb.on('file', function (name, file, info) {
      const type = String(info.mimeType || '').toLowerCase();
      // 1.11.0: as_file=1 (a field before the file): kept as it is, sent
      // as a document (uncompressed), under its own name.
      const asFile = fields.as_file === '1';
      // 1.12.0: record=voice|note (a field before the file): recorded in
      // the app, made a voice message (Ogg Opus) or a video message.
      const recorded = fields.record === 'voice' || fields.record === 'note' ? fields.record : '';
      // 1.21.0: as_audio=1 (+ title, artist, duration): music, sent as a song.
      const asAudio = fields.as_audio === '1';
      const kind = recorded || (asAudio ? 'audio' : asFile ? 'file' : /^image\/(jpeg|png|gif)$/.test(type) ? 'photo' : /^video\//.test(type) ? 'video' : '');
      if (!csrfOk || !kind) {
        if (csrfOk && info.filename) files.push({ problem: tr('Only photos and videos can be sent.') });
        file.resume();
        return;
      }
      const item = { path: path.join(dir, 'in-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8)), kind: kind, name: info.filename || '' };
      // 1.12.1: a video message's zoom steps (the app's pinch; checked in media.js).
      if (recorded === 'note' && typeof fields.zoom === 'string') item.zoom = fields.zoom;
      if (asAudio) item.song = { title: fields.title, artist: fields.artist, duration: fields.duration, cover: fields.cover };
      files.push(item);
      const out = fs.createWriteStream(item.path, { mode: 0o600 });
      let size = 0;
      file.on('data', function (d) {
        size += d.length;
        if (kind === 'photo' && size > SEND_PHOTO_MAX) item.problem = tr('That photo is too big (at most 10 MB).');
      });
      file.on('limit', function () { item.problem = kind === 'file' || kind === 'audio' ? tr('That file is too big (at most %ld MB).', cfg.sendVideoMaxMb) : tr('That video is too big (at most %ld MB).', cfg.sendVideoMaxMb); });
      saving.push(new Promise(function (done) {
        out.on('finish', done);
        out.on('error', function () { item.problem = tr('The upload failed. Try again.'); done(); });
      }));
      file.pipe(out);
    });
    bb.on('close', async function () {
      await Promise.all(saving);
      resolve({ csrfOk: csrfOk, fields: fields, files: files });
    });
    bb.on('error', function () {
      resolve({ csrfOk: csrfOk, fields: fields, files: [{ problem: tr('The upload failed. Try again.') }] });
    });
    req.pipe(bb);
  });
}

// Prepares received files for Telegram (media.processUpload). Photos are
// ready at once; videos are prepared in the background (status
// 'processing'), and that job deletes its raw file; the other raw files are
// deleted here. Resolves the tokens' metadata, or throws a UserError.
async function processUploads(req, files) {
  const done = [];
  try {
    for (const f of files) {
      if (f.problem) throw new UserError(f.problem);
      try {
        const meta = await media.processUpload(req.rgSession.dir, f.kind, f.path, f.name, Object.assign({ zoom: f.zoom }, f.song || {}));
        if (f.kind === 'file' || f.kind === 'audio') f.handedOver = true;   // (moved, not copied)
        if (meta.status === 'processing') f.handedOver = true;
        done.push(meta);
      } catch (err) {
        throw new UserError(err.message);
      }
    }
  } finally {
    files.forEach(function (f) { if (f.path && !f.handedOver) fs.rm(f.path, { force: true }, function () {}); });
  }
  return done;
}

// Checks uploads before sending: all there and ready (else a UserError).
function readyUploads(items) {
  items.forEach(function (u) {
    if (!u) throw new UserError(tr('An attached photo or video has expired. Attach it again.'));
    if (u.status === 'processing') throw new UserError(tr('A video is still being prepared. Wait until it\'s ready.'));
    if (u.status === 'error') throw new UserError(u.error || 'A video couldn\'t be prepared for sending.');
  });
  return items;
}

// ---- Message actions ---------------------------------------------------------

// The chat of a POST to /chat/:id/..., or null after answering with an error.
// An action's error (400): plain text for the page's scripts, JSON for the
// app's /api/v1 paths (app 0.7.5), so it can say what went wrong.
function failAction(req, res, message) {
  if (req.path.indexOf('/api/v1/') === 0) {
    const gone = message === tr('This message was deleted.') || /MESSAGE_ID_INVALID/.test(String(message));
    return res.status(400).json({ error: gone ? 'gone' : 'telegram', message: gone ? tr('This message was deleted.') : message });
  }
  return res.status(400).type('text/plain').send(message);
}

async function chatForAction(req, res) {
  const tg = await readyClient(req);
  if (!tg) {
    res.status(409).end();
    return null;
  }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) {
    res.status(404).end();
    return null;
  }
  // (1.18.1) An action on a converted group's old message (shown in the
  // supergroup) goes to the old group, where the message is.
  const body = req.body || {};
  const mid = parseId(String(req.params.mid || body.msg || '')) || idList(body.ids)[0] || idList(req.query.ids)[0];
  if (mid && tg.oldChatOf(chat.id)) {
    const where = await tg.chatOfMessage(chat.id, mid);
    if (where !== chat.id && tg.getChat(where)) return { tg: tg, chat: tg.getChat(where), newChat: chat };
  }
  return { tg: tg, chat: chat };
}

// (1.6.0: up to 100, Telegram's limit for forwarding and deleting: the
// app's selection.)
function idList(value) {
  return String(value || '').split(',').map(function (v) { return parseId(v.trim()); })
    .filter(function (v) { return v; }).slice(0, 100);
}

module.exports = {
  CHATS_FIRST,
  CHATS_MAX,
  CHATS_PRELOAD,
  CHAT_LIMIT,
  CHAT_PAGE,
  FRIENDLY_ERRORS,
  LIST_COOKIE,
  NEWER_BATCH,
  OLDER_BATCH,
  PHOTO_UPLOAD_MAX,
  PRELOAD_TOPIC,
  PROFILE_PHOTO,
  SEARCH_CHATS,
  SEARCH_MESSAGES,
  UPLOAD_KEEP_MS,
  WAIT_PHONE,
  apiChatAnswer,
  apiChatData,
  apiChatFor,
  apiClient,
  apiTopics,
  app,
  cfg,
  chatForAction,
  chatHref,
  chatListOf,
  chatNotFound,
  chatsBackHref,
  codeVia,
  countries,
  currentClient,
  describeError,
  failAction,
  foreground,
  gate,
  idList,
  isXhr,
  media,
  parseId,
  postBlockIn,
  processUploads,
  readableIds,
  readyClient,
  readyUploads,
  receiveSquarePhoto,
  receiveUploads,
  replyOf,
  send,
  sendLiveList,
  sendOnce,
  sessions,
  stickerTabOf,
  threadOf,
  unreadCounts,
  whenQuiet
};
