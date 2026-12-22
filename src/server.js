'use strict';

const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const https = require('node:https');
const tls = require('node:tls');
const express = require('express');
const timeZone = require('./views/time');
const lang = require('./lang');
const tr = lang.t;
const platform = require('./platform');
const sessionsLib = require('./sessions');
const { unlockPage } = require('./views/unlock');
const { messagePage } = require('./views/message');
const prefs = require('./prefs');
const { app, cfg, currentClient, foreground, gate, send, sessions } = require('./routes/common');

if (fs.existsSync(cfg.legacyTdlibDir)) {
  console.warn('Note: data/tdlib/ is from the single-user version and is no longer used. ' +
    'End that session in Telegram (Settings > Devices), then delete the folder.');
}

// ---- TLS ------------------------------------------------------------------

// A public certificate (TLS_CERT/TLS_KEY, e.g. Let's Encrypt) if configured,
// otherwise the private CA's server certificate from `npm run certs`.
const publicCert = !!cfg.tlsCert;
const certPath = publicCert ? cfg.tlsCert : path.join(cfg.certDir, 'server.crt');
const keyPath = publicCert ? cfg.tlsKey : path.join(cfg.certDir, 'server.key');

function loadTls() {
  if (!fs.existsSync(keyPath) || !fs.existsSync(certPath)) {
    throw new Error(publicCert
      ? 'TLS_CERT or TLS_KEY not found: ' + certPath + ', ' + keyPath
      : 'No TLS certificate in ' + cfg.certDir + '. Run: npm run certs');
  }
  const opts = { key: fs.readFileSync(keyPath), cert: fs.readFileSync(certPath) };
  if (cfg.tlsLegacy) {
    // Stock iOS 3/4 Safari (no TLSFix) only speaks TLS 1.0 with RSA key
    // exchange. Modern suites stay first so newer clients pick them.
    opts.minVersion = 'TLSv1';
    opts.ciphers = [
      'ECDHE-RSA-AES128-GCM-SHA256', 'ECDHE-RSA-AES256-GCM-SHA384',
      'ECDHE-RSA-AES128-SHA256', 'ECDHE-RSA-AES128-SHA', 'ECDHE-RSA-AES256-SHA',
      'AES128-SHA', 'AES256-SHA', 'DES-CBC3-SHA', '@SECLEVEL=0'
    ].join(':');
    opts.honorCipherOrder = true;
  } else {
    opts.minVersion = 'TLSv1.2';
  }
  // Fail with a readable message instead of an OpenSSL stack trace,
  // e.g. when a certificate request failed and left empty files behind.
  try {
    tls.createSecureContext(opts);
  } catch (err) {
    throw new Error('Invalid TLS certificate or key (' + certPath + ', ' + keyPath + '): ' +
      err.message + '. Check that both files are complete PEM files.');
  }
  return opts;
}

// ---- App (1.18.2: the app itself is in routes/common.js) -----------------

app.disable('x-powered-by');
// Requests that took over 3 s are logged (1.4.4) by their route's pattern
// (/api/v1/chat/:id/msg/:mid): no ids, queries or contents.
app.use(function (req, res, next) {
  const started = process.hrtime.bigint();   // (1.10.4: the steady clock: WSL's wall clock jumps)
  res.on('finish', function () {
    const ms = Math.round(Number(process.hrtime.bigint() - started) / 1e6);
    if (ms < 3000 || !req.route) return;
    console.log('[slow] ' + req.method + ' ' + (req.baseUrl || '') + (Array.isArray(req.route.path) ? req.route.path[0] : req.route.path) + ' ' + ms + ' ms');
  });
  next();
});
// Page links carry each file's modification time (?v=), so a changed file
// has a new URL and each version can be cached for long.
app.use('/static', express.static(path.join(cfg.rootDir, 'public'), { maxAge: '30d' }));
app.get('/ca.crt', sendCaCert);
app.use(express.urlencoded({ extended: false, limit: '64kb' }));
app.use(platform.middleware);
// The visitor's time zone for dates and times (rg_tz cookie, 1.0.2).
app.use(timeZone.middleware);
// 1.14.0: the app's language (X-RG-Lang) for the text made here.
app.use(lang.middleware);
app.use(prefs.middleware);
app.use(function (req, res, next) {
  res.set('Cache-Control', 'no-store');
  // 1.0.0 security review: no framing by other sites (clickjacking), no
  // content-type guessing, and no page addresses (chat ids) sent to the
  // sites that links open.
  res.set('X-Frame-Options', 'DENY');
  res.set('X-Content-Type-Options', 'nosniff');
  res.set('Referrer-Policy', 'no-referrer');
  next();
});

// Optional instance password.
if (gate) {
  app.get('/unlock', function (req, res) {
    if (gate.isUnlocked(req)) return res.redirect(303, '/');
    send(res, unlockPage(res.locals.platform));
  });

  app.post('/unlock', function (req, res) {
    const result = gate.tryUnlock(req, res, req.body.password);
    if (result === 'ok') return res.redirect(303, '/');
    const msg = result === 'locked' ? 'Too many attempts. Try again in 15 minutes.' : 'Wrong password.';
    send(res, unlockPage(res.locals.platform, msg), result === 'locked' ? 429 : 401);
  });

  app.use(gate.requireUnlocked);
}

// Everything below has a visitor session (req.rgSession) and checks CSRF on POST.
app.use(sessions.attach);
app.use(function (req, res, next) {
  const key = req.rgSession && req.rgSession.key;
  if (!key || req.path.indexOf('/api/v1/chat/') !== 0) return next();
  foreground.set(key, (foreground.get(key) || 0) + 1);
  let done = false;
  const end = function () {
    if (done) return;
    done = true;
    const n = (foreground.get(key) || 1) - 1;
    if (n > 0) foreground.set(key, n); else foreground.delete(key);
  };
  res.on('finish', end);
  res.on('close', end);
  next();
});
app.use(function (req, res, next) {
  if (req.method !== 'POST') return next();
  // Uploads (multipart) aren't parsed here; their route checks the token
  // itself, from the form's first field, before accepting the file.
  if ((req.path === '/settings/photo' || req.path === '/api/v1/settings/photo') && req.is('multipart/form-data')) return next();
  if (/^\/api\/v1\/chat\/-?\d+\/manage\/photo$/.test(req.path) && req.is('multipart/form-data')) return next();   // (1.18.0)
  // Sending photos and videos: these check the token themselves (it's the
  // form's first field, before any file).
  if (/^(\/api\/v1)?\/chat\/-?\d+\/(upload|attach)$/.test(req.path) && req.is('multipart/form-data')) return next();
  const t = req.body && req.body._csrf;
  if (typeof t === 'string' && t === req.rgSession.csrf) return next();
  if (req.path.indexOf('/api/') === 0) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
  send(res, messagePage(res.locals.platform, 'Expired form',
    'This form has expired. Go back, reload the page and try again.'), 403);
});


if (gate) {
  app.post('/lock', function (req, res) {
    gate.lock(res);
    res.redirect(303, '/unlock');
  });
}

app.get('/', async function (req, res) {
  const tg = await currentClient(req);
  res.redirect(303, tg && tg.isReady() ? '/chats' : '/tg');
});

// The routes (1.18.2: in these files, registered in this order: Express
// tries them in the order they were added).
require('./routes/login');
require('./routes/api-account');
require('./routes/api-chat');
require('./routes/api-stickers');
require('./routes/api-info');
require('./routes/api-manage');
require('./routes/api-folders');
require('./routes/api-look');
require('./routes/api-custom-emoji');
require('./routes/chats');
require('./routes/settings');
require('./routes/chat');
require('./routes/stickers');
require('./routes/chat-lists');
require('./routes/uploads');
require('./routes/info');
require('./routes/actions');
require('./routes/polls');
require('./routes/messages');
require('./routes/files');
require('./routes/emoji');
require('./routes/location');

app.use(function (req, res) {
  send(res, messagePage(res.locals.platform, 'Not found', 'Page not found.', '/', 'Home'), 404);
});

app.use(function (err, req, res, next) {
  const p = res.locals.platform || 'ios6';
  const xhr = req.get('x-requested-with') === 'XMLHttpRequest';
  if (err instanceof sessionsLib.ServerBusyError) {
    if (xhr) return res.status(503).end();
    return send(res, messagePage(p, 'Server busy',
      'This Retrogram server is full right now. Try again in a few minutes.', req.originalUrl), 503);
  }
  if (err instanceof sessionsLib.RateLimitError) {
    return send(res, messagePage(p, 'Slow down',
      'Too many sign-ins from your network. Try again in an hour.', '/tg'), 429);
  }
  console.error(err);
  if (xhr) return res.status(500).end();
  send(res, messagePage(p, 'Error', 'Something went wrong on the server.', '/', 'Home'), 500);
});

// ---- Plain HTTP: redirect to HTTPS (plus Let's Encrypt's check) ----------
// There's no landing page any more (1.0.0): iOS 5/6 open the HTTPS site
// directly; the README explains TLSFix / root certificates for phones that
// need them.

function sendCaCert(req, res) {
  const der = path.join(cfg.certDir, 'ca.der');
  // Private-CA mode only, for development; nothing links it.
  if (publicCert || !fs.existsSync(der)) return res.status(404).type('text/plain').send('Not available.');
  // This content type makes iOS Safari offer "Install Profile".
  res.type('application/x-x509-ca-cert').sendFile(der);
}

function httpApp() {
  const a = express();
  a.disable('x-powered-by');
  a.get('/ca.crt', sendCaCert);
  // Let's Encrypt's HTTP check (certbot --webroot -w data/acme): renewal
  // works while Retrogram keeps port 80 (1.0.0 deployment).
  a.use('/.well-known/acme-challenge', express.static(path.join(cfg.dataDir, 'acme', '.well-known', 'acme-challenge'), {
    dotfiles: 'deny', index: false, fallthrough: false
  }));
  a.use(function (req, res) {
    res.redirect(301, 'https://' + httpsHost(req) + req.originalUrl);
  });
  return a;
}

function httpsHost(req) {
  // Prefer TLS_HOST: the certificate is issued for that name, not for
  // whatever address the phone typed.
  const hostHeader = (req.headers.host || '').replace(/:\d+$/, '');
  const host = cfg.tlsHost || hostHeader || 'localhost';
  return cfg.port === 443 ? host : host + ':' + cfg.port;
}

// ---- Start ----------------------------------------------------------------

let initialTls;
try {
  initialTls = loadTls();
} catch (err) {
  console.error(err.message);
  process.exit(1);
}
const httpsServer = https.createServer(initialTls, app);
const httpServer = http.createServer(httpApp());

// Keep idle connections open longer than Safari does. Node closes them
// after 5 s by default; Safari then reuses a connection the server already
// closed. For page loads it silently retries, but an upload's body can't be
// sent twice: iOS reports "request body stream exhausted" or "could not
// establish a secure connection" (that broke profile photo uploads in 0.6.0).
[httpsServer, httpServer].forEach(function (server) {
  server.keepAliveTimeout = 120 * 1000;
  server.headersTimeout = 125 * 1000; // must be longer than keepAliveTimeout
});
// On HTTPS a whole request may take up to an hour: sending a big video from
// the phone (Node's default of 5 minutes cut uploads off). The plain HTTP
// redirect keeps the default.
httpsServer.requestTimeout = 60 * 60 * 1000;

// Pick up renewed certificates (e.g. certbot) without a restart.
fs.watchFile(certPath, { interval: 60 * 1000 }, function () {
  try {
    httpsServer.setSecureContext(loadTls());
    console.log('TLS certificate reloaded');
  } catch (err) {
    console.error('TLS reload failed:', err.message);
  }
});

httpsServer.listen(cfg.port, function () {
  console.log('Retrogram (HTTPS) on port ' + cfg.port +
    (publicCert ? ' [public certificate]' : ' [private CA]') +
    (cfg.tlsLegacy ? ' [TLS 1.0 legacy mode]' : '') +
    (gate ? ' [password protected]' : ' [open to everyone]'));
});
httpServer.listen(cfg.httpPort, function () {
  console.log('Redirect to HTTPS (HTTP) on port ' + cfg.httpPort);
});

let stopping = false;
async function shutdown() {
  if (stopping) return;
  stopping = true;
  console.log('Shutting down...');
  fs.unwatchFile(certPath);
  httpsServer.close();
  httpServer.close();
  await sessions.closeAll();
  process.exit(0);
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
