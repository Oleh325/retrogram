// 1.18.2 (`npm run check`): the server's own rules (CLAUDE.md, Security).
// - Every telegram.js method that changes something on Telegram counts
//   against the session's limits (countAction / countSend / countCreate),
//   unless it's listed below with the reason it needn't.
// - Logs never print phone numbers, codes, passwords, message text, queries
//   or session ids (a line may say why it's fine: "check-server: ok").
// - `--raw` lists every raw() in src/views (markup put in unescaped) for a
//   look by hand.
'use strict';
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const problems = [];

// Methods that may change something without counting, and why.
const UNCOUNTED = {
  optimizeStorage: 'local files only',
  submitPhone: 'login (limited per IP)', requestQr: 'login', resendCode: 'login (limited per IP)', logOut: 'ends the session',
  setMemberTag: 'called by manageMember, which counts',
  keepAlbumCaption: 'called before a delete, which counts',
  privateChat: 'createPrivateChat only opens a chat locally',
  viewChat: 'openChat: what the user looks at', leaveChat: 'closeChat: what the user looks at',
  markRead: 'reading', touchOnline: 'online status', openContent: 'reading (voice / video played)',
  chatAction: 'typing...: its own limit, once per 4 s per chat and kind'
};
// TDLib methods that only read (or are local), whatever their names.
const READS = /^(get|search|load|check|can|parse|download|cancel|create(BasicGroup|Supergroup|Private|Secret)Chat$)/;
const CHANGES = /_: '((?:set|add|delete|send|edit|toggle|create|ban|join|leave|pin|unpin|transfer|revoke|upgrade|process|reorder|remove|block|change|stop|forward|import|answer|recognize|resend|terminate|report|clear|save|share|rate|mark|close|open|view|read|request|register|log|optimize)[A-Za-z]*)'/g;

const tg = fs.readFileSync(path.join(root, 'src/telegram.js'), 'utf8').split('\n');
const starts = [];
tg.forEach(function (l, i) {
  const m = /^ {4}(?:async )?([a-zA-Z_]+)\s*\([^)]*\)\s*\{\s*$/.exec(l);
  if (m && ['if', 'for', 'while', 'switch', 'catch', 'function'].indexOf(m[1]) < 0) starts.push([i, m[1]]);
});
starts.forEach(function (s, k) {
  const end = k + 1 < starts.length ? starts[k + 1][0] : tg.length;
  const body = tg.slice(s[0], end).join('\n');
  const calls = Array.from(body.matchAll(CHANGES)).map(function (m) { return m[1]; }).filter(function (c) { return !READS.test(c); });
  if (!calls.length || /\bcount(Action|Send|Create)\(/.test(body) || UNCOUNTED[s[1]]) return;
  problems.push('src/telegram.js:' + (s[0] + 1) + ': ' + s[1] + '() calls ' + Array.from(new Set(calls)).join(', ') +
    ' without countAction / countSend / countCreate (or a reason in scripts/check-server.js)');
});

// Logs.
const SECRET = /\b(phone\w*|password|code|sid|text|caption|query|q|content|body|cookie)\b/i;
function jsFiles(dir) {
  let out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out = out.concat(jsFiles(p));
    else if (e.name.endsWith('.js')) out.push(p);
  }
  return out;
}
for (const f of jsFiles(path.join(root, 'src'))) {
  fs.readFileSync(f, 'utf8').split('\n').forEach(function (line, i) {
    if (!/console\.(log|error|warn|info)\(/.test(line) || /check-server: ok/.test(line)) return;
    // (What's printed, without its quoted words and error messages.)
    const args = line.slice(line.indexOf('console.')).replace(/'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"/g, "''")
      .replace(/\b(err|e|error)\.(message|code|stack)\b/g, '');
    const hit = SECRET.exec(args);
    if (hit) problems.push(path.relative(root, f) + ':' + (i + 1) + ': a log with "' + hit[1] + '" in it: never log phone numbers, codes, passwords, message text, queries or session ids\n    ' + line.trim());
  });
}

if (process.argv.indexOf('--raw') >= 0) {
  for (const f of jsFiles(path.join(root, 'src/views'))) {
    fs.readFileSync(f, 'utf8').split('\n').forEach(function (line, i) {
      if (/\braw\(/.test(line) && !/^\s*\/\//.test(line)) console.log(path.relative(root, f) + ':' + (i + 1) + ': ' + line.trim());
    });
  }
}

if (problems.length) {
  console.log(problems.join('\n'));
  console.log('\ncheck-server: ' + problems.length + ' problem(s)');
  process.exit(1);
}
console.log('check-server: ok');
