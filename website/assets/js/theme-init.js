/* Apply stored theme before first paint and mark JavaScript as active. */
(function () {
  var root = document.documentElement;
  root.setAttribute('data-js', '');
  try {
    var stored = localStorage.getItem('duduclaw-os-theme');
    if (stored === 'light' || stored === 'dark') {
      root.setAttribute('data-theme', stored);
    }
  } catch (err) {
    /* Storage unavailable; fall back to system preference. */
  }
}());
