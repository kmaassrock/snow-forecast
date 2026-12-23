// Phone and desktop screenshots of the new features (run by features-preview.yml).
const { chromium } = require('playwright');
const fs = require('fs');
const [base, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const log = [];
const card = (p, title) => p.locator('section.card', { has: p.locator('h2', { hasText: title }) }).first();
async function shot(loc, file) {
  try { await loc.scrollIntoViewIfNeeded({ timeout: 5000 }); await loc.screenshot({ path: `${out}/${file}.png`, timeout: 15000 }); log.push(`ok ${file}`); }
  catch (e) { log.push(`FAIL ${file}: ${e.message.split('\n')[0]}`); }
}
async function run(name, viewport, resortId, dark) {
  const b = await chromium.launch();
  const ctx = await b.newContext({ viewport, deviceScaleFactor: 2, colorScheme: dark ? 'dark' : 'light' });
  const p = await ctx.newPage();
  p.on('console', (m) => { if (m.type() === 'error') log.push(`[${name}] console: ${m.text()}`); });
  p.on('pageerror', (e) => log.push(`[${name}] pageerror: ${e.message}`));
  await p.goto(`${base}index.html#${resortId}`, { waitUntil: 'domcontentloaded' });
  await p.waitForFunction(() => document.querySelector('#days .drow'), null, { timeout: 90000 }).catch(() => log.push(`[${name}] forecast did not load`));
  await p.waitForTimeout(8000);
  const tab = async (t) => { await p.click(`#tabs button[data-tab="${t}"]`); await p.waitForTimeout(2500); };
  await shot(card(p, 'Snow Summary'), `${name}-summary`);
  await tab('daily');
  await p.waitForTimeout(6000); // forecaster notes
  await shot(card(p, 'Daily forecast'), `${name}-daily`);
  await shot(card(p, 'Powder rating'), `${name}-powder-rating`);
  await shot(card(p, 'Snowmaking weather'), `${name}-snowmaking`);
  await shot(card(p, 'Forecaster notes'), `${name}-forecaster-notes`);
  await p.click('#days .drow .dmain').catch(() => {});
  await p.waitForTimeout(1500);
  await shot(p.locator('#days .drow.open').first(), `${name}-day-detail`);
  await tab('hourly');
  await shot(card(p, 'hour by hour'), `${name}-hourly`);
  await tab('models');
  await p.waitForTimeout(5000);
  for (const k of ['t', 'w', 'sl']) {
    await p.click(`#rangeSeg button[data-kind="${k}"]`).catch(() => {}); await p.waitForTimeout(800);
    await shot(card(p, 'Forecast range'), `${name}-models-${k}`);
  }
  await p.click('#rangeSeg button[data-kind="snow"]').catch(() => {});
  await shot(card(p, 'Last 3 runs'), `${name}-last-3-runs`);
  await b.close();
}
// Round 2 features (Dec 18): weather alerts, last 15 days, nearby stations, cams, pass/state pages, shared lists.
async function run2(name, viewport, dark) {
  const b = await chromium.launch();
  const ctx = await b.newContext({ viewport, deviceScaleFactor: 2, colorScheme: dark ? 'dark' : 'light' });
  await ctx.addInitScript(() => { try { if (!localStorage.getItem('favorites')) localStorage.setItem('favorites', JSON.stringify(['purgatory', 'vail'])); } catch {} });
  const p = await ctx.newPage();
  p.on('console', (m) => { if (m.type() === 'error') log.push(`[${name}] console: ${m.text()}`); });
  p.on('pageerror', (e) => log.push(`[${name}] pageerror: ${e.message}`));
  const open = async (hash, wait = 8000) => { await p.goto(`${base}index.html#${hash}`, { waitUntil: 'domcontentloaded' }); await p.waitForTimeout(wait); };
  const tab = async (t) => { await p.click(`#tabs button[data-tab="${t}"]`); await p.waitForTimeout(2500); };
  // Weather alerts: try a few snowy US mountains; the banner only shows while an alert is in effect.
  let alerted = false;
  for (const id of ['arapahoe-basin', 'mammoth-mountain', 'alta', 'jackson-hole', 'crystal-mountain', 'big-sky', 'purgatory']) {
    await open(id, 9000);
    if (await p.locator('#nwsAlerts:not([hidden])').count()) {
      await p.evaluate(() => document.querySelector('#nwsAlerts details.nws-alert')?.setAttribute('open', ''));
      await shot(p.locator('#nwsAlerts'), `${name}-weather-alert`); log.push(`alert found at ${id}`); alerted = true; break;
    }
  }
  if (!alerted) log.push(`[${name}] no active weather alert at the mountains tried`);
  await open('purgatory', 10000);
  await tab('history');
  await p.click('#pastWxCard > summary').catch(() => {});
  await p.waitForSelector('#pastWx .pw-chart, #pastWx .status.err', { timeout: 30000 }).catch(() => {});
  await p.waitForTimeout(1500);
  await shot(p.locator('#pastWxCard'), `${name}-last-15-days`);
  await open('arapahoe-basin', 10000);
  await tab('mountain');
  await p.click('#nearbyStationsCard > summary').catch(() => {});
  await p.waitForSelector('#nearbyStations .ns-list, #nearbyStations p.hint', { timeout: 30000 }).catch(() => {});
  await p.waitForTimeout(2500);
  await shot(p.locator('#nearbyStationsCard'), `${name}-nearby-stations`);
  await open('purgatory', 10000);
  await tab('summary');
  await p.waitForSelector('#camsCard:not([hidden]) #cams .cam', { timeout: 20000 }).catch(() => log.push(`[${name}] cams card stayed hidden`));
  await shot(p.locator('#camsCard'), `${name}-cams`);
  await p.click('#cams .cam[data-i="0"]').catch((e) => log.push(`[${name}] cam click: ${e.message.split('\n')[0]}`));
  await p.waitForTimeout(4000);
  await shot(p.locator('#camViewer'), `${name}-cam-viewer`);
  await p.keyboard.press('Escape'); await p.waitForTimeout(800);
  await p.click('#stakesBtn').catch((e) => log.push(`[${name}] stakes click: ${e.message.split('\n')[0]}`));
  await p.waitForTimeout(5000);
  await shot(p.locator('#stakes'), `${name}-snow-stakes`);
  await p.keyboard.press('Escape'); await p.waitForTimeout(800);
  await open('pass=ikon', 6000);
  await shot(p.locator('#browseView'), `${name}-pass-page`);
  await open('region=CO', 6000);
  await shot(p.locator('#browseView'), `${name}-state-page`);
  await open('favs=telluride,wolf-creek,alta', 10000);
  await shot(p.locator('#favView'), `${name}-shared-list`);
  await b.close();
}
(async () => {
  await run2('r2-phone', { width: 390, height: 844 }, false);
  await run2('r2-phone-dark', { width: 390, height: 844 }, true);
  await run2('r2-desktop', { width: 1280, height: 900 }, false);
  await run('phone', { width: 390, height: 844 }, 'purgatory', false);
  await run('phone-dark', { width: 390, height: 844 }, 'purgatory', true);
  await run('desktop', { width: 1280, height: 900 }, 'purgatory', false);
  await run('phone-alta', { width: 390, height: 844 }, 'alta', false);
  fs.writeFileSync(`${out}/log.txt`, log.join('\n') + '\n');
  console.log(log.join('\n'));
})();
