// 1.18.2 (`npm run check`): what Safari 6 needs from the styles and the
// pages that ESLint can't see.
// - public/style.css: only old-syntax flexbox, and -webkit- prefixed
//   transforms, transitions, animations and gradients;
// - src/views: files from public/ linked only through asset() (or a
//   layout's `scripts`, which goes through it), so a changed file gets a
//   new URL.
'use strict';
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const problems = [];

const cssRules = [
  [/^\s*display:\s*(inline-)?flex\b/, 'display: flex is not in Safari 6: use display: -webkit-box'],
  [/^\s*(flex|flex-direction|flex-wrap|justify-content|align-items|align-self|order):/, 'new flexbox property: Safari 6 only knows -webkit-box-*'],
  [/^\s*(transform|transition|animation|transform-origin|perspective|backface-visibility)(-[a-z-]+)?:/, 'needs the -webkit- prefix in Safari 6'],
  [/^\s*@keyframes\b/, 'needs @-webkit-keyframes in Safari 6'],
  [/(^|[^-])(linear|radial)-gradient\(/, 'gradients need -webkit- in Safari 6'],
  [/^\s*object-fit:/, 'Safari 6 has no object-fit'],
  [/\bvar\(--/, 'Safari 6 has no CSS variables']
];
const css = fs.readFileSync(path.join(root, 'public/style.css'), 'utf8').split('\n');
let inComment = false;
css.forEach(function (line, i) {
  let text = line;
  if (inComment) {
    const end = text.indexOf('*/');
    if (end < 0) return;
    text = text.slice(end + 2);
    inComment = false;
  }
  text = text.replace(/\/\*.*?\*\//g, '');
  const open = text.indexOf('/*');
  if (open >= 0) { inComment = true; text = text.slice(0, open); }
  cssRules.forEach(function (r) {
    if (r[0].test(text)) problems.push('public/style.css:' + (i + 1) + ': ' + r[1] + '\n    ' + line.trim());
  });
  // (Plain calc() is fine after its -webkit-calc() line.)
  if (/(^|[^-])calc\(/.test(text) && !/-webkit-calc\(/.test(css[i - 1] || '')) {
    problems.push('public/style.css:' + (i + 1) + ': calc() needs a -webkit-calc() line before it\n    ' + line.trim());
  }
});

const viewsDir = path.join(root, 'src/views');
fs.readdirSync(viewsDir).filter(function (f) { return f.endsWith('.js'); }).forEach(function (f) {
  fs.readFileSync(path.join(viewsDir, f), 'utf8').split('\n').forEach(function (line, i) {
    if (!/['"`]\/static\//.test(line)) return;
    if (/\basset\(|\bscripts:/.test(line) || /^\s*\/\//.test(line)) return;
    problems.push('src/views/' + f + ':' + (i + 1) + ': a /static/ link without asset() (phones would keep an old copy)\n    ' + line.trim());
  });
});

if (problems.length) {
  console.log(problems.join('\n'));
  console.log('\ncheck-web: ' + problems.length + ' problem(s)');
  process.exit(1);
}
console.log('check-web: ok');
