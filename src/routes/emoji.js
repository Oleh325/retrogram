'use strict';

const fs = require('node:fs');
const crypto = require('node:crypto');
const path = require('node:path');
const tr = require('../lang').t;
const { emojiPng, twemojiPng, allEmojiNames, prepareApple, appleSource, isNewEmoji } = require('../emoji');
const sharp = require('sharp');
const { app, cfg, currentClient, readyClient } = require('./common');

// Pictures for emoji iOS 6 can't show, and for reactions (emoji.js):
// /emoji/<codepoints>.png, the same for everyone, so the phone may keep
// them. Telegram's pictures are fetched through this visitor's session.
// For the app's emoji pack (1.4.4): Telegram's picture of every emoji,
// made once through the visitor's session (one at a time, a pause
// between), into data/emoji/ like the ones made when an emoji first
// shows. Open it once while logged in; reload to see how far it got.
let emojiJob = null;
app.get('/emoji/prepare', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).type('text/plain').send('Log in first.');
  res.set('Cache-Control', 'no-store');
  if (!emojiJob) {
    const names = allEmojiNames();
    const dir = path.join(cfg.dataDir, 'emoji');
    emojiJob = { total: names.length, done: 0, telegram: 0, none: 0, finished: false };
    (async function () {
      for (const name of names) {
        if (!tg.isReady()) break;
        const had = fs.existsSync(path.join(dir, 'tg2-' + name + '.png')) || fs.existsSync(path.join(dir, 'tg2-' + name + '.none'));
        if (!had) {
          await emojiPng(cfg.dataDir, name, function (e) { return tg.emojiPicture(e); }).catch(function () { return null; });
          await new Promise(function (resolve) { setTimeout(resolve, 150); });
        }
        if (fs.existsSync(path.join(dir, 'tg2-' + name + '.png'))) emojiJob.telegram++; else emojiJob.none++;
        emojiJob.done++;
        if (emojiJob.done % 200 === 0) console.log('[emoji] ' + emojiJob.done + ' of ' + emojiJob.total + ' (Telegram had ' + emojiJob.telegram + ')');
      }
      emojiJob.finished = emojiJob.done === emojiJob.total;
      console.log('[emoji] ' + (emojiJob.finished ? 'done' : 'stopped') + ': ' + emojiJob.telegram + ' from Telegram, ' + emojiJob.none + ' Twemoji');
      if (!emojiJob.finished) emojiJob = null;   // (asked again: goes on where it stopped)
    })();
  }
  const j = emojiJob;
  res.type('text/plain').send(j.finished
    ? 'Done: ' + j.telegram + ' of ' + j.total + ' emoji from Telegram (the rest stay Twemoji). The app picks them up by itself.'
    : 'Making emoji pictures: ' + j.done + ' of ' + j.total + ' (Telegram had ' + j.telegram + '). Reload to see how far it got.');
});

// The app's emoji pack (1.4.4): a picture of every emoji iOS 6 lacks
// (`isNewEmoji`; the app draws the others with its own font): Apple's
// with EMOJI_SET=apple, else Telegram's this server made
// (data/emoji/tg2-*.png), each compressed to a 256-color palette once
// (app-* / tgp-*), in one file the app downloads once per version and
// keeps. Built when the server starts, no session needed. Never in the
// app's published build: the pictures are Apple's / Telegram's.
// Format: "RGEP1\n", then per picture a 1-byte name length, the name
// (codepoints, e.g. 1f970), a 4-byte big-endian length and the PNG.
let emojiPack = null;   // { version, file, count, bytes }
let packing = null;
const PALETTE = { palette: true, quality: 90, effort: 10, compressionLevel: 9 };
function packVersion() {
  const dir = path.join(cfg.dataDir, 'emoji');
  let n = 0, newest = 0;
  for (const f of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
    if (!/^tg2-[0-9a-f-]+\.png$/.test(f)) continue;
    n++;
    newest = Math.max(newest, Math.floor(fs.statSync(path.join(dir, f)).mtimeMs / 1000));
  }
  return { version: (appleSource('1f970') ? 'a16.' : '') + n + '-' + newest };
}
// A palette copy of `src` at `small`, made when missing or older.
async function paletteCopy(src, small, resize) {
  if (fs.existsSync(small) && fs.statSync(small).mtimeMs >= fs.statSync(src).mtimeMs) return fs.readFileSync(small);
  let img = sharp(src);
  if (resize) img = img.resize(resize, resize, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } });
  const png = await img.png(PALETTE).toBuffer();
  fs.writeFileSync(small, png);
  return png;
}
async function currentPack() {
  const want = packVersion();
  if (emojiPack && emojiPack.from === want.version) return emojiPack;
  if (packing) return packing;
  packing = (async function () {
    const dir = path.join(cfg.dataDir, 'emoji');
    fs.mkdirSync(dir, { recursive: true });
    const parts = [Buffer.from('RGEP1\n')];
    let count = 0, apple = 0;
    for (const name of allEmojiNames()) {
      // (1.6.1: with Apple's, every emoji: iOS 6's own look older, e.g.
      // its 🔥; Telegram's only for those iOS 6 lacks.)
      const ap = appleSource(name);
      if (!ap && !isNewEmoji(name)) continue;
      const tg = path.join(dir, 'tg2-' + name + '.png');
      let data = null;
      if (ap) { data = await paletteCopy(ap, path.join(dir, 'app-' + name + '.png'), 44); apple++; }
      else if (fs.existsSync(tg)) data = await paletteCopy(tg, path.join(dir, 'tgp-' + name + '.png'));
      if (!data) continue;
      const head = Buffer.alloc(1 + name.length + 4);
      head.writeUInt8(name.length, 0);
      head.write(name, 1, 'ascii');
      head.writeUInt32BE(data.length, 1 + name.length);
      parts.push(head, data);
      count++;
    }
    const file = path.join(dir, 'pack.bin');
    const all = Buffer.concat(parts);
    fs.writeFileSync(file + '.tmp', all);
    fs.renameSync(file + '.tmp', file);
    // (The version phones see is the contents' fingerprint: a new Telegram
    // picture that doesn't end up in the pack changes nothing for them.)
    const version = crypto.createHash('sha1').update(all).digest('hex').slice(0, 16);
    emojiPack = { version: version, from: want.version, file: file, count: count, bytes: all.length };
    console.log('[emoji] pack ready: ' + count + ' pictures (' + apple + ' Apple), ' + Math.round(emojiPack.bytes / 1024) + ' KB');
    return emojiPack;
  })().finally(function () { packing = null; });
  return packing;
}
// At start: Apple's pictures (EMOJI_SET=apple), then the pack. Until
// Apple's are there the pack answers 503 (the app asks again), so phones
// don't download a pack about to be replaced.
let packStarting = cfg.emojiSet === 'apple';
(async function () {
  if (cfg.emojiSet === 'apple') {
    await prepareApple(cfg.dataDir).catch(function (err) {
      console.error('[emoji] Apple\'s emoji failed (using Telegram\'s / Twemoji):', err.message || err);
    });
  }
  packStarting = false;
  await currentPack();
})().catch(function (err) { packStarting = false; console.error('[emoji] pack failed:', err.message || err); });

// (No login needed: the app gets it on its first launch, before login.)
app.get('/api/v1/emoji/pack', async function (req, res) {
  res.set('Cache-Control', 'no-store');
  const making = { error: 'making', message: tr('The server is making the emoji pack.') };
  if (packStarting) return res.status(503).json(making);
  // (Building takes a minute or more: answered at once, the app asks
  // again; a pack made before is served meanwhile.)
  const job = currentPack().catch(function (err) {
    console.error('[emoji] pack failed:', err.message || err);
    return null;
  });
  const pack = packing ? emojiPack : await job;
  if (!pack) return res.status(503).json(packing ? making : { error: 'pack', message: tr('No emoji pack yet.') });
  // ?info=1: just which version there is (the app asks on launch).
  if (req.query.info) return res.json({ version: pack.version, count: pack.count, bytes: pack.bytes });
  res.set('X-Pack-Version', pack.version);
  res.type('application/octet-stream').sendFile(pack.file);
});

app.get('/emoji/:file', async function (req, res) {
  const m = /^([0-9a-f-]+)\.png$/.exec(String(req.params.file));
  const tg = await currentClient(req).catch(function () { return null; });
  const fetchTelegram = tg && tg.isReady() ? function (e) { return tg.emojiPicture(e); } : null;
  // Telegram's picture can take long the first time (a download per
  // emoji): after 5 s Twemoji's stands in, not to be kept (no-store), and
  // Telegram's is made meanwhile for the next time. (1.4.2: a topic full of
  // new emoji held the app's picture downloads for a minute.)
  const job = m ? emojiPng(cfg.dataDir, m[1], fetchTelegram).catch(function () { return null; }) : null;
  let timer = null;
  const slow = new Promise(function (resolve) { timer = setTimeout(function () { resolve('slow'); }, 5000); });
  let png = job ? await Promise.race([job, slow]) : null;
  clearTimeout(timer);
  let temporary = false;
  if (png === 'slow') {
    png = await twemojiPng(cfg.dataDir, m[1]).catch(function () { return null; });
    temporary = true;
  }
  if (!png) return res.status(404).end();
  res.set('Cache-Control', temporary ? 'no-store' : 'public, max-age=31536000, immutable');
  res.type('image/png').sendFile(png);
});
