#!/usr/bin/env node
// Opens the site in a phone-size browser with made-up weather and clicks through it. Fails if a
// page breaks. Nothing outside this computer is contacted, so an outage elsewhere can't fail it.
//
//   npm install --no-save --no-package-lock playwright-core && node scripts/check-site.cjs
//
// Uses the Chrome already installed, or the browser at CHROME_PATH.

const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { chromium, devices } = require('playwright-core');
const { RESORTS } = require('../resorts.js');

const ROOT = path.join(__dirname, '..');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png' };
const H = 3600e3;
const day = (n) => new Date(Date.now() - 7 * H + n * 24 * H).toISOString().slice(0, 10);

// The files the deploy builds, made up: a snowier forecast the earlier a mountain is in the list.
const upcoming = {
  generated: new Date().toISOString(),
  stations: {},
  resorts: Object.fromEntries(RESORTS.map((r, i) => {
    const days = Array.from({ length: 7 }, (_, d) => ({ date: day(d), snow: Math.max(1, 12 - i / 10), q: null, n: 1, l: 0, g: 20 }));
    return [r.id, { days, next7: days.reduce((s, d) => s + d.snow, 0), next24: 3, tomorrowBy9: 1, todayStr: day(0) }];
  })),
};
const BUILT = { '/data/upcoming.json': upcoming, '/data/reports.json': { resorts: {} }, '/data/roads.json': { resorts: {} } };

const server = http.createServer((req, res) => {
  const p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (BUILT[p]) return res.setHeader('Content-Type', TYPES['.json']).end(JSON.stringify(BUILT[p]));
  const file = path.join(ROOT, p.endsWith('/') ? `${p}index.html` : p);
  if (!file.startsWith(ROOT + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) return res.writeHead(404).end();
  res.setHeader('Content-Type', TYPES[path.extname(file)] || 'application/octet-stream');
  fs.createReadStream(file).pipe(res);
});

// An Open-Meteo answer for any of the site's requests: cold, with a storm tomorrow and a wind
// that swings either side of north from hour to hour.
function weather(url) {
  const q = new URL(url).searchParams;
  const past = +q.get('past_days') || 0;
  const start = Math.floor(Date.now() / (24 * H)) * 24 * H - past * 24 * H;
  const time = Array.from({ length: (past + (+q.get('forecast_days') || 7)) * 24 }, (_, i) => new Date(start + i * H).toISOString().slice(0, 16));
  const value = (v, i) => {
    const storm = i - past * 24 > 28 && i - past * 24 < 56;
    if (v.startsWith('snowfall')) return storm ? 0.8 : 0;
    return { precipitation: storm ? 1 : 0, temperature_2m: -6, temperature_700hPa: -8, apparent_temperature: -12, freezing_level_height: 1500, cloud_cover: 60,
      wind_speed_10m: 14, wind_gusts_10m: 28, wind_direction_10m: i % 2 ? 350 : 10, relative_humidity_2m: 70 }[v] ?? 0;
  };
  const vars = (q.get('hourly') || '').split(',').filter(Boolean);
  const models = (q.get('models') || '').split(',');
  const suffixes = models.length > 1 ? models.map((m) => `_${m}`) : [''];
  const hourly = { time };
  for (const s of suffixes) for (const v of vars) hourly[v + s] = time.map((_, i) => value(v, i));
  return JSON.stringify({ hourly });
}

// The mountain pages and site map, built from the same made-up forecast.
function buildMountainPages() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'site-check-'));
  const file = path.join(dir, 'upcoming.json');
  fs.writeFileSync(file, JSON.stringify(upcoming));
  execFileSync(process.execPath, [path.join(__dirname, 'mountain-pages.cjs')], { env: { ...process.env, UPCOMING_FILE: file }, stdio: 'inherit' });
  fs.rmSync(dir, { recursive: true });
}

async function main() {
  buildMountainPages();
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  const site = `http://127.0.0.1:${server.address().port}/`;
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : { channel: 'chrome' });
  const failures = [];
  const check = (ok, what) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`); if (!ok) failures.push(what); };
  try {
    const context = await browser.newContext({ ...devices['iPhone 14'], timezoneId: 'America/Denver', serviceWorkers: 'block' });
    await context.route((u) => u.origin !== new URL(site).origin, (route) => {
      const url = route.request().url();
      if (!new URL(url).hostname.endsWith('open-meteo.com')) return route.abort();
      return route.fulfill({ contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: weather(url) });
    });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    const waitFor = (fn, arg) => page.waitForFunction(fn, arg, { timeout: 15e3 }).then(() => true, () => false);
    const fits = () => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1);

    await page.goto(`${site}index.html#purgatory`);
    check(await waitFor(() => document.querySelectorAll('.d-wind').length >= 5), 'Purgatory: the forecast loads');
    for (const tab of await page.$$eval('#tabs [data-tab]', (els) => els.map((e) => e.dataset.tab))) {
      await page.click(`#tabs [data-tab="${tab}"]`);
      await page.waitForTimeout(400);
      check(await fits(), `Purgatory: the ${tab} tab fits the screen`);
    }
    const wind = await page.$$eval('.d-wind', (els) => els.map((e) => e.textContent.trim()));
    check(wind.length && wind.every((w) => w.startsWith('N ')), `Wind around north reads as north (${wind[0]})`);

    // The Summary's 15 days all show at once, each 5 with its total, on a phone and on a computer.
    const phone = page.viewportSize();
    const barsFit = () => page.evaluate(() => {
      const wrap = document.querySelector('.strip-wrap'), future = wrap.querySelector('.future');
      return future.querySelectorAll('.col').length === 15 && future.getBoundingClientRect().width <= wrap.clientWidth + 1
        && [...future.querySelectorAll('.period')].map((p) => p.innerText.includes('Days')).join() === 'true,true,true';
    });

    // Every look under Appearance: it turns on, fits, and is still on after a reload.
    await page.click('#tabs [data-tab="summary"]');
    for (const look of ['storm', 'diamond', 'alpenglow', 'classic']) {
      await page.click('#themeBtn');
      await page.click(`#lkGrid [data-look-pick="${look}"]`);
      await page.click('#lkClose');
      check(await page.evaluate((l) => (document.documentElement.dataset.look || 'classic') === l, look) && await fits(), `Appearance: the ${look} look turns on and fits`);
      await page.reload();
      check(await waitFor((l) => (document.documentElement.dataset.look || 'classic') === l && document.querySelector('.gl-v'), look), `Appearance: the ${look} look stays after a reload`);
      for (const size of [phone, { width: 1440, height: 900 }]) {
        await page.setViewportSize(size);
        check(await barsFit(), `Appearance: the ${look} look fits all 15 days at ${size.width} wide`);
      }
      await page.setViewportSize(phone);
    }

    for (const view of await page.$$eval('#topnav [data-view]', (els) => els.map((e) => e.dataset.view))) {
      await page.click(`#topnav [data-view="${view}"]`);
      await page.waitForTimeout(600);
      check((await page.evaluate(() => location.hash)) === `#${view}` && await fits(), `The ${view} page opens`);
    }

    await page.click('#topnav button:not([data-view])'); // Mountains opens a picker or a page
    await page.waitForTimeout(600);
    check(await page.evaluate((name) => document.body.innerText.includes(name), 'Colorado'), 'Mountains opens');
    await page.goto(`${site}index.html#upcoming`);
    check(await waitFor((n) => document.querySelectorAll('.up-row').length >= n, RESORTS.length - 10), 'Upcoming lists the mountains');
    await page.locator('.up-row').first().click();
    check(await waitFor(() => location.hash !== '#upcoming'), 'Tapping a mountain in Upcoming opens it');
    await page.goBack();
    check(await waitFor(() => location.hash === '#upcoming' && document.querySelector('.up-row')?.offsetParent), 'Back returns to Upcoming');

    // A mountain's own page: its forecast is in the page, and the link the site shares goes on to the full one.
    await page.goto(`${site}mountains/vail/`);
    check((await page.title()).startsWith('Vail snow forecast') && (await page.locator('.mp-days tbody tr').count()) === 7 && await fits(), 'Vail has its own page with 7 days of snow');
    await page.locator('.mp-open').click();
    check(await waitFor(() => location.hash === '#vail' && document.querySelector('.gl-v')), 'Its button opens the full forecast');
    await page.goto(await page.evaluate(() => shareURL()));
    check(await waitFor(() => location.hash === '#vail' && !location.pathname.includes('mountains') && document.querySelector('.gl-v')), 'A shared link opens the full forecast');

    for (const p of ['mountains/', 'scoreboard.html', 'widget.html', 'privacy.html']) {
      const r = await page.goto(site + p);
      await page.waitForTimeout(600);
      check(r.ok() && (await page.evaluate(() => document.body.innerText.trim().length)) > 20, `${p} opens`);
    }
    check(!errors.length, `No script errors${errors.length ? `: ${[...new Set(errors)].join(' | ')}` : ''}`);
  } finally {
    await browser.close();
    server.close();
  }
  if (failures.length) { console.log(`::error::Site check failed: ${failures.join('; ')}`); process.exitCode = 1; }
}
main().catch((e) => { console.error(e); process.exit(1); });
