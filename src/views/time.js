'use strict';

// Date and time labels. Times are in the server's time zone.

function pad(n) {
  return n < 10 ? '0' + n : String(n);
}

function clock(d) {
  return pad(d.getHours()) + ':' + pad(d.getMinutes());
}

// "14:05" today, "30.11" this year, "30.11.25" before.
function shortLabel(unix) {
  if (!unix) return '';
  const d = new Date(unix * 1000);
  const now = new Date();
  if (d.toDateString() === now.toDateString()) return clock(d);
  return pad(d.getDate()) + '.' + pad(d.getMonth() + 1) +
    (d.getFullYear() === now.getFullYear() ? '' : '.' + String(d.getFullYear()).slice(2));
}

function timeOfDay(unix) {
  return unix ? clock(new Date(unix * 1000)) : '';
}

// "Today", "Yesterday" or "30.11.2026", for date separators in a chat.
function dayLabel(unix) {
  const d = new Date(unix * 1000);
  const today = new Date();
  const yesterday = new Date(today.getTime() - 24 * 3600 * 1000);
  if (d.toDateString() === today.toDateString()) return 'Today';
  if (d.toDateString() === yesterday.toDateString()) return 'Yesterday';
  return pad(d.getDate()) + '.' + pad(d.getMonth() + 1) + '.' + d.getFullYear();
}

function dayKey(unix) {
  return new Date(unix * 1000).toDateString();
}

module.exports = { shortLabel, timeOfDay, dayLabel, dayKey };
