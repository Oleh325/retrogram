'use strict';

// Reads .env (if present) and validates environment variables.
// We parse .env ourselves instead of using Node's --env-file flags, which
// need newer Node versions, and to avoid a dotenv dependency.

const fs = require('node:fs');
const path = require('node:path');

// Supports KEY=value, # comments, optional `export `, and '...' or "..." quotes.
// Variables already set in the environment win over .env.
function loadDotEnv(file) {
  let text;
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (e) {
    if (e.code === 'ENOENT') return;
    throw e;
  }
  text.split(/\r?\n/).forEach(function (line) {
    const m = /^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/.exec(line);
    if (!m) return;
    let val = m[2];
    const q = val.charAt(0);
    if ((q === '"' || q === "'") && val.length >= 2 && val.charAt(val.length - 1) === q) {
      val = val.slice(1, -1);
    } else {
      val = val.replace(/\s+#.*$/, '');
    }
    if (process.env[m[1]] === undefined) process.env[m[1]] = val;
  });
}

loadDotEnv(path.resolve(__dirname, '..', '.env'));

function fail(msg) {
  console.error('Config error: ' + msg + ' (see .env.example)');
  process.exit(1);
}

function required(name) {
  const v = process.env[name];
  if (v === undefined || v.trim() === '') fail(name + ' is not set');
  return v.trim();
}

function port(name, fallback) {
  const raw = process.env[name];
  if (raw === undefined || raw.trim() === '') return fallback;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < 1 || n > 65535) fail(name + ' must be a port number');
  return n;
}

function flag(name) {
  const v = (process.env[name] || '').trim().toLowerCase();
  return v === '1' || v === 'true' || v === 'yes';
}

function int(name, fallback, min) {
  const raw = process.env[name];
  if (raw === undefined || raw.trim() === '') return fallback;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < min) fail(name + ' must be an integer >= ' + min);
  return n;
}

const rootDir = path.resolve(__dirname, '..');
const dataDir = path.join(rootDir, 'data');

function load() {
  const apiId = Number(required('TG_API_ID'));
  if (!Number.isInteger(apiId) || apiId <= 0) fail('TG_API_ID must be a positive integer');

  // Optional: if set, the whole instance is behind this password (invite-only).
  const appPassword = (process.env.APP_PASSWORD || '').trim();
  if (appPassword && appPassword.length < 8) fail('APP_PASSWORD must be at least 8 characters (or empty for an open instance)');

  // Optional public certificate (e.g. Let's Encrypt, RSA key). Both or neither.
  const tlsCert = (process.env.TLS_CERT || '').trim();
  const tlsKey = (process.env.TLS_KEY || '').trim();
  if (!!tlsCert !== !!tlsKey) fail('set both TLS_CERT and TLS_KEY, or neither');

  return {
    apiId,
    apiHash: required('TG_API_HASH'),
    appPassword,
    port: port('PORT', 8443),
    httpPort: port('HTTP_PORT', 8080),
    tlsHost: (process.env.TLS_HOST || '').trim(),
    tlsLegacy: flag('TLS_LEGACY'),
    tlsCert: tlsCert ? path.resolve(rootDir, tlsCert) : '',
    tlsKey: tlsKey ? path.resolve(rootDir, tlsKey) : '',
    maxActive: int('MAX_ACTIVE', 20, 1),
    idleMinutes: int('IDLE_MINUTES', 10, 1),
    sessionTtlDays: int('SESSION_TTL_DAYS', 30, 1),
    loginsPerIpHour: int('LOGINS_PER_IP_HOUR', 10, 1),
    filesMaxMb: int('FILES_MAX_MB', 500, 10),
    // Media (0.8.0): the largest file that may be downloaded to play or
    // open, and the ffmpeg / ffprobe programs that convert it for iOS 6.
    mediaMaxMb: int('MEDIA_MAX_MB', 200, 1),
    // 1.4.4: 'apple' = Apple's emoji pictures (emoji-datasource-apple,
    // downloaded by the server at start, never part of Retrogram); else
    // Telegram's / Twemoji's.
    emojiSet: String(process.env.EMOJI_SET || '').trim().toLowerCase() === 'apple' ? 'apple' : '',
    // The largest video that may be sent (uploaded from the phone; it's
    // compressed on the server first). Telegram's own limit is 2 GB.
    sendVideoMaxMb: int('SEND_VIDEO_MAX_MB', 2000, 1),
    ffmpeg: (process.env.FFMPEG || '').trim() || 'ffmpeg',
    ffprobe: (process.env.FFPROBE || '').trim() || 'ffprobe',
    rootDir,
    dataDir,
    sessionsDir: path.join(dataDir, 'sessions'),
    legacyTdlibDir: path.join(dataDir, 'tdlib'),
    certDir: path.join(dataDir, 'certs')
  };
}

module.exports = { load, rootDir, dataDir };
