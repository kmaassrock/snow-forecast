// Network first, so forecasts and code updates show up right away; falls back
// to the last cached copy when offline (e.g. on the lift with no signal).
const CACHE = 'snow-v2';

// SNOTEL's hourly answers (the Snow Report's last 30 hours, the Mountain tab's nearby stations)
// are asked with the time to the minute, so a saved copy is never asked for again: saving them
// would only pile up on the phone. They're left to the network (offline they were never found anyway).
const notSaved = (url) => url.hostname === 'wcc.sc.egov.usda.gov' && url.searchParams.get('duration') === 'HOURLY';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(
  caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
    // Clear out hourly SNOTEL answers saved before they were left out.
    .then(() => caches.open(CACHE)).then(async (c) => { for (const k of await c.keys()) if (notSaved(new URL(k.url))) await c.delete(k); })
    .catch(() => {})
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

// Weather answers are about 1 MB per mountain, so keep those of the last MAX_PLACES mountains
// (by latitude/longitude in the address) and drop the rest, oldest first.
const MAX_PLACES = 10;
const placeOf = (u) => { const p = new URL(u).searchParams; return p.has('latitude') ? `${p.get('latitude')},${p.get('longitude')}` : null; };
async function dropOldPlaces(cache) {
  const last = new Map(); // place -> when its newest answer was saved
  const keys = (await cache.keys()).filter((k) => placeOf(k.url));
  for (const k of keys) {
    const at = +(await cache.match(k))?.headers.get('x-saved-at') || 0;
    const p = placeOf(k.url);
    last.set(p, Math.max(last.get(p) || 0, at));
  }
  const drop = new Set([...last].sort((a, b) => b[1] - a[1]).slice(MAX_PLACES).map(([p]) => p));
  for (const k of keys) if (drop.has(placeOf(k.url))) await cache.delete(k);
}

// Saved answers from other sites carry the time they were saved, so the page can say how old an
// offline forecast is. Opaque answers (images from other sites) can't be read or rebuilt.
function stamp(res) {
  if (res.type === 'opaque') return res;
  const headers = new Headers(res.headers);
  headers.set('x-saved-at', String(Date.now()));
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
}
// The offline answer: marked as the saved copy, with both marks readable by the page.
function offlineCopy(res) {
  if (res.type === 'opaque') return res;
  const headers = new Headers(res.headers);
  headers.set('x-offline', '1');
  headers.set('access-control-expose-headers', 'x-offline, x-saved-at');
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
}

self.addEventListener('fetch', (e) => {
  if (e.request.method !== 'GET') return;
  const url = new URL(e.request.url);
  // Radar frames go stale in minutes; caching every tile would only fill the phone.
  if (url.hostname.endsWith('rainviewer.com')) return;
  // NWS forecaster notes: every issue has its own address, so saving them would only pile up;
  // nws.js keeps the last few itself. Weather alerts must never come from a saved copy either:
  // an expired warning shown offline would mislead.
  if (url.hostname === 'api.weather.gov') return;
  if (notSaved(url)) return;
  // Webcam pictures and other images from other sites are never saved here: cams change by the
  // minute, and a resort's pictures aren't ours to keep (see docs/cam-timelapse-notes.md).
  if (e.request.destination === 'image' && url.origin !== self.location.origin) return;
  // Site files: revalidate with the server instead of trusting the 10-minute HTTP cache.
  const sameOrigin = url.origin === self.location.origin;
  e.respondWith(
    fetch(e.request, sameOrigin ? { cache: 'no-cache' } : undefined)
      .then((res) => {
        if (res.ok) {
          const copy = sameOrigin ? res.clone() : stamp(res.clone());
          const save = caches.open(CACHE).then(async (c) => {
            await c.put(e.request, copy);
            if (sameOrigin && (res.headers.get('content-type') || '').includes('text/html')) await dropUnusedStamps(c);
            if (!sameOrigin && placeOf(e.request.url)) await dropOldPlaces(c);
          }).catch(() => {});
          // Keeps the worker running until the copy is saved.
          try { e.waitUntil(save); } catch {}
        }
        return res;
      })
      // Offline, a page address with extra ?query bits (a shared link) still finds the saved page.
      .catch(() => caches.match(e.request, { ignoreSearch: e.request.mode === 'navigate' })
        .then((hit) => (hit ? (sameOrigin ? hit : offlineCopy(hit)) : Promise.reject(new Error('offline'))))),
  );
});
