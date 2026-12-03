'use strict';

// Optional instance password (APP_PASSWORD). When it's set, the whole
// instance is invite-only; when it's empty, server.js doesn't use this at all.
//
// On success we set a cookie holding an HMAC derived from APP_PASSWORD:
// restarts don't log you out, and changing the password logs everyone out.

const crypto = require('node:crypto');
const { parseCookies } = require('./cookies');

const AUTH_COOKIE = 'rg_auth';
const MAX_FAILS = 5;
const WINDOW_MS = 15 * 60 * 1000;

function create(appPassword) {
  const key = crypto.createHash('sha256').update('retrogram-v1|' + appPassword).digest();
  const sessionToken = crypto.createHmac('sha256', key).update('session').digest('hex');
  const fails = new Map(); // ip -> { count, first }

  function safeEqual(a, b) {
    const ha = crypto.createHash('sha256').update(String(a)).digest();
    const hb = crypto.createHash('sha256').update(String(b)).digest();
    return crypto.timingSafeEqual(ha, hb);
  }

  function isUnlocked(req) {
    const c = parseCookies(req)[AUTH_COOKIE];
    return typeof c === 'string' && safeEqual(c, sessionToken);
  }

  function isLockedOut(ip) {
    const f = fails.get(ip);
    if (!f) return false;
    if (Date.now() - f.first > WINDOW_MS) {
      fails.delete(ip);
      return false;
    }
    return f.count >= MAX_FAILS;
  }

  function recordFail(ip) {
    const f = fails.get(ip);
    if (!f || Date.now() - f.first > WINDOW_MS) fails.set(ip, { count: 1, first: Date.now() });
    else f.count++;
  }

  // Returns 'ok' | 'wrong' | 'locked'.
  function tryUnlock(req, res, password) {
    const ip = req.ip;
    if (isLockedOut(ip)) return 'locked';
    if (typeof password !== 'string' || !safeEqual(password, appPassword)) {
      recordFail(ip);
      return 'wrong';
    }
    fails.delete(ip);
    // Expires instead of only Max-Age, for old Safari.
    const expires = new Date(Date.now() + 365 * 24 * 3600 * 1000).toUTCString();
    res.append('Set-Cookie', AUTH_COOKIE + '=' + sessionToken +
      '; Path=/; Expires=' + expires + '; HttpOnly; Secure; SameSite=Lax');
    return 'ok';
  }

  function lock(res) {
    res.append('Set-Cookie', AUTH_COOKIE + '=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT; HttpOnly; Secure');
  }

  // Gate middleware. Polling endpoints get 401 instead of a redirect,
  // so XHR never swaps the unlock page into the chat list.
  function requireUnlocked(req, res, next) {
    if (isUnlocked(req)) return next();
    if (req.get('x-requested-with') === 'XMLHttpRequest') return res.status(401).end();
    res.redirect(303, '/unlock');
  }

  return { isUnlocked, tryUnlock, lock, requireUnlocked, safeEqual };
}

module.exports = { create };
