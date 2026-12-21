'use strict';

const fs = require('node:fs');
const path = require('node:path');
const tr = require('../lang').t;
const { messagePage } = require('../views/message');
const { menuPage } = require('../views/menu');
const { settingsPage, profilePage, cropPage } = require('../views/settings');
const sharp = require('sharp');
const { newGroupPage, newChannelPage } = require('../views/create');
const prefs = require('../prefs');
const Busboy = require('busboy');
const { FRIENDLY_ERRORS, PHOTO_UPLOAD_MAX, PROFILE_PHOTO, UPLOAD_KEEP_MS, app, describeError, gate, parseId, readyClient, send } = require('./common');

// ---- New group / New channel ---------------------------------------------------

app.get('/new/group', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts()));
});

app.post('/new/group', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const picked = [].concat(req.body.members || []).map(function (v) { return parseId(String(v)); })
    .filter(function (v) { return v && v > 0; }).slice(0, 200);
  if (!title) {
    return send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts(),
      { error: 'Enter a group name.', picked: picked }), 400);
  }
  let created;
  try {
    created = await tg.createGroup(title, picked);
  } catch (err) {
    return send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts(),
      { error: describeError(err), title: title, picked: picked }), 400);
  }
  if (created.failed) {
    // Some people's privacy settings don't let others add them to groups.
    return send(res, messagePage(res.locals.platform, 'Group created',
      created.failed + (created.failed === 1 ? ' person' : ' people') + ' couldn\'t be added because of their privacy settings. You can send them an invite link instead.',
      '/chat/' + created.chatId + '#bottom', 'Open the group'));
  }
  res.redirect(303, '/chat/' + created.chatId + '#bottom');
});

app.get('/new/channel', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, newChannelPage(res.locals.platform, req.rgSession.csrf));
});

app.post('/new/channel', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const description = String(req.body.description || '').replace(/^\s+|\s+$/g, '').slice(0, 255);
  if (!title) {
    return send(res, newChannelPage(res.locals.platform, req.rgSession.csrf,
      { error: 'Enter a channel name.', description: description }), 400);
  }
  let chatId;
  try {
    chatId = await tg.createChannel(title, description);
  } catch (err) {
    return send(res, newChannelPage(res.locals.platform, req.rgSession.csrf,
      { error: describeError(err), title: title, description: description }), 400);
  }
  res.redirect(303, '/chat/' + chatId + '#bottom');
});

// ---- Settings ----------------------------------------------------------------

app.get('/settings', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, settingsPage(res.locals.platform, req.rgSession.csrf, tg.me(), res.locals.prefs, !!gate));
});

// Turns a preference (dark theme, auto-download photos) on or off.
app.post('/settings/pref', function (req, res) {
  prefs.set(res, String(req.body.name || ''), req.body.on === '1');
  // From the chat list's hold sheet (Hide / Unhide Archived chats): XHR.
  if (req.get('X-Requested-With') === 'XMLHttpRequest') return res.status(204).end();
  res.redirect(303, '/settings');
});

async function renderProfile(req, res, tg, opts, status) {
  opts = Object.assign({ me: tg.me(), photos: await tg.myProfilePhotos() }, opts);
  if (opts.bio === undefined && !opts.values) opts.bio = await tg.myBio();
  send(res, profilePage(res.locals.platform, req.rgSession.csrf, opts), status);
}

app.get('/settings/profile', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const saved = req.query.saved === 'photo' ? 'New photo set. It can take a moment to show everywhere.'
    : req.query.saved ? 'Saved.' : '';
  await renderProfile(req, res, tg, { saved: saved });
});

app.post('/settings/profile', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const clean = function (v, max) { return String(v || '').replace(/^\s+|\s+$/g, '').slice(0, max); };
  const values = {
    first: clean(req.body.first, 64),
    last: clean(req.body.last, 64),
    // A bio can't have line breaks (the box wraps, but Return can add them).
    bio: clean(String(req.body.bio || '').replace(/\s*[\r\n]+\s*/g, ' '), (tg.me() || {}).bioMax || 70),
    username: clean(req.body.username, 32).replace(/^@/, '')
  };
  if (!values.first) return renderProfile(req, res, tg, { values: values, error: 'Enter a first name.' }, 400);
  if (values.username && !/^[A-Za-z][A-Za-z0-9_]{4,31}$/.test(values.username)) {
    return renderProfile(req, res, tg, { values: values, error: FRIENDLY_ERRORS.USERNAME_INVALID }, 400);
  }
  try {
    await tg.saveProfile(values);
  } catch (err) {
    return renderProfile(req, res, tg, { values: values, error: describeError(err) }, 400);
  }
  res.redirect(303, '/settings/profile?saved=1');
});
const CROP_PREVIEW = 900;  // longest side of the preview the crop page shows
const UPLOAD_NAME = /^photo-\d+$/;

// An upload of this session, by its base name (photo-<time>), or null.
function uploadFile(req, base, suffix) {
  if (!UPLOAD_NAME.test(String(base || ''))) return null;
  const f = path.join(req.rgSession.dir, 'uploads', base + suffix);
  return fs.existsSync(f) ? f : null;
}

app.post('/settings/photo', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const dir = path.join(req.rgSession.dir, 'uploads');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  // Old uploads: TDLib is long done with them.
  fs.readdirSync(dir).forEach(function (name) {
    const f = path.join(dir, name);
    try {
      if (Date.now() - fs.statSync(f).mtimeMs > UPLOAD_KEEP_MS) fs.unlinkSync(f);
    } catch (e) { /* gone already */ }
  });

  let csrfOk = false;
  let problem = '';
  let saving = null;
  let target = '';
  const bb = Busboy({ headers: req.headers, limits: { files: 1, fields: 5, fileSize: PHOTO_UPLOAD_MAX } });
  bb.on('field', function (name, value) {
    if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
  });
  bb.on('file', function (name, file, info) {
    const type = info.mimeType;
    if (!csrfOk || name !== 'photo' || !/^image\/(jpeg|png)$/.test(type)) {
      if (csrfOk && info.filename) problem = tr('Choose a JPEG or PNG photo.');
      file.resume();
      return;
    }
    target = path.join(dir, 'photo-' + Date.now() + (type === 'image/png' ? '.png' : '.jpg'));
    const out = fs.createWriteStream(target, { mode: 0o600 });
    file.on('limit', function () { problem = tr('That photo is too big (at most 10 MB).'); });
    saving = new Promise(function (resolve, reject) {
      out.on('finish', resolve);
      out.on('error', reject);
    });
    file.pipe(out);
  });
  bb.on('close', async function () {
    if (!csrfOk) {
      return send(res, messagePage(res.locals.platform, 'Expired form',
        'This form has expired. Go back, reload the page and try again.'), 403);
    }
    if (saving) await saving.catch(function () { problem = problem || tr('The upload failed. Try again.'); });
    if (problem || !saving) {
      if (target) fs.unlink(target, function () {});
      return renderProfile(req, res, tg, { error: problem || tr('Choose a photo first.') }, 400);
    }
    // Next: the crop page. Turn the photo upright (EXIF), and make a
    // smaller preview for the phone to frame on.
    const base = path.basename(target).replace(/\.(jpg|png)$/, '');
    try {
      await sharp(target).rotate().flatten({ background: '#ffffff' }).jpeg({ quality: 92 })
        .toFile(path.join(dir, base + '-upright.jpg'));
      await sharp(path.join(dir, base + '-upright.jpg'))
        .resize(CROP_PREVIEW, CROP_PREVIEW, { fit: 'inside', withoutEnlargement: true })
        .jpeg({ quality: 80 }).toFile(path.join(dir, base + '-preview.jpg'));
    } catch (err) {
      return renderProfile(req, res, tg, { error: 'That file isn\'t a photo Retrogram can read. Try another one.' }, 400);
    } finally {
      fs.unlink(target, function () {});
    }
    res.redirect(303, '/settings/photo/crop?f=' + base);
  });
  bb.on('error', function () {
    if (!res.headersSent) renderProfile(req, res, tg, { error: 'The upload failed. Try again.' }, 400);
  });
  req.pipe(bb);
});

// Crop page: the upright photo's preview under a square frame (iOS 6 style
// "Move and Scale"). public/profile.js lets the user move and zoom it; the
// form sends the square in preview pixels (default: the middle).
app.get('/settings/photo/crop', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const base = String(req.query.f || '');
  const preview = uploadFile(req, base, '-preview.jpg');
  if (!preview) return res.redirect(303, '/settings/profile');
  const meta = await sharp(preview).metadata();
  send(res, cropPage(res.locals.platform, req.rgSession.csrf, base, meta.width, meta.height));
});

app.get('/settings/photo/preview/:name', function (req, res) {
  const preview = uploadFile(req, req.params.name, '-preview.jpg');
  if (!preview) return res.status(404).end();
  res.set('Cache-Control', 'private, max-age=3600');
  res.type('image/jpeg').sendFile(preview);
});

app.post('/settings/photo/crop', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const base = String(req.body.f || '');
  const upright = uploadFile(req, base, '-upright.jpg');
  const preview = uploadFile(req, base, '-preview.jpg');
  if (!upright || !preview) return renderProfile(req, res, tg, { error: 'That photo is gone. Choose it again.' }, 400);
  try {
    const big = await sharp(upright).metadata();
    const small = await sharp(preview).metadata();
    // The square, from preview pixels to the full photo's, kept inside it.
    const k = big.width / small.width;
    const num = function (v) { const n = Number(v); return isFinite(n) ? n : 0; };
    const size = Math.max(1, Math.min(Math.round(num(req.body.size) * k), big.width, big.height));
    const left = Math.max(0, Math.min(Math.round(num(req.body.x) * k), big.width - size));
    const top = Math.max(0, Math.min(Math.round(num(req.body.y) * k), big.height - size));
    const square = path.join(path.dirname(upright), base + '-square.jpg');
    await sharp(upright).extract({ left: left, top: top, width: size, height: size })
      .resize(PROFILE_PHOTO, PROFILE_PHOTO).jpeg({ quality: 90 }).toFile(square);
    await tg.setProfilePhoto(square);
  } catch (err) {
    return renderProfile(req, res, tg, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/settings/profile?saved=photo');
});

// Deletes one of our profile photos (hold a photo in the gallery). XHR: 204.
app.post('/settings/photo/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = String(req.body.id || '');
  if (!/^\d{1,20}$/.test(id)) return res.status(400).end();
  try {
    await tg.deleteProfilePhoto(id);
  } catch (err) {
    return res.status(400).type('text/plain').send(describeError(err));
  }
  res.status(204).end();
});

// The menu as a page, for browsers without JavaScript (with it, the chat
// list's sidebar shows the same).
app.get('/menu', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, menuPage(res.locals.platform, tg.me(), req.rgSession.csrf, !!gate));
});
