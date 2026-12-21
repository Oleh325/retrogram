'use strict';

const fs = require('node:fs');
const path = require('node:path');
const tr = require('../lang').t;
const { app, cfg, readyClient } = require('./common');

// 1.19.0: Telegram's chat backgrounds for the app's Appearance page:
// { items: [{ key, kind, colors, dark }] } for the light or dark theme.
app.get('/api/v1/backgrounds', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  try {
    res.json({ items: await tg.installedBackgrounds(req.query.dark === '1') });
  } catch (err) {
    res.status(502).json({ error: 'telegram', message: tr('Telegram didn\u2019t send its backgrounds. Try again later.') });
  }
});

// A background's picture (a key from /backgrounds or a chat's `look`):
// a JPEG made once for everyone (backgrounds.js); ?thumb=1 the small one.
// The key names what's drawn, so the phone may keep it for good.
app.get('/api/v1/background/:key', async function (req, res) {
  const key = String(req.params.key);
  if (!/^[0-9a-f]{16}$/.test(key)) return res.status(404).end();
  const thumb = req.query.thumb === '1';
  let file = path.join(cfg.dataDir, 'backgrounds', key + (thumb ? '-t' : '') + '.jpg');
  if (!fs.existsSync(file)) {
    const tg = await readyClient(req);
    if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
    file = await tg.backgroundPicture(cfg.dataDir, key, thumb).catch(function (err) {
      console.log('[background] not made: ' + (err && err.message ? err.message.slice(0, 120) : 'error'));
      return null;
    });
    if (!file) return res.status(404).end();
  }
  res.set('Cache-Control', 'public, max-age=31536000, immutable');
  res.type('image/jpeg');
  res.sendFile(file);
});
