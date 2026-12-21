'use strict';

// The page class on <html>: always 'ios6' (1.18.2). Until then iPhone OS
// 2-4 got 'ios3' (Safari 4 rules) and `?force=ios3|ios6|auto` picked one;
// iOS 3 support was paused in 2026 and its styles are gone, so the class
// only says which styles apply. It's kept as a class so the rules under
// `.ios6` stay as they are.

function middleware(req, res, next) {
  res.locals.platform = 'ios6';
  next();
}

module.exports = { middleware };
