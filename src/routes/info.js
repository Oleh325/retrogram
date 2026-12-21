'use strict';

const tr = require('../lang').t;
const profileViews = require('../views/profile');
const { UserError } = require('../telegram');
const { CHAT_LIMIT, app, chatNotFound, describeError, isXhr, parseId, readyClient, send } = require('./common');

// ---- Chat info (profiles, 0.9.1) -------------------------------------------

async function infoChat(req, res) {
  const tg = await readyClient(req);
  if (!tg) {
    res.redirect(303, '/tg');
    return null;
  }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) {
    chatNotFound(res);
    return null;
  }
  return { tg: tg, chat: chat };
}

// ?back=: where the info page was opened from (a chat or a group's info),
// for its Back button. Only this server's own chat paths.
function infoBack(req) {
  const b = String(req.query.back || '');
  return /^\/chat\/-?\d+(\/info)?(\?[A-Za-z0-9=&_-]{0,80})?$/.test(b) ? b : '';
}

async function renderInfo(req, res, c, notes, status) {
  notes = notes || {};
  const info = await c.tg.profile(c.chat);
  send(res, profileViews.infoPage({
    back: infoBack(req),
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: c.chat, peers: c.tg, info: info,
    status: c.tg.chatSubtitle(c.chat), muted: c.tg.isMuted(c.chat), saved: c.tg.isSavedMessages(c.chat),
    polls: c.tg.canSendPoll(c.chat),
    message: notes.message, error: notes.error
  }), status);
}

app.get('/chat/:id/info', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const notes = { saved: 'Saved.', blocked: 'Blocked.', unblocked: 'Unblocked.', deleted: 'Contact deleted.', shared: 'Shared.' };
  await renderInfo(req, res, c, { message: notes[req.query.done] || '' });
});

// Shared photos, voice messages, files or links (?from= for more).
// 1.9.2: Chats in common (a person's info).
app.get('/chat/:id/info/common', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const t = c.chat.type || {};
  let found = { chats: [], next: 0 };
  if (t._ === 'chatTypePrivate') {
    found = await c.tg.commonChats(t.user_id, parseId(String(req.query.from || '')) || 0).catch(function () { return found; });
  }
  send(res, profileViews.commonChatsPage({
    back: infoBack(req), platform: res.locals.platform, peers: c.tg,
    chat: c.chat, chats: found.chats, next: found.next
  }));
});

app.get('/chat/:id/info/:type', async function (req, res, next) {
  // (contact and share have their own routes below; Express 5 has no
  // patterns in route paths.)
  if (!profileViews.TYPES[req.params.type]) return next();
  const c = await infoChat(req, res);
  if (!c) return;
  const from = parseId(String(req.query.from || '')) || 0;
  const found = await c.tg.sharedMedia(c.chat.id, req.params.type, from);
  if (isXhr(req)) {
    // The next batch for the page (info.js): just the items; X-Next is
    // where the one after starts ('' at the end).
    res.set('X-Next', String(found.next || ''));
    return send(res, profileViews.mediaItems(c.chat, req.params.type, found.messages, c.tg).__raw);
  }
  send(res, profileViews.mediaListPage({
    back: infoBack(req),
    platform: res.locals.platform, csrf: req.rgSession.csrf, peers: c.tg,
    chat: c.chat, type: req.params.type, messages: found.messages, next: found.next
  }));
});

app.post('/chat/:id/info/mute', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  try {
    await c.tg.setMuted(c.chat.id, req.body.mute === '1');
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info');
});

// The user of a private chat's info page, or null (after answering).
function infoUser(c, res) {
  const t = c.chat.type || {};
  if (t._ !== 'chatTypePrivate') {
    res.redirect(303, '/chat/' + c.chat.id + '/info');
    return null;
  }
  return t.user_id;
}

app.get('/chat/:id/info/contact', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c || !infoUser(c, res)) return;
  send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat, await c.tg.profile(c.chat), '', infoBack(req)));
});

app.post('/chat/:id/info/contact', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  const first = String(req.body.first || '').trim().slice(0, 64);
  const last = String(req.body.last || '').trim().slice(0, 64);
  const info = await c.tg.profile(c.chat);
  if (!first) {
    return send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat,
      Object.assign(info, { first: first, last: last }), 'Enter a first name.'), 400);
  }
  try {
    await c.tg.saveContact(userId, first, last);
  } catch (err) {
    return send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat,
      Object.assign(info, { first: first, last: last }), describeError(err)), 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=saved');
});

app.post('/chat/:id/info/contact/delete', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  try {
    await c.tg.deleteContact(userId);
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=deleted');
});

app.post('/chat/:id/info/block', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  const on = req.body.on === '1';
  try {
    await c.tg.setBlocked(userId, on);
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=' + (on ? 'blocked' : 'unblocked'));
});

// Share a user's contact card, or a group's / channel's link, with a chat.
app.get('/chat/:id/info/share', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const user = (c.chat.type || {})._ === 'chatTypePrivate';
  const targets = c.tg.getMainChats(CHAT_LIMIT).filter(function (t) { return c.tg.canPostTo(t); });
  send(res, profileViews.sharePage(res.locals.platform, req.rgSession.csrf, c.chat,
    user ? 'Share contact' : 'Share link', targets, c.tg));
});

app.post('/chat/:id/info/share', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const to = parseId(String(req.body.to || ''));
  const target = to === null ? null : c.tg.getChat(to);
  if (!target || !c.tg.canPostTo(target)) return res.redirect(303, '/chat/' + c.chat.id + '/info');
  try {
    if ((c.chat.type || {})._ === 'chatTypePrivate') {
      await c.tg.sendContact(target.id, c.chat.type.user_id);
    } else {
      const info = await c.tg.profile(c.chat);
      const link = info.username ? 'https://t.me/' + info.username : info.inviteLink;
      if (!link) throw new UserError(tr('This chat has no link to share.'));
      await c.tg.sendText(target.id, link, 0);
    }
  } catch (err) {
    return renderInfo(req, res, c, { error: err instanceof UserError ? err.message : describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + target.id + '#bottom');
});

// A group member's info: their private chat's info page.
app.get('/user/:id/info', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id ? await tg.privateChat(id) : null;
  if (!chat) return chatNotFound(res);
  const back = infoBack(req);
  res.redirect(303, '/chat/' + chat.id + '/info' + (back ? '?back=' + encodeURIComponent(back) : ''));
});

app.get('/user/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id ? await tg.privateChat(id) : null;
  if (!chat) return chatNotFound(res);
  res.redirect(303, '/chat/' + chat.id + '#bottom');
});
