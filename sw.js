// Network first, so forecasts and code updates show up right away; falls back
// to the last cached copy when offline (e.g. on the lift with no signal).
const CACHE = 'snow-v2';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(
  caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()),
));

// Site files are stamped ?v=<commit> on every deploy (deploy.yml). Once a newer stamp is
// saved, the older stamps of that file are never asked for again, so drop them instead of
// keeping a copy of app.js, styles.css etc. for every deploy.
async function dropOlderStamps(cache, url) {
  for (const k of await cache.keys()) {
    const u = new URL(k.url);
    if (u.origin === url.origin && u.pathname === url.pathname && u.search !== url.search) await cache.delete(k);
  }
}

self.addEventListener('fetch', (e) => {
  if (e.request.method !== 'GET') return;
  const url = new URL(e.request.url);
  // Radar frames go stale in minutes; caching every tile would only fill the phone.
  if (url.hostname.endsWith('rainviewer.com')) return;
  // Site files: revalidate with the server instead of trusting the 10-minute HTTP cache.
  const sameOrigin = url.origin === self.location.origin;
  e.respondWith(
    fetch(e.request, sameOrigin ? { cache: 'no-cache' } : undefined)
      .then((res) => {
        if (res.ok) {
          const copy = res.clone();
          const save = caches.open(CACHE).then(async (c) => {
            await c.put(e.request, copy);
            if (sameOrigin && url.searchParams.has('v')) await dropOlderStamps(c, url);
          }).catch(() => {});
          // Keeps the worker running until the copy is saved.
          try { e.waitUntil(save); } catch {}
        }
        return res;
      })
      // Offline, a page address with extra ?query bits (a shared link) still finds the saved page.
      .catch(() => caches.match(e.request, { ignoreSearch: e.request.mode === 'navigate' })
        .then((hit) => hit || Promise.reject(new Error('offline')))),
  );
});
