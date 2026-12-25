/* Cookieless Plausible custom event delegation and 4-layer UTM pass-through.
   Zero cookies, zero localStorage/sessionStorage attribution, CSP-compliant. */
(function () {
  'use strict';

  var UTM_KEYS = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content'];
  var RESELLER_HOST = 'www.futurecorp.tw';
  var ECOSYSTEM_HOSTS = {
    'duduclaw.dudustudio.monster': 'duduclaw',
    'os.duduclaw.dudustudio.monster': 'os',
    'vettalon.dudustudio.monster': 'vettalon',
    'www.dudustudio.monster': 'company'
  };
  var EXCLUDED_HOSTS = {
    'github.com': true,
    'www.github.com': true,
    'npmjs.com': true,
    'www.npmjs.com': true
  };
  var LEGAL_PATHS = {
    '/privacy.html': true,
    '/terms.html': true,
    '/en/privacy.html': true,
    '/en/terms.html': true
  };

  function sanitizeUtm(value) {
    return String(value || '')
      .toLowerCase()
      .replace(/[^a-z0-9_-]/g, '')
      .slice(0, 64);
  }

  function readInboundUtms() {
    var out = {};
    if (typeof URLSearchParams !== 'function') return out;
    var params = new URLSearchParams(window.location.search);
    for (var i = 0; i < UTM_KEYS.length; i += 1) {
      var key = UTM_KEYS[i];
      var clean = sanitizeUtm(params.get(key));
      if (clean) out[key] = clean;
    }
    return out;
  }

  function track(name, props) {
    if (!name || typeof window.plausible !== 'function') return;
    try {
      if (props) window.plausible(name, { props: props });
      else window.plausible(name);
    } catch (err) {
      /* Never block navigation or clipboard actions. */
    }
  }

  function decorateOutboundLinks(siteId, lang) {
    var inbound = readInboundUtms();
    var hasInbound = Boolean(inbound.utm_source || inbound.utm_campaign);
    var links = document.querySelectorAll('a[href^="https://"]');
    var langSlug = sanitizeUtm(lang);

    Array.prototype.forEach.call(links, function (anchor) {
      if (anchor.getAttribute('data-utm-skip') === 'true') return;
      var url;
      try {
        url = new URL(anchor.href);
      } catch (err) {
        return;
      }

      var host = url.hostname.toLowerCase();
      if (EXCLUDED_HOSTS[host]) return;
      if (LEGAL_PATHS[url.pathname.toLowerCase()]) return;

      var placement = sanitizeUtm(anchor.getAttribute('data-placement') || 'inline') || 'inline';

      if (host === RESELLER_HOST) {
        url.searchParams.set('utm_source', siteId);
        url.searchParams.set('utm_medium', 'reseller_referral');
        url.searchParams.set('utm_campaign', inbound.utm_campaign || 'evergreen_enterprise');
        var resellerContent =
          placement + '_' + langSlug + (inbound.utm_source ? '_from-' + inbound.utm_source : '');
        url.searchParams.set('utm_content', sanitizeUtm(resellerContent));
        anchor.href = url.toString();
        return;
      }

      var targetSlug = ECOSYSTEM_HOSTS[host];
      if (targetSlug && host !== window.location.hostname.toLowerCase()) {
        if (hasInbound) {
          for (var j = 0; j < UTM_KEYS.length; j += 1) {
            var k = UTM_KEYS[j];
            if (inbound[k] && !url.searchParams.has(k)) {
              url.searchParams.set(k, inbound[k]);
            }
          }
        } else if (!url.searchParams.has('utm_source')) {
          url.searchParams.set('utm_source', siteId);
          url.searchParams.set('utm_medium', 'cross_site');
          url.searchParams.set('utm_campaign', 'ecosystem_nav');
          url.searchParams.set('utm_content', sanitizeUtm(placement + '_to_' + targetSlug));
        }
        anchor.href = url.toString();
      }
    });
  }

  function init() {
    var root = document.documentElement;
    var siteId = sanitizeUtm(root.getAttribute('data-site-id') || 'duduclaw_os_site') || 'duduclaw_os_site';
    var lang = (root.getAttribute('lang') || '').toLowerCase().indexOf('zh') === 0 ? 'zh-TW' : 'en';

    decorateOutboundLinks(siteId, lang);

    document.addEventListener('click', function (ev) {
      var el = ev.target && ev.target.closest ? ev.target.closest('[data-track-event]') : null;
      if (!el) return;
      var eventName = el.getAttribute('data-track-event');
      var rawProps = el.getAttribute('data-track-props');
      var props = {};
      if (rawProps) {
        try {
          var parsed = JSON.parse(rawProps);
          Object.keys(parsed).forEach(function (key) {
            props[key] = parsed[key];
          });
        } catch (err) {
          /* Ignore malformed JSON props */
        }
      }
      if (!Object.prototype.hasOwnProperty.call(props, 'lang')) {
        props.lang = lang;
      }
      track(eventName, props);
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
}());
