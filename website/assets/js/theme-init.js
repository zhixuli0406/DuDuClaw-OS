/* Apply stored theme before first paint and enable progressive-enhancement animation hook. */
(function () {
  var root = document.documentElement;
  root.setAttribute('data-js', '');
  var reduced =
    window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (!reduced) {
    root.classList.add('js-anim');
  }
  try {
    var stored = localStorage.getItem('duduclaw-os-theme');
    if (stored === 'light' || stored === 'dark') {
      root.setAttribute('data-theme', stored);
    }
  } catch (err) {
    /* Storage unavailable; fall back to default Hybrid mode. */
  }
}());
