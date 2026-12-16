'use strict';

// Date and time labels, in the visitor's time zone (1.0.2).
//
// An inline script in every page (TZ_SCRIPT in html.js, once a day) writes
// the rg_tz cookie: the phone's UTC offsets (minutes east) from 2013 (no
// Telegram message is older) to a year ahead, with the moments they
// changed (daylight saving), as
// "<unix>.<offset>" entries joined by "_": the first is where the range
// starts, each next one a change. (Safari 6 has no Intl zone names, but it
// knows the offset at any moment, so the script finds the changes.) A
// plain number is a fixed offset. The middleware keeps the parsed zone for
// the request (AsyncLocalStorage), so every label uses it without being
// passed it. Without the cookie: the server's time zone.

const { AsyncLocalStorage } = require('async_hooks');

const zone = new AsyncLocalStorage();
const { t } = require('../lang');
const YEAR = 31556952; // seconds in an average Gregorian year
const WEEK = 604800;

function validOffset(n) {
  return Number.isInteger(n) && n >= -720 && n <= 840; // UTC-12 to UTC+14
}

// The cookie's value -> [{ at, offset }] (ascending, at in unix seconds;
// a fixed offset has at = 0), or null if it isn't valid.
function parseZone(value) {
  value = String(value || '');
  if (/^-?\d+$/.test(value)) {
    const n = parseInt(value, 10);
    return validOffset(n) ? [{ at: 0, offset: n }] : null;
  }
  const parts = value.split('_');
  if (parts.length > 80) return null;
  const out = [];
  for (const part of parts) {
    const m = /^(\d{1,11})\.(-?\d{1,4})$/.exec(part);
    if (!m) return null;
    const at = parseInt(m[1], 10);
    const offset = parseInt(m[2], 10);
    if (!validOffset(offset) || (out.length && at <= out[out.length - 1].at)) return null;
    out.push({ at: at, offset: offset });
  }
  return out.length ? out : null;
}

// The offset (minutes) at unix time t: the last change before it. Before
// the range: the same time of year inside it (daylight saving repeats),
// moved by whole weeks, since most rules fall on a weekday ("last Sunday
// of March").
function offsetAt(changes, t) {
  if (changes.length > 1 && t < changes[0].at) {
    const years = Math.ceil((changes[0].at - t) / YEAR);
    t += Math.round(years * YEAR / WEEK) * WEEK;
    if (t < changes[0].at) t += Math.ceil((changes[0].at - t) / WEEK) * WEEK;
  }
  let offset = changes[0].offset;
  for (const c of changes) {
    if (c.at > t) break;
    offset = c.offset;
  }
  return offset;
}

// Express middleware: the visitor's zone from the rg_tz cookie.
// (1.10.4: the app sends the same as an X-RG-TZ header: its "last seen"
// lines were in the server's zone.)
function middleware(req, res, next) {
  const header = String(req.headers['x-rg-tz'] || '');
  const m = /^[0-9._-]{1,1500}$/.test(header) ? [null, header] : /(?:^|;\s*)rg_tz=([0-9._-]{1,1500})/.exec(req.headers.cookie || '');
  zone.run({ changes: m ? parseZone(m[1]) : null }, next);
}

// A Date whose UTC fields are the visitor's local time at `ms`.
function local(ms) {
  const store = zone.getStore();
  const offset = store && store.changes
    ? offsetAt(store.changes, Math.floor(ms / 1000))
    : -new Date(ms).getTimezoneOffset();
  return new Date(ms + offset * 60000);
}

function pad(n) {
  return n < 10 ? '0' + n : String(n);
}

function clock(d) {
  return pad(d.getUTCHours()) + ':' + pad(d.getUTCMinutes());
}

function sameDay(a, b) {
  return a.getUTCFullYear() === b.getUTCFullYear() && a.getUTCMonth() === b.getUTCMonth() && a.getUTCDate() === b.getUTCDate();
}

// "14:05" today, "30.11" this year, "30.11.25" before.
function shortLabel(unix) {
  if (!unix) return '';
  const d = local(unix * 1000);
  const now = local(Date.now());
  if (sameDay(d, now)) return clock(d);
  return pad(d.getUTCDate()) + '.' + pad(d.getUTCMonth() + 1) +
    (d.getUTCFullYear() === now.getUTCFullYear() ? '' : '.' + String(d.getUTCFullYear()).slice(2));
}

function timeOfDay(unix) {
  return unix ? clock(local(unix * 1000)) : '';
}

// "Today", "Yesterday" or "30.11.2026", for date separators in a chat.
function dayLabel(unix) {
  const d = local(unix * 1000);
  const today = local(Date.now());
  const yesterday = local(Date.now() - 24 * 3600 * 1000);
  if (sameDay(d, today)) return t('Today');
  if (sameDay(d, yesterday)) return t('Yesterday');
  return pad(d.getUTCDate()) + '.' + pad(d.getUTCMonth() + 1) + '.' + d.getUTCFullYear();
}

// The visitor's calendar day of a time (for grouping by day).
function dayKey(unix) {
  const d = local(unix * 1000);
  return d.getUTCFullYear() + '-' + (d.getUTCMonth() + 1) + '-' + d.getUTCDate();
}

// "last seen ..." of a user who was online at `unix` (more than an hour ago).
function lastSeenLabel(unix) {
  const d = local(unix * 1000);
  if (sameDay(d, local(Date.now()))) return t('last seen today at %@', clock(d));
  if (sameDay(d, local(Date.now() - 86400000))) return t('last seen yesterday at %@', clock(d));
  return t('last seen %@', pad(d.getUTCDate()) + '.' + pad(d.getUTCMonth() + 1) + '.' + String(d.getUTCFullYear()).slice(2));
}

module.exports = { shortLabel, timeOfDay, dayLabel, dayKey, lastSeenLabel, middleware, parseZone, offsetAt };
