/* Retrogram client script. ES3 ONLY: this has to run on Safari 4 (iOS 3).
   No let/const, arrow functions, forEach, JSON, classList or trailing commas.

   Keeps the element with id="live" up to date (chat list or chat messages):
   polls data-poll; the server answers 204 if nothing changed, or new markup
   (plus X-List-Version) to swap in.

   On a chat page (data-stick="1") it also:
   - starts at the bottom and stays there when messages arrive, unless the
     user scrolled up to read
   - adds older messages to the top of the list ("Older messages", or by
     scrolling within one screen of the top, so they're usually there before
     the user arrives), keeping the scroll position; the live list then
     covers everything from the oldest loaded message (data-oldest / since=).
     iOS only reports scrolling when a swipe ends, so this runs then.
   - sends messages without reloading the page (the keyboard's Go key sends)
   - shows the jump-to-latest button (#jump) when not at the bottom
   - never scrolls the page while the message box has focus: moving the
     page under the keyboard breaks iOS autocorrect (an accepted suggestion
     gets added after the word instead of replacing it)
   - marks <html> with "typing" while the message box has focus, so CSS can
     unfix the iOS 6 header (fixed elements jump around with the keyboard open) */
(function () {
  var live = document.getElementById('live');
  if (!live) {
    return;
  }

  var url = live.getAttribute('data-poll');
  var version = live.getAttribute('data-version');
  var stick = live.getAttribute('data-stick') === '1';
  var oldest = live.getAttribute('data-oldest') || '';
  var INTERVAL = stick ? 4000 : 5000;
  var timer = null;
  var busy = false;
  var again = false;
  var forceBottom = false;
  var typing = false;      // the message box has focus
  var bottomLater = false; // scroll to the bottom once typing stops
  var PENDING = /class="msg out pending"/;

  function byId(id) {
    return document.getElementById(id);
  }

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

  function now() {
    return new Date().getTime();
  }

  // GET or POST with the XHR marker header; done(xhr) when finished.
  function request(method, target, body, done) {
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState === 4) {
        done(xhr);
      }
    };
    xhr.open(method, target, true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    if (method === 'POST') {
      xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    }
    xhr.send(body);
  }

  // ---- jump to latest ----

  var jump = byId('jump');

  function updateJump() {
    if (jump) {
      jump.className = atBottom() ? 'jump' : 'jump show';
    }
  }

  function jumpToLatest() {
    toBottom();
    updateJump();
    return false;
  }

  if (jump) {
    jump.onclick = jumpToLatest;
  }
  if (byId('latest')) {
    byId('latest').onclick = jumpToLatest;
  }

  // ---- live updates ----

  // Swaps in a new list from the server (poll or send response).
  function applyList(xhr) {
    var v = xhr.getResponseHeader('X-List-Version');
    var keepBottom = forceBottom || (stick && atBottom());
    forceBottom = false;
    if (v) {
      version = v;
    }
    live.innerHTML = xhr.responseText;
    if (keepBottom) {
      if (typing) {
        bottomLater = true;
      } else {
        toBottom();
      }
    }
    updateJump();
  }

  // Polls again soon while one of our messages still shows "sending...".
  function schedule() {
    if (timer) {
      clearTimeout(timer);
    }
    timer = setTimeout(poll, PENDING.test(live.innerHTML) ? 1000 : INTERVAL);
  }

  function poll() {
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    var asked = oldest;
    var q = '?v=' + encodeURIComponent(version) + (asked ? '&since=' + encodeURIComponent(asked) : '') + '&t=' + now();
    request('GET', url + q, null, function (xhr) {
      busy = false;
      if (xhr.status === 200) {
        // If older messages were added meanwhile, this list is missing them.
        if (asked === oldest) {
          applyList(xhr);
        } else {
          again = true;
        }
      } else if (xhr.status === 401 || xhr.status === 409) {
        // Instance locked or Telegram logged out: let the server decide where to go.
        window.location.href = '/';
        return;
      }
      if (again) {
        again = false;
        poll();
        return;
      }
      schedule();
    });
  }

  // ---- older messages ----

  var olderWrap = byId('older-wrap');
  var olderLink = byId('older');
  var loadingOlder = false;

  function loadOlder() {
    if (loadingOlder || !olderLink || !oldest || olderWrap.style.display === 'none') {
      return false;
    }
    loadingOlder = true;
    olderLink.innerHTML = 'Loading...';
    request('GET', url + '?before=' + encodeURIComponent(oldest) + '&t=' + now(), null, function (xhr) {
      loadingOlder = false;
      olderLink.innerHTML = 'Older messages';
      if (xhr.status !== 200) {
        return;
      }
      var newOldest = xhr.getResponseHeader('X-Oldest');
      if (newOldest) {
        var lastDay = xhr.getResponseHeader('X-Last-Day');
        var first = live.getElementsByTagName('li')[0];
        var height = pageHeight();
        var top = scrollTop();
        // The list starts with a date line; drop it if the older messages end on that day.
        if (first && first.className === 'day' && first.getAttribute('data-day') === lastDay) {
          live.removeChild(first);
        }
        live.innerHTML = xhr.responseText + live.innerHTML;
        oldest = newOldest;
        olderLink.href = url.replace('/messages', '') + '?before=' + oldest;
        // Keep the same messages on screen.
        window.scrollTo(0, top + pageHeight() - height);
      }
      if (xhr.getResponseHeader('X-Has-More') !== '1') {
        olderWrap.style.display = 'none';
      }
    });
    return false;
  }

  if (olderLink) {
    olderLink.onclick = loadOlder;
  }

  if (stick) {
    window.onscroll = function () {
      updateJump();
      if (scrollTop() < window.innerHeight) {
        loadOlder();
      }
    };
  }

  // ---- sending ----

  var form = byId('compose');
  var input = byId('compose-text');
  var sendButton = byId('send');
  var sendError = byId('send-error');
  var sending = false;

  function showError(text) {
    sendError.innerHTML = '';
    sendError.appendChild(document.createTextNode(text));
    sendError.style.display = text ? 'block' : 'none';
  }

  if (stick && form && input) {
    var root = document.documentElement;
    input.onfocus = function () {
      typing = true;
      root.className += ' typing';
    };
    input.onblur = function () {
      typing = false;
      root.className = root.className.replace(/\s*\btyping\b/g, '');
      if (bottomLater) {
        bottomLater = false;
        toBottom();
        updateJump();
      }
    };
    form.onsubmit = function () {
      var text = input.value;
      if (sending || !/\S/.test(text)) {
        return false;
      }
      sending = true;
      sendButton.disabled = true;
      var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value) +
        '&text=' + encodeURIComponent(text) +
        (oldest ? '&since=' + encodeURIComponent(oldest) : '');
      request('POST', form.action, body, function (xhr) {
        sending = false;
        sendButton.disabled = false;
        if (xhr.status === 200) {
          input.value = '';
          showError('');
          forceBottom = true;
          applyList(xhr);
          // Sending is between words, so scrolling now is safe for autocorrect.
          if (bottomLater) {
            bottomLater = false;
            toBottom();
            updateJump();
          }
          schedule();
        } else if (xhr.status === 400) {
          showError(xhr.responseText || 'Could not send the message.');
        } else if (xhr.status === 0) {
          showError('Could not reach the server. Check your connection.');
        } else {
          showError('Could not send the message. Reload the page and try again.');
        }
      });
      return false;
    };
  }

  if (stick) {
    // The #bottom anchor already does this without JS; this covers old
    // Safari versions that drop the anchor after a redirect.
    toBottom();
    window.onload = function () {
      toBottom();
      updateJump();
    };
  }
  schedule();
})();
