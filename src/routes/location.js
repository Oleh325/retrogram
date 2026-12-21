'use strict';

const path = require('node:path');
const tr = require('../lang').t;
const { UserError } = require('../telegram');
const { apiChatAnswer, apiChatFor, app, describeError, media, parseId, postBlockIn, readyClient, replyOf, sendOnce, threadOf } = require('./common');
const { MAP_H, MAP_W, locationOf } = require('../api');

// 1.15.0: a location message's map (Telegram's map thumbnail, with our
// pin), taken from the message itself, never from the link: ll only
// tells whether the link is current (then the phone may keep it).
app.get('/map/:chat/:msg', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(req.params.chat), msgId = parseId(req.params.msg);
  if (!chatId || !msgId || !tg.getChat(chatId)) return res.status(404).end();
  const m = await tg.getMessage(chatId, msgId).catch(function () { return null; });
  const loc = m && locationOf(m.content);
  if (!loc || !isFinite(loc.lat) || !isFinite(loc.lon)) return res.status(404).end();
  const ll = loc.lat.toFixed(5) + ',' + loc.lon.toFixed(5);
  const live = req.query.live === '1';
  const file = await tg.mapFile(loc.lat, loc.lon, 15, MAP_W, MAP_H, 2, chatId);
  if (!file) return res.status(404).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const out = await media.mapPicture(req.rgSession.dir, 'map_' + ll, input, live).catch(function () { return null; });
  if (!out) return res.status(404).end();
  res.set('Cache-Control', req.query.ll === ll ? 'private, max-age=31536000' : 'no-store');
  res.type('image/png').sendFile(out);
});

// 1.15.0: sending a location from the app: lat / lon (degrees), accuracy
// (meters), live = 900 / 3600 / 28800 seconds for a live one (then the
// app moves it: /location/live), reply_to, schedule (not live). Answered
// like /send, with `sent` = [the message's id].
const LIVE_PERIODS = [900, 3600, 28800];
function readPlace(body) {
  const lat = parseFloat(body.lat), lon = parseFloat(body.lon);
  if (!isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
  const accuracy = Math.max(0, Math.min(1500, parseFloat(body.accuracy) || 0));
  return { lat: lat, lon: lon, accuracy: accuracy };
}

app.post('/api/v1/chat/:id/location', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const loc = readPlace(req.body);
  if (!loc) return res.status(400).json({ error: 'place', message: tr('Which place?') });
  const live = parseInt(req.body.live, 10) || 0;
  if (live && LIVE_PERIODS.indexOf(live) === -1) return res.status(400).json({ error: 'live', message: tr('Which place?') });
  const heading = Math.max(0, Math.min(360, parseInt(req.body.heading, 10) || 0));
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  if (sendAt && (live || sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    return res.status(400).json({ error: 'schedule', message: tr('Choose a time at least a minute from now (and within a year).') });
  }
  const thread = await threadOf(req.query, c.tg, c.chat);
  const block = postBlockIn(c.tg, c.chat, thread);
  if (block) return res.status(400).json({ error: 'blocked', message: block.text });
  const replyTo = await replyOf(c.tg, c.chat, req.body);
  let sent;
  try {
    sent = await sendOnce(req, function () { return c.tg.sendLocation(c.chat.id, loc, live, heading, replyTo, thread, sendAt); });
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread, { sent: [sent] });
});

// 1.15.0: our live location moved (msg, lat, lon, accuracy, heading), or
// stopped (stop=1). { ok } / { error, done: true } when it can't be
// moved any more (ended, deleted: the app stops sharing it).
app.post('/api/v1/chat/:id/location/live', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const msgId = parseId(String(req.body.msg || ''));
  if (!msgId) return res.status(400).json({ error: 'msg', message: tr('Which message?') });
  const stop = req.body.stop === '1';
  const loc = stop ? null : readPlace(req.body);
  if (!stop && !loc) return res.status(400).json({ error: 'place', message: tr('Which place?') });
  const heading = Math.max(0, Math.min(360, parseInt(req.body.heading, 10) || 0));
  try {
    await c.tg.moveLiveLocation(c.chat.id, msgId, loc, heading);
    res.json({ ok: true });
  } catch (err) {
    // (Our own limit: tried again later.)
    if (err instanceof UserError) return res.status(429).json({ error: 'rate', message: err.message });
    const msg = String(err && err.message || '');
    // (Ended, gone or not ours: nothing more to move.)
    const done = /not found|can't be edited|MESSAGE_ID_INVALID|not modified|expired/i.test(msg);
    res.status(400).json({ error: 'telegram', done: done || undefined, message: describeError(err) });
  }
});
