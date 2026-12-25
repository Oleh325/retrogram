/* Retrogram client script, for iOS 6 Safari: ES5 (no let/const, arrow
   functions, Promises or fetch).

   Keeps the element with id="live" up to date (chat list or chat messages):
   polls data-poll; the server answers 204 if nothing changed, or new markup
   (plus X-List-Version). Keyed rows (data-key, the chat list) are updated
   one by one; page changes wait while a finger is on the screen.

   On a chat page (data-stick="1") it also:
   - starts at the bottom and stays there when messages arrive, unless the
     user scrolled up to read
   - adds older messages to the top of the list ("Older messages", or by
     scrolling up until only 25 loaded messages are left above the screen;
     only the new batch is inserted, never while a finger is on the screen), keeping the scroll position; the live list then
     covers everything from the oldest loaded message (data-oldest / since=).
     iOS only reports scrolling when a swipe ends, so this runs then.
   - sends messages without reloading the page (the keyboard's Go key sends)
   - shows the jump-to-latest button (#jump) when not at the bottom
   - while the message box has focus, <html> gets "typing": the send bar
     is then a normal block at the end of the page instead of fixed (iOS 6
     places fixed elements unpredictably with the keyboard open), so being
     at the bottom of the page means the bar is just above the keyboard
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
  // Opened at a message (data-around): no live updates, no sticking to the
  // bottom; the page scrolls to that message, and ↓ goes to the latest page.
  var around = live.getAttribute('data-around') || '';
  var chatUrl = url ? url.replace(/\/messages$/, '') : '';
  // A forum topic or a post's comments ('topic=5', 'thread=..&from=..'):
  // added to every request and link of the page.
  var thread = live.getAttribute('data-thread') || '';
  var pageUrl = chatUrl + (thread ? '?' + thread : '');
  // People picked from the @ suggestions without a @username (1.4.1): their
  // first name goes in the box, and their ids go with the message
  // (`mentions`), so the server makes the names mentions of them.
  var mentionIds = [];
  var oldest = live.getAttribute('data-oldest') || '';
  var INTERVAL = stick ? 4000 : 5000;
  var timer = null;
  var busy = false;
  var again = false;
  var forceBottom = false;
  var typing = false;      // the message box has focus
  // Our own scrolling (keeping messages in place after changes) also fires
  // scroll events. They must never count as the user scrolling up.
  var lastTop = 0;
  var ignoreScrollUntil = 0;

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

  // Scrolls without it counting as the user scrolling.
  function scrollToQuietly(y) {
    ignoreScrollUntil = now() + 500;
    window.scrollTo(0, y);
    lastTop = scrollTop();
  }

  function toBottom() {
    scrollToQuietly(pageHeight());
  }

  function now() {
    return new Date().getTime();
  }

  // Adds query parameters to a URL that may already have some.
  function withQuery(u, q) {
    return u + (u.indexOf('?') === -1 ? '?' : '&') + q;
  }

  // The "Unread messages" line stays where it was put when the page opened:
  // polls and sends tell the server where (data-unread).
  var unreadAfter = live.getAttribute('data-unread') || '';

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

  // ---- finger on the screen ----
  // Page changes wait until the finger is lifted: changing the page (and
  // correcting the scroll position) mid-swipe interrupts scrolling on iOS 6.
  var touching = false;
  var afterTouch = [];

  function whenNotTouching(fn) {
    if (touching) {
      afterTouch.push(fn);
    } else {
      fn();
    }
  }

  var lastTouchAt = 0; // when a finger last touched or left the page
  document.addEventListener('touchstart', function () {
    touching = true;
    lastTouchAt = now();
  }, false);

  function touchEnded() {
    touching = false;
    lastTouchAt = now();
    var queue = afterTouch;
    afterTouch = [];
    setTimeout(function () {
      queue.forEach(function (fn) { fn(); });
    }, 0);
  }
  document.addEventListener('touchend', touchEnded, false);
  document.addEventListener('touchcancel', touchEnded, false);

  // ---- updating the list ----

  function elementChildren(node) {
    var out = [];
    for (var n = node.firstChild; n; n = n.nextSibling) {
      if (n.nodeType === 1) {
        out.push(n);
      }
    }
    return out;
  }

  // Puts new markup into the live list. Rows with data-key (the chat list)
  // are matched by key: unchanged rows stay as they are, changed rows are
  // swapped, and rows move when the order changes. Only what changed is
  // redrawn, which keeps scrolling smooth. Lists without keys are replaced.
  // Rows with data-sig (a fingerprint from the server) compare by it;
  // comparing innerHTML means serializing both rows, which is slow.
  function sameRow(a, b) {
    var sa = a.getAttribute('data-sig');
    var sb = b.getAttribute('data-sig');
    if (sa && sb) {
      return sa === sb;
    }
    return a.className === b.className && a.innerHTML === b.innerHTML;
  }

  function patchList(markup) {
    var holder = document.createElement('ul');
    holder.innerHTML = markup;
    var rows = elementChildren(holder);
    var keyed = rows.length > 0 && rows.every(function (r) { return r.hasAttribute('data-key'); });
    if (!keyed) {
      live.innerHTML = markup;
      return;
    }
    var current = {};
    elementChildren(live).forEach(function (r) {
      if (r.hasAttribute('data-key')) {
        current[r.getAttribute('data-key')] = r;
      }
    });
    rows.forEach(function (row, i) {
      var old = current[row.getAttribute('data-key')];
      var wanted = old && sameRow(old, row) ? old : row;
      var at = live.children[i];
      if (at !== wanted) {
        live.insertBefore(wanted, at || null);
      }
    });
    // Rows that were replaced or are gone have moved past the end.
    while (live.children.length > rows.length) {
      live.removeChild(live.lastElementChild);
    }
  }

  // ---- jump to latest ----

  var jump = byId('jump');

  // The way back through replies (0.9.4): jumping from a message to the one
  // it replies to remembers where from; the ↓ button then goes back the
  // same way (3 -> 2 -> 1) before going to the latest. Carried to pages
  // opened at a message as ?trail=1,2 (message ids, oldest step first).
  var trail = (function () {
    var m = /[?&]trail=([0-9,]+)/.exec(window.location.search);
    return m ? m[1].split(',').filter(function (x) { return x; }).slice(-20) : [];
  })();

  function updateJump() {
    if (!jump) {
      return;
    }
    if (around || newest || trail.length) {
      jump.className = 'jump show';
    } else {
      jump.className = atBottom() ? 'jump' : 'jump show';
    }
    placeButtons();
  }

  // Smooth scroll to the bottom (about 300 ms, easing out).
  function jumpToLatest() {
    var start = scrollTop();
    var began = now();
    var step = setInterval(function () {
      var t = Math.min(1, (now() - began) / 300);
      var target = pageHeight() - window.innerHeight;
      window.scrollTo(0, start + (target - start) * (1 - Math.pow(1 - t, 3)));
      if (t >= 1) {
        clearInterval(step);
        toBottom();
        updateJump();
      }
    }, 16);
    return false;
  }

  // The ↓ button: back along the trail of replies first, then the latest
  // (a page that isn't live follows its link to the latest page).
  function jumpToBack() {
    if (trail.length) {
      var id = trail.pop();
      var el = findMessage(id);
      if (el) {
        showMessage(el);
        updateJump();
      } else {
        window.location.href = chatUrl + '?at=' + id + (trail.length ? '&trail=' + trail.join(',') : '') +
          (thread ? '&' + thread : '');
      }
      return false;
    }
    if (around || newest) {
      return true;
    }
    return jumpToLatest();
  }

  if (jump) {
    jump.onclick = jumpToBack;
  }

  // ---- live updates ----

  // Swaps in a new list from the server (poll or send response).
  function applyList(xhr) {
    var v = xhr.getResponseHeader('X-List-Version');
    var status = xhr.getResponseHeader('X-Chat-Status');
    if (status !== null && byId('chat-status')) {
      byId('chat-status').textContent = decodeURIComponent(status);
      // No second line (e.g. Saved Messages): the title is centered.
      var h1 = byId('chat-status').parentNode;
      if (h1.nodeName !== 'H1') {
        h1 = h1.parentNode; // inside the link to the chat's info
      }
      h1.className = 'with-sub' + (status ? '' : ' no-sub');
    }
    var mentions = xhr.getResponseHeader('X-Mentions');
    if (mentions !== null && byId('mention-jump')) {
      byId('mention-jump').className = 'mention-jump' + (Number(mentions) > 0 ? ' show' : '');
    }
    var scheduled = xhr.getResponseHeader('X-Scheduled');
    if (scheduled !== null && byId('scheduled-link')) {
      var n = Number(scheduled);
      byId('scheduled-link').style.display = n > 0 ? '' : 'none';
      byId('scheduled-count').textContent = n === 1 ? '1 scheduled message' : n + ' scheduled messages';
      fitSpacer();
    }
    var reacts = xhr.getResponseHeader('X-Reactions');
    if (reacts !== null && byId('reaction-jump')) {
      byId('reaction-jump').className = 'reaction-jump' + (Number(reacts) > 0 ? ' show' : '');
      placeButtons();
    }
    if (listCount && xhr.getResponseHeader('X-Has-More') !== null) {
      listMore = xhr.getResponseHeader('X-Has-More') === '1';
    }
    var keepBottom = forceBottom || (stick && atBottom());
    forceBottom = false;
    if (v) {
      version = v;
    }
    // Keep the messages the user is reading in place, even if things above
    // them change (e.g. grouping redone after older messages were added).
    var fromBottom = pageHeight() - scrollTop();
    patchList(xhr.responseText);
    if (typing) {
      fitTyping();
    }
    if (keepBottom) {
      // Also while typing: the send bar is then part of the page (see
      // .typing in style.css), so following new messages keeps it in view.
      toBottom();
    } else if (stick) {
      scrollToQuietly(pageHeight() - fromBottom);
    }
    if (stick) {
      restorePhotos();
      afterView();
    }
    // Comments: the "Comments" divider only once there's a comment (until
    // then the list just says "No comments yet.").
    if (byId('thread-start')) {
      byId('thread-start').style.display = live.querySelector('li.msg') ? '' : 'none';
    }
    updateJump();
  }

  // Polls again soon while one of our messages still shows "sending...".
  function schedule() {
    if (timer) {
      clearTimeout(timer);
    }
    timer = setTimeout(poll, live.querySelector('.msg.pending') ? 1000 : INTERVAL);
  }

  function poll() {
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    var asked = oldest;
    var askedCount = listCount;
    var q = 'v=' + encodeURIComponent(version) + (asked ? '&since=' + encodeURIComponent(asked) : '') +
      (listCount ? '&n=' + listCount : '') + (unreadAfter ? '&unread=' + unreadAfter : '') +
      (thread ? '&' + thread : '') + '&t=' + now();
    request('GET', withQuery(url, q), null, function (xhr) {
      busy = false;
      if (xhr.status === 200) {
        whenNotTouching(function () {
          // If older messages (or more chats) were added meanwhile, this
          // list is missing them: ask again.
          if (asked === oldest && askedCount === listCount) {
            applyList(xhr);
          } else {
            poll();
          }
        });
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

  // ---- chat list: more chats, search, sidebar ----
  // The chat list shows data-count chats. Scrolling near the bottom fetches
  // the next batch (/chats/list?from=<shown>) and appends just those rows,
  // with a "Loading chats..." row meanwhile. Live updates then cover the
  // whole list (n=listCount).
  var listCount = !stick && live.getAttribute('data-count') ? Number(live.getAttribute('data-count')) : 0;
  var listMore = live.getAttribute('data-more') === '1';
  var loadingMoreChats = false;

  function loadMoreChats() {
    if (!listCount || !listMore || loadingMoreChats) {
      return;
    }
    loadingMoreChats = true;
    var spinner = document.createElement('li');
    spinner.className = 'loading-more';
    spinner.innerHTML = '<span class="spinner"></span>Loading chats...';
    live.appendChild(spinner);
    request('GET', withQuery(url, 'from=' + listCount + '&t=' + now()), null, function (xhr) {
      whenNotTouching(function () {
        if (spinner.parentNode) {
          spinner.parentNode.removeChild(spinner);
        }
        loadingMoreChats = false;
        if (xhr.status !== 200) {
          return;
        }
        listMore = xhr.getResponseHeader('X-Has-More') === '1';
        var holder = document.createElement('ul');
        holder.innerHTML = xhr.responseText;
        var rows = elementChildren(holder);
        rows.forEach(function (row) {
          // A live update may have added it already.
          var key = row.getAttribute('data-key');
          if (!key || !live.querySelector('li[data-key="' + key + '"]')) {
            live.appendChild(row);
          }
        });
        listCount = elementChildren(live).length;
      });
    });
  }

  var results = byId('search-results');
  var searchInput = byId('search-input');
  var searchTimer = null;
  var searchAsked = '';

  function showResults(on) {
    results.style.display = on ? 'block' : 'none';
    live.style.display = on ? 'none' : 'block';
  }

  function search(query) {
    searchAsked = query;
    if (!query) {
      results.innerHTML = '';
      showResults(false);
      return;
    }
    request('GET', '/search?q=' + encodeURIComponent(query) + '&t=' + now(), null, function (xhr) {
      if (xhr.status !== 200 || searchAsked !== query) {
        return; // failed, or the user typed on meanwhile
      }
      results.innerHTML = xhr.responseText;
      showResults(true);
    });
  }

  if (results && searchInput) {
    var searchForm = byId('search-form');
    // Cancel shows while searching (like iOS).
    searchInput.addEventListener('focus', function () {
      searchForm.classList.add('active');
    }, false);
    // Search as you type, after a short pause.
    searchInput.addEventListener('input', function () {
      clearTimeout(searchTimer);
      var query = searchInput.value.replace(/^\s+|\s+$/g, '');
      searchTimer = setTimeout(function () {
        search(query);
      }, 350);
    }, false);
    // The keyboard's Search key: search now and put the keyboard away.
    byId('search-form').onsubmit = function () {
      clearTimeout(searchTimer);
      search(searchInput.value.replace(/^\s+|\s+$/g, ''));
      searchInput.blur();
      return false;
    };
    byId('search-cancel').onclick = function () {
      clearTimeout(searchTimer);
      searchInput.value = '';
      searchInput.blur();
      searchForm.classList.remove('active');
      search('');
      return false;
    };
    // "More results": the next page of messages, in place of the link.
    results.addEventListener('click', function (e) {
      var link = e.target;
      if (!link.getAttribute || !link.getAttribute('data-offset')) {
        return;
      }
      e.preventDefault();
      var item = link.parentNode;
      link.textContent = 'Loading...';
      request('GET', '/search?q=' + encodeURIComponent(searchAsked) + '&offset=' +
        encodeURIComponent(link.getAttribute('data-offset')) + '&t=' + now(), null, function (xhr) {
        if (xhr.status !== 200) {
          link.textContent = 'More results';
          return;
        }
        var holder = document.createElement('ul');
        holder.innerHTML = xhr.responseText;
        while (holder.firstChild) {
          item.parentNode.insertBefore(holder.firstChild, item);
        }
        item.parentNode.removeChild(item);
      });
    }, false);
  }

  // Folder tabs scroll sideways: start with the open folder in view.
  var tabs = document.querySelector('.folder-tabs');
  var tabOn = tabs && tabs.querySelector('a.on');
  if (tabOn && tabOn.offsetLeft + tabOn.offsetWidth > tabs.clientWidth) {
    tabs.scrollLeft = tabOn.offsetLeft - 40;
  }

  // Back from a chat (0.9.6: /chats?at=<chat>, data-at): the list opens
  // with that chat about a third of the way down the screen, not at the
  // top. Again once the page has loaded (pictures change the heights).
  var listAt = listCount ? live.getAttribute('data-at') : '';
  if (listAt) {
    var toListAt = function () {
      var row = live.querySelector('li[data-key="' + listAt + '"]');
      if (row) {
        scrollToQuietly(Math.max(0, pageTopOf(row) - Math.round(window.innerHeight / 3)));
      }
    };
    toListAt();
    window.addEventListener('load', toListAt, false);
  }

  // The chat list's title scrolls the list to the top (0.9.4), smoothly,
  // like a tap on the status bar. It's a handler of its own, so the tap
  // belongs to the header: without one, iOS 6 sometimes passed it through
  // to the chat row under the header and opened that chat.
  var listTitle = listCount ? document.querySelector('#header h1') : null;
  if (listTitle) {
    listTitle.addEventListener('click', function (e) {
      e.preventDefault();
      var start = scrollTop();
      var began = now();
      var step = setInterval(function () {
        var t = Math.min(1, (now() - began) / 300);
        window.scrollTo(0, start * Math.pow(1 - t, 3));
        if (t >= 1) {
          clearInterval(step);
        }
      }, 16);
    }, false);
    // A tap (not a swipe that started on the header): handled here, with no
    // click left to go through to what's under the header.
    var titleTouch = null;
    listTitle.addEventListener('touchstart', function (e) {
      titleTouch = e.touches.length === 1 ? { x: e.touches[0].clientX, y: e.touches[0].clientY } : null;
    }, false);
    listTitle.addEventListener('touchmove', function (e) {
      if (titleTouch && (Math.abs(e.touches[0].clientX - titleTouch.x) > 10 || Math.abs(e.touches[0].clientY - titleTouch.y) > 10)) {
        titleTouch = null;
      }
    }, false);
    listTitle.addEventListener('touchend', function (e) {
      if (titleTouch) {
        e.preventDefault();
        listTitle.click();
      }
      titleTouch = null;
    }, false);
  }

  // The sidebar (menu): ☰ slides it in, tapping beside it closes it.
  var menuButton = byId('menu-button');
  if (menuButton && byId('sidebar')) {
    menuButton.onclick = function () {
      document.body.classList.add('sidebar-open');
      return false;
    };
    byId('sidebar-backdrop').onclick = function () {
      document.body.classList.remove('sidebar-open');
    };
    // Scrolling the sidebar mustn't scroll the chat list behind it. iOS 6
    // passes a scroll on to the page once the sidebar is at its top or
    // bottom, so it's never left exactly there; and when the sidebar has
    // nothing to scroll, moves are cancelled.
    var side = byId('sidebar');
    byId('sidebar-backdrop').addEventListener('touchmove', function (e) {
      e.preventDefault();
    }, false);
    side.addEventListener('touchstart', function () {
      var max = side.scrollHeight - side.clientHeight;
      if (max > 0) {
        if (side.scrollTop <= 0) {
          side.scrollTop = 1;
        } else if (side.scrollTop >= max) {
          side.scrollTop = max - 1;
        }
      }
    }, false);
    side.addEventListener('touchmove', function (e) {
      if (side.scrollHeight - side.clientHeight <= 0) {
        e.preventDefault();
      }
    }, false);
  }

  if (listCount) {
    window.onscroll = function () {
      closeArchiveOnScroll();
      // Near the bottom (within two screens): load more chats.
      if (pageHeight() - scrollTop() - window.innerHeight < window.innerHeight * 2) {
        loadMoreChats();
      }
    };
  }

  // ---- older messages ----

  var olderWrap = byId('older-wrap');
  var olderLink = byId('older');
  var loadingOlder = false;

  function firstElement(node) {
    var n = node.firstChild;
    while (n && n.nodeType !== 1) {
      n = n.nextSibling;
    }
    return n;
  }

  // Adds an older batch to the top of the list. Only the new messages are
  // parsed and inserted (no rebuild of the whole list), and the server has
  // already rendered the join correctly:
  //   X-Last-Day  the date line at the top of the list is dropped if the batch
  //               ends on that day (the batch has its own date line)
  //   X-Attach    the top message continues the batch's last group, so it
  //               loses its "first" look (gap and sender name)
  function insertOlder(xhr) {
    var holder = document.createElement('ul');
    holder.innerHTML = xhr.responseText;
    var height = pageHeight();
    var top = scrollTop();

    var first = firstElement(live);
    if (first && first.className === 'day' && first.getAttribute('data-day') === xhr.getResponseHeader('X-Last-Day')) {
      live.removeChild(first);
      first = firstElement(live);
    }
    if (xhr.getResponseHeader('X-Attach') === '1' && first && first.classList.contains('msg')) {
      first.classList.remove('first');
      var from = first.querySelector('.from');
      if (from) {
        from.parentNode.removeChild(from);
      }
    }

    var batch = document.createDocumentFragment();
    while (holder.firstChild) {
      batch.appendChild(holder.firstChild);
    }
    live.insertBefore(batch, live.firstChild);

    oldest = xhr.getResponseHeader('X-Oldest');
    olderLink.href = chatUrl + '?before=' + oldest + (thread ? '&' + thread : '');
    // Keep the same messages on screen. (iOS 6 redraws the screen for this,
    // so the chat flickers once; reserving room above didn't help, 0.9.1.)
    scrollToQuietly(top + pageHeight() - height);
    restorePhotos();
    afterView();
  }

  // Older messages load when the user has scrolled up so far that only
  // LOAD_WHEN_LEFT loaded messages are left above the screen: the
  // LOAD_WHEN_LEFT-th message from the top comes into view. After a batch is
  // added that message is far above again, so loading can't run away.
  var LOAD_WHEN_LEFT = 25;
  var noMore = false;

  var lastOlderAt = 0;

  // Position in the page, from the layout (offsetTop). Not
  // getBoundingClientRect(): iOS 6 can report it in page coordinates instead
  // of screen coordinates, which made the trigger fire forever.
  function pageBottomOf(el) {
    var y = el.offsetHeight;
    for (var n = el; n; n = n.offsetParent) {
      y += n.offsetTop;
    }
    return y;
  }

  function nearTop() {
    var msgs = live.getElementsByClassName('msg');
    if (msgs.length < LOAD_WHEN_LEFT) {
      return true;
    }
    return scrollTop() < pageBottomOf(msgs[LOAD_WHEN_LEFT - 1]);
  }

  function loadOlder() {
    // At most one batch per second, whatever triggers it.
    if (loadingOlder || noMore || !olderLink || !oldest || now() - lastOlderAt < 1000) {
      return false;
    }
    lastOlderAt = now();
    loadingOlder = true;
    olderLink.innerHTML = 'Loading...';
    request('GET', url + '?before=' + encodeURIComponent(oldest) + (thread ? '&' + thread : '') + '&t=' + now(), null, function (xhr) {
      if (xhr.status !== 200) {
        loadingOlder = false;
        olderLink.innerHTML = 'Older messages';
        return;
      }
      whenNotTouching(function () {
        if (xhr.getResponseHeader('X-Oldest')) {
          insertOlder(xhr);
        }
        if (xhr.getResponseHeader('X-Has-More') !== '1') {
          noMore = true;
          olderWrap.style.display = 'none';
        }
        loadingOlder = false;
        olderLink.innerHTML = 'Older messages';
      });
    });
    return false;
  }

  if (olderLink) {
    olderLink.onclick = loadOlder;
  }

  if (stick) {
    // Older messages load only when the user scrolled up to the trigger
    // point; our own scroll corrections (which only move down) don't count.
    window.onscroll = function () {
      var top = scrollTop();
      // iOS's own scroll-to-top (a tap on the status bar, which iOS 6 also
      // takes from taps on the header just below it, so a tap meant for the
      // chat's name scrolled up instead): a jump to the top with no finger
      // on the page for 3 s (a fling that glides to the top had one, and
      // its glide is shorter). Chats undo it; the chat list keeps it.
      if (top <= 5 && lastTop > 300 && !touching && now() - lastTouchAt > 3000 && now() >= ignoreScrollUntil) {
        scrollToQuietly(lastTop);
        updateJump();
        return;
      }
      var movedUp = top < lastTop;
      var movedDown = top > lastTop;
      lastTop = top;
      // At the bottom of a live chat the way back through replies is done.
      if (!around && !newest && atBottom()) {
        trail = [];
      }
      updateJump();
      afterView();
      if (now() < ignoreScrollUntil) {
        return;
      }
      if (movedUp && nearTop()) {
        loadOlder();
      }
      if (movedDown && nearBottom()) {
        loadNewer();
      }
    };
  }

  // ---- newer messages (0.9.4) ----
  // A page opened at an older message (or a post's comments from the first)
  // doesn't reach the newest message (data-newest): newer batches load when
  // the user scrolls down near the end, one at a time, at most one a
  // second, and go at the end of the list. With the newest loaded the page
  // goes live (polls), like a chat opened normally.
  var newest = live.getAttribute('data-newest') || '';
  var loadingNewer = false;
  var lastNewerAt = 0;

  function nearBottom() {
    return pageHeight() - scrollTop() - window.innerHeight < window.innerHeight * 1.5;
  }

  function appendNewer(xhr) {
    var holder = document.createElement('ul');
    holder.innerHTML = xhr.responseText;
    if (xhr.getResponseHeader('X-Attach') === '1') {
      // The first new message continues the page's last group: that one
      // loses its tail (and, in groups, its picture).
      var msgs = live.getElementsByClassName('msg');
      var lastMsg = msgs[msgs.length - 1];
      if (lastMsg) {
        lastMsg.classList.remove('last');
        var pic = lastMsg.querySelector('.sender-pic');
        if (pic) {
          pic.parentNode.removeChild(pic);
        }
      }
    }
    var batch = document.createDocumentFragment();
    while (holder.firstChild) {
      batch.appendChild(holder.firstChild);
    }
    live.appendChild(batch);
    restorePhotos();
    afterView();
  }

  // The page reached the newest message: live from now on.
  function goLive(v) {
    newest = '';
    around = '';
    if (v) {
      version = v;
    }
    var wrap = byId('latest-wrap');
    if (wrap) {
      wrap.parentNode.removeChild(wrap);
    }
    if (jump) {
      jump.onclick = jumpToBack;
    }
    updateJump();
    schedule();
  }

  function loadNewer() {
    if (!newest || loadingNewer || now() - lastNewerAt < 1000) {
      return;
    }
    lastNewerAt = now();
    loadingNewer = true;
    request('GET', url + '?after=' + encodeURIComponent(newest) + (thread ? '&' + thread : '') + '&t=' + now(), null, function (xhr) {
      if (xhr.status !== 200) {
        loadingNewer = false;
        return;
      }
      whenNotTouching(function () {
        appendNewer(xhr);
        newest = xhr.getResponseHeader('X-Newest') || newest;
        loadingNewer = false;
        if (xhr.getResponseHeader('X-Has-Newer') !== '1') {
          goLive(xhr.getResponseHeader('X-List-Version'));
        } else if (nearBottom()) {
          // A short batch: still at the end. Once more in a second (never
          // faster: loads mustn't run away).
          setTimeout(function () {
            if (nearBottom()) {
              loadNewer();
            }
          }, 1100);
        }
      });
    });
  }

  // ---- photos ----
  // Photos load only when their download button is tapped; tapping a loaded photo
  // opens the full-size version on a black screen. Loaded photos are
  // remembered, so they come back (from the phone's cache) after the list
  // is refreshed or older messages are added.
  var loadedPhotos = {};

  function findPhoto(node) {
    while (node && node !== document) {
      if (node.className && (' ' + node.className + ' ').indexOf(' photo ') !== -1) {
        return node;
      }
      node = node.parentNode;
    }
    return null;
  }

  // Loads a photo and shows it as the tile's background, cropped to fit
  // (iOS 6 has no object-fit, and an <img> would be stretched).
  function showPhoto(el) {
    if (el.classList.contains('spoiler')) {
      return;   // (1.13.0: not before a tap reveals it)
    }
    var src = el.getAttribute('data-src');
    if (el.getAttribute('data-shown') || !src) {
      return;
    }
    el.setAttribute('data-shown', '1');
    el.classList.add('loading');
    var img = new Image();
    img.onload = function () {
      el.style.backgroundImage = 'url(' + src + ')';
      el.classList.remove('loading');
      el.classList.add('loaded');
    };
    img.onerror = function () {
      el.classList.remove('loading');
      el.removeAttribute('data-shown');
    };
    img.src = src;
    loadedPhotos[src] = true;
  }

  // Settings > Auto-download photos (<html class="autoload">): photos load
  // by themselves when they come within about a screen of view, instead of
  // waiting for a tap. Far-away photos wait, to save data and memory.
  var autoPhotos = /\bautoload\b/.test(document.documentElement.className);

  // (Photos anywhere on the page: the post atop its comments is outside the
  // live list.)
  function autoLoadPhotos() {
    if (!autoPhotos) {
      return;
    }
    var top = scrollTop() - window.innerHeight;
    var bottom = scrollTop() + window.innerHeight * 2;
    Array.prototype.forEach.call(document.querySelectorAll('.photo'), function (el) {
      if (el.getAttribute('data-shown')) {
        return;
      }
      var y = 0;
      for (var n = el; n; n = n.offsetParent) {
        y += n.offsetTop;
      }
      if (y + el.offsetHeight > top && y < bottom) {
        showPhoto(el);
      }
    });
  }

  // Unread mentions of us are marked read once they've been on screen
  // (opening the chat doesn't mark them, so the @ button stays until then).
  function seenMentions() {
    var form = document.querySelector('input[name=_csrf]');
    if (!form || !chatUrl) {
      return;
    }
    var top = scrollTop();
    var bottom = top + window.innerHeight;
    var ids = [];
    Array.prototype.forEach.call(live.querySelectorAll('li[data-mention]'), function (el) {
      var y = pageTopOf(el);
      if (y + el.offsetHeight > top + 40 && y < bottom - 40) {
        el.removeAttribute('data-mention');
        ids.push(el.getAttribute('data-ids'));
      }
    });
    if (ids.length) {
      request('POST', chatUrl + '/seen' + (thread ? '?' + thread : ''), '_csrf=' + encodeURIComponent(form.value) +
        '&ids=' + encodeURIComponent(ids.join(',')), function () {});
    }
  }

  // After scrolling or a change to the list: what's in view now.
  // 1.13.0: photos and videos sent with a spoiler are covered until a tap
  // (which only reveals: the next one opens or plays). Revealed ones stay
  // revealed through refreshes (by message / media).
  var revealedSpoilers = {};

  function spoilerKey(el) {
    return el.getAttribute('data-media') || el.getAttribute('data-msg') || el.getAttribute('data-src') || '';
  }

  function unspoil(el) {
    el.classList.remove('spoiler');
    var cover = el.querySelector('.sp-cover');
    if (cover) {
      cover.parentNode.removeChild(cover);
    }
  }

  document.addEventListener('click', function (e) {
    for (var n = e.target; n && n !== document; n = n.parentNode) {
      if (n.classList && n.classList.contains('spoiler')) {
        e.preventDefault();
        e.stopPropagation();
        revealedSpoilers[spoilerKey(n)] = true;
        unspoil(n);
        if (n.classList.contains('photo') && !n.getAttribute('data-media')) {
          showPhoto(n);
        } else {
          refreshMedia();
        }
        return;
      }
    }
  }, true);

  function restoreSpoilers() {
    Array.prototype.forEach.call(document.querySelectorAll('.spoiler'), function (el) {
      if (revealedSpoilers[spoilerKey(el)]) {
        unspoil(el);
      }
    });
  }

  function afterView() {
    restoreSpoilers();
    autoLoadPhotos();
    seenMentions();
    refreshMedia();
    autoLoadMedia();
    playStickers();
  }

  // Video stickers (1.1.0) show a still picture and play (a GIF, data-anim)
  // only while they're on screen, at most STICKERS_PLAYING at a time: iOS 6
  // keeps every frame of a GIF in memory. The GIF is swapped in once it has
  // loaded, so there's no blank moment.
  function playStickers() {
    var STICKERS_PLAYING = 6; // (here: afterView can run before a var below it is set)
    var playing = 0;
    var near = [];
    Array.prototype.forEach.call(document.querySelectorAll('img[data-anim]'), function (img) {
      var on = img.getAttribute('data-playing');
      if (!inViewRange(img, 0.5)) {
        if (on) {
          img.src = img.getAttribute('data-still');
          img.removeAttribute('data-playing');
        }
        return;
      }
      if (on) {
        playing++;
      } else {
        near.push(img);
      }
    });
    near.forEach(function (img) {
      if (playing >= STICKERS_PLAYING || img.getAttribute('data-loading')) {
        return;
      }
      playing++;
      img.setAttribute('data-loading', '1');
      var gif = new Image();
      gif.onload = function () {
        img.removeAttribute('data-loading');
        if (!inViewRange(img, 0.5)) {
          return;
        }
        if (!img.getAttribute('data-still')) {
          img.setAttribute('data-still', img.getAttribute('src'));
        }
        img.src = gif.src;
        img.setAttribute('data-playing', '1');
      };
      gif.onerror = function () {
        img.removeAttribute('data-loading');
        img.removeAttribute('data-anim'); // stays still
      };
      gif.src = img.getAttribute('data-anim');
    });
  }

  // Settings > Auto-download media (data-auto on the list: Telegram's limits
  // for videos and for other files): media within about a screen of view
  // that's small enough downloads by itself, two at a time; GIFs then play
  // while they're in view (and stop when far away, to spare the 4S).
  var autoLimits = (live.getAttribute('data-auto') || '').split(',');
  var autoVideo = Number(autoLimits[0]) || 0;
  var autoOther = Number(autoLimits[1]) || 0;
  var autoBusy = 0;
  var autoGifs = {}; // url -> true: GIFs started by auto-download

  function inViewRange(el, screens) {
    var top = scrollTop() - window.innerHeight * screens;
    var bottom = scrollTop() + window.innerHeight * (1 + screens);
    var y = pageTopOf(el);
    return y + el.offsetHeight > top && y < bottom;
  }

  function autoLoadMedia() {
    if (!autoVideo && !autoOther) {
      return;
    }
    Array.prototype.forEach.call(document.querySelectorAll('[data-media][data-kind]'), function (el) {
      var url = el.getAttribute('data-media');
      var kind = el.getAttribute('data-kind');
      if (el.classList.contains('spoiler')) {
        return;
      }
      var visual = kind === 'video' || kind === 'note' || kind === 'gif';
      var limit = visual ? autoVideo : autoOther;
      var size = Number(el.getAttribute('data-size')) || 0;
      if (kind === 'gif' && autoGifs[url] && !inViewRange(el, 1)) {
        // Far away: stop it.
        delete autoGifs[url];
        delete playingGifs[url];
        stopGif(el);
        return;
      }
      if (!size || size > limit || !inViewRange(el, 1)) {
        return;
      }
      if (kind === 'gif') {
        if (playingGifs[url] || preparing[url] !== undefined || autoBusy >= 2 || !inViewRange(el, 0)) {
          return;
        }
      } else if (el.getAttribute('data-ready') || preparing[url] !== undefined || autoBusy >= 2) {
        return;
      }
      autoBusy++;
      prepareMedia(url, function (ok) {
        autoBusy--;
        if (ok && kind === 'gif') {
          autoGifs[url] = true;
          playingGifs[url] = true;
          refreshMedia();
        }
        autoLoadMedia();
      }, true);
    });
  }

  // Shows the photos loaded before on this page, and those already
  // downloaded on the server (data-cached: a tap or auto-download fetched
  // them earlier, maybe on another page), also with auto-download off.
  function restorePhotos() {
    Array.prototype.forEach.call(document.querySelectorAll('.photo'), function (el) {
      if (loadedPhotos[el.getAttribute('data-src')] || el.getAttribute('data-cached')) {
        showPhoto(el);
      }
    });
  }
  restorePhotos();

  // Full-screen viewer (public/viewer.js). With a message id (msgId), it also
  // loads the chat's photos around this one (/chat/:id/media), shows "N of
  // total" at the top and lets the user swipe to the previous (older) or next
  // (newer) photo.
  var mediaUrl = url ? url.replace(/\/messages$/, '/media') : '';

  function openViewer(src, msgId) {
    Retro.viewer({
      src: src,
      currentId: msgId ? Number(msgId) : 0,
      hold: msgId ? photoHold : null,
      // A photo seen in the viewer (also by swiping to it) is downloaded:
      // its tile in the chat shows it instead of the download button.
      onShow: function (id) {
        Array.prototype.forEach.call(document.querySelectorAll('.photo[data-msg="' + id + '"]'), showPhoto);
      },
      fetchAround: mediaUrl ? function (id, done) {
        request('GET', mediaUrl + '?at=' + encodeURIComponent(id) + '&t=' + now(), null, function (xhr) {
          var data = null;
          try {
            data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
          } catch (e) { /* ignore */ }
          done(data);
        });
      } : null
    });
  }

  // Holding a photo in the viewer (0.8.1): Save image, Go to message,
  // Reply and Delete, as far as Telegram allows them for its message (asked
  // like the bubble's action sheet). item: { id (the photo's message), full }.
  function photoHold(item, close) {
    mediaSheet(String(item.id), close, { label: 'Save image', url: item.full }, true);
    return null; // the sheet opens once Telegram has said what's allowed
  }

  // The menu of a photo or video (0.8.1, videos 0.9.3): Save (opens the
  // file: iOS 6 can't save from a page; for a photo, holding it there gives
  // Safari's Save Image), Go to message (in the viewer), and Reply / Delete
  // as far as Telegram allows them. close: closes the viewer (or nothing).
  function mediaSheet(id, close, save, goTo) {
    request('GET', chatUrl + '/msg/' + id + '?t=' + now(), null, function (xhr) {
      var p = null;
      try {
        p = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (e) { /* ignore */ }
      var buttons = save ? [{ label: save.label, run: function () {
        window.open(save.url);
      } }] : [];
      // A GIF (1.1.1): Add to / Remove from My GIFs.
      if (p && p.gif) {
        buttons.push({ label: p.gif.saved ? 'Remove from My GIFs' : 'Add to My GIFs', danger: p.gif.saved, run: function () {
          var csrfInput = document.querySelector('input[name=_csrf]');
          request('POST', '/stickers/gif', '_csrf=' + encodeURIComponent(csrfInput ? csrfInput.value : '') +
            '&chat=' + encodeURIComponent(chatUrl.split('/').pop()) + '&msg=' + id + '&on=' + (p.gif.saved ? '0' : '1'), function (xhr) {
            if (xhr.status !== 204) {
              alert(xhr.responseText || 'That didn\'t work. Try again.');
            } else {
              gifsStale = true; // the panel's GIF tab reloads when it opens
            }
          });
        } });
      }
      if (goTo) {
        buttons.push({ label: 'Go to message', run: function () {
          close();
          var el = findMessage(id);
          if (el) {
            showMessage(el);
          } else {
            window.location.href = chatUrl + '?at=' + id + (thread ? '&' + thread : '');
          }
        } });
      }
      if (p && p.reply && input) {
        buttons.push({ label: 'Reply', run: function () {
          close();
          setMode({ kind: 'reply', id: id, title: 'Reply to ' + p.name, text: p.preview });
          focusInput();
        } });
      }
      if (p && (p.deleteForMe || p.deleteForAll)) {
        buttons.push({ label: 'Delete', danger: true, run: function () {
          var gone = function (revoke) {
            return function () {
              close();
              deleteMessages(id, revoke);
            };
          };
          var choices = [];
          if (p.deleteForAll) {
            choices.push({ label: p.deleteForMe ? 'Delete for everyone' : 'Delete', danger: true, run: gone(true) });
          }
          if (p.deleteForMe) {
            choices.push({ label: p.deleteForAll ? 'Delete for me' : 'Delete', danger: true, run: gone(false) });
          }
          // After this sheet has closed (its button's click is still running).
          setTimeout(function () { Retro.sheet(choices); }, 0);
        } });
      }
      Retro.sheet(buttons);
    });
  }

  // Holding a video (or a video message) in the chat opens its menu; the
  // tap that ends the hold doesn't play it.
  if (stick && window.Retro) {
    var vidTimer = null;
    var vidStart = null;
    var vidHeld = false;
    document.addEventListener('touchstart', function (e) {
      clearTimeout(vidTimer);
      vidHeld = false;
      var el = e.touches.length === 1 ? findMedia(e.target) : null;
      var kind = el ? el.getAttribute('data-kind') : '';
      if (kind !== 'video' && kind !== 'note' && kind !== 'gif') {
        return;
      }
      vidStart = { x: e.touches[0].clientX, y: e.touches[0].clientY };
      vidTimer = setTimeout(function () {
        vidHeld = true;
        var url = el.getAttribute('data-media');
        // A GIF (1.1.1): My GIFs, Reply, Delete (no Save: it's a GIF).
        mediaSheet(url.split('/').pop(), function () {}, kind === 'gif' ? null : { label: 'Save video', url: url + '?page=1' }, false);
      }, 600);
    }, false);
    document.addEventListener('touchmove', function (e) {
      if (vidStart && (Math.abs(e.touches[0].clientX - vidStart.x) > 8 || Math.abs(e.touches[0].clientY - vidStart.y) > 8)) {
        clearTimeout(vidTimer);
      }
    }, false);
    document.addEventListener('touchend', function (e) {
      clearTimeout(vidTimer);
      if (vidHeld) {
        e.preventDefault();
      }
    }, false);
    document.addEventListener('click', function (e) {
      if (vidHeld) {
        vidHeld = false;
        e.preventDefault();
        e.stopPropagation();
      }
    }, true);
  }

  // ---- media: videos, GIFs, video messages, voice, music, files (0.8.0) ----
  // Items carry data-media (/media/<chat>/<msg>), data-kind and data-ready
  // (views/media.js). A tap on something not yet on the server downloads it
  // there first, with the progress on its button (/state); then:
  //   video, note  plays in iOS's player. iOS only starts playback from a
  //                tap, so a file that had to be downloaded first needs a
  //                second tap (like Telegram's download, then play)
  //   gif          loops in place (the server made it a real GIF)
  //   voice, audio plays in the bubble's player at once: the request waits
  //                on the server until the file is ready (?wait=1)
  //   file         opens (iOS's preview) once it's on the server
  // List refreshes replace changed rows, so state is kept by URL and put
  // back on the new elements (refreshMedia).
  var preparing = {};   // url -> progress text while downloading
  var playingGifs = {}; // url -> true
  var audio = null;     // the one audio element (voice and music)
  var audioUrl = '';    // what it plays

  function mediaItems(url) {
    return document.querySelectorAll('[data-media="' + url + '"]');
  }

  function findMedia(node) {
    while (node && node !== document) {
      if (node.getAttribute && node.getAttribute('data-media')) {
        return node;
      }
      node = node.parentNode;
    }
    return null;
  }

  function setPct(url, text) {
    Array.prototype.forEach.call(mediaItems(url), function (el) {
      var pct = el.querySelector('.pct');
      if (pct) {
        pct.textContent = text;
      }
      if (text) {
        el.classList.add('preparing');
      } else {
        el.classList.remove('preparing');
      }
    });
  }

  // Downloads (and converts) a file on the server, showing the progress;
  // done() when it's ready. quiet: no alert on errors (auto-download, the
  // next voice message).
  function prepareMedia(url, done, quiet) {
    if (preparing[url] !== undefined) {
      return;
    }
    preparing[url] = '...';
    setPct(url, preparing[url]);
    var ask = function () {
      request('GET', url + '/state?t=' + now(), null, function (xhr) {
        var st = null;
        try {
          st = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
        } catch (e) { /* ignore */ }
        if (!st || st.state === 'error') {
          delete preparing[url];
          setPct(url, '');
          if (!quiet) {
            alert(st && st.error ? st.error : 'This file isn\'t available.');
          } else {
            done(false);
          }
          return;
        }
        if (st.state === 'ready') {
          delete preparing[url];
          setPct(url, '');
          Array.prototype.forEach.call(mediaItems(url), function (el) {
            el.setAttribute('data-ready', '1');
          });
          done(true);
          return;
        }
        preparing[url] = st.state === 'converting' ? '...' : Math.round((st.progress || 0) * 100) + '%';
        setPct(url, preparing[url]);
        setTimeout(ask, 800);
      });
    };
    ask();
  }

  // Plays a video in iOS's player (fullscreen on the iPhone).
  function playVideo(url) {
    var v = document.createElement('video');
    v.className = 'media-video';
    v.setAttribute('controls', 'controls');
    v.src = url + '?wait=1';
    document.body.appendChild(v);
    var done = function () {
      v.pause();
      if (v.parentNode) {
        v.parentNode.removeChild(v);
      }
    };
    v.addEventListener('webkitendfullscreen', done, false);
    v.addEventListener('ended', function () {
      if (v.webkitExitFullscreen) {
        try {
          v.webkitExitFullscreen();
        } catch (e) { /* not fullscreen */ }
      }
      done();
    }, false);
    v.play();
  }

  function showGif(el, url) {
    el.style.backgroundImage = 'url(' + url + ')';
    el.classList.add('gif-playing');
  }

  function stopGif(el) {
    var thumb = el.getAttribute('data-thumb');
    el.style.backgroundImage = thumb && el.getAttribute('data-thumb-shown') ? 'url(' + thumb + ')' : '';
    el.classList.remove('gif-playing');
  }

  function fmtTime(s) {
    s = Math.max(0, Math.floor(s || 0));
    return Math.floor(s / 60) + ':' + (s % 60 < 10 ? '0' : '') + (s % 60);
  }

  // The player UI of the audio being played (or paused).
  function updatePlayer() {
    Array.prototype.forEach.call(document.querySelectorAll('.player'), function (el) {
      var mine = el.getAttribute('data-media') === audioUrl && audio;
      var fill = el.querySelector('.player-fill');
      var time = el.querySelector('.player-time');
      if (!mine) {
        el.classList.remove('playing');
        el.classList.remove('loading');
        fill.style.width = '0';
        time.textContent = time.getAttribute('data-duration');
        return;
      }
      if (audio.paused) {
        el.classList.remove('playing');
      } else {
        el.classList.add('playing');
      }
      var d = audio.duration;
      fill.style.width = d > 0 ? Math.min(100, audio.currentTime / d * 100) + '%' : '0';
      time.textContent = audio.currentTime > 0 || !audio.paused ? fmtTime(audio.currentTime) : time.getAttribute('data-duration');
    });
  }

  function setPlayerLoading(on) {
    Array.prototype.forEach.call(mediaItems(audioUrl), function (el) {
      if (on) {
        el.classList.add('loading');
      } else {
        el.classList.remove('loading');
      }
    });
  }

  function toggleAudio(url) {
    if (!audio) {
      audio = document.createElement('audio');
      audio.className = 'media-audio';
      document.body.appendChild(audio);
      audio.addEventListener('timeupdate', updatePlayer, false);
      audio.addEventListener('play', updatePlayer, false);
      audio.addEventListener('pause', updatePlayer, false);
      audio.addEventListener('playing', function () {
        setPlayerLoading(false);
        updatePlayer();
      }, false);
      // A voice message that played to its end goes on to the next voice
      // message below it, like Telegram (not after a pause or a stop).
      audio.addEventListener('ended', function () {
        var next = nextVoice(audioUrl);
        audioUrl = '';
        updatePlayer();
        if (next) {
          toggleAudio(next); // the same audio element: no new tap needed
        }
      }, false);
      audio.addEventListener('error', function () {
        setPlayerLoading(false);
        var failed = audioUrl;
        audioUrl = '';
        updatePlayer();
        // Ask why (too big, can't convert...).
        request('GET', failed + '/state?t=' + now(), null, function (xhr) {
          var st = null;
          try {
            st = JSON.parse(xhr.responseText);
          } catch (e) { /* ignore */ }
          alert(st && st.error ? st.error : 'This can\'t be played.');
        });
      }, false);
    }
    if (audioUrl === url) {
      if (audio.paused) {
        audio.play();
      } else {
        audio.pause();
      }
      return;
    }
    audio.pause();
    audioUrl = url;
    audio.src = url + '?wait=1';
    audio.play(); // from the tap: iOS allows it, and it waits for the file
    // 1.10.2: played here: listened (the sender sees it).
    var opened = /^\/media\/(-?\d+)\/(\d+)/.exec(url), csrfOpen = document.querySelector('input[name=_csrf]');
    if (opened && csrfOpen) {
      request('POST', '/chat/' + opened[1] + '/opened', '_csrf=' + encodeURIComponent(csrfOpen.value) + '&msg=' + opened[2], function () {});
    }
    setPlayerLoading(true);
    updatePlayer();
    // Get the next voice message ready meanwhile (it plays after this one).
    var following = mediaItems(url)[0] && mediaItems(url)[0].classList.contains('voice') ? nextVoice(url) : '';
    if (following && !mediaItems(following)[0].getAttribute('data-ready')) {
      prepareMedia(following, function () {}, true);
    }
    // Show the download progress meanwhile, if it isn't on the server yet.
    var el = mediaItems(url)[0];
    if (el && !el.getAttribute('data-ready')) {
      prepareMedia(url, function () {});
    }
  }

  // The voice message after this one on the page (its URL), or ''.
  function nextVoice(url) {
    var voices = document.querySelectorAll('#live .player.voice');
    for (var i = 0; i < voices.length - 1; i++) {
      if (voices[i].getAttribute('data-media') === url) {
        return voices[i + 1].getAttribute('data-media');
      }
    }
    return '';
  }

  // A tap on the progress bar of the playing audio: jump there.
  function seekAudio(el, e) {
    var bar = el.querySelector('.player-bar');
    var onBar = false;
    for (var t = e.target; t && t !== el; t = t.parentNode) {
      if (t === bar) {
        onBar = true;
      }
    }
    if (!onBar || !audio || el.getAttribute('data-media') !== audioUrl || !(audio.duration > 0)) {
      return false;
    }
    var x = 0;
    for (var n = bar; n; n = n.offsetParent) {
      x += n.offsetLeft;
    }
    var frac = (e.pageX - x) / bar.offsetWidth;
    if (frac < 0 || frac > 1) {
      return false;
    }
    audio.currentTime = frac * audio.duration;
    updatePlayer();
    return true;
  }

  // Previews of videos and GIFs (small JPEGs), and the state of what's
  // playing or downloading, on the current elements.
  function refreshMedia() {
    Array.prototype.forEach.call(document.querySelectorAll('.media-item[data-thumb]'), function (el) {
      var url = el.getAttribute('data-media');
      if (el.classList.contains('spoiler')) {
        return;
      }
      if (playingGifs[url]) {
        if (!el.classList.contains('gif-playing')) {
          showGif(el, url + '?wait=1');
        }
        return;
      }
      if (el.getAttribute('data-thumb-shown')) {
        return;
      }
      var thumb = el.getAttribute('data-thumb');
      var img = new Image();
      img.onload = function () {
        el.setAttribute('data-thumb-shown', '1');
        if (!el.classList.contains('gif-playing')) {
          el.style.backgroundImage = 'url(' + thumb + ')';
        }
      };
      img.src = thumb;
    });
    Object.keys(preparing).forEach(function (url) {
      setPct(url, preparing[url]);
    });
    if (audioUrl) {
      updatePlayer();
    }
  }

  if (stick) {
    document.addEventListener('click', function (e) {
      var el = findMedia(e.target);
      if (!el) {
        return;
      }
      var url = el.getAttribute('data-media');
      var kind = el.getAttribute('data-kind');
      var ready = !!el.getAttribute('data-ready');
      if (kind === 'file' && el.getAttribute('data-image')) {
        // 1.21.1: a picture sent as a file: the viewer, like a photo.
        e.preventDefault();
        Retro.viewer({ src: el.getAttribute('data-image') });
        return;
      }
      if (kind === 'file') {
        // Ready: the link opens it (a new page, iOS's preview).
        if (!ready) {
          e.preventDefault();
          prepareMedia(url, function () {});
        }
        return;
      }
      e.preventDefault();
      if (kind === 'voice' || kind === 'audio') {
        if (!seekAudio(el, e)) {
          toggleAudio(url);
        }
      } else if (kind === 'gif') {
        if (playingGifs[url]) {
          // Playing: open it bigger, like a photo (just this GIF, no
          // swiping to others). It keeps playing in the chat.
          // Holding it there: the GIF's menu (My GIFs, Reply, Delete).
          Retro.viewer({ src: url + '?wait=1', hold: function (item, close) {
            mediaSheet(url.split('/').pop(), close, null, false);
            return null;
          } });
        } else {
          // Also when it's downloaded: it may still need converting.
          prepareMedia(url, function () {
            playingGifs[url] = true;
            refreshMedia();
          });
        }
      } else if (ready) {
        playVideo(url);
      } else {
        prepareMedia(url, function () {});
      }
    }, false);
    refreshMedia();
  }

  if (stick) {
    document.addEventListener('click', function (e) {
      var el = findPhoto(e.target);
      if (!el || el.getAttribute('data-media')) {
        return;
      }
      e.preventDefault();
      // Each photo (also each tile of an album) loads on its own.
      if (!el.getAttribute('data-shown')) {
        showPhoto(el);
      } else if (el.classList.contains('loaded') && el.getAttribute('data-full')) {
        openViewer(el.getAttribute('data-full'), el.getAttribute('data-msg'));
      }
    }, false);
  }

  // ---- sending ----

  var form = byId('compose');
  var input = byId('compose-text');
  var sendButton = byId('send');
  var sendError = byId('send-error');
  var sending = false;

  // While typing, the send bar is the end of the page (.typing), and iOS
  // scrolls it to just above the keyboard only if the page is long enough
  // to scroll that far. In a short chat it stayed where the last message
  // ended, near the top of the screen (0.7.1). So the page is made at least
  // a screen tall with a filler above the messages, which also keeps them
  // next to the bar, like Telegram.
  var screenHeight = window.innerHeight;
  window.addEventListener('resize', function () {
    if (!typing) {
      screenHeight = window.innerHeight;
    }
  }, false);
  var typingFill = null;

  function fitTyping() {
    if (!typingFill) {
      typingFill = document.createElement('div');
      typingFill.id = 'typing-fill';
      live.parentNode.insertBefore(typingFill, live.parentNode.firstChild);
    }
    typingFill.style.height = '0';
    var end = byId('bottom');
    if (typing && end) {
      // (Not pageHeight(): the document is never shorter than the window.)
      var gap = screenHeight + 1 - pageTopOf(end);
      if (gap > 0) {
        typingFill.style.height = gap + 'px';
      }
    }
  }

  // The send bar changed height (reply strip, @ suggestions): while typing,
  // keep it just above the keyboard.
  function barResized() {
    fitSpacer();
    if (typing) {
      fitTyping();
      scrollToQuietly(pageHeight());
    }
  }

  // ---- scheduled messages (0.9.5) ----
  // Holding the send button (with something to send) offers to schedule it:
  // in an hour, tonight at 20:00, tomorrow at 9:00, or a time picked with
  // iOS's date and time picker. The time goes in the form's "schedule"
  // field (a unix time) and the message is sent as scheduled.
  var scheduleField = byId('compose-schedule');
  var scheduleRow = byId('schedule-row');

  function pad(n) {
    return (n < 10 ? '0' : '') + n;
  }

  // "today at 14:05", "tomorrow at 09:00", "12.03 at 09:00"
  function whenLabel(t) {
    var d = new Date(t * 1000);
    var today = new Date();
    var tomorrow = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1);
    var day = d.toDateString() === today.toDateString() ? 'today'
      : d.toDateString() === tomorrow.toDateString() ? 'tomorrow'
        : pad(d.getDate()) + '.' + pad(d.getMonth() + 1) + (d.getFullYear() !== today.getFullYear() ? '.' + d.getFullYear() : '');
    return day + ' at ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  function scheduleFor(t) {
    scheduleField.value = String(Math.floor(t / 1000));
    scheduleRow.style.display = 'none';
    barResized();
    form.onsubmit();
  }

  function showScheduleRow() {
    var at = new Date(now() + 3600000);
    // datetime-local wants local time as YYYY-MM-DDTHH:MM
    byId('schedule-at').value = at.getFullYear() + '-' + pad(at.getMonth() + 1) + '-' + pad(at.getDate()) +
      'T' + pad(at.getHours()) + ':' + pad(at.getMinutes());
    scheduleRow.style.display = 'block';
    barResized();
  }

  function scheduleSheet() {
    var d = new Date();
    var buttons = [{ label: 'In 1 hour', run: function () { scheduleFor(now() + 3600000); } }];
    if (d.getHours() < 19) {
      buttons.push({ label: 'Tonight at 20:00', run: function () {
        scheduleFor(new Date(d.getFullYear(), d.getMonth(), d.getDate(), 20, 0).getTime());
      } });
    }
    buttons.push({ label: 'Tomorrow at 9:00', run: function () {
      scheduleFor(new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 9, 0).getTime());
    } });
    buttons.push({ label: 'Choose a time...', run: showScheduleRow });
    Retro.sheet(buttons);
  }

  // The time picker's value ("2026-12-04T09:30", local time; iOS's picker
  // fills it in) as a unix time in ms, or 0.
  function pickedTime() {
    var m = /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)/.exec(byId('schedule-at').value || '');
    return m ? new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]).getTime() : 0;
  }

  function schedulePicking() {
    return !!(scheduleRow && scheduleRow.style.display !== 'none');
  }

  // The send button (1.0.0) works on touchend, with touchstart's default
  // stopped: the message box keeps its focus, so sending never closes the
  // keyboard. (A tap that took the focus away unfixed the send bar while
  // the finger was on it: the bar jumped and the tap missed, mostly with a
  // reply strip.) It also keeps iOS from selecting the bar on a hold
  // ("Copy / Copy All"). Holding it (with something to send) schedules.
  if (form && input && sendButton) {
    var sendTimer = null;
    var sendHeld = false;
    var sendMoved = false;
    var sendX = 0;
    var sendY = 0;
    sendButton.addEventListener('touchstart', function (e) {
      e.preventDefault();
      sendHeld = false;
      sendMoved = false;
      sendX = e.touches[0].clientX;
      sendY = e.touches[0].clientY;
      clearTimeout(sendTimer);
      if (!scheduleField || !scheduleRow || !window.Retro || (!/\S/.test(input.value) && !attachTokens())) {
        return; // nothing to schedule
      }
      sendTimer = setTimeout(function () {
        sendHeld = true;
        scheduleSheet();
      }, 600);
    }, false);
    sendButton.addEventListener('touchmove', function (e) {
      var t = e.touches[0];
      if (Math.abs(t.clientX - sendX) > 10 || Math.abs(t.clientY - sendY) > 10) {
        sendMoved = true;
        clearTimeout(sendTimer);
      }
    }, false);
    sendButton.addEventListener('touchend', function (e) {
      e.preventDefault(); // no click afterwards, no focus change
      clearTimeout(sendTimer);
      if (sendHeld || sendMoved) {
        sendHeld = false;
        return;
      }
      if (form.onsubmit) {
        form.onsubmit();
      }
    }, false);
  }
  if (scheduleRow) {
    byId('schedule-cancel').onclick = function () {
      scheduleRow.style.display = 'none';
      scheduleField.value = '';
      barResized();
      return false;
    };
  }

  // A short green note in the send bar ("Scheduled for tomorrow at 9:00.").
  function showNote(text) {
    showError(text);
    sendError.className = 'error note';
    setTimeout(function () {
      if (sendError.textContent === text) {
        showError('');
      }
    }, 4000);
  }

  function showError(text) {
    sendError.className = 'error';
    sendError.innerHTML = '';
    sendError.appendChild(document.createTextNode(text));
    sendError.style.display = text ? 'block' : 'none';
  }

  // ---- attaching photos and videos (0.9.0) ----
  // The paperclip holds a transparent file field (a tap on it opens iOS's
  // "Take Photo or Video / Choose Existing"; several can be picked). Each
  // file uploads on its own with its progress in the strip above the box;
  // the server answers a token and a preview, and sending names the tokens
  // (the text becomes the caption). Without JavaScript the paperclip opens
  // the /attach page.
  var attachments = []; // { el, token, uploading }
  var strip = byId('attach-strip');

  function attachTokens() {
    return attachments.filter(function (a) { return a.token; }).map(function (a) { return a.token; }).join(',');
  }

  function attachUploading() {
    return attachments.some(function (a) { return a.uploading; });
  }

  // The bar's height changed: keep the last message clear of it (and, while
  // typing, the bar above the keyboard).
  function stripChanged() {
    strip.style.display = attachments.length ? 'block' : 'none';
    fitSpacer();
    barResized();
  }

  function removeAttachment(a) {
    attachments = attachments.filter(function (x) { return x !== a; });
    if (a.xhr) {
      a.xhr.abort();
    }
    if (a.el.parentNode) {
      a.el.parentNode.removeChild(a.el);
    }
    stripChanged();
  }

  function clearAttachments() {
    attachments.slice().forEach(removeAttachment);
  }

  function showAttached(a, kind, preview, duration) {
    a.uploading = false;
    a.el.className = 'attach-item' + (kind === 'video' ? ' video' : '');
    a.el.style.backgroundImage = 'url(' + preview + ')';
    a.el.firstChild.textContent = kind === 'video' ? fmtTime(duration) : '';
  }

  // Asks how the server is doing with a video until it's ready: the
  // percentage is the compressing (big videos are made smaller first).
  function waitForVideo(a, preview) {
    request('GET', chatUrl + '/upload/' + a.token + '/state?t=' + now(), null, function (xhr) {
      if (attachments.indexOf(a) === -1) {
        return; // removed meanwhile
      }
      var st = null;
      try {
        st = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (e) { /* ignore */ }
      if (!st || st.status === 'error') {
        removeAttachment(a);
        alert(st && st.error ? st.error : 'That video couldn\'t be prepared for sending.');
        return;
      }
      if (st.status === 'ready') {
        showAttached(a, 'video', preview, st.duration);
        return;
      }
      a.el.firstChild.textContent = st.progress > 0 ? Math.round(st.progress * 100) + '%' : '...';
      a.el.className = 'attach-item uploading compressing';
      setTimeout(function () { waitForVideo(a, preview); }, 1000);
    });
  }

  function uploadFile(file) {
    var a = { uploading: true, token: '' };
    a.el = document.createElement('span');
    a.el.className = 'attach-item uploading';
    a.el.innerHTML = '<span class="attach-pct">0%</span><a href="#" class="attach-remove" aria-label="Remove">&#215;</a>';
    a.el.lastChild.onclick = function () {
      removeAttachment(a);
      return false;
    };
    strip.appendChild(a.el);
    attachments.push(a);
    stripChanged();
    var sending = /^video\//.test(file.type || '') ? 'video' : 'photo';
    chatAction(sending);
    var fd = new FormData();
    fd.append('_csrf', form.elements._csrf.value); // first: the server checks it before the file
    fd.append('file', file);
    var xhr = new XMLHttpRequest();
    a.xhr = xhr;
    if (xhr.upload) {
      xhr.upload.onprogress = function (e) {
        if (e.lengthComputable) {
          // The last part is the server preparing it.
          a.el.firstChild.textContent = Math.min(99, Math.round(e.loaded / e.total * 100)) + '%';
          chatAction(sending);
        }
      };
    }
    xhr.onreadystatechange = function () {
      if (xhr.readyState !== 4) {
        return;
      }
      a.uploading = false;
      a.xhr = null;
      var data = null;
      try {
        data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (e) { /* ignore */ }
      if (!data) {
        if (xhr.status !== 0 || attachments.indexOf(a) !== -1) {
          removeAttachment(a);
          if (xhr.status) {
            alert(xhr.responseText || 'The upload failed. Try again.');
          }
        }
        return;
      }
      a.token = data.token;
      if (data.status === 'processing') {
        // A video: the server prepares (and maybe compresses) it now.
        a.uploading = true;
        a.el.firstChild.textContent = '...';
        waitForVideo(a, data.preview);
        return;
      }
      showAttached(a, data.kind, data.preview, data.duration);
    };
    xhr.open('POST', chatUrl + '/upload', true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.send(fd);
  }

  // A transparent file field over a send bar button (a tap on it opens
  // iOS's picker; a script can't). camera: one item, so iOS 6 shows its own
  // "Take Photo or Video / Choose Existing" (it can't go straight to the
  // camera, and leaves the camera out when several can be picked); else
  // the library, several at once.
  function filePicker(camera) {
    var picker = document.createElement('input');
    picker.type = 'file';
    picker.accept = 'image/*,video/*';
    if (camera) {
      picker.setAttribute('capture', 'camera');
    } else {
      picker.multiple = true;
    }
    // Tapping a file field makes iOS 6 scroll the page "to it": in the fixed
    // sheet that lands on some older message. Keep the place, and put the
    // page back after the picker (and once more when iOS has settled).
    var keepAt = null;
    var restore = function () {
      if (keepAt !== null) {
        scrollToQuietly(keepAt);
        updateJump();
      }
    };
    var restoreSoon = function () {
      restore();
      setTimeout(restore, 300);
      setTimeout(restore, 800);
    };
    picker.addEventListener('touchstart', function () {
      keepAt = scrollTop();
      // iOS's jump isn't the user scrolling up: don't load older messages.
      ignoreScrollUntil = now() + 2000;
    }, false);
    picker.addEventListener('focus', restoreSoon, false);
    picker.addEventListener('blur', restoreSoon, false);
    picker.className = 'attach-input';
    picker.addEventListener('change', function () {
      restoreSoon();
      var files = Array.prototype.slice.call(picker.files || []);
      var room = 10 - attachments.length;
      if (files.length > room) {
        alert('You can send up to 10 photos and videos at a time.');
        files = files.slice(0, Math.max(0, room));
      }
      files.forEach(uploadFile);
      try {
        picker.value = ''; // so the same file can be picked again
      } catch (e) { /* old browsers */ }
    }, false);
    return picker;
  }

  // The camera button and the paperclip (library). Without JavaScript both
  // links open the /attach page.
  if (byId('attach') && form && input && window.FormData && strip) {
    byId('attach-camera').appendChild(filePicker(true));
    byId('attach').appendChild(filePicker(false));
  }

  // 1.22.0: a tapped bot command (/start) is sent to the chat, like
  // Telegram; what's typed stays in the box. Not while editing or
  // forwarding, nor where the chat has no message box.
  document.addEventListener('click', function (e) {
    var a = e.target;
    while (a && a.nodeType === 1 && !(a.classList && a.classList.contains('command'))) {
      a = a.parentNode;
    }
    if (!a || a.nodeType !== 1) {
      return;
    }
    e.preventDefault();
    if (!form || !input || !form.onsubmit || byId('compose-edit').value || byId('compose-fwd-from').value) {
      return;
    }
    var typed = input.value;
    input.value = a.getAttribute('data-command') || '';
    form.onsubmit();
    input.value = typed;
  }, false);

  if (stick && form && input) {
    var root = document.documentElement;
    input.onfocus = function () {
      typing = true;
      root.className += ' typing';
      fitTyping();
    };
    input.onblur = function () {
      typing = false;
      root.className = root.className.replace(/\s*\btyping\b/g, '');
      fitTyping();
    };
    form.onsubmit = function () {
      var text = input.value;
      var forwarding = !!byId('compose-fwd-from').value;
      var attachedMedia = attachTokens();
      if (attachUploading()) {
        showError('Wait until the photos and videos have uploaded.');
        return false;
      }
      if (sending || (!/\S/.test(text) && !forwarding && !attachedMedia)) {
        return false;
      }
      // "Choose a time..." is open: the send button schedules for it.
      if (schedulePicking()) {
        var at = pickedTime();
        if (!at) {
          showError('Choose a date and time.');
          return false;
        }
        scheduleField.value = String(Math.floor(at / 1000));
      }
      sending = true;
      sendButton.disabled = true;
      var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value) +
        '&text=' + encodeURIComponent(text) +
        '&reply_to=' + encodeURIComponent(byId('compose-reply').value) +
        '&edit=' + encodeURIComponent(byId('compose-edit').value) +
        '&fwd_from=' + encodeURIComponent(byId('compose-fwd-from').value) +
        '&fwd_ids=' + encodeURIComponent(byId('compose-fwd-ids').value) +
        '&media=' + encodeURIComponent(attachedMedia) +
        '&schedule=' + encodeURIComponent(scheduleField ? scheduleField.value : '') +
        '&mentions=' + mentionIds.join(',') +
        (oldest ? '&since=' + encodeURIComponent(oldest) : '') +
        (unreadAfter ? '&unread=' + unreadAfter : '');
      // Empty the box now (1.0.0), so what's typed while it sends isn't
      // wiped by the answer; the text comes back if sending fails. (iOS's
      // keyboard stays lowercase after a script empties the box: giving
      // the box the focus again fixed that, but made the page twitch and
      // closed the keyboard from the Go key, so it was dropped.)
      input.value = '';
      var sentMentions = mentionIds;
      mentionIds = [];
      var restoreText = function () {
        if (!input.value) {
          input.value = text;
          mentionIds = sentMentions;
        }
      };
      request('POST', form.action, body, function (xhr) {
        sending = false;
        sendButton.disabled = false;
        if (xhr.status === 200 && around) {
          // Sent from a page opened at an older message: go to the latest.
          window.location.href = pageUrl + '#bottom';
          return;
        }
        if (xhr.status === 200) {
          var wasScheduled = scheduleField && scheduleField.value;
          setMode(null);
          clearAttachments();
          showError('');
          if (wasScheduled) {
            showNote('Scheduled for ' + whenLabel(Number(wasScheduled)) + '.');
            scheduleField.value = '';
            if (schedulePicking()) {
              scheduleRow.style.display = 'none';
              barResized();
            }
          }
          forceBottom = true;
          applyList(xhr);
          if (newest) {
            // The answer is the whole list up to the newest: live now.
            goLive(xhr.getResponseHeader('X-List-Version'));
          }
          schedule();
        } else if (xhr.status === 400) {
          restoreText();
          if (scheduleField) {
            scheduleField.value = '';
          }
          showError(xhr.responseText || 'Could not send the message.');
        } else if (xhr.status === 0) {
          restoreText();
          showError('Could not reach the server. Check your connection.');
        } else {
          restoreText();
          showError('Could not send the message. Reload the page and try again.');
        }
      });
      return false;
    };
  }

  // ---- stickers and GIFs (1.1.0) ----
  // The smiley next to the box opens a panel under it, inside the send bar
  // (where the keyboard was): tabs (Recent, GIFs, the installed sets) over
  // a grid that scrolls by itself. A tap sends the sticker or GIF (as a
  // reply if one is set up), and the chat updates like after /send. The
  // GIF tab has a search box (Telegram's GIF bot); more results load near
  // the end of the grid. Without JavaScript the smiley opens
  // /chat/:id/stickers.
  var stickerOpen = byId('sticker-open');
  var openPack = null; // set below: opens a sticker's pack (1.1.1)
  var stickersStale = false; // favorites changed: the Recent tab reloads
  var gifsStale = false; // My GIFs changed (1.1.2): the GIF tab reloads
  if (stickerOpen && form && input && stick && window.Retro) {
    var panel = null;
    var panelGrid = null;
    var panelSearch = null;
    var panelTab = '';
    var panelNext = '';
    var panelLoading = false;
    var panelSending = false;
    var gifSearchTimer = null;
    var lastTab = 'recent';
    try {
      lastTab = localStorage.rgStickerTab || 'recent';
    } catch (e) { /* private browsing */ }

    var listUrl = function (tab, q, offset) {
      return '/stickers/list?tab=' + encodeURIComponent(tab) + '&chat=' + encodeURIComponent(chatUrl.split('/').pop()) +
        (q ? '&q=' + encodeURIComponent(q) : '') + (offset ? '&offset=' + encodeURIComponent(offset) : '') + '&t=' + now();
    };

    var loadTab = function (tab, more) {
      var q = (tab === 'gifs' || tab === 'search') && panelSearch ? panelSearch.value.replace(/^\s+|\s+$/g, '') : '';
      if (more && (!panelNext || panelLoading)) {
        return;
      }
      panelTab = tab;
      panelLoading = true;
      if (!more) {
        panelNext = '';
        panelGrid.innerHTML = '<p class="sp-empty">Loading...</p>';
        panelGrid.scrollTop = 0;
        if (tab !== 'search') {
          lastTab = tab;
          try {
            localStorage.rgStickerTab = tab;
          } catch (e) { /* private browsing */ }
        }
      }
      Array.prototype.forEach.call(panel.querySelectorAll('.sp-tab'), function (t) {
        if (t.getAttribute('data-tab') === tab) {
          t.classList.add('on');
        } else {
          t.classList.remove('on');
        }
      });
      panel.className = 'sticker-panel' + (tab === 'gifs' ? ' gifs' : '');
      panelSearch.placeholder = tab === 'gifs' ? 'Search GIFs' : 'Search stickers (emoji or word)';
      request('GET', listUrl(tab, q, more ? panelNext : ''), null, function (xhr) {
        panelLoading = false;
        if (panelTab !== tab) {
          return; // another tab was opened meanwhile
        }
        if (xhr.status !== 200) {
          panelGrid.innerHTML = '';
          var p = document.createElement('p');
          p.className = 'sp-empty';
          p.appendChild(document.createTextNode(xhr.responseText || 'Could not load them.'));
          panelGrid.appendChild(p);
          return;
        }
        panelNext = decodeURIComponent(xhr.getResponseHeader('X-Next') || '');
        if (more) {
          var box = document.createElement('div');
          box.innerHTML = xhr.responseText;
          while (box.firstChild) {
            panelGrid.appendChild(box.firstChild);
          }
        } else {
          panelGrid.innerHTML = xhr.responseText;
        }
      });
    };

    var buildPanel = function () {
      panel = document.createElement('div');
      panel.className = 'sticker-panel';
      panel.id = 'sticker-panel';
      panel.innerHTML = '<div class="sp-tabs-wrap" id="sp-tabs-wrap"><div class="sp-tabs"></div></div>' +
        '<div class="sp-search"><input type="search" id="sp-q" placeholder="Search GIFs" autocomplete="off" autocorrect="off"></div>' +
        '<div class="sp-scroll"></div>';
      panelGrid = panel.lastChild;
      panelSearch = panel.querySelector('#sp-q');
      form.appendChild(panel);
      Retro.contain(panelGrid);
      holdable(panelGrid);
      request('GET', '/stickers/tabs?t=' + now(), null, function (xhr) {
        if (xhr.status === 200) {
          byId('sp-tabs-wrap').innerHTML = xhr.responseText;
          var on = panel.querySelector('.sp-tab[data-tab="' + lastTab + '"]');
          if (on && on.offsetLeft > 200) {
            byId('sp-tabs').scrollLeft = on.offsetLeft - 120;
          }
          loadTab(on ? lastTab : 'recent');
        }
      });
      panel.addEventListener('click', function (e) {
        var t = e.target;
        while (t && t !== panel && !(t.getAttribute && (t.getAttribute('data-tab') || t.getAttribute('data-sticker') || t.getAttribute('data-gif') || t.getAttribute('data-inline')))) {
          t = t.parentNode;
        }
        if (e.target.getAttribute && e.target.getAttribute('data-edit')) {
          // Favorites' Edit: a tap on a favorite then removes it.
          e.preventDefault();
          panelGrid.classList.toggle('editing');
          e.target.textContent = panelGrid.classList.contains('editing') ? 'Done' : 'Edit';
          return;
        }
        if (!t || t === panel) {
          return;
        }
        e.preventDefault();
        if (held()) {
          return; // the end of a hold (preview / menu), not a tap
        }
        if (panelGrid.classList.contains('editing') && t.getAttribute('data-fav')) {
          setFavorite(t.getAttribute('data-sticker'), false, function () {
            t.parentNode.removeChild(t);
          });
          return;
        }
        if (t.getAttribute('data-tab')) {
          if (panelSearch) {
            panelSearch.value = '';
          }
          loadTab(t.getAttribute('data-tab'));
          return;
        }
        var field = t.getAttribute('data-sticker') ? 'sticker' : t.getAttribute('data-gif') ? 'gif' : 'inline';
        sendPick(field, t.getAttribute('data-' + field), t);
      }, false);
      // More GIF results near the end of the grid.
      panelGrid.addEventListener('scroll', function () {
        if (panelNext && panelGrid.scrollTop + panelGrid.offsetHeight > panelGrid.scrollHeight - 150) {
          loadTab(panelTab, true);
        }
      }, false);
      // Searching: GIFs on the GIF tab, stickers (by emoji or keyword,
      // 1.1.1) on the others; an empty box goes back to the last tab.
      var searchNow = function () {
        var q = panelSearch.value.replace(/^\s+|\s+$/g, '');
        if (panelTab === 'gifs') {
          loadTab('gifs');
        } else if (q) {
          loadTab('search');
        } else if (panelTab === 'search') {
          loadTab(lastTab);
        }
      };
      panelSearch.addEventListener('input', function () {
        clearTimeout(gifSearchTimer);
        gifSearchTimer = setTimeout(searchNow, 500);
      }, false);
      // The keyboard is up while searching: the same layout as typing a
      // message (nothing fixed, see .typing).
      panelSearch.addEventListener('focus', function () {
        typing = true;
        document.documentElement.className += ' typing';
        fitTyping();
      }, false);
      panelSearch.addEventListener('blur', function () {
        typing = false;
        document.documentElement.className = document.documentElement.className.replace(/\s*\btyping\b/g, '');
        fitTyping();
      }, false);
      panelSearch.addEventListener('keydown', function (e) {
        if (e.keyCode === 13) {
          e.preventDefault(); // Search on the keyboard: don't submit the message form
          clearTimeout(gifSearchTimer);
          searchNow();
          panelSearch.blur();
        }
      }, false);
    };

    var sendPick = function (field, value, el, done) {
      if (panelSending) {
        return;
      }
      panelSending = true;
      el.classList.add('sending');
      var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value) +
        '&' + field + '=' + encodeURIComponent(value) +
        '&reply_to=' + encodeURIComponent(byId('compose-reply').value) +
        (oldest ? '&since=' + encodeURIComponent(oldest) : '') +
        (unreadAfter ? '&unread=' + unreadAfter : '');
      request('POST', chatUrl + '/sticker' + (thread ? '?' + thread : ''), body, function (xhr) {
        panelSending = false;
        el.classList.remove('sending');
        if (xhr.status === 200 && around) {
          window.location.href = pageUrl + '#bottom';
          return;
        }
        if (xhr.status === 200) {
          if (byId('compose-reply').value) {
            setMode(null);
          }
          showError('');
          forceBottom = true;
          applyList(xhr);
          if (newest) {
            goLive(xhr.getResponseHeader('X-List-Version'));
          }
          schedule();
          if (done) {
            done();
          }
        } else {
          showError(xhr.status === 400 ? xhr.responseText || 'Could not send it.' : 'Could not send it. Check your connection.');
        }
      });
    };

    // ---- holding (1.1.1): a sticker shows big over a grayed page until
    // the finger lifts; a GIF opens Add to / Remove from My GIFs ----
    var heldAt = 0;
    var held = function () {
      return now() - heldAt < 500;
    };
    var csrfValue = function () {
      return encodeURIComponent(form.elements._csrf.value);
    };
    var postSticker = function (path, fields, done) {
      var body = '_csrf=' + csrfValue();
      Object.keys(fields).forEach(function (k) {
        body += '&' + k + '=' + encodeURIComponent(fields[k]);
      });
      request('POST', path, body, function (xhr) {
        if (xhr.status === 204) {
          if (done) {
            done();
          }
        } else {
          alert(xhr.responseText || 'That didn\'t work. Try again.');
        }
      });
    };
    var setFavorite = function (file, on, done) {
      postSticker('/stickers/favorite', { file: file, on: on ? '1' : '0' }, function () {
        if (done) {
          done();
        }
        favoritesChanged();
      });
    };
    // The Recent tab shows favorites: reload it now if it's open (not while
    // editing it there), else when the panel opens next.
    var favoritesChanged = function () {
      stickersStale = true;
      if (panel && panel.style.display !== 'none' && panelTab === 'recent' && !panelGrid.classList.contains('editing')) {
        stickersStale = false;
        loadTab('recent');
      }
    };
    var peek = null;
    var showPeek = function (item) {
      var src = item.getAttribute('data-big');
      if (!src) {
        return false;
      }
      peek = document.createElement('div');
      peek.id = 'sticker-peek';
      var side = Math.min(window.innerWidth, window.innerHeight) - 40;
      peek.innerHTML = '<img alt=""><span class="peek-emoji"></span>';
      var img = peek.firstChild;
      img.style.width = side + 'px';
      img.style.height = side + 'px';
      img.style.marginTop = Math.max(10, (window.innerHeight - side) / 2 - 20) + 'px';
      img.src = src;
      var anim = item.getAttribute('data-big-anim');
      if (anim) {
        var gif = new Image();
        gif.onload = function () {
          if (peek && peek.firstChild === img) {
            img.src = anim;
          }
        };
        gif.src = anim;
      }
      peek.lastChild.appendChild(document.createTextNode(item.getAttribute('data-emoji') || ''));
      document.body.appendChild(peek);
      // (It appears under the finger mid-hold: no iOS selection on it.)
      if (window.getSelection) {
        window.getSelection().removeAllRanges();
      }
      return true;
    };
    var closePeek = function () {
      if (peek && peek.parentNode) {
        peek.parentNode.removeChild(peek);
      }
      peek = null;
    };
    var gifMenu = function (item) {
      var file = item.getAttribute('data-file');
      var saved = !!item.getAttribute('data-saved');
      Retro.sheet([{ label: saved ? 'Remove from My GIFs' : 'Add to My GIFs', danger: saved, run: function () {
        postSticker('/stickers/gif', { file: file, on: saved ? '0' : '1' }, function () {
          // The saved GIFs list is reloaded (1.1.2: removing one only from
          // the grid left it there on iOS until the panel was reopened).
          if (saved) {
            item.style.display = 'none';
          } else {
            item.setAttribute('data-saved', '1');
          }
          gifsStale = true;
          if (panel && panel.style.display !== 'none' && panelTab === 'gifs' && !panelSearch.value.replace(/^\s+|\s+$/g, '')) {
            gifsStale = false;
            loadTab('gifs');
          }
        });
      } }]);
    };
    // Holding in a grid (the panel's or a pack's).
    var holdable = function (box) {
      var timer = null;
      var startX = 0;
      var startY = 0;
      var itemOf = function (n) {
        while (n && n !== box) {
          if (n.classList && (n.classList.contains('sp-item') || n.classList.contains('sp-gif'))) {
            return n;
          }
          n = n.parentNode;
        }
        return null;
      };
      box.addEventListener('touchstart', function (e) {
        var item = itemOf(e.target);
        clearTimeout(timer);
        if (!item || e.touches.length > 1) {
          return;
        }
        startX = e.touches[0].clientX;
        startY = e.touches[0].clientY;
        timer = setTimeout(function () {
          heldAt = now();
          if (item.classList.contains('sp-gif')) {
            gifMenu(item);
          } else {
            showPeek(item);
          }
        }, 450);
      }, false);
      box.addEventListener('touchmove', function (e) {
        if (peek) {
          e.preventDefault(); // the page stays put under the preview
          return;
        }
        var t = e.touches[0];
        if (Math.abs(t.clientX - startX) > 10 || Math.abs(t.clientY - startY) > 10) {
          clearTimeout(timer);
        }
      }, false);
      var end = function () {
        clearTimeout(timer);
        if (peek) {
          heldAt = now();
          closePeek();
        }
      };
      box.addEventListener('touchend', end, false);
      box.addEventListener('touchcancel', end, false);
    };

    // ---- a sticker's pack (tapping a sticker in the chat, 1.1.1) ----
    var packBox = null;
    var closePack = function () {
      if (packBox && packBox.parentNode) {
        packBox.parentNode.removeChild(packBox);
      }
      packBox = null;
    };
    openPack = function (setId) {
      closePack();
      packBox = document.createElement('div');
      packBox.id = 'pack-view';
      packBox.innerHTML = '<div class="pack-backdrop"></div><div class="pack-box"><p class="sp-empty">Loading...</p></div>';
      document.body.appendChild(packBox);
      var box = packBox.lastChild;
      packBox.firstChild.onclick = function () {
        closePack();
        return false;
      };
      request('GET', '/stickers/pack?set=' + encodeURIComponent(setId) + '&t=' + now(), null, function (xhr) {
        if (!packBox || packBox.lastChild !== box) {
          return;
        }
        if (xhr.status !== 200) {
          box.innerHTML = '<p class="sp-empty">This pack isn\'t available.</p>';
          return;
        }
        box.innerHTML = xhr.responseText;
        var grid = box.querySelector('.pack-grid');
        grid.style.maxHeight = Math.round(window.innerHeight * 0.6) + 'px';
        Retro.contain(grid);
        holdable(grid);
      });
      box.addEventListener('click', function (e) {
        var t = e.target;
        while (t && t !== box && !(t.classList && (t.classList.contains('sp-item') || t.classList.contains('pack-close') || t.classList.contains('pack-toggle')))) {
          t = t.parentNode;
        }
        if (!t || t === box) {
          return;
        }
        e.preventDefault();
        if (held()) {
          return;
        }
        if (t.classList.contains('pack-close')) {
          closePack();
        } else if (t.classList.contains('pack-toggle')) {
          var on = t.getAttribute('data-on') === '1';
          postSticker('/stickers/pack', { set: t.getAttribute('data-pack'), on: on ? '1' : '0' }, function () {
            var n = box.querySelectorAll('.sp-item').length;
            t.setAttribute('data-on', on ? '0' : '1');
            t.className = 'pack-toggle' + (on ? ' remove' : '');
            t.textContent = (on ? 'Remove ' : 'Add ') + n + ' Stickers';
            if (panel) {
              panel.parentNode.removeChild(panel); // the tabs changed: rebuilt next time
              panel = null;
              stickerOpen.classList.remove('on');
              barResized();
            }
          });
        } else {
          // A sticker: Send, or (un)favorite it.
          var fav = !!t.getAttribute('data-fav');
          var file = t.getAttribute('data-sticker');
          Retro.sheet([
            { label: 'Send Sticker', run: function () {
              sendPick('sticker', file, t, closePack);
            } },
            { label: fav ? 'Remove from Favorites' : 'Add to Favorites', run: function () {
              setFavorite(file, !fav, function () {
                if (fav) {
                  t.removeAttribute('data-fav');
                } else {
                  t.setAttribute('data-fav', '1');
                }
              });
            } }
          ]);
        }
      }, false);
    };

    var showPanel = function (on) {
      if (on) {
        if (!panel) {
          buildPanel();
        } else if (stickersStale && panelTab === 'recent') {
          stickersStale = false;
          loadTab('recent');
        } else if (gifsStale && panelTab === 'gifs') {
          gifsStale = false;
          loadTab('gifs');
        }
        panel.style.display = 'block';
        stickerOpen.classList.add('on');
        input.blur();
      } else if (panel) {
        panel.style.display = 'none';
        stickerOpen.classList.remove('on');
      }
      var atBottom = scrollTop() + window.innerHeight >= pageHeight() - 80;
      barResized();
      if (atBottom) {
        toBottom();
      }
    };

    stickerOpen.onclick = function () {
      showPanel(!panel || panel.style.display === 'none');
      return false;
    };
    // Typing in the message box closes the panel (the keyboard takes its
    // place), like Telegram.
    input.addEventListener('focus', function () {
      if (panel && panel.style.display !== 'none') {
        showPanel(false);
      }
    }, false);
  }

  // ---- replies, jumping to messages ----

  // The list item of a message (also an album item, via data-ids), or null.
  function findMessage(id) {
    var el = byId('m' + id);
    if (el) {
      return el;
    }
    var items = live.querySelectorAll('li[data-ids]');
    for (var i = 0; i < items.length; i++) {
      if ((',' + items[i].getAttribute('data-ids') + ',').indexOf(',' + id + ',') !== -1) {
        return items[i];
      }
    }
    return null;
  }

  function pageTopOf(el) {
    var y = 0;
    for (var n = el; n; n = n.offsetParent) {
      y += n.offsetTop;
    }
    return y;
  }

  // Scrolls a message into the middle of the screen and flashes it.
  function showMessage(el) {
    scrollToQuietly(Math.max(0, pageTopOf(el) - window.innerHeight / 3));
    updateJump();
    el.classList.remove('highlight');
    setTimeout(function () {
      el.classList.add('highlight');
    }, 20);
  }

  // ---- search in the chat (1.4.0) ----
  // A search result opened (?q=): the strip in the pinned bar's place says
  // "N of M" (1 = the newest match) and steps through them: ▲ the older
  // one, ▼ the newer. One on this page is scrolled to, others open the
  // chat there (keeping ?q=). The ids come 50 at a time (?json=1).
  var searchStrip = byId('search-strip');
  if (searchStrip) {
    (function () {
      var q = searchStrip.getAttribute('data-q');
      var base = '/chat/' + searchStrip.getAttribute('data-chat') + '/search?q=' + encodeURIComponent(q) + (searchStrip.getAttribute('data-tq') || '');
      var chatLink = '/chat/' + searchStrip.getAttribute('data-chat');
      var tq = (searchStrip.getAttribute('data-tq') || '').replace(/^&/, '');
      var found = /[?&]at=(\d+)/.exec(location.search);
      var at = found ? found[1] : '';
      var ids = [];
      var total = 0;
      var next = 0;
      var loading = false;
      var count = byId('search-count');
      var older = byId('search-older');
      var newer = byId('search-newer');

      function index() {
        return ids.indexOf(at);
      }

      function show() {
        var i = index();
        count.textContent = i === -1 ? (total ? total + (total === 1 ? ' match' : ' matches') : 'No matches') : (i + 1) + ' of ' + total;
        older.className = 'search-step' + (i === -1 || (i >= ids.length - 1 && !next) ? ' disabled' : '');
        newer.className = 'search-step' + (i <= 0 ? ' disabled' : '');
      }

      // The next 50 ids; then = after them (until the open one is among
      // them, at most 20 batches).
      function load(then, rounds) {
        if (loading) {
          return;
        }
        loading = true;
        request('GET', base + '&json=1' + (next ? '&after=' + next : '') + '&t=' + now(), null, function (xhr) {
          loading = false;
          var data = null;
          try { data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null; } catch (e) { data = null; }
          if (!data) {
            return;
          }
          data.ids.forEach(function (id) { ids.push(String(id)); });
          total = data.total || ids.length;
          next = data.next || 0;
          show();
          if (then) {
            then();
          } else if (index() === -1 && next && (rounds || 0) < 20) {
            load(null, (rounds || 0) + 1);
          }
        });
      }

      function go(id) {
        at = id;
        show();
        var el = findMessage(id);
        if (el) {
          showMessage(el);
          if (window.history && history.replaceState) {
            history.replaceState(null, '', location.pathname + location.search.replace(/([?&]at=)\d+/, '$1' + id));
          }
          return;
        }
        location.href = chatLink + '?' + (tq ? tq + '&' : '') + 'at=' + id + '&q=' + encodeURIComponent(q);
      }

      older.onclick = function (e) {
        e.preventDefault();
        var i = index();
        if (i === -1) {
          return;
        }
        if (i + 1 < ids.length) {
          go(ids[i + 1]);
        } else if (next) {
          load(function () { if (index() + 1 < ids.length) { go(ids[index() + 1]); } });
        }
      };
      newer.onclick = function (e) {
        e.preventDefault();
        var i = index();
        if (i > 0) {
          go(ids[i - 1]);
        }
      };
      load(null, 0);
    })();
  }

  // ---- the pinned bar (1.2.0) ----
  // It steps through the chat's pins (data-pins, newest first): it shows
  // the closest pin above the message a third down the screen (where a
  // jump puts a message), the latest at the bottom of a live chat. A tap
  // goes to the pin shown and then shows the one before it, until the
  // user scrolls by hand.
  var pinBar = byId('pinned-bar');
  var pins = [];
  var pinShown = 0;
  var pinLocked = false;
  if (pinBar) {
    try {
      pins = JSON.parse(pinBar.getAttribute('data-pins') || '[]');
    } catch (err) {
      pins = [];
    }
  }

  function showPin(i) {
    if (!pins.length || i < 0 || i >= pins.length) {
      return;
    }
    pinShown = i;
    var main = byId('pinned-main');
    var id = String(pins[i][0]);
    main.setAttribute('data-reply', id);
    main.href = main.href.replace(/([?&]at=)\d+/, '$1' + id).replace(/[?&]trail=[^&#]*/, '');
    byId('pinned-text').textContent = pins[i][1];
    byId('pinned-num').textContent = pins.length > 1 ? ' #' + (pins.length - i) : '';
  }

  // The pin closest above a message id: the newest one older than it.
  function pinBefore(id) {
    for (var i = 0; i < pins.length; i++) {
      if (pins[i][0] < id) {
        return i;
      }
    }
    return -1;
  }

  function updatePin() {
    if (pins.length < 2 || pinLocked) {
      return;
    }
    if (!around && !newest && atBottom()) {
      showPin(0);
      return;
    }
    // The message a third down the screen (offsetTop: see showMessage).
    var line = window.pageYOffset + window.innerHeight / 3;
    var items = live.querySelectorAll('li[data-ids]');
    var at = 0;
    for (var k = 0; k < items.length; k++) {
      if (pageTopOf(items[k]) + items[k].offsetHeight > line) {
        at = parseInt(items[k].getAttribute('data-ids').split(',')[0], 10);
        break;
      }
    }
    if (!at) {
      showPin(0);
      return;
    }
    var i = pinBefore(at);
    showPin(i === -1 ? 0 : i);   // (above every pin: back to the latest)
  }

  if (pins.length > 1) {
    // Opened at a pin (a tap on the bar that left the page): the one before it next.
    var openedAt = /[?&]at=(\d+)/.exec(window.location.search);
    if (openedAt) {
      for (var pi = 0; pi < pins.length; pi++) {
        if (String(pins[pi][0]) === openedAt[1]) {
          showPin(pi + 1 < pins.length ? pi + 1 : 0);
          pinLocked = true;
        }
      }
    }
    document.addEventListener('touchmove', function () {
      pinLocked = false;
    }, false);
    window.addEventListener('scroll', function () {
      setTimeout(updatePin, 50);
    }, false);
  }

  // A tap on the bar went to pin i: the one before it shows next.
  function pinTapped() {
    if (pins.length < 2) {
      return;
    }
    showPin(pinShown + 1 < pins.length ? pinShown + 1 : 0);
    pinLocked = true;
  }

  // A reply quote or the pinned banner: go to the message if it's on the
  // page, otherwise let the link open the chat around it.
  function openReply(link, e) {
    // Where we jump from: the message holding the quote (not the pinned bar).
    var from = link;
    while (from && !(from.nodeName === 'LI' && from.getAttribute('data-ids'))) {
      from = from.parentNode;
    }
    if (from) {
      trail.push(from.getAttribute('data-ids').split(',')[0]);
      trail = trail.slice(-20);
    }
    var el = findMessage(link.getAttribute('data-reply'));
    if (el) {
      e.preventDefault();
      showMessage(el);
      updateJump();
      if (link.id === 'pinned-main') {
        pinTapped();
      }
    } else if (trail.length) {
      // Opens the chat at the message: take the way back along.
      link.href = link.href.replace(/#.*$/, '') + (link.href.indexOf('?') === -1 ? '?' : '&') + 'trail=' + trail.join(',');
    }
  }

  // ---- message actions ----
  // Tapping a message opens an action sheet (like iOS 6's) with what
  // Telegram allows for it: Reply, Forward, Pin/Unpin, Edit, Delete. A long
  // press still selects text, so text can be copied the normal way.

  var composeMode = byId('compose-mode');

  // mode: null, or { kind: 'reply' | 'edit', id, title, text }
  function setMode(mode) {
    if (!composeMode) {
      return;
    }
    if (!mode || mode.kind !== 'forward') {
      // Leaving forward mode (cancel, or sent): drop it from the address too.
      if (byId('compose-fwd-from').value && window.history && history.replaceState) {
        history.replaceState(null, '', chatUrl);
      }
      byId('compose-fwd-from').value = '';
      byId('compose-fwd-ids').value = '';
    }
    byId('compose-reply').value = mode && mode.kind === 'reply' ? mode.id : '';
    byId('compose-edit').value = mode && mode.kind === 'edit' ? mode.id : '';
    byId('compose-title').textContent = mode ? mode.title : '';
    byId('compose-mode-text').textContent = mode ? mode.text : '';
    composeMode.style.display = mode ? 'block' : 'none';
    barResized();
    if (typeof draftLater === 'function' && !(mode && (mode.kind === 'edit' || mode.kind === 'forward'))) {
      draftLater(); // a reply (or its end) belongs to the draft too
    }
    // The send bar is taller with the strip: keep the last message clear of it.
    if (mode) {
      document.body.classList.add('compose-extra');
    } else {
      document.body.classList.remove('compose-extra');
    }
    if (!mode && form) {
      form.classList.remove('editing');
    } else if (mode && mode.kind === 'edit') {
      form.classList.add('editing');
    }
  }

  if (byId('compose-cancel')) {
    byId('compose-cancel').onclick = function () {
      if (byId('compose-edit').value) {
        input.value = '';
      }
      setMode(null);
      return false;
    };
  }

  function post(path, fields, done) {
    var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value);
    Object.keys(fields).forEach(function (k) {
      body += '&' + k + '=' + encodeURIComponent(fields[k]);
    });
    request('POST', chatUrl + path, body, done);
  }

  // 1.10.2: "typing..." / "sending a photo..." for the others in the chat
  // (each kind at most every 4 s; the server holds back repeats too).
  var actionAt = {};
  function chatAction(kind) {
    var csrfInput = document.querySelector('input[name=_csrf]');
    if (!chatUrl || !csrfInput) return;
    var t = now();
    if (kind !== 'cancel' && t - (actionAt[kind] || 0) < 4000) return;
    actionAt[kind] = kind === 'cancel' ? 0 : t;
    if (kind === 'cancel') actionAt.typing = 0;
    request('POST', chatUrl + '/action' + (thread ? '?' + thread : ''), '_csrf=' + encodeURIComponent(csrfInput.value) +
      '&action=' + kind, function () {});
  }

  // ---- drafts (0.9.7) ----
  // What's in the message box is saved as the chat's draft (Telegram keeps
  // it, so it's there on coming back and on other devices): two seconds
  // after typing stops, and when leaving the page (then with a synchronous
  // request: iOS drops others as the page goes). Not while editing or
  // forwarding, and not in topics or comments. An empty box clears it.
  var draftTimer = null;
  var savedDraft = input && byId('compose-reply') ? input.value + '|' + byId('compose-reply').value : '|';

  function saveDraft(sync) {
    clearTimeout(draftTimer);
    if (!stick || thread || !input || !form || !form.elements._csrf ||
        byId('compose-edit').value || byId('compose-fwd-from').value) {
      return;
    }
    var reply = byId('compose-reply').value;
    var key = input.value + '|' + reply;
    if (key === savedDraft) {
      return;
    }
    savedDraft = key;
    var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value) +
      '&text=' + encodeURIComponent(input.value) + '&reply_to=' + encodeURIComponent(reply);
    if (sync) {
      try {
        var xhr = new XMLHttpRequest();
        xhr.open('POST', chatUrl + '/draft', false);
        xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
        xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
        xhr.send(body);
      } catch (e) { /* leaving anyway */ }
    } else {
      request('POST', chatUrl + '/draft', body, function () {});
    }
  }

  function draftLater() {
    clearTimeout(draftTimer);
    draftTimer = setTimeout(function () { saveDraft(false); }, 2000);
  }

  if (stick && input && form && byId('compose-reply')) {
    input.addEventListener('input', draftLater, false);
    input.addEventListener('input', function () {
      if (input.value.trim()) chatAction('typing');
      else if (actionAt.typing) chatAction('cancel');
    }, false);
    window.addEventListener('pagehide', function () { saveDraft(true); }, false);
    window.addEventListener('beforeunload', function () { saveDraft(true); }, false);
  }

  function deleteMessages(ids, revoke) {
    post('/delete', { ids: ids, revoke: revoke ? '1' : '0' }, function (xhr) {
      if (xhr.status === 204 && around) {
        // No live updates on this page: take the message out directly.
        var li = findMessage(ids.split(',')[0]);
        if (li) {
          li.parentNode.removeChild(li);
        }
      } else if (xhr.status === 204) {
        poll();
      } else {
        alert(xhr.status === 400 && xhr.responseText ? xhr.responseText : 'Could not delete the message.');
      }
    });
  }

  // ---- reactions (0.9.2) ----
  // A tap on a reaction pill puts ours there or takes it back (shown at
  // once, then the list refreshes). "React..." in the message sheet opens a
  // grid of the emoji this chat allows (newer ones as pictures).
  function react(msgId, emoji, on) {
    post('/react', { msg: msgId, emoji: emoji, on: on ? '1' : '0' }, function (xhr) {
      if (xhr.status === 204) {
        poll();
      } else {
        alert(xhr.responseText || 'Could not react to the message.');
        poll();
      }
    });
  }

  function reactSheet(msgId) {
    request('GET', chatUrl + '/msg/' + msgId + '/reactions?t=' + now(), null, function (xhr) {
      var data = null;
      try {
        data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (e) { /* ignore */ }
      if (!data || !data.reactions.length) {
        alert('Reactions are turned off here.');
        return;
      }
      Retro.sheet(data.reactions.map(function (r) {
        return { html: r.html, run: function () { react(msgId, r.emoji, true); } };
      }), { grid: true });
    });
  }

  if (stick) {
    document.addEventListener('click', function (e) {
      var el = e.target;
      while (el && el !== document && !(el.className && /(^| )reaction( |$)/.test(el.className))) {
        el = el.parentNode;
      }
      if (!el || el === document || !el.getAttribute('data-react')) {
        return;
      }
      e.preventDefault();
      var on = !el.classList.contains('chosen');
      // Show it at once; the refresh brings the real counts.
      var count = el.querySelector('.count');
      var n = parseInt(count.textContent, 10);
      if (!isNaN(n) && String(n) === count.textContent) {
        count.textContent = String(Math.max(0, n + (on ? 1 : -1)));
      }
      if (on) {
        el.classList.add('chosen');
      } else {
        el.classList.remove('chosen');
      }
      react(el.getAttribute('data-msg'), el.getAttribute('data-react'), on);
    }, false);
  }

  // Polls (1.9.0): a tap on an option votes; with several answers allowed
  // it ticks, and "Vote" sends the ticked ones. The refresh brings the
  // results. (Without JavaScript the links open the poll's page.)
  if (stick) {
    document.addEventListener('click', function (e) {
      var el = e.target;
      while (el && el !== document && !(el.getAttribute && (el.getAttribute('data-vote') || el.getAttribute('data-submit')))) {
        el = el.parentNode;
      }
      if (!el || el === document) {
        return;
      }
      var box = el;
      while (box && box !== document && !(box.className && /(^| )poll( |$)/.test(box.className))) {
        box = box.parentNode;
      }
      if (!box || box === document) {
        return;
      }
      e.preventDefault();
      if (box.classList.contains('voting')) {
        return;
      }
      var msg = box.getAttribute('data-msg');
      if (el.getAttribute('data-submit')) {
        var ticked = [];
        Array.prototype.forEach.call(box.querySelectorAll('li.ticked [data-vote]'), function (a) {
          ticked.push(a.getAttribute('data-vote'));
        });
        if (ticked.length) {
          vote(msg, ticked, box);
        }
        return;
      }
      var row = el.parentNode;
      if (box.getAttribute('data-multi')) {
        if (row.classList.contains('ticked')) {
          row.classList.remove('ticked');
        } else {
          row.classList.add('ticked');
        }
        if (box.querySelector('li.ticked')) {
          box.classList.add('has-ticks');
        } else {
          box.classList.remove('has-ticks');
        }
        return;
      }
      row.classList.add('ticked');
      vote(msg, [el.getAttribute('data-vote')], box);
    }, false);
  }

  function vote(msg, options, box) {
    box.classList.add('voting');
    post('/poll/' + msg + '/vote', { options: options.join(',') }, function (xhr) {
      box.classList.remove('voting');
      if (xhr.status !== 204) {
        alert(xhr.responseText || 'Could not vote.');
      }
      poll();
    });
  }

  function sheetFor(li, p) {
    var ids = li.getAttribute('data-ids');
    var id = ids.split(',')[0];
    var buttons = [];
    buttons.push({ label: 'React...', run: function () {
      reactSheet(id);
    } });
    if (p.sticker) {
      // (1.1.1) Add the sticker to / remove it from the favorites.
      buttons.push({ label: p.sticker.fav ? 'Remove from Favorites' : 'Add to Favorites', run: function () {
        var csrfInput = document.querySelector('input[name=_csrf]');
        request('POST', '/stickers/favorite', '_csrf=' + encodeURIComponent(csrfInput ? csrfInput.value : '') +
          '&chat=' + encodeURIComponent(chatUrl.split('/').pop()) + '&msg=' + id + '&on=' + (p.sticker.fav ? '0' : '1'), function (xhr) {
          if (xhr.status !== 204) {
            alert(xhr.responseText || 'That didn\'t work. Try again.');
          } else {
            stickersStale = true; // the panel's Recent tab reloads when it opens
          }
        });
      } });
    }
    if (p.reply && input) {
      buttons.push({ label: 'Reply', run: function () {
        setMode({ kind: 'reply', id: id, title: 'Reply to ' + p.name, text: p.preview });
        focusInput();
      } });
    }
    if (p.forward) {
      buttons.push({ label: 'Forward', run: function () {
        window.location.href = '/forward?from=' + encodeURIComponent(chatUrl.split('/').pop()) + '&ids=' + encodeURIComponent(ids);
      } });
    }
    if (p.poll) {
      // (1.9.0) A poll: its page (results, who voted), retract, stop.
      buttons.push({ label: p.poll.quiz ? 'Quiz Results' : 'Poll Results', run: function () {
        window.location.href = chatUrl + '/poll/' + id;
      } });
      if (p.poll.retract) {
        buttons.push({ label: 'Retract Vote', run: function () {
          post('/poll/' + id + '/retract', {}, function (xhr) {
            if (xhr.status !== 204) alert(xhr.responseText || 'Could not retract the vote.');
            poll();
          });
        } });
      }
      if (p.poll.stop) {
        buttons.push({ label: p.poll.quiz ? 'Stop Quiz' : 'Stop Poll', danger: true, run: function () {
          if (!confirm('Stop it? Nobody can vote after that.')) return;
          post('/poll/' + id + '/stop', {}, function (xhr) {
            if (xhr.status !== 204) alert(xhr.responseText || 'Could not stop it.');
            poll();
          });
        } });
      }
    }
    if (p.pin || p.unpin) {
      buttons.push({ label: p.pin ? 'Pin' : 'Unpin', run: function () {
        post('/pin', { msg: id, pin: p.pin ? '1' : '0' }, function (xhr) {
          if (xhr.status === 204) {
            window.location.reload(); // the pinned banner is part of the page
          } else {
            alert(xhr.responseText || 'Could not change the pinned message.');
          }
        });
      } });
    }
    if (p.edit && input) {
      buttons.push({ label: 'Edit', run: function () {
        setMode({ kind: 'edit', id: id, title: 'Edit message', text: p.text });
        input.value = p.text;
        focusInput();
      } });
    }
    if (p.deleteForMe || p.deleteForAll) {
      buttons.push({ label: 'Delete', danger: true, run: function () {
        // Second step, like Telegram: who to delete it for.
        var choices = [];
        if (p.deleteForAll) {
          choices.push({ label: p.deleteForMe ? 'Delete for everyone' : 'Delete', danger: true, run: function () { deleteMessages(ids, true); } });
        }
        if (p.deleteForMe) {
          choices.push({ label: p.deleteForAll ? 'Delete for me' : 'Delete', danger: true, run: function () { deleteMessages(ids, false); } });
        }
        Retro.sheet(choices);
      } });
    }
    if (buttons.length) {
      Retro.sheet(buttons);
    }
  }

  // Focuses the message box from a script (swipe to reply, the sheet's Reply
  // and Edit). iOS 6 then opens the keyboard but, unlike for a tap on the
  // box, doesn't scroll the send bar into view. While typing, the bar is a
  // normal block at the end of the page (.typing), so once the keyboard is
  // up, scroll to the very bottom: the whole bar, including the "Reply to" /
  // "Edit" strip, then sits just above the keyboard, also when the user had
  // scrolled up to reply to an older message.
  function focusInput() {
    input.focus();
    setTimeout(function () {
      if (document.activeElement === input) {
        scrollToQuietly(pageHeight());
      }
    }, 350);
  }

  // ---- Mute / Unmute (channels you only read) ----
  var muteToggle = byId('mute-toggle');
  if (muteToggle) {
    form.onsubmit = function () {
      var value = byId('mute-value');
      var mute = value.value === '1';
      muteToggle.disabled = true;
      post('/mute', { mute: mute ? '1' : '0' }, function (xhr) {
        muteToggle.disabled = false;
        if (xhr.status === 204) {
          value.value = mute ? '0' : '1';
          muteToggle.textContent = mute ? 'Unmute' : 'Mute';
        } else {
          alert(xhr.responseText || 'Could not change notifications.');
        }
      });
      return false;
    };
  }

  // ---- mentions ----
  // The @ button jumps to the oldest unread mention of us (on the page, or
  // by opening the chat there); the server marks it read.
  // The @ button (mentions) and the ♥ button (new reactions to our
  // messages, 0.9.5): each tap goes to the next one, oldest first.
  function jumpButton(button, kind) {
    var last = 0;
    var base = button.className.replace(/ show\b/, '');
    button.onclick = function () {
      request('GET', chatUrl + '/' + kind + '?after=' + last + (thread ? '&' + thread : '') + '&t=' + now(), null, function (xhr) {
        var data = null;
        try {
          data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
        } catch (e) { /* ignore */ }
        if (!data) {
          button.className = base;
          placeButtons();
          return;
        }
        last = data.id;
        if (!data.left) {
          button.className = base;
          placeButtons();
        }
        var el = findMessage(data.id);
        if (el) {
          showMessage(el);
        } else {
          window.location.href = chatUrl + '?at=' + data.id;
        }
      });
      return false;
    };
  }

  // The round buttons stack up from the send bar with no gaps: ↓ (when
  // shown), then @, then ♥ (0.9.5: the ♥ alone floated high, at @'s place
  // above a ↓ that wasn't there).
  function placeButtons() {
    var base = (form ? form.offsetHeight : 50) + 8;
    var i = 0;
    ['jump', 'mention-jump', 'reaction-jump'].forEach(function (id) {
      var b = byId(id);
      if (b && b.classList.contains('show')) {
        b.style.bottom = (base + 46 * i) + 'px';
        i++;
      }
    });
  }

  // The space under the last message is as tall as the send bar, which
  // grows with the reply strip, the attachments, the scheduled link and
  // the time picker (0.9.5: the scheduled link covered the last message).
  function fitSpacer() {
    var spacer = document.querySelector('.compose-spacer');
    if (spacer && form && !typing) {
      spacer.style.height = form.offsetHeight + 'px';
    }
    placeButtons();
  }

  if (byId('mention-jump')) {
    jumpButton(byId('mention-jump'), 'mention');
  }
  if (byId('reaction-jump')) {
    jumpButton(byId('reaction-jump'), 'reaction');
  }

  // Typing "@" + letters in a group suggests members (by @username or
  // name, 1.4.0); a tap puts "@username " in the box, or the first name of
  // someone without one (1.4.1). The suggestions are a short box that
  // scrolls by itself, so the message box stays above the keyboard. A tap
  // must not take the focus away (the keyboard would close): it's handled on
  // touchend with the default stopped, and only if the finger didn't move
  // (a move scrolls the box).
  var suggest = byId('mention-suggest');
  if (suggest && input && suggest.getAttribute('data-group')) {
    var suggestTimer = null;
    var suggestFor = null;
    var suggestBox = document.createElement('div');
    suggestBox.className = 'suggest-scroll';
    suggest.appendChild(suggestBox);
    Retro.contain(suggestBox);
    var showSuggest = function (on) {
      var was = suggest.style.display !== 'none';
      suggest.style.display = on ? 'block' : 'none';
      if (!on) {
        suggestBox.innerHTML = '';
      }
      if (on !== was) {
        barResized();
      }
    };
    var pick = function (b) {
      var username = b.getAttribute('data-username');
      if (username) {
        input.value = input.value.replace(/@([^\s@]*)$/, '@' + username + ' ');
      } else {
        input.value = input.value.replace(/@([^\s@]*)$/, b.getAttribute('data-first') + ' ');
        mentionIds.push(b.getAttribute('data-id'));
      }
      showSuggest(false);
    };
    var tapStart = null;
    suggestBox.addEventListener('touchstart', function (e) {
      tapStart = { x: e.touches[0].clientX, y: e.touches[0].clientY };
    }, false);
    suggestBox.addEventListener('touchmove', function (e) {
      if (tapStart && (Math.abs(e.touches[0].clientX - tapStart.x) > 8 || Math.abs(e.touches[0].clientY - tapStart.y) > 8)) {
        tapStart = null;
      }
    }, false);
    suggestBox.addEventListener('touchend', function (e) {
      var b = e.target;
      while (b && b !== suggestBox && !b.getAttribute('data-id')) {
        b = b.parentNode;
      }
      e.preventDefault(); // no click: the box keeps the focus
      if (tapStart && b && b !== suggestBox) {
        pick(b);
      }
      tapStart = null;
    }, false);
    // Without touch (desktop testing).
    suggestBox.onclick = function (e) {
      var b = e.target;
      while (b && b !== suggestBox && !b.getAttribute('data-id')) {
        b = b.parentNode;
      }
      if (b && b !== suggestBox) {
        pick(b);
        input.focus();
      }
      return false;
    };
    input.addEventListener('input', function () {
      clearTimeout(suggestTimer);
      if (!input.value) {
        mentionIds = [];
      }
      var m = /(?:^|\s)@([^\s@]*)$/.exec(input.value);
      if (!m) {
        showSuggest(false);
        return;
      }
      suggestFor = m[1];
      suggestTimer = setTimeout(function () {
        var asked = suggestFor;
        request('GET', chatUrl + '/members?q=' + encodeURIComponent(asked) + '&t=' + now(), null, function (xhr) {
          if (asked !== suggestFor) {
            return;
          }
          var list = [];
          try {
            list = xhr.status === 200 ? JSON.parse(xhr.responseText) : [];
          } catch (e) { /* ignore */ }
          suggestBox.innerHTML = '';
          list.forEach(function (u) {
            var b = document.createElement('a');
            b.href = '#';
            b.className = 'suggestion';
            b.setAttribute('data-id', String(u.id));
            b.setAttribute('data-username', u.username || '');
            b.setAttribute('data-first', u.first || u.name);
            b.innerHTML = '<b></b> <span></span>';
            b.firstChild.textContent = u.name;
            b.lastChild.textContent = u.username ? '@' + u.username : '';
            suggestBox.appendChild(b);
          });
          suggestBox.scrollTop = 0;
          showSuggest(list.length > 0);
        });
      }, 250);
    }, false);
    input.addEventListener('blur', function () {
      setTimeout(function () { showSuggest(false); }, 300);
    }, false);
  }

  // ---- chat list: hold a chat for Archive / folders ----
  if (listCount && window.Retro) {
    var csrf = live.getAttribute('data-csrf');
    var holdTimer = null;
    var holdStart = null;
    var cancelNextClick = false;
    var rowHeld = false;

    var listPost = function (path, fields, done) {
      var body = '_csrf=' + encodeURIComponent(csrf);
      Object.keys(fields).forEach(function (k) {
        body += '&' + k + '=' + encodeURIComponent(fields[k]);
      });
      request('POST', path, body, done);
    };

    var afterChange = function (xhr) {
      if (xhr.status === 204) {
        version = '';
        poll();
      } else {
        alert(xhr.responseText || 'Could not change the chat.');
      }
    };

    // The list this page shows ('list=archive', 'folder=3' or ''): pins
    // belong to it.
    var listQuery = live.getAttribute('data-list') || '';
    var listFields = function (fields) {
      listQuery.split('&').forEach(function (pair) {
        var kv = pair.split('=');
        if (kv[0]) {
          fields[kv[0]] = kv[1] || '';
        }
      });
      return fields;
    };

    var sheetForChat = function (id) {
      request('GET', withQuery('/chat/' + id + '/lists?t=' + now(), listQuery), null, function (xhr) {
        var info = null;
        try {
          info = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
        } catch (e) { /* ignore */ }
        if (!info) {
          return;
        }
        var buttons = [{ label: info.pinned ? 'Unpin' : 'Pin', run: function () {
          listPost('/chat/' + id + '/pin-chat', listFields({ on: info.pinned ? '0' : '1' }), afterChange);
        } }];
        // Pinned chats can be moved among the pins, one place at a time.
        if (info.canMoveUp) {
          buttons.push({ label: 'Move up', run: function () {
            listPost('/chat/' + id + '/pin-move', listFields({ dir: 'up' }), afterChange);
          } });
        }
        if (info.canMoveDown) {
          buttons.push({ label: 'Move down', run: function () {
            listPost('/chat/' + id + '/pin-move', listFields({ dir: 'down' }), afterChange);
          } });
        }
        buttons.push({ label: info.archived ? 'Unarchive' : 'Archive', run: function () {
          listPost('/chat/' + id + '/archive', { on: info.archived ? '0' : '1' }, afterChange);
        } });
        buttons.push({ label: 'Add to folder', run: function () {
          folderSheet(id, info.folders);
        } });
        // 1.10.2
        buttons.push({ label: info.unread ? 'Mark as read' : 'Mark as unread', run: function () {
          listPost('/chat/' + id + '/read-state', { read: info.unread ? '1' : '0' }, afterChange);
        } });
        Retro.sheet(buttons);
      });
    };

    // Archived chats: Hide puts it above the search bar, revealed by
    // pulling the list down; Unhide brings it back into the list. (A
    // per-device setting, like Telegram's.) The page reloads in its new form.
    var sheetForArchive = function (row) {
      var hidden = !!row.getAttribute('data-hidden');
      Retro.sheet([{ label: hidden ? 'Unhide' : 'Hide', run: function () {
        listPost('/settings/pref', { name: 'archive', on: hidden ? '0' : '1' }, function (xhr) {
          if (xhr.status === 204) {
            window.location.href = '/chats';
          }
        });
      } }]);
    };

    // The second sheet: each folder, with a check for those the chat is
    // already in (a tap there takes it out), and New folder.
    var folderSheet = function (id, folders) {
      var buttons = folders.map(function (f) {
        return { label: f.name + (f.in ? ' \u2713' : ''), run: function () {
          listPost('/chat/' + id + '/folder', { folder: f.id, on: f.in ? '0' : '1' }, afterChange);
        } };
      });
      buttons.push({ label: 'New folder...', run: function () {
        window.location.href = '/folders/new?chat=' + id;
      } });
      // After the first sheet has closed (its button's click is still running).
      setTimeout(function () { Retro.sheet(buttons); }, 0);
    };

    var rowHoldable = function (box) {
      box.addEventListener('touchstart', function (e) {
        clearTimeout(holdTimer);
        var row = e.target;
        while (row && row !== box && !(row.nodeName === 'LI' && row.classList.contains('chat'))) {
          row = row.parentNode;
        }
        var key = row && row !== box ? row.getAttribute('data-key') : null;
        if (!key || !(key === 'archive' || /^-?\d+$/.test(key)) || e.touches.length !== 1) {
          return;
        }
        holdStart = { x: e.touches[0].clientX, y: e.touches[0].clientY };

        rowHeld = false;
        cancelNextClick = false;
        holdTimer = setTimeout(function () {
          rowHeld = true;
          cancelNextClick = true;
          if (key === 'archive') {
            sheetForArchive(row);
          } else {
            sheetForChat(key);
          }
        }, 600);
      }, false);
      box.addEventListener('touchmove', function (e) {
        if (holdStart && (Math.abs(e.touches[0].clientX - holdStart.x) > 8 || Math.abs(e.touches[0].clientY - holdStart.y) > 8)) {
          clearTimeout(holdTimer);
        }
      }, false);
      // Letting go after a hold: no click on the row (the sheet ignores the
      // one iOS sends anyway, see Retro.sheet).
      box.addEventListener('touchend', function (e) {
        clearTimeout(holdTimer);
        if (rowHeld) {
          rowHeld = false;
          e.preventDefault();
        }
      }, false);
      // A hold opened the sheet: the tap that ends it doesn't open the chat.
      box.addEventListener('click', function (e) {
        if (cancelNextClick) {
          cancelNextClick = false;
          e.preventDefault();
        }
      }, true);
    };
    rowHoldable(live);
  }

  // Archived chats hidden (held and "Hide"): its row at the top of the
  // list is collapsed. Pulling the list down when it's already at the very
  // top opens it; scrolling down closes it again. (iOS 6 sends scroll
  // events only when scrolling stops, so the pull is read from touches, and
  // the row opens when the finger lifts: changing the page mid-swipe
  // interrupts scrolling.) The open state is a class on the list, so it
  // survives refreshes.
  // (archive-hiding: only with JavaScript; without it the row just shows.)
  if (listCount) {
    live.classList.add('archive-hiding');
  }
  if (listCount) {
    var pullFrom = null;
    var pulled = false;
    document.addEventListener('touchstart', function (e) {
      pulled = false;
      pullFrom = scrollTop() <= 0 && e.touches.length === 1 ? e.touches[0].clientY : null;
    }, false);
    document.addEventListener('touchmove', function (e) {
      if (pullFrom !== null && e.touches[0].clientY - pullFrom > 50 && scrollTop() <= 0) {
        pulled = true;
      }
    }, false);
    document.addEventListener('touchend', function () {
      var row = live.querySelector('.archive-row.collapsed');
      if (pulled && row && !live.classList.contains('archive-open')) {
        live.classList.add('archive-open');
      }
      pullFrom = null;
      pulled = false;
    }, false);
  }

  // Called when the chat list scrolls: closes an opened hidden archive
  // once the list has moved down, keeping the chats in view where they were.
  function closeArchiveOnScroll() {
    var row = live.querySelector('.archive-row.collapsed');
    if (!row || !live.classList.contains('archive-open') || scrollTop() <= 0) {
      return;
    }
    var h = row.offsetHeight;
    var top = scrollTop();
    live.classList.add('archive-instant');
    live.classList.remove('archive-open');
    scrollToQuietly(Math.max(0, top - h));
    setTimeout(function () {
      live.classList.remove('archive-instant');
    }, 50);
  }

  // ---- swipe left to reply ----
  // Like Telegram: the message follows the finger to the left, a reply arrow
  // appears, and letting go past SWIPE_REPLY starts a reply. Only clearly
  // sideways moves count; anything else is left to normal scrolling.
  var SWIPE_REPLY = 55;
  var SWIPE_MAX = 80;
  var swipe = null; // { li, x, y, dx, active }

  function startReply(li) {
    var id = li.getAttribute('data-ids').split(',')[0];
    // Focus now, while it still counts as the user's tap (or the keyboard
    // won't open); the name and text come with the message's details.
    setMode({ kind: 'reply', id: id, title: 'Reply', text: '' });
    focusInput();
    request('GET', chatUrl + '/msg/' + id + '?t=' + now(), null, function (xhr) {
      var p = null;
      try {
        p = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (e) { /* ignore */ }
      if (byId('compose-reply').value !== id) {
        return; // the user moved on meanwhile
      }
      if (!p || !p.reply) {
        setMode(null);
        return;
      }
      setMode({ kind: 'reply', id: id, title: 'Reply to ' + p.name, text: p.preview });
    });
  }

  function swipeIcon(li) {
    var icon = li.querySelector('.swipe-reply');
    if (!icon) {
      icon = document.createElement('span');
      icon.className = 'swipe-reply';
      li.appendChild(icon);
    }
    return icon;
  }

  function moveSwipe(dx, animate) {
    var li = swipe.li;
    li.style.webkitTransition = animate ? '-webkit-transform 0.2s ease-out' : 'none';
    // (WebKit can't animate to 'none', so back to 0 is an explicit 0)
    li.style.webkitTransform = 'translate3d(' + dx + 'px,0,0)';
    var icon = swipeIcon(li);
    var progress = Math.min(1, -dx / SWIPE_REPLY);
    icon.style.opacity = String(progress);
    icon.className = 'swipe-reply' + (progress >= 1 ? ' ready' : '');
  }

  // (Not in read-only chats: there's no message box to reply with.)
  if (stick && form && input) {
    live.addEventListener('touchstart', function (e) {
      var li = e.touches.length === 1 ? closestMessage(e.target) : null;
      swipe = li && li.getAttribute('data-ids') && !li.classList.contains('pending')
        ? { li: li, x: e.touches[0].clientX, y: e.touches[0].clientY, dx: 0, active: false, dead: false }
        : null;
    }, false);

    live.addEventListener('touchmove', function (e) {
      if (!swipe || swipe.dead) {
        return;
      }
      var dx = e.touches[0].clientX - swipe.x;
      var dy = e.touches[0].clientY - swipe.y;
      if (!swipe.active) {
        if (Math.abs(dy) > 10 && Math.abs(dy) > Math.abs(dx)) {
          swipe.dead = true; // scrolling
          return;
        }
        if (dx < -10 && Math.abs(dx) > Math.abs(dy) * 1.5) {
          swipe.active = true;
        } else {
          return;
        }
      }
      e.preventDefault(); // this touch is a swipe, not a scroll
      swipe.dx = Math.max(-SWIPE_MAX, Math.min(0, dx));
      moveSwipe(swipe.dx, false);
    }, false);

    var endSwipe = function () {
      if (!swipe || !swipe.active) {
        swipe = null;
        return;
      }
      var li = swipe.li;
      var reply = swipe.dx <= -SWIPE_REPLY;
      moveSwipe(0, true);
      swipe = null;
      if (reply) {
        startReply(li);
      }
      // Drop the transform after the spring-back: it keeps a GPU layer.
      setTimeout(function () {
        li.style.webkitTransition = '';
        li.style.webkitTransform = '';
      }, 250);
    };
    live.addEventListener('touchend', endSwipe, false);
    live.addEventListener('touchcancel', endSwipe, false);
  }

  function closestMessage(node) {
    while (node && node !== live) {
      if (node.nodeName === 'LI') {
        return node.classList.contains('msg') ? node : null;
      }
      node = node.parentNode;
    }
    return null;
  }

  if (stick) {
    document.addEventListener('click', function (e) {
      var node = e.target;
      // Reply quotes and the pinned banner jump to their message.
      for (var n = node; n && n !== document; n = n.parentNode) {
        // A spoiler: the first tap reveals it.
        if (n.classList && n.classList.contains('spoiler') && !n.classList.contains('revealed')) {
          // (1.13.2) All of the message's text spoilers at once.
          var msg = n;
          while (msg && msg !== document && !(msg.classList && msg.classList.contains('msg'))) msg = msg.parentNode;
          var all = msg && msg !== document ? msg.querySelectorAll('span.spoiler') : [n];
          for (var k = 0; k < all.length; k++) all[k].classList.add('revealed');
          n.classList.add('revealed');
          e.preventDefault();
          return;
        }
        if (n.getAttribute && n.getAttribute('data-reply')) {
          openReply(n, e);
          return;
        }
        // A big animated emoji (1.5.0) plays again; beside it, the menu.
        if (n.classList && n.classList.contains('animoji')) {
          var face = n.querySelector('img[data-playing]');
          if (face) {
            var gifSrc = face.src;
            face.src = face.getAttribute('data-still');
            setTimeout(function () { face.src = gifSrc; }, 30);
          }
          e.preventDefault();
          return;
        }
        // A sticker opens its pack (1.1.1); beside it, the message menu.
        if (n.getAttribute && n.getAttribute('data-set') && openPack) {
          e.preventDefault();
          openPack(n.getAttribute('data-set'));
          return;
        }
        if (n.classList && (n.classList.contains('photo') || n.classList.contains('media-item') || n.nodeName === 'A' || n.id === 'sheet')) {
          return; // photos and links have their own handling
        }
      }
      var li = closestMessage(node);
      if (!li || li.classList.contains('pending') || !li.getAttribute('data-ids')) {
        return;
      }
      // Text being selected (long press): don't open the sheet.
      if (window.getSelection && String(window.getSelection())) {
        return;
      }
      var first = li.getAttribute('data-ids').split(',')[0];
      request('GET', chatUrl + '/msg/' + first + '?t=' + now(), null, function (xhr) {
        if (xhr.status !== 200) {
          return;
        }
        try {
          sheetFor(li, JSON.parse(xhr.responseText));
        } catch (err) { /* ignore a broken answer */ }
      });
    }, false);
  }

  if (stick && around) {
    // Opened at a message: scroll to it (it's highlighted by the server).
    var target = findMessage(around);
    if (target) {
      showMessage(target);
    }
    window.onload = function () {
      if (target) {
        showMessage(target);
      }
      afterView();
    };
  } else if (stick && /^thread=/.test(thread)) {
    // A post's comments open at the top, like Telegram: the post, then the
    // comments from the first one down. (Not older-loading here: the user
    // starts at the top on purpose.)
    var toTop = function () {
      scrollToQuietly(0);
      updateJump();
    };
    toTop();
    window.onload = function () {
      toTop();
      afterView();
    };
  } else if (stick && live.getAttribute('data-goto')) {
    // Opened at a message on a live page (back from a post's comments).
    var gotoTarget = findMessage(live.getAttribute('data-goto'));
    var openAtGoto = function () {
      if (gotoTarget) {
        scrollToQuietly(Math.max(0, pageTopOf(gotoTarget) - window.innerHeight / 3));
      } else {
        toBottom();
      }
      updateJump();
    };
    openAtGoto();
    window.onload = function () {
      openAtGoto();
      afterView();
    };
  } else if (stick && byId('unread-line')) {
    // Unread messages: open at the "Unread messages" line, not the bottom.
    var openAtUnread = function () {
      scrollToQuietly(Math.max(0, pageTopOf(byId('unread-line')) - 60));
      updateJump();
    };
    openAtUnread();
    window.onload = function () {
      openAtUnread();
      afterView();
    };
  } else if (stick) {
    // The #bottom anchor already does this without JS; this covers old
    // Safari versions that drop the anchor after a redirect.
    toBottom();
    window.onload = function () {
      toBottom();
      updateJump();
      afterView();
      // A short chat may already be near the top.
      if (nearTop()) {
        loadOlder();
      }
    };
  }
  // The send bar may be taller than the default room under the messages
  // (e.g. with the scheduled link).
  if (stick) {
    fitSpacer();
  }
  // No version (a page opened at an older message): no live updates.
  if (version !== null) {
    schedule();
  }
})();
