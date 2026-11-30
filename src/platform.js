'use strict';

// Picks the page class from the user agent.
//   iPhone OS 2.x-4.x      -> 'ios3' (baseline: Safari 4 rules)
//   iOS 5 and newer, or anything else (desktop dev) -> 'ios6'
// `?force=ios3|ios6` stores an override cookie; `?force=auto` clears it.

const { parseCookies } = require('./cookies');

const FORCE_COOKIE = 'rg_force';
const VALID = ['ios3', 'ios6'];

function fromUserAgent(ua) {
  const m = /(iPhone|iPod|iPad).*? OS (\d+)_\d/.exec(ua || '');
  if (!m) return 'ios6';
  return Number(m[2]) <= 4 ? 'ios3' : 'ios6';
}

// Express middleware: sets res.locals.platform.
function middleware(req, res, next) {
  const force = typeof req.query.force === 'string' ? req.query.force : null;
  let forced = parseCookies(req)[FORCE_COOKIE];

  if (force === 'auto') {
    res.append('Set-Cookie', FORCE_COOKIE + '=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT');
    forced = null;
  } else if (force && VALID.indexOf(force) !== -1) {
    res.append('Set-Cookie', FORCE_COOKIE + '=' + force + '; Path=/');
    forced = force;
  }

  res.locals.platform = VALID.indexOf(forced) !== -1 ? forced : fromUserAgent(req.get('user-agent'));
  next();
}

module.exports = { middleware, fromUserAgent };
