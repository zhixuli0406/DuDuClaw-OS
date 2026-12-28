(function () {
  'use strict';

  function safeTrack(name, props) {
    if (typeof window.plausible === 'function') window.plausible(name, { props: props });
  }

  function initTrustChain(drawing, reducedMotion) {
    const canvas = drawing.querySelector('.trust-canvas');
    const context = canvas.getContext('2d');
    if (!context) return () => {};

    const ports = [...drawing.querySelectorAll('.iso-port')];
    const green = '#34d399';
    const duration = 920;
    let frame = 0;
    let started = 0;

    function paint(now) {
      frame = 0;
      const box = canvas.getBoundingClientRect();
      if (!box.width || !box.height) return;
      const pixelRatio = window.devicePixelRatio || 1;
      const width = Math.round(box.width * pixelRatio);
      const height = Math.round(box.height * pixelRatio);
      if (canvas.width !== width || canvas.height !== height) {
        canvas.width = width;
        canvas.height = height;
      }

      context.setTransform(pixelRatio, 0, 0, pixelRatio, 0, 0);
      context.clearRect(0, 0, box.width, box.height);
      const points = ports.map(port => {
        const point = new DOMPoint(port.cx.baseVal.value, port.cy.baseVal.value)
          .matrixTransform(port.getScreenCTM());
        return { x: point.x - box.left, y: point.y - box.top };
      });
      const bottom = points[0];
      const top = points.at(-1);
      context.lineWidth = 1;
      context.strokeStyle = '#447d68';
      context.beginPath();
      context.moveTo(bottom.x, bottom.y);
      for (const point of points.slice(1)) context.lineTo(point.x, point.y);
      context.stroke();

      if (reducedMotion.matches) return;
      const progress = Math.min((now - started) / duration, 1);
      if (progress >= 1) return;
      const signal = bottom.y + (top.y - bottom.y) * progress;
      context.strokeStyle = green;
      context.beginPath();
      context.moveTo(bottom.x, Math.min(bottom.y, signal + 30));
      context.lineTo(bottom.x, signal);
      context.stroke();
      frame = requestAnimationFrame(paint);
    }

    function refresh() {
      if (!frame) frame = requestAnimationFrame(paint);
    }

    new ResizeObserver(refresh).observe(canvas);
    reducedMotion.addEventListener('change', refresh);
    return () => {
      started = performance.now();
      refresh();
    };
  }

  function initSpecSheet() {
    const nav = document.querySelector('[data-chapter-nav]');
    if (!nav) return;

    const navLinks = [...nav.querySelectorAll('a')];
    const chapters = navLinks.map(link => document.getElementById(link.hash.slice(1)));
    const heroRun = document.querySelector('.blueprint-run');
    const hero = heroRun?.querySelector('.blueprint');
    const isolation = document.querySelector('[data-isolation]');
    const drawing = document.querySelector('[data-iso]');
    const entries = [...document.querySelectorAll('[data-layer-entry]')];
    const buttons = [...document.querySelectorAll('[data-layer-select]')];
    const graphics = drawing ? [...drawing.querySelectorAll('[data-cutaway-layer]')] : [];
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const pulse = drawing ? initTrustChain(drawing, reducedMotion) : () => {};
    let frame = 0;
    let scrollLayer;
    let manualScrollY;

    function selectLayer(layer, track = false) {
      if (!drawing) return;
      if (track) {
        manualScrollY = window.scrollY;
        scrollLayer = undefined;
        safeTrack('os_arch_layer_select', { layer: 'L' + layer });
      }
      if (drawing.dataset.focusLayer === layer) {
        if (track) pulse();
        return;
      }
      drawing.dataset.focusLayer = layer;
      for (const button of buttons) {
        button.setAttribute('aria-pressed', String(button.dataset.layerSelect === layer));
      }
      for (const graphic of graphics) {
        graphic.toggleAttribute('data-focused', graphic.dataset.cutawayLayer === layer);
      }
      pulse();
    }

    function update(fromScroll = false) {
      const navBox = nav.getBoundingClientRect();
      const chapter = chapters.findLast(section => section.getBoundingClientRect().top <= 28) ?? chapters[0];
      for (const link of navLinks) {
        if (link.hash === '#' + chapter.id) link.setAttribute('aria-current', 'location');
        else link.removeAttribute('aria-current');
      }
      if (hero) {
        const edge = heroRun.getBoundingClientRect().bottom;
        const paperLinks = navLinks.map(link => {
          const box = link.getBoundingClientRect();
          return edge < (box.top + box.bottom) / 2;
        });
        document.body.toggleAttribute('data-paper', edge < (navBox.top + navBox.bottom) / 2);
        navLinks.forEach((link, index) => link.toggleAttribute('data-paper', paperLinks[index]));
      }

      if (!fromScroll || !isolation || reducedMotion.matches) return;
      // A queued scroll update can arrive just after a button was brought into view.
      if (manualScrollY === window.scrollY) return;
      manualScrollY = undefined;
      let layer;
      const section = isolation.getBoundingClientRect();
      const readingLine = window.innerHeight * .52;
      if (section.top < readingLine && section.bottom > readingLine) {
        layer = entries.findLast(row => row.getBoundingClientRect().top <= readingLine)?.dataset.layerEntry;
      } else if (heroRun && window.scrollY < heroRun.offsetHeight - hero.offsetHeight + 1) {
        const frameCount = entries.length;
        const travel = Math.max(1, heroRun.offsetHeight - hero.offsetHeight);
        const index = Math.min(frameCount - 1, Math.floor(window.scrollY / travel * frameCount));
        layer = entries[index]?.dataset.layerEntry;
      }

      if (layer && layer !== scrollLayer) selectLayer(layer);
      scrollLayer = layer;
    }

    function scheduleUpdate() {
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        update(true);
      });
    }

    buttons.forEach(button => {
      button.disabled = false;
      button.addEventListener('click', () => selectLayer(button.dataset.layerSelect, true));
      button.addEventListener('keydown', event => {
        const group = [...(button.closest('.blueprint-select, .layer-register'))
          .querySelectorAll('[data-layer-select]')];
        const index = group.indexOf(button);
        const target = {
          ArrowRight: (index + 1) % group.length,
          ArrowDown: (index + 1) % group.length,
          ArrowLeft: (index + group.length - 1) % group.length,
          ArrowUp: (index + group.length - 1) % group.length,
          Home: 0,
          End: group.length - 1,
        }[event.key];
        if (target === undefined) return;
        event.preventDefault();
        group[target].focus();
        selectLayer(group[target].dataset.layerSelect, true);
      });
    });

    if (drawing && !reducedMotion.matches) selectLayer(entries[0].dataset.layerEntry);
    window.addEventListener('scroll', scheduleUpdate, { passive: true });
    window.addEventListener('resize', scheduleUpdate);
    window.addEventListener('hashchange', scheduleUpdate);
    reducedMotion.addEventListener('change', () => update(!reducedMotion.matches));
    update(true);
  }

  function initHardwareMatrixFilter() {
    var filterBar = document.querySelector('[data-hw-filter-bar]');
    var tbody = document.querySelector('[data-hw-matrix-body]');
    if (!filterBar || !tbody) return;

    var buttons = Array.prototype.slice.call(filterBar.querySelectorAll('[data-hw-filter]'));
    var rows = Array.prototype.slice.call(tbody.querySelectorAll('[data-hw-status]'));
    var countEl = document.getElementById('hw-count');

    function applyFilter(mode) {
      var visible = 0;
      rows.forEach(function (row) {
        var status = row.getAttribute('data-hw-status');
        var show = mode === 'all' || status === mode;
        row.hidden = !show;
        if (show) visible += 1;
      });
      buttons.forEach(function (btn) {
        btn.setAttribute('aria-pressed', btn.getAttribute('data-hw-filter') === mode ? 'true' : 'false');
      });
      if (countEl) {
        countEl.textContent = '\u986f\u793a ' + visible + ' / ' + rows.length + ' \u9805';
      }
      safeTrack('os_hardware_filter', { status: mode });
    }

    buttons.forEach(function (btn) {
      btn.addEventListener('click', function () {
        applyFilter(btn.getAttribute('data-hw-filter') || 'all');
      });
    });

    applyFilter('all');
  }

  initSpecSheet();
  initHardwareMatrixFilter();
}());
