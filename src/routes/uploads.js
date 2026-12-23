'use strict';

const fs = require('node:fs');
const tr = require('../lang').t;
const { attachPage } = require('../views/chat');
const { UserError } = require('../telegram');
const { messagePage } = require('../views/message');
const { parseFormat } = require('../api');
const { app, chatForAction, chatHref, chatNotFound, describeError, failAction, isXhr, media, parseId, postBlockIn, processUploads, readyClient, readyUploads, receiveUploads, send, threadOf } = require('./common');

// Waits for background-prepared videos (the no-JS attach form), up to ms.
async function waitForUploads(req, metas, ms) {
  const until = Date.now() + ms;
  let items = metas.map(function (m) { return media.upload(req.rgSession.dir, m.token); });
  while (items.some(function (u) { return u && u.status === 'processing'; }) && Date.now() < until) {
    await new Promise(function (r) { setTimeout(r, 1000); });
    items = metas.map(function (m) { return media.upload(req.rgSession.dir, m.token); });
  }
  return items;
}

// One photo or video from the page (XHR): JSON { token, kind, duration,
// preview }, or 400 with a plain-text reason.
app.post('/chat/:id/upload', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const got = await receiveUploads(req, 1);
  if (!got.csrfOk) return res.status(403).type('text/plain').send('This page has expired. Reload it and try again.');
  if (!got.files.length) return res.status(400).type('text/plain').send('Choose a photo or video.');
  try {
    const meta = (await processUploads(req, got.files))[0];
    res.json({ token: meta.token, kind: meta.kind, status: meta.status || 'ready', duration: meta.duration || 0, preview: '/chat/' + chat.id + '/upload/' + meta.token });
  } catch (err) {
    res.status(400).type('text/plain').send(err instanceof UserError ? err.message : tr('The upload failed. Try again.'));
  }
});

// How a video being prepared is doing: JSON { status: processing (progress
// 0..1) | ready (duration) | error (error) }.
app.get(['/chat/:id/upload/:token/state', '/api/v1/chat/:id/upload/:token/state'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const u = media.upload(req.rgSession.dir, req.params.token);
  if (!u) return res.status(404).end();
  res.set('Cache-Control', 'no-store');
  res.json({ status: u.status, progress: u.progress || 0, duration: u.duration || 0, error: u.error || '' });
});

// The send bar's preview of an upload.
app.get('/chat/:id/upload/:token', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const u = media.upload(req.rgSession.dir, req.params.token);
  if (!u || !fs.existsSync(u.preview)) return res.status(404).end();
  res.set('Cache-Control', 'private, max-age=86400');
  res.type('image/jpeg').sendFile(u.preview);
});

// Without JavaScript: a page with a file field and a caption.
app.get('/chat/:id/attach', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  send(res, attachPage(res.locals.platform, req.rgSession.csrf, chat, thread ? thread.query : '', ''));
});

app.post('/chat/:id/attach', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const query = thread ? thread.query : '';
  const got = await receiveUploads(req, 10);
  if (!got.csrfOk) {
    got.files.forEach(function (f) { if (f.path) fs.rm(f.path, { force: true }, function () {}); });
    return send(res, messagePage(res.locals.platform, 'Expired form', 'This form has expired. Go back, reload the page and try again.'), 403);
  }
  const block = postBlockIn(tg, chat, thread);
  try {
    if (block) throw new UserError(block.text);
    if (!got.files.length) throw new UserError(tr('Choose a photo or video.'));
    // Without JavaScript the page waits for compressing (a long video may
    // take longer than this: then it says so).
    const items = readyUploads(await waitForUploads(req, await processUploads(req, got.files), 5 * 60 * 1000));
    await tg.sendMedia(chat.id, items, String(got.fields.caption || '').trim(), 0, thread);
  } catch (err) {
    got.files.forEach(function (f) { if (f.path) fs.rm(f.path, { force: true }, function () {}); });
    const msg = err instanceof UserError ? err.message : describeError(err);
    return send(res, attachPage(res.locals.platform, req.rgSession.csrf, chat, query, msg), 400);
  }
  res.redirect(303, '/chat/' + chat.id + (query ? '?' + query : '') + '#bottom');
});

// The message box's draft (0.9.7): saved by the page a moment after typing
// and when leaving the chat (XHR, 204). Empty text clears it.
app.post(['/chat/:id/draft', '/api/v1/chat/:id/draft'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const text = String(req.body.text || '').slice(0, 4096);
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  // (1.20.2: the app's formatting and custom emoji, offsets into the text)
  const format = /\S/.test(text) ? parseFormat(req.body.entities, text, 0) : [];
  try {
    await c.tg.setDraft(c.chat.id, /\S/.test(text) ? text : '', replyTo, format);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Joins a group or channel (the Join button of a read-only chat).
app.post('/chat/:id/join', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  try {
    await tg.joinChat(chat.id);
  } catch (err) {
    return send(res, messagePage(res.locals.platform, 'Couldn\'t join', describeError(err), '/chat/' + chat.id + '#bottom', 'Back'), 400);
  }
  // Joined from a topic or comments: back there.
  const thread = await threadOf(req.query, tg, chat);
  res.redirect(303, chatHref(chat, thread) + '#bottom');
});

// Mutes (mute=1) or unmutes (mute=0) a chat: the Mute button of a channel
// you only read. XHR: 204; without JavaScript: back to the chat.
app.post(['/chat/:id/mute', '/api/v1/chat/:id/mute'], async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  try {
    await tg.setMuted(chat.id, req.body.mute === '1');
  } catch (err) {
    return xhr ? res.status(400).type('text/plain').send(describeError(err)) : res.redirect(303, '/chat/' + chat.id + '#bottom');
  }
  if (xhr) return res.status(204).end();
  res.redirect(303, '/chat/' + chat.id + '#bottom');
});

// Mentions and t.me links: /resolve/<username> opens that user, group or
// channel (?post=<n> opens it at that post); /user/<id> opens the chat with
// a user mentioned by id.
app.get('/resolve/:username', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const username = String(req.params.username || '');
  if (!/^[A-Za-z0-9_]{3,32}$/.test(username)) return chatNotFound(res);
  const chat = await tg.resolveUsername(username);
  if (!chat) {
    return send(res, messagePage(res.locals.platform, 'Not found', '@' + username + ' doesn\'t exist.', '/chats', 'Chats'), 404);
  }
  const post = parseInt(req.query.post, 10);
  // Telegram's post numbers are server ids; TDLib's message ids are those x 2^20.
  res.redirect(303, '/chat/' + chat.id + (post > 0 ? '?at=' + post * 1048576 : '#bottom'));
});
