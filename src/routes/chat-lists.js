'use strict';

const tr = require('../lang').t;
const { scheduledPage, pinnedPage } = require('../views/chat');
const { chatResultRows, chatSearchPage, messageLine } = require('../views/search');
const { app, chatHref, chatNotFound, describeError, idList, isXhr, parseId, readyClient, send, threadOf } = require('./common');
const { apiMessage } = require('../api');

// ---- Pinned messages (1.2.0) ----------------------------------------------
// The pin icon on the pinned bar: all of a chat's pinned messages as
// bubbles (oldest first). /api/v1/...: { messages } for the app.
app.get(['/chat/:id/pinned', '/api/v1/chat/:id/pinned'], async function (req, res) {
  const api = req.path.indexOf('/api/') === 0;
  const tg = await readyClient(req);
  if (!tg) return api ? res.status(401).json({ error: 'login', message: tr('Log in first.') }) : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return api ? res.status(404).json({ error: 'not_found', message: tr('Chat not found.') }) : chatNotFound(res);
  let list;
  try {
    // (1.9.1: ?topic= a topic's own)
    list = await tg.pinnedMessages(chat.id, /^\d{1,12}$/.test(String(req.query.topic || '')) ? Number(req.query.topic) : 0);
  } catch (err) {
    return api ? res.status(502).json({ error: 'telegram', message: describeError(err) }) : chatNotFound(res);
  }
  const replies = await tg.replyTargets(chat.id, list);
  if (api) {
    return res.json({ messages: list.slice().reverse().map(function (m) { return apiMessage(tg, chat, m, replies); }) });
  }
  send(res, pinnedPage(res.locals.platform, chat, list, tg, replies));
});

// ---- Search in a chat (1.4.0) ----------------------------------------------
// /chat/:id/search?q=&after=<id> (and ?topic= / ?thread=&from=&post= as
// for the chat: `from` is the comments' channel there, so the next batch
// starts `after`): the page; with XHR just the rows (X-Total); ?json=1 the ids
// for stepping in the chat ({ ids, total, next }). /api/v1/...: { results:
// [{ id, date, who, text, out }], total, next } for the app.
app.get(['/chat/:id/search', '/api/v1/chat/:id/search'], async function (req, res) {
  const api = req.path.indexOf('/api/') === 0;
  const tg = await readyClient(req);
  if (!tg) return api || isXhr(req) ? res.status(401).json({ error: 'login', message: tr('Log in first.') }) : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return api || isXhr(req) ? res.status(404).json({ error: 'not_found', message: tr('Chat not found.') }) : chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const query = String(req.query.q || '').replace(/\s+/g, ' ').trim().slice(0, 64);
  const after = parseId(String(req.query.after || '')) || 0;
  let found = { messages: [], total: 0, next: 0 };
  if (query) {
    try {
      found = await tg.searchChat(chat.id, query, after, thread);
    } catch (err) {
      if (api || isXhr(req)) return res.status(502).json({ error: 'telegram', message: describeError(err) });
    }
  }
  res.set('Cache-Control', 'no-store');
  if (api) {
    return res.json({
      results: found.messages.map(function (m) {
        return { id: m.id, date: m.date, out: !!m.is_outgoing, who: m.is_outgoing ? tr('You') : tg.senderName(m), text: messageLine(m) };
      }),
      total: found.total, next: found.next
    });
  }
  if (req.query.json) return res.json({ ids: found.messages.map(function (m) { return m.id; }), total: found.total, next: found.next });
  const base = chatHref(chat, thread);
  const searchBase = '/chat/' + chat.id + '/search?q=' + encodeURIComponent(query) + (thread ? '&' + thread.query : '');
  const rows = chatResultRows(chat, found, query, tg, base, searchBase, !after);
  if (isXhr(req)) {
    res.set('X-Total', String(found.total));
    return send(res, rows.__raw);
  }
  const fields = {};
  if (thread) thread.query.split('&').forEach(function (pair) {
    const kv = pair.split('=');
    if (kv[0]) fields[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
  });
  const title = tg.isSavedMessages(chat) ? tr('Saved Messages') : (chat.title || tr('Deleted account'));
  send(res, chatSearchPage(res.locals.platform, chat, title, query, found.total, rows, base, fields));
});

// ---- Scheduled messages (0.9.5) --------------------------------------------
// The list of a chat's scheduled messages (from the "N scheduled" link),
// each with Send now and Delete. Plain forms.
app.get('/chat/:id/scheduled', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const list = await tg.scheduledMessages(chat.id);
  const notes = { sent: 'Sent.', deleted: 'Deleted.' };
  send(res, scheduledPage(res.locals.platform, req.rgSession.csrf, chat, list, tg, notes[req.query.done] || ''));
});

app.post('/chat/:id/scheduled/:mid/:action', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const mid = parseId(req.params.mid);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !mid || (req.params.action !== 'send' && req.params.action !== 'delete')) return chatNotFound(res);
  // An album: all its messages (ids), else the one.
  const ids = idList(req.body.ids).filter(function (x) { return x; });
  if (!ids.length) ids.push(mid);
  try {
    if (req.params.action === 'send') {
      for (const one of ids) await tg.sendScheduledNow(chat.id, one);
    } else {
      await tg.deleteMessages(chat.id, ids, true);
    }
  } catch (err) {
    const list = await tg.scheduledMessages(chat.id);
    return send(res, scheduledPage(res.locals.platform, req.rgSession.csrf, chat, list, tg, '', describeError(err)), 400);
  }
  const left = await tg.scheduledMessages(chat.id);
  if (!left.length) return res.redirect(303, '/chat/' + chat.id + '#bottom');
  res.redirect(303, '/chat/' + chat.id + '/scheduled?done=' + (req.params.action === 'send' ? 'sent' : 'deleted'));
});
