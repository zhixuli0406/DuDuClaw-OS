/* DuDuClaw OS website core behaviour (Blueprint & Spec Sheet).
   Zero framework, zero build step, strict CSP (zero inline scripts or handlers).

   RELEASE — single source of truth for active published release metadata in JS.
   Update this object AND matching static text in HTML when a new OS version ships.
   --------------------------------------------------------------------------- */
var RELEASE = {
  version: 'v0.6.0',
  date: '2026-12-23',
  platform: '1.88.0',
  kernel: 'Linux 6.18',
  yocto: 'Yocto Project 6.0 "wrynose"',
  stage: 'pre-GA preview (latest published)',
  previous: 'v0.5.0',
  nextCandidate: {
    version: 'v1.0.0',
    platform: '1.89.0',
    stage: 'GA candidate (isolated swtpm verified; pre-release legal & security convergence)'
  },
  repo: 'https://github.com/zhixuli0406/DuDuClaw-OS',
  downloadBase: 'https://github.com/zhixuli0406/DuDuClaw-OS/releases/download/v0.6.0/',
  minisignKey: 'RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n',
  assets: [
    {
      file: 'duduclaw-os-duduclaw-genericx86-64-v0.6.0.live-desktop.iso',
      bytes: 2083520512,
      size: '1.94 GiB',
      edition: 'desktop',
      form: 'iso',
      machine: 'generic'
    },
    {
      file: 'duduclaw-os-duduclaw-qemux86-64-v0.6.0.live-desktop.iso',
      bytes: 2072322048,
      size: '1.93 GiB',
      edition: 'desktop',
      form: 'iso',
      machine: 'qemu'
    },
    {
      file: 'duduclaw-os-duduclaw-genericx86-64-v0.6.0.wic.zst',
      bytes: 1804053696,
      size: '1.68 GiB',
      edition: 'desktop',
      form: 'wic',
      machine: 'generic'
    },
    {
      file: 'duduclaw-os-duduclaw-qemux86-64-v0.6.0.wic.zst',
      bytes: 1799762763,
      size: '1.68 GiB',
      edition: 'desktop',
      form: 'wic',
      machine: 'qemu'
    },
    {
      file: 'duduclaw-os-duduclaw-genericx86-64-v0.6.0.live.iso',
      bytes: 569376768,
      size: '543 MiB',
      edition: 'base',
      form: 'iso',
      machine: 'generic'
    },
    {
      file: 'duduclaw-os-duduclaw-genericx86-64-v0.6.0.live.wic.zst',
      bytes: 289843922,
      size: '276 MiB',
      edition: 'base',
      form: 'wic',
      machine: 'generic'
    }
  ]
};

(function () {
  'use strict';

  function each(list, fn) {
    Array.prototype.forEach.call(list, fn);
  }

  /* ---------- tabs ---------- */

  function initTabs() {
    each(document.querySelectorAll('[role="tablist"]'), function (list) {
      var tabs = Array.prototype.slice.call(list.querySelectorAll('[role="tab"]'));
      if (!tabs.length) return;

      function select(tab, focus) {
        tabs.forEach(function (t) {
          var on = t === tab;
          t.setAttribute('aria-selected', on ? 'true' : 'false');
          t.setAttribute('tabindex', on ? '0' : '-1');
          var panel = document.getElementById(t.getAttribute('aria-controls'));
          if (panel) panel.hidden = !on;
        });
        if (focus) tab.focus();
      }

      tabs.forEach(function (tab, index) {
        tab.addEventListener('click', function () {
          select(tab, false);
        });
        tab.addEventListener('keydown', function (evt) {
          var next = null;
          if (evt.key === 'ArrowRight' || evt.key === 'ArrowDown') {
            next = tabs[(index + 1) % tabs.length];
          } else if (evt.key === 'ArrowLeft' || evt.key === 'ArrowUp') {
            next = tabs[(index - 1 + tabs.length) % tabs.length];
          } else if (evt.key === 'Home') {
            next = tabs[0];
          } else if (evt.key === 'End') {
            next = tabs[tabs.length - 1];
          }
          if (next) {
            evt.preventDefault();
            select(next, true);
          }
        });
      });

      var initial =
        tabs.filter(function (t) {
          return t.getAttribute('aria-selected') === 'true';
        })[0] || tabs[0];
      select(initial, false);
    });
  }

  /* ---------- copy to clipboard with full fallback & catch guard ---------- */

  function fallbackCopy(text) {
    return new Promise(function (resolve, reject) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.className = 'clipboard-fallback';
      document.body.appendChild(area);
      try {
        area.focus();
        area.select();
        var ok = document.execCommand && document.execCommand('copy');
        if (ok) resolve();
        else reject(new Error('execCommand copy rejected'));
      } catch (err) {
        reject(err);
      } finally {
        if (area.parentNode) {
          area.parentNode.removeChild(area);
        }
      }
    });
  }

  function copyText(text) {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      return navigator.clipboard.writeText(text).catch(function () {
        return fallbackCopy(text);
      });
    }
    return fallbackCopy(text);
  }

  function flashCopyLabel(labelEl, text, restoreText, delayMs) {
    if (!labelEl) return;
    if (labelEl._copyTimer) {
      window.clearTimeout(labelEl._copyTimer);
    }
    labelEl.textContent = text;
    labelEl._copyTimer = window.setTimeout(function () {
      labelEl.textContent = restoreText;
      labelEl._copyTimer = null;
    }, delayMs);
  }

  function initCopy() {
    each(document.querySelectorAll('[data-copy]'), function (btn) {
      var label = btn.querySelector('[data-copy-label]');
      var defaultText = label ? label.textContent : '';
      btn.addEventListener('click', function () {
        var target = document.getElementById(btn.getAttribute('data-copy'));
        if (!target) return;
        copyText(target.textContent.trim())
          .then(function () {
            flashCopyLabel(label, '\u5df2\u8907\u88fd', defaultText, 1600);
          })
          .catch(function () {
            flashCopyLabel(label, '\u8acb\u624b\u52d5\u8907\u88fd', defaultText, 2200);
          });
      });
    });
  }

  function initCopyUrl() {
    each(document.querySelectorAll('[data-copy-url]'), function (btn) {
      var label = btn.querySelector('[data-copy-label]');
      var defaultText = label ? label.textContent : '';
      btn.addEventListener('click', function () {
        var url = btn.getAttribute('data-copy-url') || '';
        if (!url) return;
        copyText(url)
          .then(function () {
            flashCopyLabel(label, '\u5df2\u8907\u88fd', defaultText, 1600);
          })
          .catch(function () {
            flashCopyLabel(label, '\u8acb\u624b\u52d5\u8907\u88fd', defaultText, 2200);
          });
      });
    });
  }

  /* ---------- download segmented filter ---------- */

  function initSelector() {
    var selector = document.querySelector('[data-selector]');
    var listing = document.getElementById('asset-list');
    if (!selector || !listing) return;

    var cards = Array.prototype.slice.call(listing.querySelectorAll('.asset'));
    var note = document.getElementById('asset-empty');
    var controls = selector.querySelectorAll('.seg-btn');
    var state = {};

    each(controls, function (btn) {
      if (btn.getAttribute('aria-pressed') === 'true') {
        state[btn.getAttribute('data-group')] = btn.getAttribute('data-value');
      }
    });

    function matches(card) {
      var keys = ['edition', 'form', 'machine'];
      for (var i = 0; i < keys.length; i += 1) {
        var want = state[keys[i]];
        if (want && card.getAttribute('data-' + keys[i]) !== want) return false;
      }
      return true;
    }

    function apply() {
      var shown = 0;
      cards.forEach(function (card) {
        var ok = matches(card);
        card.hidden = !ok;
        if (ok) shown += 1;
      });
      if (note) note.hidden = shown !== 0;
      each(controls, function (btn) {
        var on = state[btn.getAttribute('data-group')] === btn.getAttribute('data-value');
        btn.setAttribute('aria-pressed', on ? 'true' : 'false');
      });
    }

    each(controls, function (btn) {
      btn.addEventListener('click', function () {
        var group = btn.getAttribute('data-group');
        var value = btn.getAttribute('data-value');
        state[group] = state[group] === value ? null : value;
        apply();
      });
    });

    var reset = document.querySelector('[data-selector-reset]');
    if (reset) {
      reset.addEventListener('click', function () {
        state = {};
        apply();
      });
    }

    apply();
  }

  /* ---------- boot ---------- */

  function boot() {
    initTabs();
    initCopy();
    initCopyUrl();
    initSelector();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
}());
