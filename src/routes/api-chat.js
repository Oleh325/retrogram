'use strict';

const tr = require('../lang').t;
const { UserError } = require('../telegram');
const { CHAT_PAGE, OLDER_BATCH, PRELOAD_TOPIC, apiChatAnswer, apiChatData, apiChatFor, apiTopics, app, describeError, idList, media, parseId, postBlockIn, readyClient, readyUploads, replyOf, sendOnce, threadOf, whenQuiet } = require('./common');
const { apiMessage, parseFormat } = require('../api');

// How many messages the app asks for (?n=), within 1..max.
function apiCount(req, def, max) {
  const n = parseInt(req.query.n, 10);
  return n > 0 ? Math.min(n, max) : def;
}

app.get('/api/v1/chat/:id', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const since = req.query.since ? parseId(String(req.query.since)) : null;
  const thread = await threadOf(req.query, c.tg, c.chat);
  // 1.22.4: ?at=<id>: the first answer of a chat opened at a message
  // brings the messages around it (no version: the page isn't live).
  const at = req.query.at ? parseId(String(req.query.at)) : null;
  if (at && !since) {
    res.json(await apiChatData(c.tg, c.chat, null, CHAT_PAGE, false, null, thread, at));
    return;
  }
  await apiChatAnswer(res, c.tg, c.chat, since, req.query.v ? String(req.query.v) : '', apiCount(req, CHAT_PAGE, 150), thread);
});

// app 0.5.6: a few newest messages of several chats (?ids=1,2,3, at most
// 15, 30 messages each), so they open at once. Nothing is marked read.
app.get('/api/v1/preload', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  // One preload at a time per session (1.4.4): it's only a head start, and
  // several at once (the app asked again while a slow one ran) kept the
  // session's TDLib busy, so reactions and older messages waited.
  if (preloading.has(tg)) return res.json({ chats: {}, forums: {}, topics: {}, busy: true });
  preloading.add(tg);
  try {
    await preloadInto(req, res, tg);
  } finally {
    preloading.delete(tg);
  }
});

const preloading = new WeakSet();

async function preloadInto(req, res, tg) {
  const ids = String(req.query.ids || '').split(',').map(function (x) { return parseId(x); }).filter(Boolean).slice(0, 15);
  const out = {};
  // 1.4.3: forums' topics too. ?forums=<chat ids> (at most 3): their topic
  // lists ({ <chat id>: /topics' answer }); ?topics=<chat>:<topic>,... (at
  // most 3 since 1.4.4): those topics' newest 30 ({ "<chat>:<topic>": answer }).
  const lists = {};
  for (const id of String(req.query.forums || '').split(',').map(function (x) { return parseId(x); }).filter(Boolean).slice(0, 3)) {
    const chat = tg.getChat(id);
    if (!chat || !tg.isForum(chat)) continue;
    await whenQuiet(req.rgSession);
    try {
      lists[id] = await apiTopics(tg, chat, String(tg.getMessagesVersion(id)));
    } catch (err) {
      console.error('[preload] topics failed:', err.message || err);
    }
  }
  const topics = {};
  for (const pair of String(req.query.topics || '').split(',').filter(Boolean).slice(0, 3)) {
    await whenQuiet(req.rgSession);
    const parts = pair.split(':');
    const chat = tg.getChat(parseId(parts[0]));
    if (!chat || !tg.isForum(chat)) continue;
    const thread = await threadOf({ topic: parts[1] }, tg, chat);
    if (!thread) continue;
    try {
      const answer = await apiChatData(tg, chat, null, PRELOAD_TOPIC, true, String(tg.getMessagesVersion(chat.id, thread)), thread);
      if (answer.messages.length) topics[chat.id + ':' + thread.topic] = answer;
    } catch (err) {
      console.error('[preload] topic failed:', err.message || err);
    }
  }
  for (const id of ids) {
    const chat = tg.getChat(id);
    if (!chat) continue;
    await whenQuiet(req.rgSession);
    try {
      const answer = await apiChatData(tg, chat, null, 30, true, String(tg.getMessagesVersion(id)));
      if (answer.messages.length) out[id] = answer;
    } catch (err) {
      console.error('[preload] failed:', err.message || err);
    }
  }
  res.json({ chats: out, forums: lists, topics: topics });
}

app.get('/api/v1/chat/:id/older', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const before = parseId(String(req.query.before || ''));
  if (!before) return res.status(400).json({ error: 'before', message: tr('Which messages?') });
  const count = apiCount(req, OLDER_BATCH, 100);
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const older = await c.tg.getHistory(c.chat.id, before, count, thread).catch(function () { return []; });
  const replies = await c.tg.replyTargets(c.chat.id, older);
  await c.tg.loadProps(older);   // (1.18.3)
  res.json({ hasMore: older.length >= count, messages: older.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }) });
});

// app 0.7.5: a chat opened at a message (search, the pinned banner, a
// reply far up): the messages around it, then newer ones while scrolling
// down. hasNewer: the page doesn't reach the newest message yet.
app.get('/api/v1/chat/:id/around', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const at = parseId(String(req.query.at || ''));
  if (!at) return res.status(400).json({ error: 'at', message: tr('Which message?') });
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const page = await c.tg.historyAroundLoaded(c.chat.id, at, thread).catch(function () { return []; });   // (1.22.4)
  const replies = await c.tg.replyTargets(c.chat.id, page);
  await c.tg.loadProps(page);   // (1.18.3)
  const last = c.chat.last_message;
  res.json({
    hasOlder: page.length > 0,
    // (In a thread, newer ones are asked for until a batch comes back short.)
    hasNewer: thread ? page.length > 0 : !!(page.length && last && page[page.length - 1].id < last.id),
    messages: page.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); })
  });
});

// 1.10.3: the first message of a day (start / end: unix seconds, the day
// on the phone), for the floating date's tap. { id } (0: none found, or
// the chat's first day: the app goes to the top of what it has).
app.get('/api/v1/chat/:id/day', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const start = parseInt(req.query.start, 10), end = parseInt(req.query.end, 10);
  if (!(start > 0 && end > start && end - start <= 90000)) return res.status(400).json({ error: 'day', message: tr('Which day?') });
  const id = await c.tg.firstOfDay(c.chat.id, start, end).catch(function () { return 0; });
  res.json({ id: id });
});

app.get('/api/v1/chat/:id/newer', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const after = parseId(String(req.query.after || ''));
  if (!after) return res.status(400).json({ error: 'after', message: tr('Which messages?') });
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const got = await c.tg.getHistoryAfter(c.chat.id, after, 50, thread).catch(function () { return { messages: [], hasMore: false }; });
  const replies = await c.tg.replyTargets(c.chat.id, got.messages);
  await c.tg.loadProps(got.messages);   // (1.18.3)
  // (1.8.0: not marked read here: the app reads what it shows, /seen.)
  res.json({ hasMore: !!got.hasMore, messages: got.messages.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }) });
});

app.post('/api/v1/chat/:id/send', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  // app 0.4.1: reply_to, edit (a message of ours, new text), and
  // fwd_from + fwd_ids (forward those, after the comment if there's one).
  const rawText = String(req.body.text || '');
  const text = rawText.replace(/^\s+|\s+$/g, '');
  // 1.6.0: formatting chosen in the app (offsets into the text as sent).
  const format = parseFormat(req.body.entities, text, rawText.length - rawText.replace(/^\s+/, '').length);
  const replyTo = await replyOf(c.tg, c.chat, req.body);
  const editId = parseId(String(req.body.edit || '')) || 0;
  const fwdFrom = parseId(String(req.body.fwd_from || '')) || 0;
  const fwdIds = fwdFrom ? idList(req.body.fwd_ids) : [];
  // app 0.9.8: photos / videos from /upload (the text is their caption),
  // and schedule (unix time) for later
  const tokens = String(req.body.media || '').split(',').filter(Boolean).slice(0, 10);
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  if (!text && !fwdIds.length && !tokens.length && !editId) return res.status(400).json({ error: 'empty', message: tr('Type a message first.') });
  if (sendAt && (sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    return res.status(400).json({ error: 'schedule', message: tr('Choose a time at least a minute from now (and within a year).') });
  }
  // (In a topic or comments: ?topic= / ?thread= as for GET.)
  const thread = await threadOf(req.query, c.tg, c.chat);
  const block = postBlockIn(c.tg, c.chat, thread);
  if (block) return res.status(400).json({ error: 'blocked', message: block.text });
  // (1.3.0: an upload the server no longer has says so, and the app's
  // outbox uploads it again.)
  const uploads = tokens.map(function (t) { return media.upload(req.rgSession.dir, t); });
  if (tokens.length && !editId && uploads.some(function (u) { return !u; }) && !(req.rgSession.clientSends && req.rgSession.clientSends.has(String(req.body.client_id || '')))) {
    return res.status(400).json({ error: 'expired', message: tr('An attached photo or video has expired. Attach it again.') });
  }
  let sent = null;   // (1.3.1: the photos' and videos' message ids)
  try {
    if (tokens.length && !editId) {
      if (text.length > 1024) throw new UserError(tr('A caption can be at most 1024 characters.'));
      // (1.11.0: spoilers = the tokens of those hidden with a spoiler.)
      const spoilers = String(req.body.spoilers || '').split(',');
      const items = readyUploads(uploads).map(function (u) { return Object.assign({}, u, { spoiler: spoilers.indexOf(u.token) !== -1 }); });
      sent = await sendOnce(req, function () { return c.tg.sendMedia(c.chat.id, items, text, replyTo, thread, sendAt, idList(req.body.mentions), format, req.body.apart === '1'); });
    } else if (editId) {
      // 1.13.1: swap = "<message>:<upload token>,...": the edited message's
      // (or its album's) photos / videos swapped for new ones.
      const swaps = String(req.body.swap || '').split(',').map(function (p) { return p.split(':'); })
        .filter(function (p) { return p.length === 2 && parseId(p[0]) && p[1]; }).slice(0, 10);
      if (swaps.length) {
        const album = await c.tg.albumMessages(c.chat.id, editId);
        const allowed = new Set([editId].concat(album.map(function (m) { return m.id; })));
        const spoilers = String(req.body.spoilers || '').split(',');
        for (const p of swaps) {
          const mid = parseId(p[0]);
          if (!allowed.has(mid)) throw new UserError(tr('That photo isn\'t part of this message.'));
          const u = readyUploads([media.upload(req.rgSession.dir, p[1])])[0];
          await c.tg.editMedia(c.chat.id, mid, Object.assign({}, u, { spoiler: spoilers.indexOf(p[1]) !== -1 }));
        }
      }
      // (The caption as it was gives "not modified": fine after a swap.)
      await c.tg.editText(c.chat.id, editId, text, format).catch(function (err) {
        if (swaps.length && /not modified/i.test(String(err && err.message))) return;
        throw err;
      });
    } else {
      if (sendAt && fwdIds.length) throw new UserError(tr('Forwarded messages can\'t be scheduled.'));
      if (text) await sendOnce(req, function () { return c.tg.sendText(c.chat.id, text, replyTo, thread, sendAt, idList(req.body.mentions), format); });
      if (fwdIds.length) {
        if (!c.tg.getChat(fwdFrom) || !c.tg.canPostTo(c.chat)) throw new UserError(tr('These messages can\'t be forwarded here.'));
        await c.tg.forwardMessages(c.chat.id, fwdFrom, fwdIds, req.body.fwd_copy === '1');
      }
    }
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread, Array.isArray(sent) ? { sent: sent } : null);
});
