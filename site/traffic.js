// Aggregate page traffic only. No account data, cookies, or browser IDs in requests.
(() => {
  'use strict';
  if (!['nixithos.org', 'www.nixithos.org'].includes(location.hostname)) return;
  if (!/^\/(?:ru\/)?(?:index\.html)?$/.test(location.pathname)) return;
  if (/bot\b|bot[-_\d]|crawler|spider|slurp|bingpreview|preview|facebookexternalhit|meta-external|googleother|google-inspectiontool|yandex(images|video|accessibility|mobile|direct|favicons|renderresourcesload|metr[iy]ka|screenshot|search)|bytespider|lighthouse|headlesschrome|curl\/|wget\/|python-requests|archive\.org|ia_archiver|apple-pubsub|feedfetcher|unfurl|linkexpander/i.test(navigator.userAgent)) return;
  if (navigator.globalPrivacyControl || navigator.doNotTrack === '1') return;

  const prefix = 'https://github.com/YoungEscapist/nixithos/releases/download/site-stats/';
  function count(event) {
    // The query is a cache buster, not a persistent identity.
    fetch(prefix + event + '.gif?t=' + Date.now(), {
      mode: 'no-cors', cache: 'no-store', credentials: 'omit',
      keepalive: true, referrerPolicy: 'no-referrer'
    }).catch(() => {});
  }

  function recordVisit() {
    try {
      const now = Date.now();
      const last = Number(localStorage.getItem('nixithos.lastView'));
      localStorage.setItem('nixithos.lastView', String(now));
      if (!last || now - last >= 1800000 || last > now) count('visits');
      if (!last || Math.floor(now / 86400000) !== Math.floor(last / 86400000)) count('daily');
    } catch {
      // Storage disabled: the view is counted, but there is no reliable visit estimate.
    }
  }

  function click(event) {
    if (!event.isTrusted || event.defaultPrevented || event.button > 1) return;
    const link = event.target.closest?.('a.iso');
    if (!link || !/\.iso$/i.test(link.pathname)) return;
    count(/graphical/i.test(link.pathname) ? 'gui' : 'console');
  }

  function start() {
    if (document.visibilityState !== 'visible' || document.prerendering) return;
    document.removeEventListener('visibilitychange', start);
    document.removeEventListener('prerenderingchange', start);
    count('views');
    if (navigator.locks?.request) {
      navigator.locks.request('nixithos.visit', recordVisit).catch(recordVisit);
    } else recordVisit();
    document.addEventListener('click', click);
    document.addEventListener('auxclick', click);
  }
  document.addEventListener('visibilitychange', start);
  document.addEventListener('prerenderingchange', start);
  start();
})();
