'use strict';

// One TDLib client for one visitor's session. src/sessions.js creates and
// closes these; routes never create them directly.
//
// Login: instead of tdl's client.login() (built for terminal prompts), we
// follow updateAuthorizationState ourselves and let the web forms send the
// phone, code and password.
//
// Chats: an in-memory cache kept up to date by TDLib updates. `version` goes
// up on every change, so the poller can get a 204 when nothing changed.

const os = require('node:os');
const path = require('node:path');
const EventEmitter = require('node:events');
const tdl = require('tdl');
const { getTdjson } = require('prebuilt-tdlib');
const { VERSION } = require('./version');

const AUTH_WAIT_MS = 10000;
const INIT_STATE = 'authorizationStateWaitTdlibParameters';

let configured = false;

function configure() {
  if (configured) return;
  tdl.configure({ tdjson: getTdjson(), verbosityLevel: 0 });
  configured = true;
}

// Emits:
//   'auth'   (state)        every authorization state change
//   'closed' ({ loggedOut }) the client is gone; loggedOut = the Telegram
//                            session ended (our logOut or terminated remotely)
function create(cfg, dir) {
  configure();

  const events = new EventEmitter();
  let authState = { _: INIT_STATE };
  let sawLoggingOut = false;
  let closed = false;
  const chats = new Map(); // id -> chat object (as TDLib sends it, patched by updates)
  let version = 1;
  let chatsLoaded = false;

  const client = tdl.createClient({
    apiId: cfg.apiId,
    apiHash: cfg.apiHash,
    databaseDirectory: path.join(dir, 'db'),
    filesDirectory: path.join(dir, 'files'),
    tdlibParameters: {
      use_message_database: true,
      use_secret_chats: false,
      system_language_code: 'en',
      application_version: VERSION,
      device_model: 'Retrogram',
      system_version: os.type()
    }
  });

  client.on('error', function (err) {
    console.error('[tdl] error:', err && err.message ? err.message : err);
  });

  client.on('update', onUpdate);

  client.on('close', function () {
    closed = true;
    events.emit('closed', { loggedOut: sawLoggingOut });
  });

  function bump() {
    version++;
  }

  function onUpdate(u) {
    switch (u._) {
      case 'updateAuthorizationState':
        authState = u.authorization_state;
        if (authState._ === 'authorizationStateLoggingOut') sawLoggingOut = true;
        events.emit('auth', authState);
        if (authState._ === 'authorizationStateReady') loadChats();
        break;

      case 'updateNewChat':
        chats.set(u.chat.id, u.chat);
        bump();
        break;

      case 'updateChatTitle':
        patch(u.chat_id, function (c) { c.title = u.title; });
        break;

      case 'updateChatLastMessage':
        patch(u.chat_id, function (c) {
          c.last_message = u.last_message;
          u.positions.forEach(function (p) { setPosition(c, p); });
        });
        break;

      case 'updateChatPosition':
        patch(u.chat_id, function (c) { setPosition(c, u.position); });
        break;

      case 'updateChatDraftMessage':
        patch(u.chat_id, function (c) {
          u.positions.forEach(function (p) { setPosition(c, p); });
        });
        break;

      case 'updateChatReadInbox':
        patch(u.chat_id, function (c) { c.unread_count = u.unread_count; });
        break;

      default:
        break;
    }
  }

  function patch(chatId, fn) {
    const c = chats.get(chatId);
    if (!c) return;
    fn(c);
    bump();
  }

  // A position with order "0" means the chat left that list.
  function setPosition(chat, pos) {
    const list = listKey(pos.list);
    const rest = (chat.positions || []).filter(function (p) { return listKey(p.list) !== list; });
    if (pos.order !== '0') rest.push(pos);
    chat.positions = rest;
  }

  function listKey(list) {
    return list._ === 'chatListFolder' ? 'folder:' + list.chat_folder_id : list._;
  }

  async function loadChats() {
    try {
      // loadChats returns 404 once everything is loaded; one batch is enough
      // for the bare list. Pagination comes with the real chat list screen.
      await client.invoke({ _: 'loadChats', chat_list: { _: 'chatListMain' }, limit: 100 });
    } catch (err) {
      if (!(err && err.code === 404)) console.error('[tdl] loadChats failed:', err.message || err);
    }
    chatsLoaded = true;
    bump();
  }

  // Waits until the auth state is something other than `fromType`, or the timeout.
  function waitForAuthChange(fromType) {
    if (authState._ !== fromType) return Promise.resolve(authState);
    return new Promise(function (resolve) {
      const timer = setTimeout(function () {
        events.off('auth', onAuth);
        resolve(authState);
      }, AUTH_WAIT_MS);
      function onAuth(state) {
        if (state._ === fromType) return;
        clearTimeout(timer);
        events.off('auth', onAuth);
        resolve(state);
      }
      events.on('auth', onAuth);
    });
  }

  // Sends an auth request and waits for the state to move on.
  // Throws a TDLib error (e.g. PHONE_CODE_INVALID) so the form can show it.
  async function authStep(request) {
    const before = authState._;
    await client.invoke(request);
    return waitForAuthChange(before);
  }

  return {
    events,

    // Resolves once TDLib has opened its database and reported a real state.
    started() {
      return waitForAuthChange(INIT_STATE);
    },

    isClosed() {
      return closed;
    },

    async close() {
      if (!closed) await client.close().catch(function () {});
    },

    getAuthState() {
      return authState;
    },

    isReady() {
      return authState._ === 'authorizationStateReady';
    },

    submitPhone(phone) {
      return authStep({ _: 'setAuthenticationPhoneNumber', phone_number: phone });
    },

    submitCode(code) {
      return authStep({ _: 'checkAuthenticationCode', code: code });
    },

    submitPassword(password) {
      return authStep({ _: 'checkAuthenticationPassword', password: password });
    },

    resendCode() {
      return client.invoke({ _: 'resendAuthenticationCode' });
    },

    // Ends the Telegram session. TDLib then closes the client ('closed' with loggedOut).
    async logOut() {
      sawLoggingOut = true;
      await client.invoke({ _: 'logOut' });
    },

    getVersion() {
      return version;
    },

    areChatsLoaded() {
      return chatsLoaded;
    },

    // Chats in the main list, newest first.
    getMainChats(limit) {
      const out = [];
      chats.forEach(function (c) {
        const pos = (c.positions || []).find(function (p) { return p.list._ === 'chatListMain'; });
        if (pos) out.push({ chat: c, order: BigInt(pos.order) });
      });
      out.sort(function (a, b) { return a.order < b.order ? 1 : a.order > b.order ? -1 : 0; });
      return out.slice(0, limit).map(function (x) { return x.chat; });
    }
  };
}

module.exports = { create };
