/* Retrogram client script. ES3 ONLY: this has to run on Safari 4 (iOS 3).
   No let/const, arrow functions, forEach, JSON, classList or trailing commas.

   Polls the chat list. The server answers 204 if nothing changed, or the
   new list markup (plus X-List-Version) to swap in. */
(function () {
  var list = document.getElementById('chat-list');
  if (!list) {
    return;
  }

  var url = list.getAttribute('data-poll');
  var version = list.getAttribute('data-version');
  var INTERVAL = 5000;
  var busy = false;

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
        if (v) {
          version = v;
        }
        list.innerHTML = xhr.responseText;
      } else if (xhr.status === 401 || xhr.status === 409) {
        // App locked or Telegram logged out: let the server decide where to go.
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

  schedule();
})();
