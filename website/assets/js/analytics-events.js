/* Cookieless Plausible custom event delegation and 5-key in-memory UTM pass-through.
   Zero cookies, zero localStorage/sessionStorage attribution, CSP-compliant. */
(function () {
  'use strict';

  var UTM_KEYS = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'];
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

  function sanitizeUtm(value) {
    return String(value || '')
      .toLowerCase()
      .replace(/[^a-z0-9_-]/g, '')
      .slice(0, 64);
  }

  function isLegalPath(pathname) {
    var lower = String(pathname || '').toLowerCase();
    return (
      lower === '/privacy.html' ||
      lower === '/terms.html' ||
      lower.slice(-13) === '/privacy.html' ||
      lower.slice(-11) === '/terms.html'
    );
  }

  function isHtmlNavigationPath(pathname) {
    var clean = String(pathname || '');
    if (!clean || clean.charAt(clean.length - 1) === '/') return true;
    var lastSegment = clean.slice(clean.lastIndexOf('/') + 1);
    if (lastSegment.indexOf('.') === -1) return true;
    return /\.html?$/i.test(lastSegment);
  }

  function readInboundUtms() {
    var out = {};
    if (typeof URLSearchParams !== 'function') return out;
    var search = (window.location && window.location.search) || '';
    var params = new URLSearchParams(search);
    for (var i = 0; i < UTM_KEYS.length; i += 1) {
      var key = UTM_KEYS[i];
      var clean = sanitizeUtm(params.get(key));
      if (clean) out[key] = clean;
    }
    return out;
  }

  function hasAnyUtm(utms) {
    for (var i = 0; i < UTM_KEYS.length; i += 1) {
      if (utms[UTM_KEYS[i]]) return true;
    }
    return false;
  }

  function appendMissingUtms(url, inbound) {
    for (var i = 0; i < UTM_KEYS.length; i += 1) {
      var k = UTM_KEYS[i];
      if (inbound[k] && !url.searchParams.has(k)) {
        url.searchParams.set(k, inbound[k]);
      }
    }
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

  function resolveHref(rawHref) {
    if (!rawHref) return null;
    try {
      var base = (window.location && window.location.href) || 'https://os.duduclaw.dudustudio.monster/';
      return new URL(rawHref, base);
    } catch (err) {
      return null;
    }
  }

  function decorateLinks(siteId, lang) {
    var inbound = readInboundUtms();
    var hasInbound = hasAnyUtm(inbound);
    var links = document.querySelectorAll('a[href]');
    var langSlug = sanitizeUtm(lang);
    var currentHost = ((window.location && window.location.hostname) || '').toLowerCase();
    var currentPath = (window.location && window.location.pathname) || '/';

    Array.prototype.forEach.call(links, function (anchor) {
      if (anchor.getAttribute('data-utm-skip') === 'true') return;
      var rawHref = (anchor.getAttribute('href') || '').trim();
      if (!rawHref || rawHref.charAt(0) === '#') return;

      var url = resolveHref(rawHref);
      if (!url || (url.protocol !== 'https:' && url.protocol !== 'http:')) return;

      var host = url.hostname.toLowerCase();
      if (EXCLUDED_HOSTS[host]) return;
      if (isLegalPath(url.pathname)) return;

      var placement = sanitizeUtm(anchor.getAttribute('data-placement') || 'inline') || 'inline';

      if (host === RESELLER_HOST) {
        url.searchParams.set('utm_source', siteId);
        url.searchParams.set('utm_medium', 'reseller_referral');
        url.searchParams.set('utm_campaign', inbound.utm_campaign || 'evergreen_enterprise');
        var resellerContent =
          placement +
          '_' +
          langSlug +
          (inbound.utm_source
            ? '_from-' + inbound.utm_source
            : inbound.utm_content
              ? '_tag-' + inbound.utm_content
              : '');
        url.searchParams.set('utm_content', sanitizeUtm(resellerContent));
        if (inbound.utm_term && !url.searchParams.has('utm_term')) {
          url.searchParams.set('utm_term', inbound.utm_term);
        }
        anchor.href = url.toString();
        return;
      }

      var targetSlug = ECOSYSTEM_HOSTS[host];
      if (targetSlug && host !== currentHost) {
        if (hasInbound) {
          appendMissingUtms(url, inbound);
          if (!url.searchParams.has('utm_source')) {
            url.searchParams.set('utm_source', siteId);
          }
        } else if (!url.searchParams.has('utm_source')) {
          url.searchParams.set('utm_source', siteId);
          url.searchParams.set('utm_medium', 'cross_site');
          url.searchParams.set('utm_campaign', 'ecosystem_nav');
          url.searchParams.set('utm_content', sanitizeUtm(placement + '_to_' + targetSlug));
        }
        anchor.href = url.toString();
        return;
      }

      if (hasInbound && currentHost && host === currentHost) {
        if (url.pathname === currentPath && url.hash) return;
        if (!isHtmlNavigationPath(url.pathname)) return;
        appendMissingUtms(url, inbound);
        var nextHref = /^https?:/i.test(rawHref)
          ? url.toString()
          : url.pathname + url.search + url.hash;
        if (typeof anchor.setAttribute === 'function') {
          anchor.setAttribute('href', nextHref);
        } else {
          anchor.href = nextHref;
        }
      }
    });
  }

  function detectDocsSection(pathname) {
    var clean = String(pathname || '');
    var idx = clean.indexOf('/docs/');
    if (idx === -1) return '';
    var rest = clean.slice(idx + 6).replace(/^\/+/, '');
    if (!rest) return 'index';
    var parts = rest.split('/').filter(Boolean);
    if (parts[0] === 'en' || parts[0] === 'ja') parts.shift();
    return sanitizeUtm(parts[0] || 'index') || 'index';
  }

  function trackFallbackDocsLink(anchor, pathname, lang) {
    var rawHref = (anchor.getAttribute && anchor.getAttribute('href')) || anchor.href || '';
    if (!rawHref || rawHref.charAt(0) === '#') return;
    var url = resolveHref(rawHref);
    if (!url || (url.protocol !== 'https:' && url.protocol !== 'http:')) return;

    var host = url.hostname.toLowerCase();
    var currentHost = ((window.location && window.location.hostname) || '').toLowerCase();
    var section = detectDocsSection(pathname);

    if (host === 'github.com' || host === 'www.github.com') {
      track('outbound_github', { placement: 'docs_content', section: section, lang: lang });
      return;
    }

    if (host === RESELLER_HOST) {
      track('outbound_reseller', { placement: 'docs_content', lang: lang });
      return;
    }

    var targetSlug = ECOSYSTEM_HOSTS[host];
    if (targetSlug && host !== currentHost && !isLegalPath(url.pathname)) {
      track('cross_site_nav', {
        target_site: targetSlug,
        placement: 'docs_content',
        section: section,
        lang: lang
      });
      return;
    }

    if (currentHost && host === currentHost && /\/download\.html$/i.test(url.pathname)) {
      track('cta_primary_click', {
        placement: 'docs_content',
        target: 'download_page',
        section: section,
        lang: lang
      });
    }
  }

  function init() {
    var root = document.documentElement;
    var pathname = (window.location && window.location.pathname) || '';
    var isDocs = pathname === '/docs' || pathname.indexOf('/docs/') !== -1;
    var defaultSiteId = isDocs ? 'duduclaw_os_docs' : 'duduclaw_os_site';
    var siteId = sanitizeUtm(root.getAttribute('data-site-id') || defaultSiteId) || defaultSiteId;
    var rawLang = (root.getAttribute('lang') || '').toLowerCase();
    var lang = rawLang.indexOf('zh') === 0 ? 'zh-TW' : rawLang.indexOf('ja') === 0 ? 'ja' : 'en';

    decorateLinks(siteId, lang);

    var handledSearchClick = false;
    function clearHandledSearchClick() {
      handledSearchClick = false;
    }

    if (isDocs) {
      document.addEventListener('docs-search:open', function (ev) {
        var trigger = sanitizeUtm(ev && ev.detail && ev.detail.trigger) || 'button';
        if (trigger === 'button') {
          handledSearchClick = true;
          if (typeof setTimeout === 'function') setTimeout(clearHandledSearchClick, 0);
        }
        track('docs_search_open', { lang: lang, trigger: trigger });
      });

      document.addEventListener('keydown', function (ev) {
        if (!ev || !(ev.metaKey || ev.ctrlKey)) return;
        if (String(ev.key || '').toLowerCase() !== 'k') return;
        var siteSearch = document.querySelector && document.querySelector('site-search');
        if (siteSearch && siteSearch.getAttribute('data-search-ready') === 'true') return;
        if (document.body && document.body.hasAttribute && document.body.hasAttribute('data-search-modal-open')) {
          return;
        }
        track('docs_search_open', { lang: lang, trigger: 'shortcut' });
      });
    }

    document.addEventListener('click', function (ev) {
      if (!ev.target || !ev.target.closest) return;

      var el = ev.target.closest('[data-track-event]');
      if (el) {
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
        return;
      }

      if (isDocs) {
        if (ev.target.closest('.expressive-code .copy button')) {
          track('docs_code_copy', { lang: lang, section: detectDocsSection(pathname) });
          return;
        }
        if (ev.target.closest('site-search button[data-open-modal]')) {
          if (handledSearchClick) {
            handledSearchClick = false;
            return;
          }
          track('docs_search_open', { lang: lang, trigger: 'button' });
          return;
        }
        var anchor = ev.target.closest('a[href]');
        if (anchor) {
          trackFallbackDocsLink(anchor, pathname, lang);
        }
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
}());
