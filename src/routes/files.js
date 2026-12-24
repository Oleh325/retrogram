'use strict';

const path = require('node:path');
const tr = require('../lang').t;
const { messagePage } = require('../views/message');
const { mediaFile, fileSize, isImageFile } = require('../views/media');
const { app, cfg, media, parseId, readyClient, send } = require('./common');

// A file of the visitor's own session, downloaded through TDLib if needed.
// Links look like /file/<file id>?u=<Telegram's unique file id>. File ids only
// mean something inside one TDLib client, so other sessions' files can't be
// reached; the path is checked to be inside the session's folder as well.
// The unique id doesn't change for the same file, so a matching link may be
// cached by the phone for a year.
// ---- Media: videos, GIFs, voice messages, music, files (0.8.0) ----------
// /media/<chat>/<message>: the message's file, downloaded by the session's
// TDLib client in the background and converted for iOS 6 where needed
// (src/media.js). The kind and the file come from the message itself.
//   /state   JSON { state: downloading (progress 0-1) | converting | ready
//            | error (error: text) }: app.js asks until it's ready
//   (none)   the file, with Range support (Safari needs it for video and
//            audio); ?wait=1 waits up to MEDIA_WAIT_MS for it first (a tap
//            on play has to start playing right away on iOS); ?page=1 (no
//            JavaScript) shows "Preparing..." until it's ready
const MEDIA_WAIT_MS = 60000;

async function mediaState(req, tg) {
  const chatId = parseId(req.params.chat);
  const msgId = parseId(req.params.msg);
  if (chatId === null || !msgId || !tg.getChat(chatId)) return { status: 404 };
  const m = await tg.getMessage(chatId, msgId);
  return mediaStateOf(req, tg, m ? mediaFile(m.content) : null);
}

// The same for a GIF in the app's picker (1.1.17): /api/v1/gif/<file id>/
// <unique id>, only one the picker offered this session.
async function gifState(req, tg) {
  const a = tg.offeredGif(parseId(req.params.file));
  if (!a || a.animation.remote.unique_id !== req.params.uid) return { status: 404 };
  return mediaStateOf(req, tg, mediaFile({ _: 'messageAnimation', animation: a }));
}

async function mediaStateOf(req, tg, info) {
  if (!info) return { status: 404 };
  let file = await tg.getFile(info.file.id);
  if (!file) return { status: 404 };
  const size = file.size || file.expected_size || 0;
  if (size > cfg.mediaMaxMb * 1024 * 1024) {
    return { state: 'error', error: tr('This file is too big to open here (%@; the limit is %ld MB).', fileSize(size), cfg.mediaMaxMb) };
  }
  if (!file.local.is_downloading_completed) {
    if (!file.local.is_downloading_active) file = (await tg.startDownload(file.id)) || file;
    if (!file.local.is_downloading_completed) {
      return { state: 'downloading', progress: size ? Math.min(1, file.local.downloaded_size / size) : 0 };
    }
  }
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return { status: 404 };
  // ?as=video (app 0.8.1): a GIF as a silent MP4 the app loops, not the
  // website's real GIF (every frame of which iOS keeps in memory).
  if (info.kind === 'gif' && req.query.as === 'video') info = Object.assign({}, info, { kind: 'video' });
  const prepared = await media.prepare(req.rgSession.dir, file.remote.unique_id, info.kind, input, info.mime, info.duration);
  if (prepared.error) return { state: 'error', error: prepared.error };
  if (prepared.converting) return { state: 'converting', file: file, info: info };
  return { state: 'ready', path: prepared.path, file: file, info: info };
}

// 1.21.1: a picture sent as a file (isImageFile), for the photo viewers:
// downloaded through TDLib like /file, then served as a picture
// (media.imagePicture; ?full=1, 1.21.2: at full size, for saving). Kept
// a year only when ?u= is the file's.
app.get('/media/:chat/:msg/image', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(req.params.chat);
  const msgId = parseId(req.params.msg);
  if (chatId === null || !msgId || !tg.getChat(chatId)) return res.status(404).end();
  const m = await tg.getMessage(chatId, msgId);
  const info = m ? mediaFile(m.content) : null;
  if (!isImageFile(info)) return res.status(404).end();
  const file = await tg.downloadFile(info.file.id);
  if (!file || !file.local || !file.local.is_downloading_completed) return res.status(503).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const pic = await media.imagePicture(req.rgSession.dir, file.remote.unique_id, input, req.query.full === '1');
  if (!pic) return res.status(415).end();
  res.set('Cache-Control', req.query.u && req.query.u === file.remote.unique_id ? 'private, max-age=31536000' : 'no-store');
  res.set('X-Content-Type-Options', 'nosniff');
  res.type(pic.type).sendFile(pic.path);
});

// 1.21.2: a song for saving on the phone: with its cover (Telegram keeps
// it apart, as the song's thumbnail), title and artist inside
// (media.songWithCover), else the file as it is. The song must be on the
// server already (the app downloads it through /media first).
app.get('/media/:chat/:msg/song', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(req.params.chat);
  const msgId = parseId(req.params.msg);
  if (chatId === null || !msgId || !tg.getChat(chatId)) return res.status(404).end();
  const m = await tg.getMessage(chatId, msgId);
  const info = m ? mediaFile(m.content) : null;
  if (!info || info.kind !== 'audio') return res.status(404).end();
  const file = await tg.getFile(info.file.id);
  if (!file || !file.local || !file.local.is_downloading_completed) return res.status(503).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  let cover = info.cover ? await tg.downloadFile(info.cover.id) : null;
  cover = cover && cover.local && cover.local.is_downloading_completed ? path.resolve(cover.local.path) : null;
  if (cover && !cover.startsWith(req.rgSession.dir + path.sep)) cover = null;
  const song = await media.songWithCover(req.rgSession.dir, file.remote.unique_id, input, cover, { title: info.song, artist: info.artist });
  const h = song ? { type: song.type } : media.headersFor('audio', input, info.mime, info.name);
  res.set('Cache-Control', 'no-store');
  res.set('X-Content-Type-Options', 'nosniff');
  res.type(h.type).sendFile(song ? song.path : input);
});

app.get(['/media/:chat/:msg/state', '/api/v1/gif/:file/:uid/state'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const st = req.params.uid ? await gifState(req, tg) : await mediaState(req, tg);
  if (st.status) return res.status(st.status).end();
  res.set('Cache-Control', 'no-store');
  res.json({ state: st.state, progress: st.progress, error: st.error });
});

app.get(['/media/:chat/:msg', '/api/v1/gif/:file/:uid'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return req.query.page ? res.redirect(303, '/tg') : res.status(409).end();
  const stateOf = function () { return req.params.uid ? gifState(req, tg) : mediaState(req, tg); };
  let st = await stateOf();
  if (req.query.wait) {
    const until = Date.now() + MEDIA_WAIT_MS;
    while ((st.state === 'downloading' || st.state === 'converting') && Date.now() < until) {
      if (st.state === 'converting') await media.waitFor(req.rgSession.dir, st.file.remote.unique_id, st.info.kind, 2000);
      else await new Promise(function (r) { setTimeout(r, 700); });
      st = await stateOf();
    }
  }
  if (st.status) return res.status(st.status).end();
  if (st.state !== 'ready') {
    if (!req.query.page) return res.status(st.state === 'error' ? 415 : 503).type('text/plain').send(st.error || 'Not ready yet.');
    // Without JavaScript: a page that reloads itself until the file is ready.
    const back = '/chat/' + req.params.chat + '?at=' + req.params.msg;
    if (st.state === 'error') return send(res, messagePage(res.locals.platform, 'Can\'t open', st.error, back, 'Back'), 415);
    res.set('Refresh', '3');
    return send(res, messagePage(res.locals.platform, 'Preparing',
      st.state === 'downloading' ? 'Downloading... ' + Math.round(st.progress * 100) + '%. This page reloads by itself.' : 'Converting for this phone... This page reloads by itself.',
      back, 'Back'));
  }
  const h = media.headersFor(st.info.kind, st.path, st.info.mime, st.info.name);
  res.set('Cache-Control', 'private, max-age=86400');
  res.set('X-Content-Type-Options', 'nosniff');
  if (h.disposition) res.set('Content-Disposition', h.disposition);
  res.type(h.type).sendFile(st.path, { acceptRanges: true });
});

// ---- Files (photos, avatars) -----------------------------------------------

const IMAGE_TYPES = { '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif' };

app.get('/file/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  if (!id || id <= 0) return res.status(404).end();
  const file = await tg.downloadFile(id);
  if (!file) return res.status(404).end();
  const filePath = path.resolve(file.local.path);
  if (!filePath.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const type = IMAGE_TYPES[path.extname(filePath).toLowerCase()];
  if (!type) return res.status(415).end();
  const stable = typeof req.query.u === 'string' && req.query.u === file.remote.unique_id;
  // A link naming another file (a stale id: ids belong to one TDLib
  // client) gets nothing, rather than another picture the app would keep
  // under that name (1.1.13: other people's photos on a bot's messages).
  if (typeof req.query.u === 'string' && req.query.u && !stable) return res.status(404).end();
  res.set('Cache-Control', stable ? 'private, max-age=31536000' : 'no-store');
  res.type(type).sendFile(filePath);
});
