// Network first, so forecasts and code updates show up right away; falls back
// to the last cached copy when offline (e.g. on the lift with no signal).
const CACHE = 'snow-v2';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(
  caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()),
));

// Site files are stamped ?v=<commit> on every deploy (deploy.yml), so each deploy adds a new
// copy of app.js, styles.css etc. Whenever a page is saved, drop the stamped copies that no
// saved page still asks for. A copy one saved page needs stays, even if a newer one exists.
async function dropUnusedStamps(cache) {
  const keys = await cache.keys();
  const used = new Set();
  for (const k of keys) {
    const res = await cache.match(k);
    if (!(res?.headers.get('content-type') || '').includes('text/html')) continue;
    for (const m of (await res.text()).matchAll(/[?&]v=([\w-]+)/g)) used.add(m[1]);
  }
  for (const k of keys) {
    const u = new URL(k.url);
    const v = u.searchParams.get('v');
    if (u.origin === self.location.origin && v && !used.has(v)) await cache.delete(k);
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
            if (sameOrigin && (res.headers.get('content-type') || '').includes('text/html')) await dropUnusedStamps(c);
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
