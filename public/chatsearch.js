// Search in a chat (1.4.0): results as you type (350 ms after the last
// key), and the next 50 near the end of the page (or with "More results").
// Without JavaScript the form and "More results" are plain links.
(function () {
  var form = document.getElementById('chat-search-form');
  var input = document.getElementById('chat-search-input');
  var list = document.getElementById('chat-search-results');
  var total = document.getElementById('chat-search-total');
  if (!form || !input || !list) {
    return;
  }
  var timer = null;
  var seq = 0;
  var loading = false;

  // The search's address: the box, plus the thread's hidden fields.
  function address() {
    var parts = ['q=' + encodeURIComponent(input.value.replace(/^\s+|\s+$/g, ''))];
    var hidden = form.querySelectorAll('input[type="hidden"]');
    for (var i = 0; i < hidden.length; i++) {
      parts.push(encodeURIComponent(hidden[i].name) + '=' + encodeURIComponent(hidden[i].value));
    }
    return form.getAttribute('action') + '?' + parts.join('&');
  }

  function get(target, done) {
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState === 4) {
        done(xhr);
      }
    };
    xhr.open('GET', target + '&t=' + new Date().getTime(), true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.send(null);
  }

  function search() {
    var mine = ++seq;
    var target = address();
    loading = false;
    get(target, function (xhr) {
      if (mine !== seq || xhr.status !== 200) {
        return;
      }
      list.innerHTML = xhr.responseText;
      var n = parseInt(xhr.getResponseHeader('X-Total'), 10) || 0;
      total.textContent = n ? n + (n === 1 ? ' message' : ' messages') : '';
      total.style.display = n ? '' : 'none';
    });
    if (window.history && history.replaceState) {
      history.replaceState(null, '', target);
    }
  }

  input.addEventListener('input', function () {
    clearTimeout(timer);
    timer = setTimeout(search, 350);
  });
  form.onsubmit = function () {
    clearTimeout(timer);
    search();
    input.blur();
    return false;
  };

  // The next batch at the end of the list.
  function more() {
    var link = document.getElementById('chat-search-more');
    if (!link || loading) {
      return;
    }
    loading = true;
    var mine = seq;
    get(address() + '&after=' + link.getAttribute('data-after'), function (xhr) {
      loading = false;
      if (mine !== seq || xhr.status !== 200) {
        return;
      }
      var holder = document.createElement('ul');
      holder.innerHTML = xhr.responseText;
      var row = link.parentNode;
      row.parentNode.removeChild(row);
      while (holder.firstChild) {
        if (!(holder.firstChild.className === 'empty')) {
          list.appendChild(holder.firstChild);
        } else {
          holder.removeChild(holder.firstChild);
        }
      }
    });
  }

  list.addEventListener('click', function (e) {
    if (e.target && e.target.id === 'chat-search-more') {
      e.preventDefault();
      more();
    }
  });
  window.addEventListener('scroll', function () {
    if (window.pageYOffset + window.innerHeight > document.body.scrollHeight - 700) {
      more();
    }
  });
})();
