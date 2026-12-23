'use strict';

const fs = require('node:fs');
const path = require('node:path');
const tr = require('../lang').t;
const { app, cfg, media, readyClient } = require('./common');
const { customEmojiUrl } = require('../api');
const { pickerGroups, searchEmojiNames } = require('../emoji');
const lang = require('../lang');

// 1.20.0: Telegram's custom emoji as pictures, by the emoji's id: a PNG
// (?s=64|128|300) or a looping GIF (&m=anim; a still emoji stays a PNG).
// Custom emoji are public and never change, so each is made once for
// everyone (data/custom-emoji/), and the phone keeps it for good.
const DIR = path.join(cfg.dataDir, 'custom-emoji');
const making = new Map();   // file base -> promise of the file

function sideOf(s) {
  const n = Number(s) || 64;
  return n <= 64 ? 64 : n <= 128 ? 128 : 300;
}

function kept(base) {
  for (const ext of ['.png', '.gif']) {
    if (fs.existsSync(base + ext)) return base + ext;
  }
  return null;
}

async function make(tg, sessionDir, id, mode, side, base) {
  await tg.loadCustomEmoji([id]);
  const st = tg.customEmojiSticker(id);
  if (!st || !st.sticker) return null;
  const file = await tg.downloadFile(st.sticker.id);
  if (!file || !file.local || !file.local.path) return null;
  const input = path.resolve(file.local.path);
  if (!input.startsWith(sessionDir + path.sep)) return null;
  const img = await media.stickerImage(sessionDir, file.remote.unique_id, input, mode, side);
  if (!img) return null;
  const out = base + (img.type === 'image/gif' ? '.gif' : '.png');
  if (img.type !== 'image/gif' && img.type !== 'image/png') return img.path;   // (a JPEG thumbnail: served as it is)
  fs.mkdirSync(DIR, { recursive: true });
  const tmp = out + '.' + process.pid + '.tmp';
  fs.copyFileSync(img.path, tmp);
  fs.renameSync(tmp, out);
  return out;
}

app.get('/api/v1/custom-emoji/:id', async function (req, res) {
  const id = String(req.params.id);
  if (!/^\d{1,20}$/.test(id) || id === '0') return res.status(404).end();
  const mode = req.query.m === 'anim' ? 'anim' : 'still';
  const side = sideOf(req.query.s);
  const base = path.join(DIR, id + '-' + mode + '-' + side);
  let file = kept(base);
  if (!file) {
    const tg = await readyClient(req);
    if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
    if (!making.has(base)) {
      making.set(base, make(tg, req.rgSession.dir, id, mode, side, base).catch(function (err) {
        console.log('[custom-emoji] not made: ' + (err && err.message ? err.message.slice(0, 120) : 'error'));
        return null;
      }).finally(function () { making.delete(base); }));
    }
    file = await making.get(base);
    if (!file) return res.status(404).end();
  }
  res.set('Cache-Control', 'public, max-age=31536000, immutable');
  res.type(/\.gif$/.test(file) ? 'image/gif' : /\.png$/.test(file) ? 'image/png' : 'image/jpeg');
  res.sendFile(file);
});

// The pack a custom emoji is from (a tap on one): { set } ('' = none).
app.get('/api/v1/custom-emoji/:id/set', async function (req, res) {
  const id = String(req.params.id);
  if (!/^\d{1,20}$/.test(id) || id === '0') return res.status(404).json({ error: 'missing', message: tr('This sticker pack isn\'t available.') });
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  await tg.loadCustomEmoji([id]);
  const st = tg.customEmojiSticker(id);
  const set = st && st.set_id && String(st.set_id) !== '0' ? String(st.set_id) : '';
  if (!set) return res.status(404).json({ error: 'missing', message: tr('This sticker pack isn\'t available.') });
  res.json({ set: set });
});

// 1.20.1: the emoji picker (the sticker panel's Emoji tab): the regular
// emoji by group, and with Telegram Premium the account's custom emoji
// packs ({ id, pic, emoji, repaint } items: put in the box as pictures,
// sent as custom emoji).
const GROUP_TITLES = {
  people: 'Smileys & People', nature: 'Animals & Nature', food: 'Food & Drink', activity: 'Activity',
  travel: 'Travel & Places', objects: 'Objects', symbols: 'Symbols', flags: 'Flags'
};
app.get('/api/v1/emoji/picker', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const me = tg.me();
  const premium = !!(me && me.premium);
  let packs = [];
  if (premium) {
    packs = (await tg.customEmojiPacks().catch(function () { return []; })).map(function (p) {
      return {
        id: p.id, title: p.title,
        items: p.stickers.filter(function (st) { return st.full_type && st.full_type.custom_emoji_id; }).map(function (st) {
          const cid = String(st.full_type.custom_emoji_id);
          return { id: cid, pic: customEmojiUrl(cid, false, 64), emoji: st.emoji || '', repaint: !!st.full_type.needs_repainting };
        })
      };
    });
  }
  res.json({
    categories: pickerGroups().map(function (g) { return { key: g.key, title: tr(GROUP_TITLES[g.key]), emoji: g.emoji }; }),
    premium: premium,
    packs: packs
  });
});

// 1.20.1: the Emoji part's search: regular emoji by Telegram's keywords
// (the app's language and English) and their English names, and with
// Premium the custom emoji of the account's packs standing for them.
// { emoji: [...], custom: [{ id, pic, emoji, repaint }] }
app.get('/api/v1/emoji/search', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const q = String(req.query.q || '').trim().slice(0, 64);
  if (!q) return res.json({ emoji: [], custom: [] });
  const langs = [lang.current(), 'en'].filter(function (l, i, all) { return l && all.indexOf(l) === i; });
  const keyed = await tg.searchEmojis(q, langs).catch(function () { return []; });
  const known = new Set();
  pickerGroups().forEach(function (g) { g.emoji.forEach(function (e) { known.add(e); }); });
  const plain = function (e) { return e.replace(/\uFE0F/g, ''); };
  const byPlain = new Map();
  known.forEach(function (e) { byPlain.set(plain(e), e); });
  const found = [];
  const seen = new Set();
  const add = function (e) {
    const k = byPlain.get(plain(e));
    if (!k || seen.has(k)) return;
    seen.add(k);
    found.push(k);
  };
  searchEmojiNames(q).forEach(add);
  keyed.forEach(add);
  const custom = [];
  const me = tg.me();
  if (me && me.premium && found.length) {
    const wanted = new Set(found.map(plain));
    const packs = await tg.customEmojiPacks().catch(function () { return []; });
    packs.forEach(function (p) {
      p.stickers.forEach(function (st) {
        const cid = st.full_type && st.full_type.custom_emoji_id ? String(st.full_type.custom_emoji_id) : '';
        if (!cid || custom.length >= 120 || !wanted.has(plain(st.emoji || ''))) return;
        custom.push({ id: cid, pic: customEmojiUrl(cid, false, 64), emoji: st.emoji || '', repaint: !!st.full_type.needs_repainting });
      });
    });
  }
  res.json({ emoji: found.slice(0, 240), custom: custom });
});
