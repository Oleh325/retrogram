'use strict';

const tr = require('../lang').t;
const { topicsPage, topicRows } = require('../views/topics');
const { chatPage, messageItems, attached, mediaInfo } = require('../views/chat');
const { UserError } = require('../telegram');
const { dayKey, dayLabel, timeOfDay } = require('../views/time');
const { messagePage } = require('../views/message');
const { CHAT_PAGE, NEWER_BATCH, OLDER_BATCH, app, chatHref, chatNotFound, chatsBackHref, countries, describeError, idList, isXhr, media, parseId, postBlockIn, readableIds, readyClient, readyUploads, send, sendLiveList, threadOf, unreadCounts } = require('./common');
const { quoteLine } = require('../api');

app.get('/api/v1/countries', function (req, res) {
  if (!countries.list) return res.status(503).json({ error: 'later', message: tr('Not known yet.') });
  res.set('Cache-Control', 'no-store');
  res.json({ countries: countries.list });
});

// Header and extras of a thread page (see chatPage's opts.thread).
async function threadView(tg, chat, thread) {
  if (!thread) return null;
  if (thread.topic) {
    return {
      query: thread.query, title: thread.info.info.name, subtitle: chat.title || '',
      back: { href: '/chat/' + chat.id, label: 'Topics' }, root: null, topic: thread.topic
    };
  }
  const channel = thread.from ? tg.getChat(thread.from) : null;
  const rootMsgs = await tg.threadRoot(chat.id, thread.root);
  return {
    query: thread.query, title: 'Comments', subtitle: channel ? channel.title : (chat.title || ''),
    back: channel ? { href: '/chat/' + channel.id + (thread.post ? '?at=' + thread.post : '#bottom'), label: 'Channel' } : { href: '/chats', label: 'Chats' },
    root: rootMsgs.length ? messageItems(chat, rootMsgs, tg, { noComments: true, asChannel: true, back: chatHref(chat, thread) }) : null,
    rootId: thread.root
  };
}

// Renders a chat page. opts: { beforeId, error, draft }
// opts: { beforeId (no-JS older page), aroundId (open at a message), error, draft }
// opts.thread: a topic or comments (threadOf), or null.
async function renderChat(req, res, tg, chat, opts, status) {
  opts = opts || {};
  const thread = opts.thread || null;
  const isLatest = !opts.beforeId && !opts.aroundId;
  // Read the version before the messages, so changes made meanwhile still
  // trigger a refresh on the next poll.
  const version = tg.getMessagesVersion(chat.id, thread);
  let messages;
  // A post's comments start from the first one (0.9.4); if there are more
  // than a page, newer ones load while scrolling down (?latest=1: the
  // newest, e.g. after sending or from the ↓ button).
  let fromStart = false;
  if (thread && thread.root && !opts.beforeId && !opts.aroundId && !opts.latest) {
    const first = await tg.getHistoryAfter(chat.id, thread.root, CHAT_PAGE, thread).catch(function () { return null; });
    if (first && first.hasMore) {
      messages = first.messages;
      fromStart = true;
    }
  }
  if (!messages) {
    messages = opts.aroundId
      ? await tg.getHistoryAround(chat.id, opts.aroundId, thread).catch(function () { return []; })
      : await tg.getHistory(chat.id, opts.beforeId || 0, CHAT_PAGE, thread).catch(function () { return []; });
  }
  let aroundId = opts.aroundId;
  let gotoId = 0;
  if (aroundId && !messages.some(function (m) { return m.id === aroundId; })) {
    // The message is gone (or never existed): open the chat normally.
    messages = await tg.getHistory(chat.id, 0, CHAT_PAGE, thread).catch(function () { return []; });
    aroundId = 0;
  } else if (aroundId && !thread && chat.last_message && messages.length &&
      messages[messages.length - 1].id >= chat.last_message.id) {
    // The page around the message reaches the newest one (e.g. back from a
    // post's comments): a normal live page, scrolled to that message, with
    // no "Latest messages" link for messages that aren't there.
    gotoId = aroundId;
    aroundId = 0;
  }
  // "Unread messages" line: before the first unread message, if it's among
  // the loaded ones (with more unread than that, the chat opens at the bottom).
  // In a topic, the topic's own read state counts; comments have none.
  const readState = thread && thread.topic ? thread.info : thread ? null : chat;
  const unreadAfter = readState && !gotoId && (isLatest || !aroundId) && readState.unread_count > 0 &&
    messages.some(function (m) { return !m.is_outgoing && m.id > readState.last_read_inbox_message_id; }) &&
    messages.length && messages[0].id <= readState.last_read_inbox_message_id
    ? readState.last_read_inbox_message_id : 0;
  // An around page that doesn't reach the newest message: newer ones load
  // while scrolling down (data-newest).
  const newestId = (aroundId && !thread && chat.last_message && messages.length &&
    messages[messages.length - 1].id < chat.last_message.id) || fromStart
    ? messages[messages.length - 1].id : 0;
  if ((isLatest && !fromStart) || (!aroundId && !fromStart)) {
    await tg.viewChat(chat.id);
    tg.markRead(chat.id, readableIds(messages), thread);
  } else {
    await tg.viewChat(chat.id);
  }
  const replies = await tg.replyTargets(chat.id, messages);
  const topicPins = thread && thread.topic ? await tg.pinnedMessages(chat.id, thread.topic).catch(function () { return []; }) : null;
  const pinned = topicPins ? topicPins[0] || null : thread ? null : await tg.pinnedMessage(chat.id);
  const pins = topicPins || (pinned ? await tg.pinnedMessages(chat.id).catch(function () { return []; }) : []);
  send(res, chatPage({
    platform: res.locals.platform,
    csrf: req.rgSession.csrf,
    chat: chat,
    messages: messages,
    peers: tg,
    version: version,
    olderId: fromStart ? null : messages.length >= (aroundId || gotoId ? 10 : CHAT_PAGE) ? messages[0].id : null,
    isLatest: !fromStart && (isLatest || (!!opts.aroundId && !aroundId)),
    fromStart: fromStart,
    newestId: newestId,
    aroundId: aroundId,
    gotoId: gotoId,
    replies: replies,
    pinned: pinned,
    pins: pins,
    forward: opts.forward,
    reply: opts.reply,
    search: opts.search || '',
    readOnly: postBlockIn(tg, chat, thread),
    autoLimits: res.locals.prefs.autoPhotos ? await tg.autoDownloadLimits() : null,
    subtitle: tg.chatSubtitle(chat),
    thread: await threadView(tg, chat, thread),
    mentions: unreadCounts(chat, thread).mentions,
    reactions: unreadCounts(chat, thread).reactions,
    backHref: chatsBackHref(req, chat),
    scheduled: thread ? 0 : (await tg.scheduledMessages(chat.id)).length,
    unreadAfter: unreadAfter,
    muted: tg.isMuted(chat),
    error: opts.error,
    draft: opts.draft
  }), status);
}

// A pending forward into `chat` (from the forward picker): { from, ids,
// title, preview }, or null if it isn't valid.
async function forwardDraft(tg, chat, fromValue, idsValue) {
  const from = parseId(String(fromValue || ''));
  const ids = idList(idsValue);
  if (!from || !ids.length || !tg.getChat(from) || !tg.canPostTo(chat)) return null;
  const first = await tg.getMessage(from, ids[0]);
  if (!first) return null;
  return {
    from: from,
    ids: ids,
    title: 'Forward ' + (ids.length > 1 ? ids.length + ' messages' : 'message') + ' from ' + tg.senderName(first),
    preview: quoteLine(first)
  };
}

app.get('/chat/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const beforeId = req.query.before !== undefined ? parseId(String(req.query.before)) : 0;
  const aroundId = req.query.at !== undefined ? parseId(String(req.query.at)) : 0;
  const thread = await threadOf(req.query, tg, chat);
  if (!thread && tg.isForum(chat)) {
    // A forum opens at its topics; a message link opens its topic there.
    const m = aroundId ? await tg.getMessage(chat.id, aroundId) : null;
    if (m && m.topic_id && m.topic_id._ === 'messageTopicForum') {
      return res.redirect(303, '/chat/' + chat.id + '?topic=' + m.topic_id.forum_topic_id + '&at=' + aroundId +
        (req.query.q ? '&q=' + encodeURIComponent(String(req.query.q).slice(0, 64)) : ''));
    }
    return renderTopics(req, res, tg, chat);
  }
  const forward = await forwardDraft(tg, chat, req.query.fwd_from, req.query.fwd_ids);
  // ?reply=<id>: open with a reply to that message set up (the info page's
  // viewer: Reply).
  // The chat's draft (0.9.7: kept by Telegram) fills the box, with its
  // reply, unless the page is about something else.
  const draft = !thread && !forward ? tg.draftOf(chat) : null;
  const replyId = parseId(String(req.query.reply || '')) || (draft && draft.replyTo) || null;
  const replyMsg = replyId && !forward && !postBlockIn(tg, chat, thread) ? await tg.getMessage(chat.id, replyId) : null;
  const reply = replyMsg ? { id: replyMsg.id, title: 'Reply to ' + tg.senderName(replyMsg), text: quoteLine(replyMsg) } : null;
  await renderChat(req, res, tg, chat, { beforeId: beforeId || 0, aroundId: aroundId || 0, forward: forward, thread: thread, reply: reply,
    latest: !!req.query.latest, draft: draft ? draft.text : '',
    // A search result opened (1.4.0): the strip that steps through them.
    search: String(req.query.q || '').replace(/\s+/g, ' ').trim().slice(0, 64) });
});

// ---- Topics (forum groups) and comments (channel posts) ----

async function renderTopics(req, res, tg, chat) {
  const version = tg.getMessagesVersion(chat.id);
  await tg.viewChat(chat.id);
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  send(res, topicsPage({
    platform: res.locals.platform, chat: chat, topics: topics, peers: tg, version: version,
    backHref: chatsBackHref(req, chat),
    subtitle: tg.chatSubtitle(chat)
  }));
}

// The topic list's poll: 204 if nothing changed since ?v=, else the rows.
app.get('/chat/:id/topics', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !tg.isForum(chat)) return res.status(404).end();
  const version = tg.getMessagesVersion(chat.id);
  if (String(req.query.v) === String(version)) return res.status(204).end();
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  res.set('X-List-Version', String(version));
  res.set('X-Chat-Status', encodeURIComponent(tg.chatSubtitle(chat)));
  send(res, topicRows(chat, topics, tg).__raw);
});

// "N comments" under a channel post: opens the post's thread in the
// channel's discussion group.
// 1.17.0: the website's View in chat (the Replies chat): the comments at
// the reply.
app.get('/chat/:id/view/:mid', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const mid = parseId(req.params.mid);
  const chat = id === null ? null : tg.getChat(id);
  const m = chat && mid ? await tg.getMessage(chat.id, mid) : null;
  const place = m ? await tg.replyPlace(m) : null;
  if (!place || !tg.getChat(place.chatId)) return chatNotFound(res);
  res.redirect(303, '/chat/' + place.chatId + '?' + (place.query ? place.query + '&' : '') + 'at=' + place.at);
});

app.get('/chat/:id/comments/:post', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const post = parseId(req.params.post);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !post) return chatNotFound(res);
  const t = await tg.commentThread(chat.id, post);
  if (!t || !tg.getChat(t.chatId)) {
    return send(res, messagePage(res.locals.platform, 'No comments', 'Comments aren\'t available for this post.', '/chat/' + chat.id + '?at=' + post, 'Back'), 404);
  }
  // Comments open at the top: the post, then the first comment (app.js).
  res.redirect(303, '/chat/' + t.chatId + '?thread=' + t.root + '&from=' + chat.id + '&post=' + post);
});

// Chat XHR endpoint:
//   ?before=<id>          the OLDER_BATCH messages older than <id>, to prepend
//                         (X-Oldest, X-Has-More, X-Last-Day headers)
//   ?v=<version>&since=<id>  204 if nothing changed, else the live list
app.get('/chat/:id/messages', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const thread = await threadOf(req.query, tg, chat);

  if (req.query.after !== undefined) {
    // Newer messages after <id> (a page opened at an older message, or
    // comments from the first): X-Newest, X-Has-Newer, X-Attach (the first
    // continues the page's last group: it loses its tail). At the end,
    // X-List-Version: the page goes live.
    const after = parseId(String(req.query.after));
    if (!after) return res.status(400).end();
    const version = tg.getMessagesVersion(chat.id, thread);
    const got = await tg.getHistoryAfter(chat.id, after, NEWER_BATCH, thread).catch(function () { return { messages: [], hasMore: false }; });
    const newer = got.messages;
    const prev = newer.length ? await tg.getMessage(chat.id, after) : null;
    res.set('X-Newest', newer.length ? String(newer[newer.length - 1].id) : String(after));
    res.set('X-Has-Newer', got.hasMore ? '1' : '0');
    res.set('X-Attach', newer.length && prev && attached(prev, newer[0]) ? '1' : '0');
    if (!got.hasMore) res.set('X-List-Version', String(version));
    tg.markRead(chat.id, readableIds(newer), thread);
    const replies = await tg.replyTargets(chat.id, newer);
    return send(res, newer.length ? messageItems(chat, newer, tg, {
      prev: prev, replies: replies, hideReplyTo: thread && thread.root, back: chatHref(chat, thread)
    }).__raw : '');
  }

  if (req.query.before !== undefined) {
    const before = parseId(String(req.query.before));
    if (!before) return res.status(400).end();
    const older = await tg.getHistory(chat.id, before, OLDER_BATCH, thread);
    // The message currently at the top of the page, so grouping across the
    // join is right: X-Attach tells the page to merge it into the new group.
    const next = older.length ? await tg.getMessage(chat.id, before) : null;
    res.set('X-Oldest', older.length ? String(older[0].id) : '');
    res.set('X-Has-More', older.length >= OLDER_BATCH ? '1' : '0');
    res.set('X-Last-Day', older.length ? dayKey(older[older.length - 1].date) : '');
    res.set('X-Attach', older.length && attached(older[older.length - 1], next) ? '1' : '0');
    const replies = await tg.replyTargets(chat.id, older);
    return send(res, older.length ? messageItems(chat, older, tg, { next: next, replies: replies, hideReplyTo: thread && thread.root, back: chatHref(chat, thread) }).__raw : '');
  }

  if (String(req.query.v) === String(tg.getMessagesVersion(chat.id, thread))) return res.status(204).end();
  const since = req.query.since !== undefined ? parseId(String(req.query.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.query.unread || '')) || 0, thread);
});

// The chat's photos around one, for swiping in the viewer (JSON):
//   { total, items: [{ id, full, pos }] }, oldest first, up to MEDIA_AROUND
// on each side. pos is "N" of "N of total", counted from the oldest, or null
// if Telegram doesn't know the position.
const MEDIA_AROUND = 10;

// Also /api/v1/chat/:id/media for the app's viewer (0.3.3): the same JSON.
app.get(['/chat/:id/media', '/api/v1/chat/:id/media'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  const at = parseId(String(req.query.at || ''));
  if (!chat || !at) return res.status(404).end();
  let found;
  try {
    const dir = req.query.dir === 'older' || req.query.dir === 'newer' ? req.query.dir : '';
    found = await tg.searchChatPhotos(chat.id, at, MEDIA_AROUND, dir);
  } catch (err) {
    return res.status(502).end();
  }
  const fromNewest = await tg.photoPosition(chat.id, at);
  // info (0.9.4): who sent it and when, under "N of total" in the viewer.
  const items = found.messages.slice().reverse().map(function (m) {
    const info = mediaInfo(m.content);
    // mini / src (app 0.5.6): a blurry preview, then the chat's size, while
    // the full picture loads.
    return info && !info.video ? { id: m.id, full: info.full, src: info.src,
      mini: info.mini && info.mini.data ? info.mini.data : '',
      info: tg.senderName(m) + ' · ' + dayLabel(m.date) + ', ' + timeOfDay(m.date) } : null;
  }).filter(Boolean);
  const atIndex = items.findIndex(function (i) { return i.id === at; });
  const atPos = fromNewest && atIndex >= 0 ? found.total - fromNewest + 1 : null;
  items.forEach(function (item, i) {
    item.pos = atPos ? atPos + (i - atIndex) : null;
  });
  res.json({ total: found.total, items: items });
});

// Sending. From the page script (XHR): 200 with the updated live list, or
// 400 with a plain-text error. Without JavaScript: a normal form post.
app.post('/chat/:id/send', async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  const text = String(req.body.text || '').replace(/^\s+|\s+$/g, '');
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  const editId = parseId(String(req.body.edit || '')) || 0;
  const fwdFrom = parseId(String(req.body.fwd_from || '')) || 0;
  const fwdIds = fwdFrom ? idList(req.body.fwd_ids) : [];
  // Attached photos/videos (tokens from /upload); the text is their caption.
  const tokens = String(req.body.media || '').split(',').filter(Boolean).slice(0, 10);
  // Scheduled for later (0.9.5): a unix time, at least a minute ahead and
  // at most a year (Telegram's limit is 365 days).
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  // A topic or comments: from the form's action URL (?topic= / ?thread=).
  const thread = await threadOf(req.query, tg, chat);
  if (sendAt && (sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    const msg = tr('Choose a time at least a minute from now (and within a year).');
    return xhr ? res.status(400).type('text/plain').send(msg) : renderChat(req, res, tg, chat, { error: msg, draft: text, thread: thread }, 400);
  }
  const block = postBlockIn(tg, chat, thread);
  if ((text || fwdIds.length || tokens.length) && block) {
    return xhr ? res.status(400).type('text/plain').send(block.text) : renderChat(req, res, tg, chat, { error: block.text, thread: thread }, 400);
  }
  if (text || fwdIds.length || tokens.length) {
    try {
      if (tokens.length && !editId) {
        const items = readyUploads(tokens.map(function (t) { return media.upload(req.rgSession.dir, t); }));
        await tg.sendMedia(chat.id, items, text, replyTo, thread, sendAt, idList(req.body.mentions));
      } else if (editId) {
        await tg.editText(chat.id, editId, text);
      } else {
        // The comment goes first, then the forwarded messages (like Telegram).
        if (sendAt && fwdIds.length) throw new UserError(tr('Forwarded messages can\'t be scheduled.'));
        if (text && !tokens.length) await tg.sendText(chat.id, text, replyTo, thread, sendAt, idList(req.body.mentions));
        if (fwdIds.length) {
          if (!tg.getChat(fwdFrom) || !tg.canPostTo(chat)) throw new UserError(tr('These messages can\'t be forwarded here.'));
          await tg.forwardMessages(chat.id, fwdFrom, fwdIds);
        }
      }
    } catch (err) {
      const msg = err instanceof UserError ? err.message : describeError(err);
      if (xhr) return res.status(400).type('text/plain').send(msg);
      return renderChat(req, res, tg, chat, { error: msg, draft: text, thread: thread }, 400);
    }
  }
  if (!xhr) return res.redirect(303, chatHref(chat, thread) + '#bottom');
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.body.unread || '')) || 0, thread);
});
