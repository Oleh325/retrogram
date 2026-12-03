'use strict';

// Visitor sessions. Each visitor gets a random session id in a cookie; their
// TDLib data lives in data/sessions/<key>/, where <key> is an HMAC of the id,
// so the folder names on disk can't be turned back into cookies.
//
// TDLib clients are started lazily: a visitor costs nothing until they submit
// a phone number. Idle clients are closed and reopened from disk on the next
// request (no new login). MAX_ACTIVE caps how many run at once.

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const telegram = require('./telegram');
const { parseCookies } = require('./cookies');

const COOKIE = 'rg_sid';
const SID_RE = /^[0-9a-f]{64}$/;
const KEY_RE = /^[0-9a-f]{32}$/;
const UNFINISHED_LOGIN_MS = 60 * 60 * 1000;
const SWEEP_MS = 60 * 1000;
const CLEANUP_MS = 60 * 60 * 1000;
const META_WRITE_MS = 10 * 60 * 1000;
const EVICT_MIN_IDLE_MS = 30 * 1000;
const CLOSE_TIMEOUT_MS = 15000;

class ServerBusyError extends Error {}
class RateLimitError extends Error {}

function loadSecret(dataDir) {
  const file = path.join(dataDir, 'secret.key');
  try {
    const s = fs.readFileSync(file);
    if (s.length >= 32) return s;
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
  }
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  const s = crypto.randomBytes(32);
  fs.writeFileSync(file, s, { mode: 0o600 });
  return s;
}

function withTimeout(promise, ms) {
  return Promise.race([promise, new Promise(function (r) { setTimeout(r, ms); })]);
}

function create(cfg) {
  const secret = loadSecret(cfg.dataDir);
  const root = cfg.sessionsDir;
  fs.mkdirSync(root, { recursive: true, mode: 0o700 });

  const active = new Map();  // key -> entry { key, dir, tg, lastSeen, metaWrittenAt, closedPromise, ending }
  const closing = new Map(); // key -> closedPromise, while a client shuts down
  const loginStarts = new Map(); // ip -> [timestamps]

  function hmac(label) {
    return crypto.createHmac('sha256', secret).update(label).digest('hex');
  }

  function describe(sid) {
    const key = hmac('dir|' + sid).slice(0, 32);
    return { key: key, dir: path.join(root, key), csrf: hmac('csrf|' + sid) };
  }

  function setCookie(res, sid) {
    const expires = new Date(Date.now() + 365 * 24 * 3600 * 1000).toUTCString();
    res.append('Set-Cookie', COOKIE + '=' + sid + '; Path=/; Expires=' + expires + '; HttpOnly; Secure; SameSite=Lax');
  }

  function newSession(req, res) {
    const sid = crypto.randomBytes(32).toString('hex');
    setCookie(res, sid);
    req.rgSession = describe(sid);
  }

  // Middleware: sets req.rgSession = { key, dir, csrf }.
  function attach(req, res, next) {
    const sid = parseCookies(req)[COOKIE];
    if (typeof sid === 'string' && SID_RE.test(sid)) req.rgSession = describe(sid);
    else newSession(req, res);
    next();
  }

  // ---- metadata (meta.json next to the TDLib folders) ----

  function readMeta(dir) {
    try {
      return JSON.parse(fs.readFileSync(path.join(dir, 'meta.json'), 'utf8'));
    } catch (e) {
      return null;
    }
  }

  function writeMeta(dir, meta) {
    try {
      fs.writeFileSync(path.join(dir, 'meta.json'), JSON.stringify(meta), { mode: 0o600 });
    } catch (e) {
      console.error('[sessions] could not write meta:', e.message);
    }
  }

  function updateMeta(dir, changes) {
    const meta = readMeta(dir) || { createdAt: Date.now() };
    Object.assign(meta, changes);
    writeMeta(dir, meta);
  }

  function removeDir(dir) {
    if (!KEY_RE.test(path.basename(dir)) || path.dirname(dir) !== root) return;
    fs.rmSync(dir, { recursive: true, force: true });
  }

  // ---- limits ----

  function checkLoginRate(ip) {
    const now = Date.now();
    const list = (loginStarts.get(ip) || []).filter(function (t) { return now - t < 3600 * 1000; });
    loginStarts.set(ip, list);
    if (list.length >= cfg.loginsPerIpHour) throw new RateLimitError('too many logins');
    list.push(now);
  }

  // Frees a slot by closing the least recently used logged-in client that has
  // been quiet for a bit. Clients in the middle of a login are never evicted.
  function makeRoom() {
    if (active.size < cfg.maxActive) return;
    let victim = null;
    active.forEach(function (e) {
      if (e.ending || !e.tg.isReady() || Date.now() - e.lastSeen < EVICT_MIN_IDLE_MS) return;
      if (!victim || e.lastSeen < victim.lastSeen) victim = e;
    });
    if (!victim) throw new ServerBusyError('all slots busy');
    closeEntry(victim);
  }

  function closeEntry(entry) {
    if (active.get(entry.key) === entry) active.delete(entry.key);
    closing.set(entry.key, entry.closedPromise);
    entry.tg.close();
  }

  function touch(entry) {
    entry.lastSeen = Date.now();
    if (entry.lastSeen - entry.metaWrittenAt > META_WRITE_MS) {
      entry.metaWrittenAt = entry.lastSeen;
      updateMeta(entry.dir, { lastSeen: entry.lastSeen });
    }
  }

  // ---- clients ----

  // Returns the session's TDLib client, starting it if needed.
  // With create: false, returns null when the session has no data yet.
  // Throws ServerBusyError or RateLimitError.
  async function getClient(sess, opts) {
    opts = opts || {};
    for (;;) {
      const entry = active.get(sess.key);
      if (entry) {
        touch(entry);
        await entry.tg.started();
        return entry.tg;
      }
      // Don't open the same database twice: wait for a closing client first.
      const pending = closing.get(sess.key);
      if (!pending) break;
      await withTimeout(pending, CLOSE_TIMEOUT_MS);
      closing.delete(sess.key);
    }

    const exists = fs.existsSync(sess.dir);
    if (!exists && !opts.create) return null;
    makeRoom();
    if (!exists) {
      checkLoginRate(opts.ip || 'unknown');
      fs.mkdirSync(sess.dir, { recursive: true, mode: 0o700 });
      writeMeta(sess.dir, { createdAt: Date.now(), lastSeen: Date.now(), ready: false });
    }

    const tg = telegram.create(cfg, sess.dir);
    const entry = {
      key: sess.key,
      dir: sess.dir,
      tg: tg,
      lastSeen: Date.now(),
      metaWrittenAt: Date.now(),
      ending: false,
      closedPromise: null
    };
    entry.closedPromise = new Promise(function (resolve) {
      tg.events.once('closed', function (info) {
        if (active.get(entry.key) === entry) active.delete(entry.key);
        // The Telegram session ended (here or from another device): the data is useless now.
        if (info.loggedOut || entry.ending) removeDir(entry.dir);
        if (closing.get(entry.key) === entry.closedPromise) closing.delete(entry.key);
        resolve();
      });
    });
    tg.events.on('auth', function (state) {
      if (state._ === 'authorizationStateReady') updateMeta(entry.dir, { ready: true, lastSeen: Date.now() });
    });
    active.set(sess.key, entry);

    await tg.started();
    return tg;
  }

  // Ends a session for good: logs out of Telegram if logged in, closes the
  // client and deletes its data. Used for "Log out" and "Start over".
  async function end(sess) {
    let tg = null;
    if (fs.existsSync(sess.dir)) {
      const meta = readMeta(sess.dir);
      // A session that never finished logging in can be deleted without starting TDLib.
      if (!active.has(sess.key) && !(meta && meta.ready)) {
        await withTimeout(closing.get(sess.key) || Promise.resolve(), CLOSE_TIMEOUT_MS);
        removeDir(sess.dir);
        return;
      }
      tg = await getClient(sess);
    }
    if (!tg) return;

    const entry = active.get(sess.key);
    if (entry) entry.ending = true;
    const closedPromise = entry ? entry.closedPromise : Promise.resolve();
    if (tg.isReady()) {
      try {
        await tg.logOut();
      } catch (err) {
        console.error('[sessions] logOut failed:', err.message || err);
        await tg.close();
      }
    } else {
      await tg.close();
    }
    await withTimeout(closedPromise, CLOSE_TIMEOUT_MS);
    removeDir(sess.dir);
  }

  // ---- housekeeping ----

  function sweepIdle() {
    const limit = cfg.idleMinutes * 60 * 1000;
    let n = 0;
    active.forEach(function (e) {
      if (!e.ending && Date.now() - e.lastSeen > limit) {
        closeEntry(e);
        n++;
      }
    });
    if (n) console.log('[sessions] closed ' + n + ' idle client(s), ' + active.size + ' still running');
  }

  // Deletes unfinished logins after an hour, and logs out sessions unused
  // for SESSION_TTL_DAYS. Runs one session at a time.
  async function cleanup() {
    const ttl = cfg.sessionTtlDays * 24 * 3600 * 1000;
    let names;
    try {
      names = fs.readdirSync(root);
    } catch (e) {
      return;
    }
    for (const name of names) {
      if (!KEY_RE.test(name) || active.has(name) || closing.has(name)) continue;
      const dir = path.join(root, name);
      const meta = readMeta(dir);
      const now = Date.now();
      if (!meta || (!meta.ready && now - (meta.createdAt || 0) > UNFINISHED_LOGIN_MS)) {
        removeDir(dir);
      } else if (meta.ready && now - (meta.lastSeen || 0) > ttl) {
        try {
          await end({ key: name, dir: dir });
          console.log('[sessions] logged out an expired session');
        } catch (err) {
          console.error('[sessions] could not expire a session:', err.message || err);
        }
      }
    }
  }

  const sweepTimer = setInterval(sweepIdle, SWEEP_MS);
  const cleanupTimer = setInterval(function () { cleanup().catch(function () {}); }, CLEANUP_MS);
  cleanup().catch(function () {});

  async function closeAll() {
    clearInterval(sweepTimer);
    clearInterval(cleanupTimer);
    const waits = [];
    active.forEach(function (e) {
      waits.push(e.closedPromise);
      e.tg.close();
    });
    await withTimeout(Promise.all(waits), CLOSE_TIMEOUT_MS);
  }

  return {
    attach,
    newSession,
    getClient,
    end,
    closeAll,
    stats() {
      return { active: active.size };
    }
  };
}

module.exports = { create, ServerBusyError, RateLimitError };
