// Counts visits with GoatCounter (goatcounter.com): no cookies, nothing saved in the browser.
// One small image request per page opened, instead of GoatCounter's own script, so no outside
// code runs here. privacy.html says what is sent; keep the two in step.
//
// The site's code at GoatCounter (the CODE in CODE.goatcounter.com). Empty: nothing is counted.
const GOATCOUNTER_CODE = '';

(() => {
  const root = document.documentElement;
  // Only the live site: not test copies, automated browsers or the iPhone app.
  if (!GOATCOUNTER_CODE || location.hostname !== 'kmaassrock.github.io' || navigator.webdriver || root.classList.contains('in-app')) return;
  if (navigator.globalPrivacyControl || navigator.doNotTrack === '1') return;
  const hash = location.hash.slice(1);
  if (hash === 'open') return; // a shared link on its way to the full forecast, which counts it

  // The page, plus the mountain or view opened on the main page. A shared list's mountains are left out.
  let page = location.pathname.replace(/^\/snow-forecast/, '').replace(/index\.html$/, '') || '/';
  if (page === '/' && /^[a-z0-9-]+$/.test(hash)) page += hash;
  else if (page === '/' && /^(pass|region|favs)=/.test(hash)) page += hash.split('=')[0];

  const q = new URLSearchParams({ p: page, t: document.title, rnd: Math.random().toString(36).slice(2) });
  // Only which site a visitor came from, not the page there.
  try { const from = new URL(document.referrer); if (from.hostname !== location.hostname) q.set('r', from.origin); } catch {}
  const img = new Image();
  img.referrerPolicy = 'no-referrer';
  img.src = `https://${GOATCOUNTER_CODE}.goatcounter.com/count?${q}`;
})();
