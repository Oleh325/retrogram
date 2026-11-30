'use strict';

// Minimal cookie parsing, so we don't need cookie-parser.
function parseCookies(req) {
  if (req._rgCookies) return req._rgCookies;
  const out = {};
  const header = req.headers.cookie || '';
  header.split(';').forEach(function (part) {
    const i = part.indexOf('=');
    if (i < 0) return;
    const key = part.slice(0, i).trim();
    let val = part.slice(i + 1).trim();
    try { val = decodeURIComponent(val); } catch (e) { /* keep raw */ }
    if (key && !(key in out)) out[key] = val;
  });
  req._rgCookies = out;
  return out;
}

module.exports = { parseCookies };
