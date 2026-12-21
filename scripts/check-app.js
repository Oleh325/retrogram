// 1.18.2 (`npm run check`): iOS 6 traps in the app the compiler can't see.
// (The build itself fails on anything newer than iOS 6:
// -Wunguarded-availability in ios/Makefile.)
'use strict';
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const dir = path.join(root, 'ios/Sources');
const problems = [];

const rules = [
  // (It tiles, and iOS 6 over-releases its pre-tiled cache when image
  // views are resized: crashes in 0.1.0 / 0.1.1.)
  { re: /resizableImageWithCapInsets:/, why: 'use stretchableImageWithLeftCapWidth:topCapHeight: (iOS 6 crashes with resizableImage...)' },
  { re: /\bperformWithoutAnimation\b/, why: 'iOS 7: use [UIView setAnimationsEnabled:NO] around it' },
  { re: /\b(NSURLSession|UIAlertController|WKWebView|UIStackView|NSLayoutAnchor)\b/, why: 'not in iOS 6' },
  { re: /\bcontainsString:/, why: 'iOS 8: use rangeOfString:' },
  { re: /@available\(/, why: 'this compiler output runs on iOS 6: check with respondsToSelector:' },
  // (Rows are measured in the background; UIKit's string measuring goes
  // through WebKit's fonts on iOS 6 and crashed there.)
  { re: /sizeWithFont:/, file: 'RGMessageCell.m', unless: /\(main thread/, why: 'rows are measured in the background: use widthOf / sizeOf (CoreText); mark main-thread drawing "(main thread)"' }
];

for (const f of fs.readdirSync(dir).filter(function (n) { return /\.(m|h)$/.test(n); })) {
  const lines = fs.readFileSync(path.join(dir, f), 'utf8').split('\n');
  lines.forEach(function (line, i) {
    const code = line.replace(/\/\/.*$/, '').replace(/"(?:[^"\\]|\\.)*"/g, '""');
    for (const r of rules) {
      if (r.file && r.file !== f) continue;
      if (!r.re.test(code)) continue;
      if (r.unless && r.unless.test(line)) continue;
      problems.push('ios/Sources/' + f + ':' + (i + 1) + ': ' + r.why + '\n    ' + line.trim());
    }
  });
}

if (problems.length) {
  console.log(problems.join('\n'));
  console.log('\ncheck-app: ' + problems.length + ' problem(s)');
  process.exit(1);
}
console.log('check-app: ok');
