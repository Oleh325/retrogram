'use strict';

// Display preferences, kept per device in cookies (Settings):
//   rg_theme  = 'dark'  -> dark theme
//   rg_photos = 'auto'  -> photos download by themselves (default: tap to load)
//   rg_archive = 'hidden' -> Archived chats is hidden above the chat list
// The middleware adds them to the page's <html> classes (res.locals.platform
// is used only as that class list): 'dark', 'autoload'. So pages render in
// the right theme from the start, and app.js sees 'autoload'.

const { parseCookies } = require('./cookies');

const PREFS = {
  theme: { cookie: 'rg_theme', on: 'dark' },
  photos: { cookie: 'rg_photos', on: 'auto' },
  archive: { cookie: 'rg_archive', on: 'hidden' }
};

function read(req) {
  const c = parseCookies(req);
  return {
    dark: c[PREFS.theme.cookie] === PREFS.theme.on,
    autoPhotos: c[PREFS.photos.cookie] === PREFS.photos.on,
    archiveHidden: c[PREFS.archive.cookie] === PREFS.archive.on
  };
}

function middleware(req, res, next) {
  const p = read(req);
  res.locals.prefs = p;
  res.locals.platform = (res.locals.platform || '') + (p.dark ? ' dark' : '') + (p.autoPhotos ? ' autoload' : '');
  next();
}

// Turns a preference ('theme', 'photos' or 'archive') on or off.
function set(res, name, on) {
  const pref = PREFS[name];
  if (!pref) return false;
  const expires = on ? new Date(Date.now() + 5 * 365 * 24 * 3600 * 1000).toUTCString() : 'Thu, 01 Jan 1970 00:00:00 GMT';
  res.append('Set-Cookie', pref.cookie + '=' + (on ? pref.on : '') + '; Path=/; Expires=' + expires + '; HttpOnly; Secure; SameSite=Lax');
  return true;
}

module.exports = { middleware, read, set };
