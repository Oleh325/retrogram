'use strict';

const fs = require('node:fs');
const path = require('node:path');
const tr = require('../lang').t;
const { app, cfg, media, readyClient } = require('./common');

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
