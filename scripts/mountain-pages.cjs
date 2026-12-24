#!/usr/bin/env node
// Builds a small page for every mountain (mountains/<id>/index.html), a list of them all
// (mountains/index.html) and sitemap.xml. Runs on each deploy, after scripts/upcoming.cjs.
//
// The site itself is one page that draws everything with scripts, so a search engine sees one
// address and a shared link has no preview. These pages have the forecast in the HTML, their own
// title and description, and a button to the full forecast. A link shared from the site ends in
// #open, which goes straight on to the full forecast; the message's preview comes from here.
//
//   node scripts/mountain-pages.cjs
//   UPCOMING_FILE=/tmp/made-up.json node scripts/mountain-pages.cjs    # the site check
//
// Without data/upcoming.json (a test copy, or a failed forecast run) the snow is left out.

const fs = require('fs');
const path = require('path');
const { RESORTS, STATE_NAMES } = require('../resorts.js');
const { PASSES, passesFor } = require('../passes.js');

const ROOT = path.join(__dirname, '..');
const SITE = (process.env.SITE_URL || 'https://kmaassrock.github.io/snow-forecast/').replace(/\/?$/, '/');
const OUT = path.join(ROOT, 'mountains');
const NEARBY = 6;
const SCORED = ['snotel', 'asws', 'acis', 'eccc']; // stations the scoreboard checks (GRADED in verify-forecasts.cjs)
const MAX_AGE_H = 24; // older forecasts than this are left out

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const fmtIn = (x) => (x < 0.05 ? '0"' : x < 1 ? `${x.toFixed(1)}"` : `${Math.round(x)}"`); // as app.js shows it
const feet = (m) => `${(Math.round(m * 3.28084 / 10) * 10).toLocaleString('en-US')} ft`;
const dayName = (date, opts) => new Date(`${date}T12:00:00Z`).toLocaleDateString('en-US', { timeZone: 'UTC', ...opts });
// "Purgatory · Durango, CO"; some regions are only the state's name.
const place = (r) => (r.region === STATE_NAMES[r.state] ? r.region : r.region.replace(/, [A-Z]{2}$/, `, ${STATE_NAMES[r.state]}`));

function miles(a, b) {
  const rad = Math.PI / 180;
  const h = Math.sin((b.lat - a.lat) * rad / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin((b.lon - a.lon) * rad / 2) ** 2;
  return 7918 * Math.asin(Math.sqrt(h));
}

// One line about the week, for the page, search results and link previews.
function weekLine(e) {
  const best = e.days.reduce((a, d) => (d.snow > a.snow ? d : a));
  if (best.snow < 1) return `No big snow in the next 7 days (${fmtIn(e.next7)} total).`;
  return `${fmtIn(e.next7)} of snow forecast in the next 7 days, the most on ${dayName(best.date, { weekday: 'long' })} (${fmtIn(best.snow)}).`;
}

// The header art is the scoreboard page's, so there is one copy to change.
const HERO_ART = fs.readFileSync(path.join(ROOT, 'scoreboard.html'), 'utf8').match(/<svg class="hero-art"[\s\S]*?<div class="hero-sky"[^\n]*/)[0];

function page({ up, url, title, description, heading, sub, back, body, head = '' }) {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  ${head}<title>${esc(title)}</title>
  <meta name="description" content="${esc(description)}">
  <link rel="canonical" href="${SITE}${url}">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="Snow Forecast">
  <meta property="og:title" content="${esc(heading)}">
  <meta property="og:description" content="${esc(description)}">
  <meta property="og:url" content="${SITE}${url}">
  <meta property="og:image" content="${SITE}icons/share-card.jpg">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="theme-color" content="#f2f4f7" media="(prefers-color-scheme: light)">
  <meta name="theme-color" content="#0e0e10" media="(prefers-color-scheme: dark)">
  <script>
    // Same saved Light/Dark choice and look as the main page.
    try { const t = localStorage.getItem('theme'); if (t === 'light' || t === 'dark') document.documentElement.dataset.theme = t; } catch {}
    try { const l = localStorage.getItem('look'); if (/^(storm|diamond|alpenglow)$/.test(l) && CSS.supports('color', 'light-dark(#fff, #000)')) document.documentElement.dataset.look = l; } catch {}
  </script>
  <link rel="icon" href="${up}icons/icon.svg" type="image/svg+xml">
  <link rel="apple-touch-icon" href="${up}icons/apple-touch-icon.png">
  <link rel="stylesheet" href="${up}styles.css?v=__V__">
  <link rel="stylesheet" href="${up}looks.css?v=__V__">
  <style>
    .mp-back { display: inline-flex; align-items: center; min-height: var(--ctl); padding: 0 14px; margin-bottom: var(--s4); border-radius: var(--r-pill); background: var(--hero-glass); border: 1px solid var(--hero-glass-line); color: var(--hero-text); font-size: var(--fs-sm); font-weight: 600; text-decoration: none; }
    .mp-hero .picker-row h1 { padding: 0; }
    .mp-week { font-size: var(--fs-lg); }
    .mp-days { width: 100%; border-collapse: collapse; font-size: var(--fs-md); }
    .mp-days th, .mp-days td { text-align: right; padding: 10px var(--s2); border-bottom: 1px solid var(--line); }
    .mp-days thead th { color: var(--muted); font-size: var(--fs-xs); }
    .mp-days th:first-child { text-align: left; }
    .mp-days tbody th { font-weight: 600; }
    .mp-days .big { color: var(--big-text); font-weight: 800; }
    .mp-open { font-size: var(--fs-md); min-height: 48px; }
    .mp-list { list-style: none; margin: 0; padding: 0; columns: 2 260px; column-gap: var(--s5); }
    .mp-list li { display: flex; justify-content: space-between; align-items: center; gap: var(--s3); min-height: var(--ctl); break-inside: avoid; }
    .mp-list span { color: var(--muted); font-size: var(--fs-sm); white-space: nowrap; }
  </style>
</head>
<body class="list-mode">
  <header class="hero mp-hero">
    ${HERO_ART}
    <div class="hero-inner">
      <a class="mp-back" href="${back.href}">${back.text}</a>
      <div class="picker-row"><h1>${esc(heading)}</h1></div>
      <p class="sub">${esc(sub)}</p>
    </div>
  </header>
  <main>
${body}
    <p class="footer-link"><a href="${up}scoreboard.html">How accurate are these forecasts?</a> · <a href="${up}privacy.html">Privacy</a></p>
  </main>
  <script src="${up}visits.js?v=__V__"></script>
</body>
</html>
`;
}

const listItem = (r, e, href, extra = '') => `<li><a href="${href}">${esc(r.name)}</a><span>${[extra, e?.days ? `${fmtIn(e.next7)} in 7 days` : ''].filter(Boolean).join(' · ')}</span></li>`;

function mountainPage(r, forecasts, generated) {
  const e = forecasts[r.id];
  const state = STATE_NAMES[r.state];
  const passes = passesFor(r.id).map((p) => PASSES[p].name);
  const station = r.stations[0];
  const facts = `${feet(r.elevations.base)} at the base, ${feet(r.elevations.summit)} at the summit`;
  const near = RESORTS.filter((x) => x.id !== r.id).map((x) => ({ x, mi: miles(r, x) })).sort((a, b) => a.mi - b.mi).slice(0, NEARBY);
  const measured = [
    e?.recent24 && !e.recent24.est && `${fmtIn(e.recent24.inches)} of new snow in the last 24 hours`,
    e?.depth && `${Math.round(e.depth.inches)}" on the ground`,
  ].filter(Boolean);
  const from = (e?.recent24 && !e.recent24.est ? e.recent24 : e?.depth)?.source;

  const forecast = e?.days ? `    <section class="card">
      <div class="card-head"><h2>Next 7 days</h2><span class="hint">Mid-mountain · updated ${new Date(generated).toLocaleString('en-US', { timeZone: r.tz, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' })}</span></div>
      <p class="mp-week">${esc(weekLine(e))}</p>
      <table class="mp-days">
        <thead><tr><th>Day</th><th>New snow</th><th>Strongest gust</th></tr></thead>
        <tbody>
${e.days.map((d) => `          <tr><th scope="row">${dayName(d.date, { weekday: 'short', month: 'short', day: 'numeric' })}</th><td${d.snow >= 6 ? ' class="big"' : ''}>${fmtIn(d.snow)}</td><td>${d.g != null ? `${d.g} mph` : '–'}</td></tr>`).join('\n')}
        </tbody>
      </table>
      <p class="hint">Each day's snow runs from 4 pm the day before to 4 pm. Today's counts only what's still to come.</p>
      <p><a class="road-btn primary mp-open" href="../../#${r.id}">Open the full 15-day forecast</a></p>
    </section>
` : `    <section class="card">
      <p><a class="road-btn primary mp-open" href="../../#${r.id}">Open the 15-day forecast</a></p>
    </section>
`;
  const body = `${forecast}    <section class="card">
      <div class="card-head"><h2>About ${esc(r.name)}</h2></div>
      <p>${esc(r.name)} is in ${esc(place(r))}, with ${facts}.${passes.length ? ` It's on the ${passes.join(' and ')} pass${passes.length > 1 ? 'es' : ''}.` : ''}</p>
      ${measured.length ? `<p>Measured: ${esc(measured.join(', '))} (${esc(from)}).</p>` : ''}
      <p>The forecast blends up to seven weather models${SCORED.includes(station?.source) ? ` and is checked against the ${esc(station.name)} snow station` : ''}. The full page adds snow by the hour, each model on its own, wind and temperature, webcams, trail maps and roads.</p>
    </section>
    <section class="card">
      <div class="card-head"><h2>Mountains nearby</h2></div>
      <ul class="mp-list">
${near.map(({ x, mi }) => `        ${listItem(x, forecasts[x.id], `../${x.id}/`, `${Math.max(1, Math.round(mi))} mi`)}`).join('\n')}
      </ul>
    </section>`;
  return page({
    up: '../../', url: `mountains/${r.id}/`, body,
    title: `${r.name} snow forecast: next 15 days (${state})`,
    description: `${e?.days ? `${weekLine(e)} ` : ''}15-day snow forecast for ${r.name}, ${state}, blended from up to seven weather models.`,
    heading: `${r.name} snow forecast`, sub: place(r),
    back: { href: '../', text: '← All mountains' },
    // Before anything is drawn. replace() keeps this page out of the Back history.
    head: `<script>if (location.hash === '#open') location.replace('../../#${r.id}');</script>\n  `,
  });
}

function listPage(forecasts) {
  const body = Object.entries(STATE_NAMES).map(([code, name]) => {
    const rs = RESORTS.filter((r) => r.state === code).sort((a, b) => a.name.localeCompare(b.name));
    return !rs.length ? '' : `    <section class="card">
      <div class="card-head"><h2>${name}</h2></div>
      <ul class="mp-list">
${rs.map((r) => `        ${listItem(r, forecasts[r.id], `${r.id}/`)}`).join('\n')}
      </ul>
    </section>`;
  }).filter(Boolean).join('\n');
  return page({
    up: '../', url: 'mountains/', body,
    title: `Snow forecasts for ${RESORTS.length} ski mountains, by state`,
    description: `15-day snow forecasts for ${RESORTS.length} ski mountains in the US and Canada, listed by state and province.`,
    heading: 'All mountains', sub: `Snow forecasts for ${RESORTS.length} ski mountains`,
    back: { href: '../', text: '← Forecast' },
  });
}

function build() {
  let up = null;
  try { up = JSON.parse(fs.readFileSync(process.env.UPCOMING_FILE || path.join(ROOT, 'data', 'upcoming.json'), 'utf8')); } catch {}
  const fresh = up && Date.now() - Date.parse(up.generated) < MAX_AGE_H * 3600e3;
  // A mountain whose forecast failed this time carries an older one, marked stale.
  const forecasts = Object.fromEntries(Object.entries((fresh && up.resorts) || {}).filter(([, e]) => !e.stale));
  fs.rmSync(OUT, { recursive: true, force: true });
  const write = (dir, html) => { fs.mkdirSync(dir, { recursive: true }); fs.writeFileSync(path.join(dir, 'index.html'), html); };
  for (const r of RESORTS) write(path.join(OUT, r.id), mountainPage(r, forecasts, up?.generated));
  write(OUT, listPage(forecasts));
  const lastmod = fresh ? `<lastmod>${new Date(up.generated).toISOString()}</lastmod>` : '';
  const urls = ['', 'scoreboard.html', 'mountains/', ...RESORTS.map((r) => `mountains/${r.id}/`)];
  fs.writeFileSync(path.join(ROOT, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls.map((u) => `  <url><loc>${SITE}${u}</loc>${u.startsWith('mountains/') ? lastmod : ''}</url>`).join('\n')}
</urlset>
`);
  console.log(`Wrote ${RESORTS.length} mountain pages (${RESORTS.filter((r) => forecasts[r.id]?.days).length} with a forecast) and sitemap.xml`);
}

build();
