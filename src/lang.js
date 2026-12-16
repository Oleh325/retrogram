'use strict';

// The app's language for text the server makes (1.14.0): statuses, chat
// list previews, service messages, errors... The app sends X-RG-Lang
// (uk, pl, de, ja, fr, es, nb); the middleware keeps it for the request
// (AsyncLocalStorage, like the time zone in views/time.js), so t() / tp()
// answer in it without being passed anything. No header (the website):
// English.
//
// The tables (src/lang/<code>.json) are keyed by the English text, like
// the app's: a string, or for tp() { one, few, many, other }. Most come
// from Telegram's own iOS language packs. Formats take %@ / %ld / %d, in
// order or numbered (%1$@); a missing translation is the English.

const fs = require('fs');
const path = require('path');
const { AsyncLocalStorage } = require('async_hooks');

const LANGS = ['uk', 'pl', 'de', 'ja', 'fr', 'es', 'nb'];
const store = new AsyncLocalStorage();
const tables = {};

function table(lang) {
  if (!(lang in tables)) {
    try {
      tables[lang] = JSON.parse(fs.readFileSync(path.join(__dirname, 'lang', lang + '.json'), 'utf8'));
    } catch (err) {
      console.error('[lang] couldn\'t read ' + lang + '.json');
      tables[lang] = {};
    }
  }
  return tables[lang];
}

function current() {
  const s = store.getStore();
  return s ? s.lang : 'en';
}

function middleware(req, res, next) {
  const h = String(req.headers['x-rg-lang'] || '');
  store.run({ lang: LANGS.indexOf(h) !== -1 ? h : 'en' }, next);
}

// Runs fn in a language (for work outside a request).
function using(lang, fn) {
  return store.run({ lang: LANGS.indexOf(lang) !== -1 ? lang : 'en' }, fn);
}

function format(fmt, args) {
  let i = 0;
  return String(fmt).replace(/%(?:(\d)\$)?(@|ld|lu|d|%)/g, function (all, pos, kind) {
    if (kind === '%') return '%';
    const v = args[pos ? Number(pos) - 1 : i++];
    return v === undefined || v === null ? '' : String(v);
  });
}

// CLDR plural forms for whole numbers.
function formFor(lang, n) {
  n = Math.abs(Math.floor(n));
  const m10 = n % 10, m100 = n % 100;
  if (lang === 'uk') return m10 === 1 && m100 !== 11 ? 'one' : m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14) ? 'few' : 'many';
  if (lang === 'pl') return n === 1 ? 'one' : m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14) ? 'few' : 'many';
  if (lang === 'ja') return 'other';
  if (lang === 'fr') return n <= 1 ? 'one' : 'other';
  return n === 1 ? 'one' : 'other';
}

// t('%@ joined the group', name)
function t(english) {
  const args = Array.prototype.slice.call(arguments, 1);
  const lang = current();
  let s = english;
  if (lang !== 'en') {
    const v = table(lang)[english];
    if (typeof v === 'string' && v) s = v;
  }
  return args.length || /%%/.test(s) ? format(s, args) : s;
}

// tp(3, '%ld member', '%ld members'); more arguments follow the count.
function tp(n, one, other) {
  const rest = Array.prototype.slice.call(arguments, 3);
  const lang = current();
  let s = n === 1 ? one : other;
  if (lang !== 'en') {
    const v = table(lang)[other];
    if (v && typeof v === 'object') {
      const f = formFor(lang, n);
      s = v[f] || v.other || v.many || v.one || s;
    } else if (typeof v === 'string' && v) s = v;
  }
  return format(s, [n].concat(rest));
}

module.exports = { t, tp, current, middleware, using, LANGS, formFor };
