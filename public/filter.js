/* Retrogram: the chat / contact picker on the folder and New group pages
   (Safari 6, ES5). The list is a short box that scrolls by itself; this
   shows the search box above it, hides rows whose name doesn't contain
   what was typed, counts the ticked ones, and keeps a scroll inside the box
   from moving the page. Without JavaScript the box still scrolls, without
   search. */
(function () {
  var input = document.getElementById('contact-filter');
  var list = document.getElementById('contacts');
  if (!input || !list) {
    return;
  }
  input.parentNode.style.display = 'block';
  var rows = list.querySelectorAll('.contact');
  input.addEventListener('input', function () {
    var q = input.value.toLowerCase().replace(/^\s+|\s+$/g, '');
    Array.prototype.forEach.call(rows, function (row) {
      row.style.display = !q || row.getAttribute('data-name').indexOf(q) !== -1 ? '' : 'none';
    });
    list.scrollTop = 1;
  }, false);

  var count = document.getElementById('picked-count');
  function updateCount() {
    if (!count) {
      return;
    }
    var n = list.querySelectorAll('input:checked').length;
    count.textContent = n ? ' · ' + n + ' selected' : '';
  }
  list.addEventListener('change', updateCount, false);
  updateCount();

  // iOS 6 passes a scroll on to the page once the box is at its top or
  // bottom, so it's never left exactly there; and when the box has nothing
  // to scroll (a short search result), moves are cancelled.
  list.addEventListener('touchstart', function () {
    var max = list.scrollHeight - list.clientHeight;
    if (max > 0) {
      if (list.scrollTop <= 0) {
        list.scrollTop = 1;
      } else if (list.scrollTop >= max) {
        list.scrollTop = max - 1;
      }
    }
  }, false);
  list.addEventListener('touchmove', function (e) {
    if (list.scrollHeight - list.clientHeight <= 0) {
      e.preventDefault();
    }
  }, false);
})();
