'use strict';

const path = require('node:path');
const tr = require('../lang').t;
const { pickerTabs, stickerGrid, gifGrid, stickersPage, recentGrid, packView } = require('../views/stickers');
const { UserError } = require('../telegram');
const { messagePage } = require('../views/message');
const { app, chatHref, chatNotFound, describeError, isXhr, media, parseId, postBlockIn, readyClient, send, sendLiveList, stickerTabOf, threadOf } = require('./common');

// ---- Stickers and GIFs (1.1.0) ---------------------------------------------
// The picker: /stickers/tabs (the tab bar: Recent, GIFs, the installed
// sets) and /stickers/list?tab=recent|gifs|<set id>[&q=<search>][&offset=]
// (the grid of a tab: HTML fragments, X-Next = the offset of more GIF
// search results). Sending: POST /chat/:id/sticker (sticker=<file id> |
// gif=<file id> | inline=<query id>:<result id>), answered like /send.
// Without JavaScript: the /chat/:id/stickers page.

// A tab's grid: { markup, next }.
async function stickerTab(tg, tab, search, offset, chatId) {
  if (tab === 'gifs') {
    if (search) {
      const r = await tg.searchGifs(search, offset, chatId);
      const items = r.items.map(function (it) { return { resultId: it.resultId, queryId: r.queryId, animation: it.animation }; });
      return { markup: gifGrid(items, offset ? '' : 'No GIFs found.'), next: r.next };
    }
    const saved = await tg.savedGifs();
    return { markup: gifGrid(saved.map(function (a) { return { animation: a }; }), 'No saved GIFs yet. Search for one above.'), next: '' };
  }
  if (tab === 'search') {
    return { markup: stickerGrid(await tg.searchStickers(search), 'No stickers found.', await tg.favoriteStickerIds()), next: '' };
  }
  if (tab === 'recent') return { markup: recentGrid(await tg.recentStickers()), next: '' };
  const list = await tg.stickers(tab);
  return { markup: stickerGrid(list, 'This set is empty.', await tg.favoriteStickerIds()), next: '' };
}

app.get('/stickers/tabs', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const sets = await tg.stickerSets().catch(function () { return []; });
  res.set('Cache-Control', 'no-store');
  send(res, pickerTabs(sets, '', function () { return '#'; }).__raw);
});

app.get('/stickers/list', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(String(req.query.chat || '')) || 0;
  try {
    const r = await stickerTab(tg, stickerTabOf(req.query.tab), String(req.query.q || '').trim().slice(0, 64),
      String(req.query.offset || '').slice(0, 64), chatId && tg.getChat(chatId) ? chatId : 0);
    res.set('Cache-Control', 'no-store');
    res.set('X-Next', encodeURIComponent(r.next));
    send(res, r.markup.__raw);
  } catch (err) {
    res.status(400).type('text/plain').send(err instanceof UserError ? err.message : describeError(err));
  }
});

// A sticker pack (1.1.1): the fragment for app.js's pack view.
app.get('/stickers/pack', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const pack = await tg.stickerPack(String(req.query.set || ''));
  if (!pack) return res.status(404).end();
  res.set('Cache-Control', 'no-store');
  send(res, packView(pack, await tg.favoriteStickerIds()).__raw);
});

// Add / remove a pack, a favorite, a saved GIF (1.1.1; XHR, 204).
//   /stickers/pack     set=<id>, on=1|0
//   /stickers/favorite file=<file id> (or chat=&msg= for a sticker in a
//                      chat), on=1|0
//   /stickers/gif      file=<file id> (or chat=&msg=), on=1|0
app.post(['/stickers/pack', '/stickers/favorite', '/stickers/gif'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const on = req.body.on === '1';
  try {
    if (/pack$/.test(req.path)) {
      await tg.setPackInstalled(String(req.body.set || ''), on);
    } else if (/favorite$/.test(req.path)) {
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const st = await tg.messageSticker(chatId, msgId);
        file = st ? st.sticker.id : 0;
      }
      await tg.setFavorite(file, on);
    } else {
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const a = await tg.messageAnimation(chatId, msgId);
        file = a ? a.animation.id : 0;
      }
      await tg.setGifSaved(file, on);
    }
  } catch (err) {
    return res.status(400).type('text/plain').send(err instanceof UserError ? err.message : describeError(err));
  }
  res.status(204).end();
});

// A sticker's picture, converted for Safari 6 (media.stickerImage):
// ?m=still|anim, ?s=128|300 (px). Like /file: only this session's files.
app.get('/sticker/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  if (!id || id <= 0) return res.status(404).end();
  const file = await tg.downloadFile(id);
  if (!file) return res.status(404).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const side = req.query.s === '128' ? 128 : 300;
  const mode = req.query.m === 'anim' || req.query.m === 'once' ? req.query.m : 'still';
  const img = await media.stickerImage(req.rgSession.dir, file.remote.unique_id, input, mode, side);
  if (!img) return res.status(415).end();
  const stable = typeof req.query.u === 'string' && req.query.u === file.remote.unique_id;
  res.set('Cache-Control', stable ? 'private, max-age=31536000' : 'no-store');
  res.type(img.type).sendFile(img.path);
});

// Without JavaScript: the picker as a page.
app.get('/chat/:id/stickers', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const tab = stickerTabOf(req.query.tab);
  const search = String(req.query.q || '').trim().slice(0, 64);
  const sets = await tg.stickerSets().catch(function () { return []; });
  let items = [];
  let error = '';
  try {
    if (tab === 'gifs') {
      if (search) {
        const r = await tg.searchGifs(search, '', chat.id);
        items = r.items.map(function (it) { return { resultId: it.resultId, queryId: r.queryId, animation: it.animation }; });
      } else {
        items = (await tg.savedGifs()).map(function (a) { return { animation: a }; });
      }
    } else {
      items = await tg.stickers(tab);
    }
  } catch (err) {
    error = err instanceof UserError ? err.message : describeError(err);
  }
  send(res, stickersPage({
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: chat, sets: sets, tab: tab, items: items,
    search: search, error: error, query: thread ? thread.query : '', replyTo: parseId(String(req.query.reply_to || '')) || 0
  }));
});

app.post('/chat/:id/sticker', async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  const pick = {
    file: parseId(String(req.body.sticker || req.body.gif || '')) || 0,
    gif: !!req.body.gif,
    inline: req.body.inline ? String(req.body.inline) : ''
  };
  try {
    const block = postBlockIn(tg, chat, thread);
    if (block) throw new UserError(block.text);
    if (!pick.file && !pick.inline) throw new UserError(tr('Pick a sticker or GIF.'));
    await tg.sendPicked(chat.id, pick, replyTo, thread);
  } catch (err) {
    const msg = err instanceof UserError ? err.message : describeError(err);
    if (xhr) return res.status(400).type('text/plain').send(msg);
    return send(res, messagePage(res.locals.platform, 'Not sent', msg, '/chat/' + chat.id + '/stickers' + (thread ? '?' + thread.query : ''), 'Back'), 400);
  }
  if (!xhr) return res.redirect(303, chatHref(chat, thread) + '#bottom');
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.body.unread || '')) || 0, thread);
});
