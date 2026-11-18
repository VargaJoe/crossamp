'use strict';
(() => {
  const script = document.currentScript;
  if (!script || window.CrossAmpAnalytics) return;
  let config;
  try { config = JSON.parse(script.dataset.config); } catch { return; }
  const banner = document.getElementById('analytics-consent');
  const path = location.pathname === '/index.html' ? '/' : location.pathname.replace(/\.html$/, '');
  if (!banner || !config?.page || location.protocol !== 'https:' ||
      !Object.hasOwn(config.appHosts, location.hostname) || config.appHosts[location.hostname] !== config.appName ||
      path !== config.page.path ||
      document.documentElement.lang !== config.page.lang) return;
  window.CrossAmpAnalytics = true;
  const storageKey = 'vj_analytics_consent';
  const transferKey = 'vj_consent';
  function isLanguagePeer(url) {
    return url.protocol === 'https:' && !url.port && !url.username && !url.password &&
      url.hostname !== location.hostname && Object.hasOwn(config.appHosts, url.hostname) &&
      config.appHosts[url.hostname] === config.appName;
  }
  function readTransferredGrant() {
    const incoming = new URL(location.href);
    const signals = incoming.searchParams.getAll(transferKey);
    if (!signals.length) return false;
    incoming.searchParams.delete(transferKey);
    // Leave the incoming Google linker intact for gtag to consume after grant.
    try {
      history.replaceState(history.state, '', incoming.href);
      return signals.length === 1 && signals[0] === 'granted' && isLanguagePeer(new URL(document.referrer));
    } catch { return false; }
  }
  const transferredGrant = readTransferredGrant();
  const denied = {analytics_storage:'denied', ad_storage:'denied', ad_user_data:'denied', ad_personalization:'denied'};
  window.dataLayer = window.dataLayer || [];
  function gtag() { window.dataLayer.push(arguments); }
  window.gtag = gtag;
  gtag('consent', 'default', {...denied});
  let active = false, initialized = false;
  const disabledKey = 'ga-disable-' + config.measurementId;
  function referrerOrigin() {
    try {
      const referrer = new URL(document.referrer);
      return ['http:', 'https:'].includes(referrer.protocol) ? referrer.origin + '/' : '';
    } catch { return ''; }
  }
  function grant() {
    if (active) return;
    active = true;
    window[disabledKey] = false;
    gtag('consent', 'update', {...denied, analytics_storage:'granted'});
    if (initialized) return;
    initialized = true;
    gtag('set', 'ads_data_redaction', true);
    gtag('set', 'url_passthrough', false);
    gtag('set', 'linker', {domains:config.linkerDomains, accept_incoming:true, decorate_forms:false});
    // Keep this global guard BEFORE js; config's guard alone duplicated live views.
    gtag('set', {send_page_view:false});
    gtag('js', new Date());
    const page = {
      page_location:location.origin + config.page.path,
      page_title:config.page.title,
      page_referrer:referrerOrigin(),
      app_name:config.appName,
      lang:config.page.lang
    };
    gtag('config', config.measurementId, {...page, send_page_view:false,
      allow_google_signals:false, allow_ad_personalization_signals:false});
    gtag('event', 'page_view', {send_to:config.measurementId, ...page});
    const tag = document.createElement('script');
    tag.async = true;
    tag.referrerPolicy = 'no-referrer';
    tag.src = 'https://www.googletagmanager.com/gtag/js?id=' + encodeURIComponent(config.measurementId);
    document.head.append(tag);
  }
  function decline() {
    if (active) {
      window[disabledKey] = true;
      gtag('consent', 'update', {...denied});
    }
    active = false;
  }
  function choose(choice) {
    try { localStorage.setItem(storageKey, choice); } catch { /* Applies to this page even if storage is blocked. */ }
    if (choice === 'granted') grant(); else decline();
    banner.hidden = true;
  }
  banner.querySelector('[data-consent="granted"]').addEventListener('click', () => choose('granted'));
  banner.querySelector('[data-consent="denied"]').addEventListener('click', () => choose('denied'));
  let stored;
  try { stored = localStorage.getItem(storageKey); } catch { /* Ask again if there is no valid transfer. */ }
  // An explicit decline on this domain takes precedence over an incoming grant.
  if (transferredGrant && stored !== 'denied' && stored !== 'granted') choose('granted');
  else if (stored === 'granted') grant();
  else if (stored !== 'denied') banner.hidden = false;
  window.addEventListener('storage', event => {
    if (event.key !== storageKey && event.key !== null) return;
    if (event.newValue === 'granted') { grant(); banner.hidden = true; }
    else { decline(); banner.hidden = event.newValue === 'denied'; }
  });
  function clicked(event) {
    if (event.type === 'auxclick' && event.button !== 1) return;
    const anchor = event.target instanceof Element && event.target.closest('a[href]');
    if (!anchor || anchor.getAttribute('aria-disabled') === 'true') return;
    let destination;
    try { destination = new URL(anchor.href, location.href); } catch { return; }
    if (!['http:', 'https:'].includes(destination.protocol)) return;
    // Same-app domain switches do not count as outbound engagement.
    const ownApp = Object.hasOwn(config.appHosts, destination.hostname) &&
      config.appHosts[destination.hostname] === config.appName;
    if (anchor.hasAttribute('data-language')) {
      // Recompute at activation so revoked consent cannot reuse an old marker.
      destination.searchParams.delete(transferKey);
      if (active && isLanguagePeer(destination)) destination.searchParams.set(transferKey, 'granted');
      if (anchor.href !== destination.href) anchor.href = destination.href;
      return;
    }
    if (!active) return;
    const download = anchor.hasAttribute('data-download') || destination.hostname === 'mega.nz';
    if (!download && (destination.origin === location.origin || ownApp)) return;
    const parameters = {send_to:config.measurementId, app_name:config.appName,
      link_host:destination.hostname, lang:config.page.lang};
    if (download) {
      const platform = anchor.dataset.platform;
      if (['windows-x64', 'android-arm64', 'windows-installer'].includes(platform)) parameters.platform = platform;
      if (/^\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$/.test(anchor.dataset.version ?? '') &&
          anchor.dataset.version.length <= 80) parameters.version = anchor.dataset.version;
    }
    gtag('event', download ? 'download_click' : 'outbound_click', parameters);
  }
  document.addEventListener('click', clicked);
  document.addEventListener('auxclick', clicked);
})();
