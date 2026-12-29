'use strict';

const tr = require('../lang').t;
const { forwardPage } = require('../views/forward');
const { CHAT_LIMIT, apiChatFor, app, chatForAction, describeError, failAction, idList, parseId, readyClient, send, threadOf } = require('./common');
const { apiMessage } = require('../api');

// What may be done with selected messages (1.6.0, the app's Select):
// ids = up to 100; each answer is true only when every one of them allows
// it. JSON { forward, deleteForMe, deleteForAll }.
app.get('/api/v1/chat/:id/props', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const ids = idList(req.query.ids);
  if (!ids.length) return res.status(400).json({ error: 'empty', message: tr('Select messages first.') });
  const props = await Promise.all(ids.map(function (mid) { return c.tg.messageProperties(c.chat.id, mid); }));
  const all = function (key) { return props.every(function (p) { return !!(p && p[key]); }); };
  res.json({
    forward: all('can_be_forwarded'),
    deleteForMe: all('can_be_deleted_only_for_self'),
    deleteForAll: all('can_be_deleted_for_all_users')
  });
});

// 1.10.7: some messages again (ids: up to 100), after the app changed
// them (a vote, a reaction, an edit...): refreshes only cover the newest
// 100, so an older one didn't change on screen. { messages, gone }.
app.get('/api/v1/chat/:id/messages', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const ids = idList(req.query.ids);
  if (!ids.length) return res.status(400).json({ error: 'ids', message: tr('Which messages?') });
  let got;
  try {
    got = await c.tg.messagesById(c.chat.id, ids);
  } catch (e) {
    return res.status(503).json({ error: 'busy', message: tr('Telegram didn\u2019t answer.') });
  }
  const found = got.filter(Boolean);
  const replies = await c.tg.replyTargets(c.chat.id, found);
  res.json({
    messages: found.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }),
    gone: ids.filter(function (id, i) { return !got[i]; })
  });
});

// The @ button: the next unread mention of us in a chat (JSON { id, left }),
// or 204 if there's none. ?after=<id>: the one the button showed last, so
// taps go on to newer ones even before Telegram has counted it as read.
// It's marked as read: the page shows it now.
// /chat/:id/reaction: the same for unread reactions to our messages (0.9.5).
app.get(['/chat/:id/mention', '/chat/:id/reaction', '/api/v1/chat/:id/mention', '/api/v1/chat/:id/reaction'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const after = parseId(String(req.query.after || '')) || 0;
  // In a topic (?topic=, 1.0.0): only the topic's.
  const thread = await threadOf(req.query, tg, chat, true);
  const topic = thread && thread.topic ? thread.topic : 0;
  const ids = /\/reaction$/.test(req.path) ? await tg.unreadReactions(chat.id, topic) : await tg.unreadMentions(chat.id, topic);
  const next = ids.filter(function (m) { return m > after; });
  const mid = next.length ? next[0] : ids[0];
  const field = /\/reaction$/.test(req.path) ? 'unread_reaction_count' : 'unread_mention_count';
  if (!mid) {
    if (topic) tg.setTopicUnread(chat.id, topic, field, 0);
    return res.status(204).end();
  }
  tg.markRead(chat.id, [mid], thread);
  const left = (next.length || ids.length) - 1;
  if (topic) tg.setTopicUnread(chat.id, topic, field, ids.length - 1);
  res.json({ id: mid, left: left });
});

// Messages that came into view on the page (unread mentions of us): marks
// them read. ids: comma-separated (an album lists all its items).
// 1.10.2: action=typing|photo|video|file|sticker|cancel for the chat (or
// ?topic= / ?thread=). 204.
app.post(['/chat/:id/action', '/api/v1/chat/:id/action'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  await tg.chatAction(chat.id, String(req.body.action || ''), await threadOf(req.query, tg, chat, true));
  res.status(204).end();
});

// 1.10.2: msg=<id>, a voice / video message played here. 204.
// 1.10.5: a button under a bot's message (row, col of the message's own
// keyboard): { text, alert, url }.
app.post('/api/v1/chat/:id/button', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  const row = Number(req.body.row), col = Number(req.body.col);
  if (!mid || !Number.isInteger(row) || !Number.isInteger(col) || row < 0 || col < 0) return res.status(404).end();
  try {
    res.json(await c.tg.pressButton(c.chat.id, mid, row, col));
  } catch (e) {
    const msg = String((e && e.message) || '');
    return failAction(req, res, !msg || /^[A-Z0-9_]+$/.test(msg) ? tr('The bot didn\u2019t answer.') : msg);
  }
});

// 1.22.3: the chat's bot commands, for the box's Menu button and "/"
// suggestions (tg.botCommands): { commands: [{ command, description, bot }],
// menu: { text } | null }.
app.get('/api/v1/chat/:id/commands', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  res.json(c.tg.mayHaveBots(c.chat) ? await c.tg.botCommands(c.chat) : { commands: [], menu: null });
});

// 1.10.5: transcribe a voice / video message (Premium, or Telegram's
// free weekly tries); the text comes with the next poll.
app.post('/api/v1/chat/:id/transcribe', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  if (!mid) return res.status(404).end();
  try {
    await c.tg.transcribe(c.chat.id, mid);
  } catch (e) {
    const premium = /PREMIUM|TRIAL|LIMIT/i.test(String(e && e.message));
    return failAction(req, res, premium ? tr('Turning speech into text needs Telegram Premium.') : (e && e.code === undefined && e.message) || tr('Couldn\u2019t recognize the speech.'));
  }
  res.json({ ok: true });
});

app.post(['/chat/:id/opened', '/api/v1/chat/:id/opened'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  const mid = parseId(String(req.body.msg || ''));
  if (!chat || !mid) return res.status(404).end();
  await tg.openContent(chat.id, mid);
  res.status(204).end();
});

app.post(['/chat/:id/seen', '/api/v1/chat/:id/seen'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  // (1.18.3: a chat the session hasn't loaded yet is fetched: a 404 made
  // the app drop the read.)
  const chat = id === null ? null : await tg.loadChat(id);
  if (!chat) return res.status(404).end();
  const ids = String(req.body.ids || '').split(',').slice(0, 100)
    .map(function (v) { return parseId(v); })
    .filter(function (v) { return v !== null && v > 0; });
  // (In a topic or comments: read there, ?topic= / ?thread=.) Telegram
  // didn't take it: 503, so the app's outbox tries again later.
  const taken = await tg.markRead(chat.id, ids, await threadOf(req.query, tg, chat, true));
  res.status(taken ? 204 : 503).end();
});

// Members to suggest after "@" while typing in a group (JSON).
app.get(['/chat/:id/members', '/api/v1/chat/:id/members'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const q = String(req.query.q || '').slice(0, 32);
  res.json(await tg.mentionSuggestions(chat.id, q));
});

// Deletes messages (an album: all its items). revoke=1: for everyone.
app.post(['/chat/:id/delete', '/api/v1/chat/:id/delete'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const ids = idList(req.body.ids);
  if (!ids.length) return res.status(400).end();
  try {
    if (req.body.revoke === '1') await c.tg.keepAlbumCaption(c.chat.id, ids);   // (1.6.1)
    await c.tg.deleteMessages(c.chat.id, ids, req.body.revoke === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Pins (pin=1) or unpins (pin=0) a message.
app.post(['/chat/:id/pin', '/api/v1/chat/:id/pin'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  if (!mid) return res.status(400).end();
  try {
    await c.tg.setPinned(c.chat.id, mid, req.body.pin === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Forwarding: pick a chat (a plain page with forms), then forward and open it.
app.get('/forward', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const from = parseId(String(req.query.from || ''));
  const ids = idList(req.query.ids);
  if (!from || !tg.getChat(from) || !ids.length) return res.redirect(303, '/chats');
  const targets = tg.getMainChats(CHAT_LIMIT).filter(function (c) { return tg.canPostTo(c); });
  send(res, forwardPage(res.locals.platform, req.rgSession.csrf, from, ids, targets, tg));
});

// Picking a chat opens it with a "Forward message" strip in the send bar, so
// a comment can be added first (like Telegram); sending forwards.
app.post('/forward', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const from = parseId(String(req.body.from || ''));
  const to = parseId(String(req.body.to || ''));
  const ids = idList(req.body.ids);
  const target = to ? tg.getChat(to) : null;
  if (!from || !target || !tg.getChat(from) || !ids.length || !tg.canPostTo(target)) return res.redirect(303, '/chats');
  res.redirect(303, '/chat/' + to + '?fwd_from=' + from + '&fwd_ids=' + ids.join(',') + '#bottom');
});
