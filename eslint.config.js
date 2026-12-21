// 1.18.2: `npm run check` runs this (plus scripts/check-*.js).
// public/ ships to Safari 6 as is (no build step): ES5 only, and none of
// the browser APIs iOS 6 lacks. The server is normal Node.
const globals = require('globals');

module.exports = [
  {
    files: ['public/**/*.js'],
    languageOptions: {
      ecmaVersion: 5,
      sourceType: 'script',
      globals: Object.assign({}, globals.browser, { Retro: 'writable' })
    },
    rules: {
      'no-undef': 'error',
      'no-unused-vars': ['error', { vars: 'local', args: 'none', caughtErrors: 'none' }],   // (ES5's catch needs a name)
      'no-redeclare': 'error',
      'no-dupe-keys': 'error',
      'no-unreachable': 'error',
      // Safari 6 has none of these.
      'no-restricted-globals': ['error',
        { name: 'fetch', message: 'Safari 6 has no fetch: use XMLHttpRequest.' },
        { name: 'Promise', message: 'Safari 6 has no Promise.' },
        { name: 'Map', message: 'Safari 6 has no Map.' },
        { name: 'Set', message: 'Safari 6 has no Set.' },
        { name: 'Symbol', message: 'Safari 6 has no Symbol.' },
        { name: 'IntersectionObserver', message: 'Safari 6 has no IntersectionObserver.' },
        { name: 'requestIdleCallback', message: 'Safari 6 has no requestIdleCallback.' }],
      'no-restricted-properties': ['error',
        { object: 'Object', property: 'assign', message: 'Safari 6 has no Object.assign.' },
        { object: 'Array', property: 'from', message: 'Safari 6 has no Array.from.' },
        { object: 'Number', property: 'isInteger', message: 'Safari 6 has no Number.isInteger.' },
        { property: 'closest', message: 'Safari 6 has no Element.closest.' },
        { property: 'includes', message: 'Safari 6 has no includes(): use indexOf.' },
        { property: 'startsWith', message: 'Safari 6 has no startsWith(): use indexOf.' },
        { property: 'endsWith', message: 'Safari 6 has no endsWith().' },
        { property: 'find', message: 'Safari 6 has no Array find().' },
        { property: 'findIndex', message: 'Safari 6 has no Array findIndex().' }],
      'no-restricted-syntax': ['error',
        { selector: "CallExpression[callee.property.name='toggle'][callee.object.property.name='classList'][arguments.length>1]",
          message: "Safari 6's classList.toggle has no second argument." },
        { selector: "CallExpression[callee.property.name='remove'][arguments.length=0]",
          message: 'Safari 6 has no Element.remove(): use parentNode.removeChild.' }]
    }
  },
  {
    files: ['src/**/*.js', 'scripts/**/*.js', 'eslint.config.js'],
    languageOptions: {
      ecmaVersion: 2024,
      sourceType: 'commonjs',
      globals: globals.node
    },
    rules: {
      'no-undef': 'error',
      'no-unused-vars': ['error', { args: 'none', caughtErrors: 'none' }],
      'no-redeclare': 'error',
      'no-dupe-keys': 'error',
      'no-unreachable': 'error',
      'no-const-assign': 'error',
      'no-self-assign': 'error',
      'no-dupe-else-if': 'error',
      'no-duplicate-case': 'error',
      'require-await': 'off',
      'no-async-promise-executor': 'error',
      'no-unsafe-finally': 'error',
      'use-isnan': 'error',
      'valid-typeof': 'error'
    }
  }
];
