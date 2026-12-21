// 1.18.2 (`npm run check`): the language tables.
// Every text the app (RGL / RGPlural in ios/Sources) and the server (tr /
// tp in src) show must be in each table (ios/Resources/lang-<code>.json,
// src/lang/<code>.json) with the same placeholders as the English (%@, %ld,
// %d, positional %1$@; a plural form may leave its number out). Entries
// nothing uses any more are counted (listed with --unused).
'use strict';
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const LANGS = ['uk', 'pl', 'de', 'ja', 'fr', 'es', 'nb'];
const problems = [];

function filesIn(dir, ext) {
  let out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out = out.concat(filesIn(p, ext));
    else if (e.name.endsWith(ext)) out.push(p);
  }
  return out;
}

// The kinds of value a text takes, in order ('@', 'ld', 'd').
function specs(s) {
  const plain = [], positional = [];
  const re = /%(?:(\d)\$)?(ld|@|d)/g;
  let m;
  while ((m = re.exec(s))) {
    if (m[1]) positional[Number(m[1]) - 1] = m[2];
    else plain.push(m[2]);
  }
  return (positional.length ? positional : plain).join(',');
}
function sameKinds(english, other) {
  const a = specs(english), b = specs(other);
  return a === b || a.split(',').sort().join() === b.split(',').sort().join();
}

// Texts in the code: app.
const appKeys = new Map();   // text -> 'plural' | 'text', with a place
for (const f of filesIn(path.join(root, 'ios/Sources'), '.m')) {
  const src = fs.readFileSync(f, 'utf8');
  const where = path.relative(root, f);
  for (const m of src.matchAll(/\bRGL\(@"((?:[^"\\]|\\.)*)"\)/g)) appKeys.set(JSON.parse('"' + m[1] + '"'), { kind: 'text', where: where });
  for (const m of src.matchAll(/\bRGPlural\([^;]*?@"((?:[^"\\]|\\.)*)",\s*@"((?:[^"\\]|\\.)*)"/g)) {
    appKeys.set(JSON.parse('"' + m[2] + '"'), { kind: 'plural', where: where });
  }
}

// Texts in the code: server (tr/tp; t/tp in views that import t).
const serverKeys = new Map();
function unquote(q) {
  return q.slice(1, -1).replace(/\\(u[0-9a-fA-F]{4}|.)/g, function (all, c) {
    if (c[0] === 'u' && c.length === 5) return String.fromCharCode(parseInt(c.slice(1), 16));
    return { n: '\n', t: '\t' }[c] || c;
  });
}
const STR = "('(?:[^'\\\\]|\\\\.)*')";
for (const f of filesIn(path.join(root, 'src'), '.js')) {
  const src = fs.readFileSync(f, 'utf8');
  const where = path.relative(root, f);
  const name = /const \{ t(?:, tp)? \} = require\(/.test(src) ? 't' : 'tr';
  // (A text made of pieces, 'a' + x, is looked up whole at run time: skipped.)
  for (const m of src.matchAll(new RegExp('\\b' + name + '\\(' + STR + '\\s*[,)]', 'g'))) serverKeys.set(unquote(m[1]), { kind: 'text', where: where });
  for (const m of src.matchAll(new RegExp('\\btp\\([^;]*?' + STR + ',\\s*' + STR + '\\s*[,)]', 'g'))) {
    serverKeys.set(unquote(m[2]), { kind: 'plural', where: where });
  }
}

function checkTables(label, keys, file) {
  let unused = [];
  for (const lang of LANGS) {
    const tablePath = file(lang);
    const table = JSON.parse(fs.readFileSync(tablePath, 'utf8'));
    const rel = path.relative(root, tablePath);
    for (const [key, info] of keys) {
      const v = table[key];
      if (v === undefined) { problems.push(rel + ': missing "' + key + '" (' + info.where + ')'); continue; }
      const forms = typeof v === 'string' ? [v] : v && typeof v === 'object' ? Object.values(v) : [];
      if (!forms.length) { problems.push(rel + ': "' + key + '" is empty'); continue; }
      for (const form of forms) {
        if (typeof form !== 'string') { problems.push(rel + ': "' + key + '" has a form that isn\'t text'); continue; }
        // (A plural form may leave its number out.)
        if (info.kind === 'plural' && typeof v === 'object' && !/%/.test(form)) continue;
        if (!sameKinds(key, form)) problems.push(rel + ': "' + key + '" -> "' + form + '": not the same %@ / %ld as the English');
      }
    }
    if (lang === LANGS[0]) unused = Object.keys(table).filter(function (k) { return !keys.has(k); });
  }
  return unused;
}

const appUnused = checkTables('app', appKeys, function (l) { return path.join(root, 'ios/Resources/lang-' + l + '.json'); });
const serverUnused = checkTables('server', serverKeys, function (l) { return path.join(root, 'src/lang/' + l + '.json'); });

if (process.argv.indexOf('--unused') >= 0) {
  console.log('Unused in the app\'s tables:\n  ' + appUnused.join('\n  '));
  console.log('Unused in the server\'s tables:\n  ' + serverUnused.join('\n  '));
}
if (problems.length) {
  console.log(problems.join('\n'));
  console.log('\ncheck-lang: ' + problems.length + ' problem(s)');
  process.exit(1);
}
console.log('check-lang: ok (' + appKeys.size + ' app texts, ' + serverKeys.size + ' server texts; unused entries: ' +
  appUnused.length + ' app, ' + serverUnused.length + ' server, see --unused)');
