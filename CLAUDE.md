# Retrogram

A public Telegram web client for old iPhones. Telegram's own apps and
libraries need 64-bit devices, and every iPhone up to the iPhone 5 is 32-bit,
so the phone gets a thin web client instead and the server does the Telegram
work. Anyone can sign in with their own Telegram account; each visitor gets
their own session.

## Architecture (thin client)

- **Server:** Node + Express + [tdl](https://github.com/eilvelia/tdl) with
  `prebuilt-tdlib`. It holds one TDLib client per visitor session and
  renders HTML.
- **Browser:** gets server-rendered HTML. Telegram logic and data handling
  never run in the browser.
- **Updates:** the page polls the server with `XMLHttpRequest` (no WebSockets).
  Poll endpoints answer `204` when nothing changed, otherwise an **HTML
  fragment** to swap in with `innerHTML` (not JSON). `public/app.js` keeps
  the element with `id="live"` updated (`data-poll`, `data-version`;
  `data-stick="1"` keeps a chat scrolled to the bottom).
  - Versions come from `nextVersion()` in `src/telegram.js`: a per-process
    prefix plus a counter shared by all clients, so they never repeat.
  - The chat list has one version; each chat has its own messages version,
    bumped by new, edited, deleted and sent messages.
- **Chat page** (`/chat/:id`): 30 messages per page, oldest first.
  `?before=<id>` shows older pages, which aren't live. The newest page is
  live, calls `openChat` (the previous chat gets `closeChat`) and marks the
  shown messages as read. Sending is a plain form POST with a 303 redirect
  to `#bottom`. Message length (4096) and send rate (20/min per session) are
  checked on the server.
- **Sessions** (`src/sessions.js`): a random `rg_sid` cookie per visitor.
  TDLib data lives in `data/sessions/<key>/`, where key = HMAC(server secret,
  sid), so folder names can't be turned back into cookies. The secret is
  created on first start in `data/secret.key`.
  - A TDLib client starts only when a visitor submits a phone number.
  - Idle clients close after `IDLE_MINUTES` and reopen from disk on the next
    request, with no new login.
  - At most `MAX_ACTIVE` clients run at once. Logged-in idle ones are evicted
    first, mid-login ones never; when all slots are busy, visitors get 503.
  - Unfinished logins are deleted after 1 hour. Sessions unused for
    `SESSION_TTL_DAYS` are logged out and deleted.
  - "Log out" and "Start over" end the Telegram session, delete the folder
    and issue a new sid. A session terminated from another device is deleted too.
- **Routes** get the visitor's client with `sessions.getClient(req.rgSession)`
  and must never reach another session's data.
- **CSRF:** every POST except `/unlock` needs the per-session `_csrf` field
  (`req.rgSession.csrf`, rendered with `csrfField()` from `src/views/html.js`).
- **Optional instance password:** if `APP_PASSWORD` is set, the whole instance
  is invite-only (`src/appAuth.js`); if it's empty, it's open to everyone.

## Target devices

| Class  | Device            | Browser   | Role     |
|--------|-------------------|-----------|----------|
| `ios3` | iPhone 2G, iOS 3  | Safari 4  | Baseline: everything must work here |
| `ios6` | iPhone 4S, iOS 6  | Safari 6  | Enhanced |

- `src/platform.js` puts the class on `<html>` from the user agent: iPhone OS
  2–4 → `ios3`, everything else → `ios6`.
- Add `?force=ios3` (or `ios6`, `auto`) to any URL to override detection with
  a cookie, for example to test the iOS 3 layout on a desktop.
- Write base CSS for iOS 3 and put extras under `.ios6`.

## Hard rules for the browser side (`public/`, view markup)

**JavaScript is ES3 only** (Safari 4):
- `var` only: no `let`/`const`, arrow functions, classes, template literals,
  destructuring, default parameters or spread
- no `Array.prototype.forEach/map/filter/indexOf`, `Object.keys`,
  `Function.prototype.bind`, `String.prototype.trim`, `JSON`, `classList`,
  `dataset`, `addEventListener` options, Promises or `fetch`
- no trailing commas in object or array literals
- no reserved words as property names with dot access (`obj.class`,
  `obj['delete']` is fine)
- no build step and no frameworks: what is in `public/` is what ships

**iOS 3 layout rules:**
- no `position: fixed` (allowed only under `.ios6`)
- no scrolling inside panels (`overflow: scroll/auto`, `-webkit-overflow-scrolling`):
  the page itself scrolls
- light pages: aim for under 15 KB of HTML+CSS+JS per page; no images,
  avatars, web fonts or icon fonts
- every page must work with JavaScript off: forms are plain
  `<form method="post">` with full page loads and a 303 redirect after POST
- only CSS that Safari 4 understands in the base styles (prefixed `-webkit-`
  forms are fine)

**Server-side rendering:**
- views are plain functions returning strings, written with the `html`
  tagged template in `src/views/html.js`, which escapes every interpolated
  value; use `raw()` only for markup you built yourself
- send `Cache-Control: no-store` on dynamic pages; old Safari caches
  aggressively

## HTTPS

Users are expected to run **TLSFix** (a jailbreak tweak that gives iOS 3–9
modern TLS via OpenSSL 1.1.1), so the server requires TLS 1.2 or later by
default. TLSFix still uses the system trust store.

Two certificate modes:
- **Public certificate** (`TLS_CERT` / `TLS_KEY`, Let's Encrypt): the
  normal mode, also for local use. Phones need updated root certificates
  (ISRG Root X1) from tlsroot.litten.ca. The server reloads the certificate
  when the file changes.
  - Let's Encrypt needs a domain (no certificates for LAN IPs). Locally, a
    DNS name pointing at the LAN IP works, with a DNS-01 challenge (acme.sh
    `--dns dns_duckdns --keylength 2048 --server letsencrypt`).
- **Private CA** (fallback for development): `npm run certs` creates
  `data/certs/` (gitignored), and `/ca.crt` serves the CA but nothing links
  to it. Never ask users to install a private root: it could impersonate
  any site for them.
- `TLS_HOST` is the name the certificate is for. Landing page links and HTTP
  redirects always use it, never the Host header, so phones end up on the
  name that matches the certificate.
- The HTTP landing page only sends users to tlsroot.litten.ca (plus TLSFix)
  and then to Retrogram.

Rules for both:
- Use **RSA 2048 keys only, never ECDSA** (for Let's Encrypt:
  `certbot --key-type rsa`, chaining to ISRG Root X1, not X2): stock iOS 3/4
  can't verify ECDSA.
- Put the host in both the CN and the subjectAltName.
- The CA is reused when the server certificate is reissued, so phones don't
  need to reinstall it.
- Plain HTTP (`HTTP_PORT`) serves only the landing page (and the unlinked
  `/ca.crt` in private-CA mode). Everything else redirects to HTTPS.
- `TLS_LEGACY=1` also accepts TLS 1.0 with `AES128-SHA` and `@SECLEVEL=0`, for
  a stock phone without TLSFix. It's weak, so keep it off by default and
  never remove the option.

## Layout

```
src/server.js        Express app, routes, HTTPS + HTTP servers
src/config.js        env loading/validation
src/appAuth.js       optional APP_PASSWORD gate, cookie, lockout
src/sessions.js      visitor sessions: cookie, per-session TDLib clients, limits, cleanup
src/telegram.js      one tdl client: auth state machine, chat cache + version counter
src/platform.js      user agent -> ios3/ios6
src/version.js       app version from package.json
src/views/*.js       HTML rendering (content.js: message labels, time.js: date labels)
public/app.js        ES3 poller
public/style.css     base (iOS 3) + .ios6 styles
scripts/make-certs.js  private CA + server cert via system openssl
data/                sessions/, secret.key, certs/ (gitignored)
```

## Running

```
cp .env.example .env   # fill in TG_API_ID, TG_API_HASH, TLS_HOST, TLS_CERT/TLS_KEY (APP_PASSWORD optional)
npm install
npm start               # without TLS_CERT/TLS_KEY: run `npm run certs` first (private CA)
```

Then on each phone open `http://<TLS_HOST>:<HTTP_PORT>/`, install the
updated roots from tlsroot.litten.ca, and continue to HTTPS.

## Versioning

`X.Y.Z` in `package.json` (shown in the page footer and sent to Telegram as
the app version, via `src/version.js`):
- **X**: major release
- **Y**: new feature release (reset Z)
- **Z**: bugfixes and improvements

Bump the version with every change that ships. Commits that bump it say so,
e.g. "Release 0.1.0: chat view".

## README

`README.md` is the user-facing recap and local setup guide. Keep it current
in the same commit as the change: features, setup steps, configuration
table, the version line and the version history table.

## Security rules

- Never commit `.env` or `data/`; they hold users' Telegram sessions, the
  server secret and TLS keys.
- Never log phone numbers, codes, passwords, message text or session ids.
- Escape every value that comes from a user or from Telegram.
- Every new route goes after `sessions.attach` and the CSRF check, so it sits
  behind the gate when there is one. Poll endpoints return 401/409/503 instead
  of redirecting, so XHR never injects a full page.
- Everyone shares one `TG_API_ID`, and abuse can get it banned. Keep the
  per-IP login limit, and don't add bulk or automated sending features.
