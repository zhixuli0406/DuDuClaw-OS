/* DuDuClaw OS interactive modules (Design System v3 — Hybrid Kinetic Lab).
   External CSP-compliant script powering:
   1. Co-Driving & Emergency Brake Simulator (index.html)
   2. Five-Layer Isolation Interactive Anatomy (architecture.html)
   3. Honest v0.6.0 pre-GA Hardware Matrix Filter (hardware.html) */
(function () {
  'use strict';

  var reducedMotionMq =
    window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;
  var prefersReduced = Boolean(reducedMotionMq && reducedMotionMq.matches);

  function safeTrack(name, props) {
    if (!name || typeof window.plausible !== 'function') return;
    try {
      window.plausible(name, props ? { props: props } : undefined);
    } catch (err) {
      /* Ignore analytics errors. */
    }
  }

  /* ========================================================================
     1. Co-Driving & Emergency Brake Simulator (/)
     ======================================================================== */

  function initCoDriveSimulator() {
    var root = document.querySelector('[data-codrive-sim]');
    if (!root) return;

    var cursor = root.querySelector('[data-sim-cursor]');
    var statusBadge = root.querySelector('[data-sim-status-badge]');
    var arbiterState = root.querySelector('[data-sim-arbiter]');
    var ownerBadge = root.querySelector('[data-sim-owner]');
    var queueBadge = root.querySelector('[data-sim-queue]');
    var logEl = root.querySelector('[data-sim-log]');
    var announceEl = root.querySelector('[data-sim-announce]');
    var frozenBanner = root.querySelector('[data-sim-frozen-banner]');
    var brakeBtn = root.querySelector('[data-sim-action="brake"]');
    var mouseBtn = root.querySelector('[data-sim-action="mouse"]');
    var resumeBtn = root.querySelector('[data-sim-action="resume"]');
    var humanPad = root.querySelector('[data-sim-human-pad]');
    var taskRows = Array.prototype.slice.call(root.querySelectorAll('[data-sim-task]'));

    var waypoints = [
      { x: 264, y: 24, taskIndex: 0 },
      { x: 318, y: 28, taskIndex: 0 },
      { x: 282, y: 74, taskIndex: 1 },
      { x: 332, y: 78, taskIndex: 1 },
      { x: 274, y: 122, taskIndex: 2 },
      { x: 316, y: 126, taskIndex: 2 }
    ];

    var state = 'active';
    var stepIndex = 0;
    var timerId = null;
    var inViewport = true;

    function nowClock() {
      var d = new Date();
      function pad(n) {
        return n < 10 ? '0' + n : String(n);
      }
      return pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
    }

    function applyWaypoint(index) {
      var wp = waypoints[index % waypoints.length];
      if (cursor) {
        cursor.style.transform = 'translate3d(' + wp.x + 'px, ' + wp.y + 'px, 0)';
      }
      taskRows.forEach(function (row, idx) {
        row.setAttribute('data-active', idx === wp.taskIndex ? 'true' : 'false');
      });
    }

    function stopLoop() {
      if (timerId !== null) {
        window.clearInterval(timerId);
        timerId = null;
      }
    }

    function startLoop() {
      stopLoop();
      if (prefersReduced || !inViewport || state !== 'active') return;
      timerId = window.setInterval(function () {
        if (state !== 'active' || !inViewport) return;
        stepIndex = (stepIndex + 1) % waypoints.length;
        applyWaypoint(stepIndex);
      }, 1150);
    }

    function setFrozen(triggerLabel, sourceCode) {
      state = 'frozen';
      stopLoop();
      root.setAttribute('data-sim-state', 'frozen');
      if (statusBadge) {
        statusBadge.textContent = 'FROZEN\uff08\u8f38\u5165\u4ef2\u88c1\u5df2\u63a5\u7ba1\uff09';
      }
      if (arbiterState) {
        arbiterState.textContent = 'ARBITER: HUMAN OVERRIDE';
      }
      if (ownerBadge) {
        ownerBadge.textContent = 'OWNER: seat0 (\u5be6\u9ad4\u9375\u9f20)';
      }
      if (queueBadge) {
        queueBadge.textContent = 'AI QUEUE: DROPPED (0ms)';
      }
      if (frozenBanner) {
        frozenBanner.hidden = false;
      }
      if (logEl) {
        logEl.textContent =
          '[' +
          nowClock() +
          '] [sim-demo \u7db2\u9801\u524d\u7aef\u793a\u610f] duduclaw-comp: [INTERRUPT:' +
          sourceCode +
          '] ' +
          triggerLabel +
          ' -> duduclaw-shadow-0 FROZEN (\u50c5\u66f4\u65b0\u700f\u89bd\u5668\u793a\u610f\u72c0\u614b\uff0c\u4e0d\u64cd\u4f5c\u771f\u5be6\u88dd\u7f6e)';
      }
      if (announceEl) {
        announceEl.textContent =
          '\u7db2\u9801\u524d\u7aef\u4e92\u52d5\u793a\u610f\u5df2\u89f8\u767c\u6025\u505c\uff1a' +
          triggerLabel +
          '\uff0c\u5f71\u5b50\u8f38\u51fa duduclaw-shadow-0 \u5df2\u5207\u63db\u70ba FROZEN \u793a\u610f\u72c0\u614b\uff08\u4e0d\u64cd\u4f5c\u771f\u5be6\u88dd\u7f6e\uff09\u3002';
      }
      if (brakeBtn) brakeBtn.setAttribute('aria-pressed', 'true');
      if (resumeBtn) resumeBtn.disabled = false;
      safeTrack('os_sim_brake', { source: sourceCode });
    }

    function setActive(resumeLabel, transferFocus) {
      state = 'active';
      root.setAttribute('data-sim-state', 'active');
      if (statusBadge) {
        statusBadge.textContent = 'ACTIVE\uff08\u5f71\u5b50\u8f38\u51fa\u53d7\u63a7\u57f7\u884c\u4e2d\uff09';
      }
      if (arbiterState) {
        arbiterState.textContent = 'ARBITER: SHADOW ISOLATED';
      }
      if (ownerBadge) {
        ownerBadge.textContent = 'OWNER: duduclaw-shadow-0';
      }
      if (queueBadge) {
        queueBadge.textContent = 'AI QUEUE: 0 PENDING';
      }
      if (frozenBanner) {
        frozenBanner.hidden = true;
      }
      if (logEl) {
        logEl.textContent =
          '[' +
          nowClock() +
          '] [sim-demo \u7db2\u9801\u524d\u7aef\u793a\u610f] duduclaw-comp: ' +
          resumeLabel +
          ' -> shadow-0 active (\u50c5\u66f4\u65b0\u700f\u89bd\u5668\u793a\u610f\u72c0\u614b\uff0c\u4e0d\u64cd\u4f5c\u771f\u5be6\u88dd\u7f6e)';
      }
      if (announceEl) {
        announceEl.textContent =
          '\u7db2\u9801\u524d\u7aef\u4e92\u52d5\u793a\u610f\u5df2\u6062\u5fa9\u6f14\u7df4\uff1aAI \u6e38\u6a19\u65bc\u5f71\u5b50\u8f38\u51fa duduclaw-shadow-0 \u7e7c\u7e8c\u793a\u610f\u57f7\u884c\uff08\u4e0d\u64cd\u4f5c\u771f\u5be6\u88dd\u7f6e\uff09\u3002';
      }
      if (brakeBtn) brakeBtn.setAttribute('aria-pressed', 'false');
      if (resumeBtn) resumeBtn.disabled = true;
      if (transferFocus && brakeBtn) {
        brakeBtn.focus();
      }
      startLoop();
      safeTrack('os_sim_resume', { source: 'button' });
    }

    function onReducedMotionChange(evt) {
      prefersReduced = Boolean(evt && evt.matches);
      if (prefersReduced) {
        stopLoop();
        stepIndex = 0;
        applyWaypoint(0);
      } else if (state === 'active' && inViewport) {
        startLoop();
      }
    }

    if (reducedMotionMq) {
      if (typeof reducedMotionMq.addEventListener === 'function') {
        reducedMotionMq.addEventListener('change', onReducedMotionChange);
      } else if (typeof reducedMotionMq.addListener === 'function') {
        reducedMotionMq.addListener(onReducedMotionChange);
      }
    }

    applyWaypoint(0);
    if (resumeBtn) resumeBtn.disabled = true;

    if (brakeBtn) {
      brakeBtn.addEventListener('click', function () {
        setFrozen('Super+Esc \u6025\u505c', 'SUPER_ESC');
      });
    }

    if (mouseBtn) {
      mouseBtn.addEventListener('click', function () {
        setFrozen('\u5be6\u9ad4\u6ed1\u9f20\u79fb\u52d5\u63a5\u7ba1', 'SEAT0_POINTER');
      });
    }

    if (humanPad) {
      humanPad.addEventListener('click', function () {
        setFrozen('\u4eba\u985e\u4e3b\u87a2\u5e55\u9ede\u64ca\u63a5\u7ba1', 'SEAT0_CLICK');
      });
    }

    if (resumeBtn) {
      resumeBtn.addEventListener('click', function () {
        setActive('Super+Enter \u4ea4\u9084\u63a7\u5236\u6b0a', true);
      });
    }

    document.addEventListener('keydown', function (evt) {
      var navPanel = document.getElementById('nav-panel');
      if (navPanel && navPanel.getAttribute('data-open') === 'true') return;
      if (evt.key === 'Escape') {
        setFrozen('\u9375\u76e4 Escape / Super+Esc \u6025\u505c', 'KEY_ESCAPE');
      }
    });

    if ('IntersectionObserver' in window) {
      var observer = new IntersectionObserver(
        function (entries) {
          entries.forEach(function (entry) {
            inViewport = entry.isIntersecting;
            if (inViewport && state === 'active') {
              startLoop();
            } else {
              stopLoop();
            }
          });
        },
        { threshold: 0.05 }
      );
      observer.observe(root);
    } else {
      startLoop();
    }
  }

  /* ========================================================================
     2. Five-Layer Isolation Interactive Anatomy (/architecture.html)
     ======================================================================== */

  var LAYER_DATA = {
    '5': {
      code: 'L5',
      name: '\u8996\u7a97\u8207\u4eba\u6a5f\u5171\u99d5\u5c64',
      components: 'duduclaw-comp \u00b7 duduclaw-shell \u00b7 duduclaw-shadow-0',
      mechanism:
        '\u81ea\u7814 Wayland Compositor \u5c07 AI \u5716\u5f62\u4efb\u52d9\u9694\u96e2\u65bc\u7121\u982d\u5f71\u5b50\u8f38\u51fa duduclaw-shadow-0\uff1b\u5be6\u9ad4\u9375\u9f20\u4e8b\u4ef6\u7531 compositor \u512a\u5148\u4ef2\u88c1\u4e26\u5373\u6642\u51cd\u7d50 AI\uff08\u4e0d\u6392\u968a\uff09\uff0cSuper+Enter \u4ea4\u9084\u3001Super+Esc \u6025\u505c\u3002',
      threats: [
        '\u9632\u79a6 AI \u6436\u4f54\u4eba\u985e\u524d\u666f\u8996\u7a97\u8207\u7126\u9ede\u52ab\u6301',
        '\u9632\u79a6\u88ab\u51cd\u7d50\u671f\u9593\u5077\u585e\u6392\u968a\u9375\u64ca\u6216\u8aa4\u6309\u78ba\u8a8d',
        '\u5f37\u5236\u5c07\u767b\u5165\u8207\u4ed8\u6b3e\u7b49\u5f8c\u679c\u6027\u64cd\u4f5c\u7559\u7d66\u771f\u4eba\u63a5\u624b'
      ],
      statusBadge: 'v0.6.0 \u5df2\u7de8\u8b6f\uff08\u9810\u8a2d\u95dc\u9589\uff09\u00b7 \u771f\u6a5f DRM \u5f85\u8986\u6838',
      statusTone: 'pending',
      statusDetail:
        '\u5171\u99d5\u529f\u80fd\u9810\u8a2d\u95dc\u9589\uff0c\u9808\u9010\u4f4d AI \u54e1\u5de5\u555f\u7528\uff1b\u51cd\u7d50\u8207\u63a5\u624b\u66fe\u65bc\u65e9\u671f\u6620\u50cf\u9a57\u8b49\uff0c\u5be6\u9ad4\u6a5f DRM \u8207\u96d9\u87a2\u5e55\u5217\u65bc v1.0.0 GA \u5f85\u8986\u6838\u6e05\u55ae\u3002'
    },
    '4': {
      code: 'L4',
      name: '\u61c9\u7528\u8207\u57f7\u884c\u9694\u96e2\u5c64',
      components: 'duduclaw (uid 1000) \u00b7 rootless Podman \u00b7 NoNewPrivileges',
      mechanism:
        'DuDuClaw Gateway 1.88.0\u3001AI CLI \u5de5\u5177\u8207 llama.cpp \u7686\u4ee5\u975e\u7279\u6b0a duduclaw (uid 1000) \u57f7\u884c\uff1b\u684c\u9762\u7248\u5bb9\u5668\u8dd1\u65bc rootless Podman\uff0c\u9632\u706b\u7246\u963b\u65b7 pasta \u5bb9\u5668\u9023\u56de\u4e3b\u6a5f\u670d\u52d9\uff0c\u5efa\u7f6e\u671f\u6e05\u9664\u591a\u9918 setuid/setgid \u4e26\u62d2\u7d55 TIOCSTI \u6ce8\u5165\u3002',
      threats: [
        '\u9632\u79a6 AI CLI \u6216\u5bb9\u5668\u5167\u884c\u7a0b\u900f\u904e setuid \u6216\u4e3b\u6a5f\u56de\u74b0\u63d0\u6b0a',
        '\u9632\u79a6 TTY TIOCSTI \u6a21\u64ec\u9375\u64ca\u6ce8\u5165',
        '\u9650\u7e2e gateway \u6b0a\u9650\u908a\u754c\uff08\u55ae\u5411\u5347\u7d1a\uff0c\u56de\u6efe\u4e0b\u9650 1.73.4-y1-bringup\uff09'
      ],
      statusBadge: 'v0.6.0 \u5df2\u51fa\u8ca8 \u00b7 QEMU \u5df2\u9a57 CPU \u63a8\u8ad6',
      statusTone: 'verified',
      statusDetail:
        'v0.4.0 \u8d77\u5df2\u5168\u9762\u6539\u70ba uid 1000 \u8207 rootless Podman\uff1bQEMU \u7121 GPU \u74b0\u5883\u5df2\u9a57\u8b49 llama-server CPU \u63a8\u8ad6\uff0cIntel ANV / AMD RADV iGPU Vulkan \u5378\u8f09\u5f85\u5be6\u6a5f\u8986\u6838\u3002'
    },
    '3': {
      code: 'L3',
      name: '\u7279\u6b0a\u4ecb\u9762\u8207\u7db2\u8def\u5c64',
      components: 'duduclaw-sysd \u00b7 \u9810\u8a2d\u62d2\u7d55\u9632\u706b\u7246 \u00b7 duduclaw-maint',
      mechanism:
        'duduclaw-sysd \u70ba\u552f\u4e00\u5141\u8a31 gateway \u4e3b\u884c\u7a0b\u547c\u53eb\u7684 root \u670d\u52d9\uff0c\u8ca0\u8cac\u9a57\u8b49 A/B \u66f4\u65b0\u7c3d\u7ae0\u8207\u6709\u9650\u7cfb\u7d71\u52d5\u4f5c\uff08\u4e0d\u76f4\u9023 PipeWire\uff09\uff1bSSH \u9810\u8a2d\u95dc\u9589\uff0c\u50c5\u684c\u9762\u7248\u542b\u53d7\u9650\u7dad\u8b77\u5e33\u865f duduclaw-maint (UID 4800)\u3002',
      threats: [
        '\u9632\u79a6\u672a\u6388\u6b0a\u5b50\u884c\u7a0b\u6feb\u7528 root \u7cfb\u7d71\u4ecb\u9762\u6216\u6b0a\u9650\u64f4\u6563',
        '\u9632\u79a6\u9810\u8a2d\u5f00\u653e SSH \u906d\u53d7\u5340\u7db2\u66b4\u529b\u7834\u89e3\u6216\u57e0\u8f49\u9001',
        '\u9632\u79a6\u672a\u7d93\u9a57\u7c3d\u7684\u60e1\u610f OTA \u66f4\u65b0\u5beb\u5165\u7cfb\u7d71\u69fd'
      ],
      statusBadge: 'v0.6.0 \u5df2\u51fa\u8ca8\uff08maint \u50c5\u9650\u684c\u9762\u7248\uff09',
      statusTone: 'verified',
      statusDetail:
        '\u684c\u9762\u7248\u7531\u5f8c\u53f0\u9010\u6b21\u532f\u5165\u66ab\u5b58\u516c\u9470\u555f\u7528 duduclaw-maint \u53d7\u9650\u9078\u55ae\uff08\u7981 root\u3001\u5bc6\u78bc\u8207\u57e0\u8f49\u9001\uff09\uff1b\u7cbe\u7c21\u57fa\u790e\u7248 duduclaw-image-ab \u4e0d\u542b\u8a72\u5957\u4ef6\u3002'
    },
    '2': {
      code: 'L2',
      name: '\u5206\u5272\u5340\u8207\u9632\u7ac4\u6539\u5c64',
      components: '\u516d\u5206\u5272\u5340 GPT \u00b7 A/B \u96d9\u69fd \u00b7 SHA-256 dm-verity (dm-0)',
      mechanism:
        'root-a / root-b \u552f\u8b80\u6839\u7cfb\u7d71\u642d\u914d root-a-verity / root-b-verity \u9010\u584a\u96dc\u6e4a\u6821\u9a57\u4e26\u639b\u8f09\u70ba\u552f\u8b80 dm-0\uff1b\u7368\u7acb /data (nosuid, nodev) \u4fdd\u5b58\u6191\u8b49\u8207\u6a21\u578b\uff0cA/B \u66f4\u65b0\u5931\u6557\u81ea\u52d5\u56de\u6efe\u3002',
      threats: [
        '\u9632\u79a6\u60e1\u610f\u7a0b\u5f0f\u5beb\u5165\u6839\u6a94\u6848\u7cfb\u7d71\u5efa\u7acb\u6301\u4e45\u5f8c\u9580',
        '\u9632\u79a6\u7cfb\u7d71\u66f4\u65b0\u4e2d\u65b7\u9020\u6210\u503c\u73ed\u6a5f\u8b8a\u78da\u7121\u6cd5\u958b\u6a5f',
        '\u9632\u79a6 /data \u5206\u5272\u5340\u653e\u7f6e setuid \u57f7\u884c\u6a94\u6216\u88dd\u7f6e\u7bc0\u9ede'
      ],
      statusBadge: 'v0.6.0 QEMU OVMF \u5df2\u9a57\u8b49',
      statusTone: 'verified',
      statusDetail:
        'duduclaw-qemux86-64 \u5df2\u65bc QEMU OVMF \u78ba\u8a8d\u6839\u6a94\u6848\u7cfb\u7d71\u4ee5\u552f\u8b80 dm-0 \u639b\u8f09\uff1b\u56db\u5206\u5272\u5340\u820a\u6a5f (v0.4.0/v0.5.0) \u9808\u91cd\u88dd\u9032\u5165\u516d\u5206\u5272\u5340\u57fa\u7dda\u3002'
    },
    '1': {
      code: 'L1',
      name: '\u97cc\u9ad4\u8207\u958b\u6a5f\u4fe1\u4efb\u93c8',
      components: 'UEFI Secure Boot (PK/KEK/db) \u00b7 \u96d9\u7c3d UKI \u00b7 minisign',
      mechanism:
        '\u76ee\u6a19\u789f WIC \u6620\u50cf\u555f\u7528 ESP \u81ea\u7c3d Secure Boot (PK/KEK/db) \u8207 PE \u7c3d\u7ae0 UKI\uff0c\u4e26\u4ee5\u91d8\u9078\u96e2\u7dda minisign \u516c\u9470\u8207 SHA-256 \u9a57\u7c3d\u3002Live \u5b89\u88dd\u5668 ISO \u672c\u8eab\u70ba\u672a\u7c3d\u5b89\u88dd\u74b0\u5883\u3002',
      threats: [
        '\u9632\u79a6\u672a\u7c3d\u7ae0\u6838\u5fc3\u3001initrd \u6216\u958b\u6a5f\u8f09\u5165\u5668\u7ac4\u6539 (Evil Maid)',
        '\u9632\u79a6\u4e0b\u8f09\u4f9b\u61c9\u93c8\u906d\u7ac4\u6539\u6216\u50b3\u8f38\u640d\u6bc0',
        'v1.0.0 GA \u5019\u9078\u518d\u52a0\u5165 TPM2-LUKS (PCR 7 + Signed PCR 11) \u9632\u79a6\u96e2\u7dda\u62d4\u789f\u8b80\u53d6'
      ],
      statusBadge: 'WIC \u4fe1\u4efb\u93c8 QEMU \u5df2\u9a57 \u00b7 TPM2-LUKS \u5217 v1.0.0 GA',
      statusTone: 'candidate',
      statusDetail:
        'v0.6.0 \u5df2\u65bc QEMU OVMF \u9a57\u8b49\u76ee\u6a19\u789f WIC \u7684 Secure Boot + dm-verity\uff08\u5c1a\u672a\u555f\u7528 TPM2-LUKS\uff09\uff1bv1.0.0 GA \u5019\u9078\u5df2\u5b8c\u6210\u9694\u96e2 swtpm \u9a57\u6536\uff0c\u5be6\u9ad4 N305 / 8845HS \u8207 dTPM/fTPM \u5f85\u8986\u6838\u3002'
    }
  };

  function initArchitectureAnatomy() {
    var lab = document.querySelector('[data-arch-lab]');
    if (!lab) return;

    var svgLayers = Array.prototype.slice.call(lab.querySelectorAll('[data-arch-layer]'));
    var buttons = Array.prototype.slice.call(lab.querySelectorAll('[data-arch-btn]'));
    var codeEl = lab.querySelector('[data-ins-code]');
    var nameEl = lab.querySelector('[data-ins-name]');
    var compEl = lab.querySelector('[data-ins-comp]');
    var mechEl = lab.querySelector('[data-ins-mech]');
    var threatsEl = lab.querySelector('[data-ins-threats]');
    var statusEl = lab.querySelector('[data-ins-status]');
    var detailEl = lab.querySelector('[data-ins-detail]');

    function selectLayer(layerId) {
      var info = LAYER_DATA[String(layerId)];
      if (!info) return;

      lab.setAttribute('data-selected-layer', String(layerId));

      svgLayers.forEach(function (group) {
        var on = group.getAttribute('data-arch-layer') === String(layerId);
        group.setAttribute('data-active', on ? 'true' : 'false');
        group.setAttribute('aria-pressed', on ? 'true' : 'false');
      });

      buttons.forEach(function (btn) {
        var on = btn.getAttribute('data-arch-btn') === String(layerId);
        btn.setAttribute('aria-pressed', on ? 'true' : 'false');
      });

      if (codeEl) codeEl.textContent = info.code;
      if (nameEl) nameEl.textContent = info.name;
      if (compEl) compEl.textContent = info.components;
      if (mechEl) mechEl.textContent = info.mechanism;
      if (statusEl) {
        statusEl.textContent = info.statusBadge;
        statusEl.setAttribute('data-tone', info.statusTone);
      }
      if (detailEl) detailEl.textContent = info.statusDetail;

      if (threatsEl) {
        threatsEl.innerHTML = '';
        info.threats.forEach(function (item) {
          var li = document.createElement('li');
          li.textContent = item;
          threatsEl.appendChild(li);
        });
      }

      safeTrack('os_arch_layer_select', { layer: info.code });
    }

    function focusSvgLayer(layerId) {
      var target = lab.querySelector('[data-arch-layer="' + String(layerId) + '"]');
      if (target && typeof target.focus === 'function') {
        target.focus();
      }
    }

    svgLayers.forEach(function (group) {
      var id = group.getAttribute('data-arch-layer');
      group.addEventListener('click', function () {
        selectLayer(id);
      });
      group.addEventListener('keydown', function (evt) {
        if (evt.key === 'Enter' || evt.key === ' ') {
          evt.preventDefault();
          selectLayer(id);
        } else if (evt.key === 'ArrowDown') {
          evt.preventDefault();
          var down = Number(id) - 1;
          var nextDown = down < 1 ? 5 : down;
          selectLayer(nextDown);
          focusSvgLayer(nextDown);
        } else if (evt.key === 'ArrowUp') {
          evt.preventDefault();
          var up = Number(id) + 1;
          var nextUp = up > 5 ? 1 : up;
          selectLayer(nextUp);
          focusSvgLayer(nextUp);
        } else if (evt.key === 'Home') {
          evt.preventDefault();
          selectLayer(5);
          focusSvgLayer(5);
        } else if (evt.key === 'End') {
          evt.preventDefault();
          selectLayer(1);
          focusSvgLayer(1);
        }
      });
    });

    buttons.forEach(function (btn) {
      var id = btn.getAttribute('data-arch-btn');
      btn.addEventListener('click', function () {
        selectLayer(id);
      });
    });

    selectLayer('5');
  }

  /* ========================================================================
     3. Hardware Verification Matrix Filter (/hardware.html)
     ======================================================================== */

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

  /* ---------- boot ---------- */

  function boot() {
    initCoDriveSimulator();
    initArchitectureAnatomy();
    initHardwareMatrixFilter();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
}());
