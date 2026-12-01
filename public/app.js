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

  document.addEventListener('touchstart', function () {
    touching = true;
  }, false);

  function touchEnded() {
    touching = false;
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

  function updateJump() {
    if (jump && !around) {
      jump.className = atBottom() ? 'jump' : 'jump show';
    }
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

  if (jump && !around) {
    jump.onclick = jumpToLatest;
  }
  if (byId('latest')) {
    byId('latest').onclick = jumpToLatest;
  }

  // ---- live updates ----

  // Swaps in a new list from the server (poll or send response).
  function applyList(xhr) {
    var v = xhr.getResponseHeader('X-List-Version');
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
    if (keepBottom) {
      // Also while typing: the send bar is then part of the page (see
      // .typing in style.css), so following new messages keeps it in view.
      toBottom();
    } else if (stick) {
      scrollToQuietly(pageHeight() - fromBottom);
    }
    if (stick) {
      restorePhotos();
      autoLoadPhotos();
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
    var q = '?v=' + encodeURIComponent(version) + (asked ? '&since=' + encodeURIComponent(asked) : '') +
      (listCount ? '&n=' + listCount : '') + '&t=' + now();
    request('GET', url + q, null, function (xhr) {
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
    request('GET', url + '?from=' + listCount + '&t=' + now(), null, function (xhr) {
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
  }

  if (listCount) {
    window.onscroll = function () {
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
    olderLink.href = url.replace('/messages', '') + '?before=' + oldest;
    // Keep the same messages on screen.
    scrollToQuietly(top + pageHeight() - height);
    restorePhotos();
    autoLoadPhotos();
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
    request('GET', url + '?before=' + encodeURIComponent(oldest) + '&t=' + now(), null, function (xhr) {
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
      var movedUp = top < lastTop;
      lastTop = top;
      updateJump();
      autoLoadPhotos();
      if (now() < ignoreScrollUntil) {
        return;
      }
      if (movedUp && nearTop()) {
        loadOlder();
      }
    };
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

  function autoLoadPhotos() {
    if (!autoPhotos) {
      return;
    }
    var top = scrollTop() - window.innerHeight;
    var bottom = scrollTop() + window.innerHeight * 2;
    Array.prototype.forEach.call(live.querySelectorAll('.photo'), function (el) {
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

  function restorePhotos() {
    Array.prototype.forEach.call(live.querySelectorAll('.photo'), function (el) {
      if (loadedPhotos[el.getAttribute('data-src')]) {
        showPhoto(el);
      }
    });
  }

  // Full-screen viewer. With a message id (msgId), it also loads the chat's
  // photos around this one (/chat/:id/media), shows "N of total" at the top
  // and lets the user swipe to the previous (older) or next (newer) photo.
  var mediaUrl = url ? url.replace(/\/messages$/, '/media') : '';

  function openViewer(src, msgId) {
    var viewer = document.createElement('div');
    viewer.id = 'viewer';
    viewer.innerHTML = '<div class="viewer-bar"><span class="viewer-count"></span></div>' +
      '<span class="viewer-loading">Loading...</span><img alt="">';
    var img = viewer.lastChild;
    var count = viewer.querySelector('.viewer-count');
    var items = [];   // { id, full, pos }, oldest first
    var index = -1;
    var total = 0;
    var currentId = msgId ? Number(msgId) : 0;

    function show(photoSrc) {
      viewer.classList.remove('ready');
      img.onload = function () {
        viewer.classList.add('ready');
      };
      img.src = photoSrc;
    }

    function updateCount() {
      var item = items[index];
      count.textContent = item && item.pos ? item.pos + ' of ' + total : '';
      // (classList.toggle's second argument isn't supported on iOS 6)
      if (count.textContent) {
        viewer.classList.add('has-count');
      } else {
        viewer.classList.remove('has-count');
      }
    }

    // Loads the next and previous photos ahead, so swiping shows them quickly.
    function preload() {
      [index - 1, index + 1].forEach(function (i) {
        if (items[i]) {
          new Image().src = items[i].full;
        }
      });
    }

    // Fetches the photos around `id` and merges them into the list.
    function fetchAround(id) {
      if (!mediaUrl) {
        return;
      }
      request('GET', mediaUrl + '?at=' + encodeURIComponent(id) + '&t=' + now(), null, function (xhr) {
        if (xhr.status !== 200 || !viewer.parentNode) {
          return;
        }
        var data;
        try {
          data = JSON.parse(xhr.responseText);
        } catch (e) {
          return;
        }
        var byId = {};
        items.concat(data.items).forEach(function (item) {
          if (!byId[item.id] || item.pos) {
            byId[item.id] = item;
          }
        });
        items = Object.keys(byId).map(function (k) { return byId[k]; })
          .sort(function (a, b) { return a.id - b.id; });
        total = data.total;
        index = items.map(function (i) { return i.id; }).indexOf(currentId);
        updateCount();
        preload();
      });
    }

    function close() {
      if (viewer.parentNode) {
        viewer.parentNode.removeChild(viewer);
      }
    }

    var nav = {
      // dir: +1 = next (newer, swipe left), -1 = previous (older, swipe right)
      canGo: function (dir) {
        return index >= 0 && !!items[index + dir];
      },
      go: function (dir) {
        index += dir;
        currentId = items[index].id;
        zoom.slideOut(dir, function () {
          show(items[index].full);
          updateCount();
          preload();
          // Near the end of what's loaded: fetch more around this photo.
          if (index < 3 || index > items.length - 4) {
            fetchAround(currentId);
          }
        });
      }
    };

    // Without touch (desktop testing) a click closes; on the phone, taps
    // are handled by zoomable (which stops the click).
    viewer.onclick = close;
    var zoom = zoomable(viewer, img, close, nav);
    show(src);
    document.body.appendChild(viewer);
    if (currentId) {
      fetchAround(currentId);
    }
  }

  // Pinch to zoom for the full-screen viewer. The page itself can't zoom
  // (user-scalable=no), so this is done with touch events and a GPU
  // transform (translate3d + scale) on the image:
  //   - two fingers: zoom around the point between them (1x-4x), and move
  //   - one finger: move the zoomed image, within its edges
  //   - double tap: zoom to 2.5x at that point, or back to 1x
  //   - single tap: close (after a short wait, in case it's a double tap)
  //   - not zoomed in: a sideways swipe goes to the next/previous photo
  //     (nav.canGo / nav.go); a short one springs back
  var SWIPE_MIN = 60;
  var ZOOM_MAX = 4;
  var ZOOM_DOUBLE_TAP = 2.5;

  function zoomable(viewer, img, close, nav) {
    var scale = 1;
    var x = 0; // translation, in screen pixels, from the centered position
    var y = 0;
    var start = null;
    var moved = false;
    var lastTap = 0;
    var tapTimer = null;
    var lastPoint = null;
    var swiping = false;

    function clamp(v, lo, hi) {
      return Math.min(hi, Math.max(lo, v));
    }

    function apply(animate) {
      img.style.webkitTransition = animate ? '-webkit-transform 0.2s ease-out' : 'none';
      img.style.webkitTransform = 'translate3d(' + x + 'px,' + y + 'px,0) scale(' + scale + ')';
    }

    // Point relative to the screen center (where the image is centered).
    function point(t) {
      return { x: t.clientX - window.innerWidth / 2, y: t.clientY - window.innerHeight / 2 };
    }

    // Changes the scale so that the image point under p stays under p.
    function zoomAt(p, from, newScale) {
      x = p.x - (p.x - from.x) * newScale / from.scale;
      y = p.y - (p.y - from.y) * newScale / from.scale;
      scale = newScale;
    }

    // Snaps back into range: scale 1-4, and no empty space past the edges.
    function settle() {
      if (scale < 1) {
        scale = 1;
      } else if (scale > ZOOM_MAX) {
        zoomAt(lastPoint || { x: 0, y: 0 }, { x: x, y: y, scale: scale }, ZOOM_MAX);
      }
      var maxX = Math.max(0, (img.offsetWidth * scale - window.innerWidth) / 2);
      var maxY = Math.max(0, (img.offsetHeight * scale - window.innerHeight) / 2);
      x = clamp(x, -maxX, maxX);
      y = clamp(y, -maxY, maxY);
      apply(true);
    }

    function pinchState(touches) {
      var a = point(touches[0]);
      var b = point(touches[1]);
      return {
        dist: Math.max(1, Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y))),
        mid: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 },
        x: x,
        y: y,
        scale: scale
      };
    }

    function panState(t) {
      var p = point(t);
      return { px: p.x, py: p.y, x: x, y: y, scale: scale };
    }

    function tap(p) {
      var now = new Date().getTime();
      if (now - lastTap < 300) {
        clearTimeout(tapTimer);
        lastTap = 0;
        if (scale > 1) {
          scale = 1;
          x = 0;
          y = 0;
          apply(true);
        } else {
          zoomAt(p, { x: x, y: y, scale: scale }, ZOOM_DOUBLE_TAP);
          settle();
        }
        return;
      }
      lastTap = now;
      tapTimer = setTimeout(close, 300);
    }

    viewer.addEventListener('touchstart', function (e) {
      e.preventDefault(); // no page scrolling under the viewer, no click
      if (e.touches.length >= 2) {
        start = pinchState(e.touches);
        moved = true;
      } else if (e.touches.length === 1) {
        start = panState(e.touches[0]);
        moved = false;
        swiping = false;
      }
    }, false);

    viewer.addEventListener('touchmove', function (e) {
      e.preventDefault();
      if (!start) {
        return;
      }
      if (e.touches.length >= 2 && start.dist) {
        var now = pinchState(e.touches);
        // A little past the limits while pinching; settle() snaps back.
        var newScale = clamp(start.scale * now.dist / start.dist, 0.8, ZOOM_MAX * 1.25);
        x = start.x;
        y = start.y;
        zoomAt(start.mid, start, newScale);
        // Moving the fingers together moves the image too.
        x += now.mid.x - start.mid.x;
        y += now.mid.y - start.mid.y;
        lastPoint = now.mid;
        apply(false);
      } else if (e.touches.length === 1 && start.px !== undefined) {
        var p = point(e.touches[0]);
        if (Math.abs(p.x - start.px) > 6 || Math.abs(p.y - start.py) > 6) {
          moved = true;
        }
        if (scale > 1) {
          x = start.x + p.x - start.px;
          y = start.y + p.y - start.py;
          apply(false);
        } else if (nav && moved) {
          // Not zoomed: the photo follows the finger sideways (swipe).
          swiping = true;
          x = p.x - start.px;
          y = 0;
          apply(false);
        }
      }
    }, false);

    function endSwipe() {
      var dir = x < 0 ? 1 : -1;
      if (Math.abs(x) > SWIPE_MIN && nav.canGo(dir)) {
        nav.go(dir);
      } else {
        x = 0;
        apply(true);
      }
    }

    function touchEnd(e) {
      e.preventDefault();
      if (e.touches.length === 1) {
        // One finger lifted from a pinch: keep moving with the other one.
        start = panState(e.touches[0]);
        return;
      }
      if (e.touches.length === 0) {
        if (!moved && e.changedTouches.length) {
          tap(point(e.changedTouches[0]));
        } else if (swiping) {
          endSwipe();
        } else {
          settle();
        }
        swiping = false;
        start = null;
      }
    }
    viewer.addEventListener('touchend', touchEnd, false);
    viewer.addEventListener('touchcancel', touchEnd, false);

    return {
      // Slides the photo off screen (dir +1: to the left), then calls done()
      // and puts the (new) photo back in the middle, unzoomed.
      slideOut: function (dir, done) {
        x = -dir * window.innerWidth;
        y = 0;
        apply(true);
        setTimeout(function () {
          scale = 1;
          x = 0;
          y = 0;
          apply(false);
          done();
        }, 200);
      }
    };
  }

  if (stick) {
    document.addEventListener('click', function (e) {
      var el = findPhoto(e.target);
      if (!el) {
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
    };
    form.onsubmit = function () {
      var text = input.value;
      var forwarding = !!byId('compose-fwd-from').value;
      if (sending || (!/\S/.test(text) && !forwarding)) {
        return false;
      }
      sending = true;
      sendButton.disabled = true;
      var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value) +
        '&text=' + encodeURIComponent(text) +
        '&reply_to=' + encodeURIComponent(byId('compose-reply').value) +
        '&edit=' + encodeURIComponent(byId('compose-edit').value) +
        '&fwd_from=' + encodeURIComponent(byId('compose-fwd-from').value) +
        '&fwd_ids=' + encodeURIComponent(byId('compose-fwd-ids').value) +
        (oldest ? '&since=' + encodeURIComponent(oldest) : '');
      request('POST', form.action, body, function (xhr) {
        sending = false;
        sendButton.disabled = false;
        if (xhr.status === 200 && around) {
          // Sent from a page opened at an older message: go to the latest.
          window.location.href = chatUrl + '#bottom';
          return;
        }
        if (xhr.status === 200) {
          input.value = '';
          setMode(null);
          showError('');
          forceBottom = true;
          applyList(xhr);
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

  // A reply quote or the pinned banner: go to the message if it's on the
  // page, otherwise let the link open the chat around it.
  function openReply(link, e) {
    var el = findMessage(link.getAttribute('data-reply'));
    if (el) {
      e.preventDefault();
      showMessage(el);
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

  function closeSheet() {
    var sheet = byId('sheet');
    var backdrop = byId('sheet-backdrop');
    if (sheet) {
      sheet.parentNode.removeChild(sheet);
    }
    if (backdrop) {
      backdrop.parentNode.removeChild(backdrop);
    }
  }

  // buttons: [{ label, danger, run }]
  function openSheet(buttons) {
    closeSheet();
    var backdrop = document.createElement('div');
    backdrop.id = 'sheet-backdrop';
    backdrop.onclick = closeSheet;
    var sheet = document.createElement('div');
    sheet.id = 'sheet';
    buttons.concat([{ label: 'Cancel', cancel: true, run: function () {} }]).forEach(function (b) {
      var button = document.createElement('a');
      button.href = '#';
      button.className = 'sheet-button' + (b.danger ? ' danger' : '') + (b.cancel ? ' cancel' : '');
      button.textContent = b.label;
      button.onclick = function () {
        closeSheet();
        b.run();
        return false;
      };
      sheet.appendChild(button);
    });
    document.body.appendChild(backdrop);
    document.body.appendChild(sheet);
    setTimeout(function () {
      sheet.classList.add('open');
      backdrop.classList.add('open');
    }, 10);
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

  function sheetFor(li, p) {
    var ids = li.getAttribute('data-ids');
    var id = ids.split(',')[0];
    var buttons = [];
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
        openSheet(choices);
      } });
    }
    if (buttons.length) {
      openSheet(buttons);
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
          n.classList.add('revealed');
          e.preventDefault();
          return;
        }
        if (n.getAttribute && n.getAttribute('data-reply')) {
          openReply(n, e);
          return;
        }
        if (n.classList && (n.classList.contains('photo') || n.nodeName === 'A' || n.id === 'sheet')) {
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
      autoLoadPhotos();
    };
  } else if (stick) {
    // The #bottom anchor already does this without JS; this covers old
    // Safari versions that drop the anchor after a redirect.
    toBottom();
    window.onload = function () {
      toBottom();
      updateJump();
      autoLoadPhotos();
      // A short chat may already be near the top.
      if (nearTop()) {
        loadOlder();
      }
    };
  }
  // No version (a page opened at an older message): no live updates.
  if (version !== null) {
    schedule();
  }
})();
