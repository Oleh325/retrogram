'use strict';

const tr = require('../lang').t;
const { packCover } = require('../views/stickers');
const { UserError } = require('../telegram');
const { apiChatAnswer, apiChatFor, apiClient, app, chatListOf, describeError, failAction, idList, parseId, postBlockIn, processUploads, receiveUploads, sendOnce, stickerTabOf, threadOf } = require('./common');
const { apiGif, apiSticker, customEmojiUrl } = require('../api');

// ---- app 0.9.8: sending media, reactions, scheduled, info ----

// One photo or video from the app (multipart, _csrf first, like the
// page's upload): { token, kind, status (ready / processing), duration }.
app.post('/api/v1/chat/:id/upload', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const got = await receiveUploads(req, 1);
  if (!got.csrfOk) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
  if (!got.files.length) return res.status(400).json({ error: 'empty', message: tr('Choose a photo or video.') });
  try {
    const meta = (await processUploads(req, got.files))[0];
    res.json({ token: meta.token, kind: meta.kind, status: meta.status || 'ready', duration: meta.duration || 0 });
  } catch (err) {
    res.status(400).json({ error: 'upload', message: err instanceof UserError ? err.message : tr('The upload failed. Try again.') });
  }
});

app.get('/api/v1/stickers/tabs', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  // (1.20.2: ?type=emoji, the custom emoji packs: covers as custom emoji pictures)
  const emoji = req.query.type === 'emoji';
  const sets = await tg.stickerSets(emoji).catch(function () { return []; });
  res.json({ sets: sets.map(function (set) {
    const cid = emoji && set.cover && set.cover.full_type && set.cover.full_type.custom_emoji_id;
    return { id: set.id, title: set.title, count: set.size || 0, cover: cid ? customEmojiUrl(String(cid), false, 64) : packCover(set) };
  }) });
});

// 1.7.0: new orders, dragged in the app. ids: comma-separated, the whole
// list in its new order. { ok }.
app.post('/api/v1/stickers/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = String(req.body.ids || '').split(',').filter(function (s) { return /^-?\d{1,20}$/.test(s); }).slice(0, 500);
  try {
    await tg.setStickerSetOrder(ids, req.query.type === 'emoji');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

app.post('/api/v1/folders/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = String(req.body.ids || '').split(',').map(Number).filter(function (n) { return Number.isInteger(n) && n > 0; }).slice(0, 100);
  try {
    await tg.setFolderOrder(ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// The pins of a list (list=archive / folder=<id>, else All).
app.post('/api/v1/pins/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = idList(req.body.ids);
  try {
    await tg.setPinOrder(chatListOf(req.body, tg).key, ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// ?tab=recent|gifs|search|<set id>, q (search), offset (more GIF results),
// chat (where GIF search runs): { sections: [{ title, edit, items }],
// next, empty (what to say when there's nothing) }.
app.get('/api/v1/stickers/list', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const tab = stickerTabOf(req.query.tab);
  const q = String(req.query.q || '').trim().slice(0, 64);
  const offset = String(req.query.offset || '').slice(0, 64);
  const chatId = parseId(String(req.query.chat || '')) || 0;
  try {
    if (tab === 'gifs') {
      if (q) {
        const r = await tg.searchGifs(q, offset, chatId && tg.getChat(chatId) ? chatId : 0);
        const saved = await tg.savedGifIds();
        return res.json({ sections: [{ title: '', items: r.items.map(function (it) {
          return apiGif(it.animation, r.queryId + ':' + it.resultId, saved.has(it.animation.animation.id));
        }) }], next: r.next, empty: offset ? '' : tr('No GIFs found.') });
      }
      // 30 at a time (the panel asks for more near the end): all at once
      // took long with many saved.
      const gifs = await tg.savedGifs();
      const from = Math.max(0, parseInt(offset, 10) || 0);
      const page = gifs.slice(from, from + 30);
      return res.json({ sections: [{ title: '', items: page.map(function (a) { return apiGif(a, '', true); }) }],
        next: from + 30 < gifs.length ? String(from + 30) : '', empty: from ? '' : tr('No saved GIFs yet. Search for one above.') });
    }
    const favs = await tg.favoriteStickerIds();
    if (tab === 'search') {
      const found = await tg.searchStickers(q);
      return res.json({ sections: [{ title: '', items: found.map(function (st) { return apiSticker(st, favs); }) }], next: '', empty: tr('No stickers found.') });
    }
    if (tab === 'recent') {
      const r = await tg.recentStickers();
      const sections = [];
      if (r.favorites.length) sections.push({ title: tr('Favorites'), edit: true, items: r.favorites.map(function (st) { return apiSticker(st, favs); }) });
      if (r.recent.length) sections.push({ title: tr('Recently used'), items: r.recent.map(function (st) { return apiSticker(st, favs); }) });
      return res.json({ sections: sections, next: '', empty: tr('No recent stickers yet. Pick a set above, or search.') });
    }
    const list = await tg.stickers(tab);
    res.json({ sections: [{ title: '', items: list.map(function (st) { return apiSticker(st, favs); }) }], next: '', empty: tr('This set is empty.') });
  } catch (err) {
    res.status(400).json({ error: 'stickers', message: err instanceof UserError ? err.message : describeError(err) });
  }
});

// A pack (a tap on a sticker in a chat): { id, title, installed, items }.
app.get('/api/v1/stickers/pack', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const pack = await tg.stickerPack(String(req.query.set || ''));
  if (!pack) return res.status(404).json({ error: 'missing', message: tr('This sticker pack isn\'t available.') });
  const favs = await tg.favoriteStickerIds();
  // (1.20.0: emoji = a custom emoji pack: added and removed, not sent)
  res.json({ id: pack.id, title: pack.title, installed: pack.installed, emoji: pack.emoji, items: pack.stickers.map(function (st) { return apiSticker(st, favs); }) });
});

// Add / remove a pack, a favorite, a saved GIF: as the website's (file,
// or chat + msg for one in a chat; set; on=1|0), answering { ok }.
app.post(['/api/v1/stickers/pack', '/api/v1/stickers/favorite', '/api/v1/stickers/gif'], async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const on = req.body.on === '1';
  try {
    if (/pack$/.test(req.path)) {
      await tg.setPackInstalled(String(req.body.set || ''), on);
    } else {
      const fav = /favorite$/.test(req.path);
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const it = fav ? await tg.messageSticker(chatId, msgId) : await tg.messageAnimation(chatId, msgId);
        file = it ? (fav ? it.sticker.id : it.animation.id) : 0;
      }
      if (fav) await tg.setFavorite(file, on);
      else await tg.setGifSaved(file, on);
    }
  } catch (err) {
    return res.status(400).json({ error: 'stickers', message: err instanceof UserError ? err.message : describeError(err) });
  }
  res.json({ ok: true });
});

// Sends a sticker or GIF the picker offered (sticker | gif = file id,
// inline = "<query>:<result>", reply_to, since; ?topic= / ?thread=),
// answering like /send.
app.post('/api/v1/chat/:id/sticker', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const thread = await threadOf(req.query, c.tg, c.chat);
  const pick = {
    file: parseId(String(req.body.sticker || req.body.gif || '')) || 0,
    gif: !!req.body.gif,
    inline: req.body.inline ? String(req.body.inline) : ''
  };
  try {
    const block = postBlockIn(c.tg, c.chat, thread);
    if (block) throw new UserError(block.text);
    if (!pick.file && !pick.inline) throw new UserError(tr('Pick a sticker or GIF.'));
    await sendOnce(req, function () { return c.tg.sendPicked(c.chat.id, pick, parseId(String(req.body.reply_to || '')) || 0, thread); });
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread);
});
