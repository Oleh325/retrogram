/* Retrogram client script. ES3 ONLY: this has to run on Safari 4 (iOS 3).
   No let/const, arrow functions, forEach, JSON, classList or trailing commas.

   Keeps the element with id="live" up to date (chat list or chat messages):
   polls data-poll; the server answers 204 if nothing changed, or new markup
   (plus X-List-Version) to swap in.
   With data-stick="1" (chat page) the page starts at the bottom and stays
   there when new messages arrive, unless the user scrolled up to read. */
(function () {
  var live = document.getElementById('live');
  if (!live) {
    return;
  }

  var url = live.getAttribute('data-poll');
  var version = live.getAttribute('data-version');
  var stick = live.getAttribute('data-stick') === '1';
  var INTERVAL = stick ? 4000 : 5000;
  var busy = false;

  function pageHeight() {
    return Math.max(document.body.scrollHeight, document.documentElement.scrollHeight);
  }

  function scrollTop() {
    return window.pageYOffset || document.documentElement.scrollTop || document.body.scrollTop || 0;
  }

  function atBottom() {
    return scrollTop() + window.innerHeight >= pageHeight() - 80;
  }

  function toBottom() {
    window.scrollTo(0, pageHeight());
  }

  function schedule() {
    setTimeout(poll, INTERVAL);
  }

  function poll() {
    if (busy) {
      return;
    }
    busy = true;
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState !== 4) {
        return;
      }
      busy = false;
      if (xhr.status === 200) {
        var v = xhr.getResponseHeader('X-List-Version');
        var wasAtBottom = stick && atBottom();
        if (v) {
          version = v;
        }
        live.innerHTML = xhr.responseText;
        if (wasAtBottom) {
          toBottom();
        }
      } else if (xhr.status === 401 || xhr.status === 409) {
        // Instance locked or Telegram logged out: let the server decide where to go.
        window.location.href = '/';
        return;
      }
      schedule();
    };
    // The timestamp stops old Safari from caching GET responses.
    xhr.open('GET', url + '?v=' + encodeURIComponent(version) + '&t=' + new Date().getTime(), true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.send(null);
  }

  if (stick) {
    // The #bottom anchor already does this without JS; this covers old
    // Safari versions that drop the anchor after a redirect.
    toBottom();
    window.onload = toBottom;
  }
  schedule();
})();
