/* Retrogram: the contact filter on the New group page (Safari 6, ES5).
   Shows the filter box and hides contacts whose name doesn't contain what
   was typed. Without JavaScript the page works the same, without the box. */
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
  }, false);
})();
