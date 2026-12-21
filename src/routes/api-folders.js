'use strict';

const tr = require('../lang').t;
const apiFileUrl = require('../views/avatar').fileUrl;
const { CHATS_MAX, app, describeError, parseId, readyClient } = require('./common');

// A folder to edit (id, or 'new'): its name, chosen chats, and every chat
// to choose from (?chat= starts a new one with that chat).
app.get('/api/v1/folders/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const id = req.params.id === 'new' ? 0 : parseInt(req.params.id, 10) || 0;
  const preset = parseId(String(req.query.chat || ''));
  let folder = { name: '', chatIds: preset !== null && !id ? [preset] : [] };
  if (id) {
    folder = await tg.getFolder(id);
    if (!folder) return res.status(404).json({ error: 'folder', message: tr('This folder is gone.') });
  }
  await tg.ensureChats(CHATS_MAX);
  res.json({
    id: id,
    name: folder.name,
    chatIds: folder.chatIds,
    chats: tg.getChats(CHATS_MAX).map(function (chat) {
      const saved = tg.isSavedMessages(chat);
      return {
        id: chat.id,
        title: saved ? tr('Saved Messages') : (chat.title || tr('Deleted account')),
        saved: saved,
        color: chat.accent_color_id,
        photo: saved ? '' : apiFileUrl(chat.photo ? chat.photo.small : null)
      };
    })
  });
});

// Saves a folder (id 0: a new one; chats: comma-separated ids). { id }
app.post('/api/v1/folders/save', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseInt(req.body.id, 10) || 0;
  const name = String(req.body.name || '').replace(/^\s+|\s+$/g, '').slice(0, 12);
  const chatIds = String(req.body.chats || '').split(',').map(function (v) { return parseId(v.trim()); })
    .filter(function (v) { return v !== null; }).slice(0, 200);
  if (!name) return res.status(400).json({ error: 'name', message: tr('Enter a folder name.') });
  if (!chatIds.length) return res.status(400).json({ error: 'chats', message: tr('Choose at least one chat.') });
  try {
    res.json({ id: await tg.saveFolder(id, name, chatIds) });
  } catch (err) {
    res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
});

app.post('/api/v1/folders/:id/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseInt(req.params.id, 10);
  if (id > 0) {
    try {
      await tg.deleteFolder(id);
    } catch (err) { /* already gone */ }
  }
  res.json({ ok: true });
});
