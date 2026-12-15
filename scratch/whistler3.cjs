// One-off (not for main): Whistler with and without the season trim, plus the Environment Canada fetch the scoreboard will use.
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const NEW = require('../core.js');
const OLD = require('./core-main.js');
const cal = require('../data/calibration.json').resorts;
const leadBias = require('../data/lead-bias.json');
const out = []; const log = (...a) => { const s = a.join(' '); console.log(s); out.push(s); };
const r = RESORTS.find((x) => x.id === 'whistler');
(async () => {
  for (const lvl of ['base', 'mid', 'summit']) {
    const el = r.elevations[lvl];
    const a = await OLD.getForecast(r, el, cal.whistler, { leadBias });
    await new Promise((ok) => setTimeout(ok, 3000));
    const b = await NEW.getForecast(r, el, cal.whistler, { leadBias });
    await new Promise((ok) => setTimeout(ok, 3000));
    const fut = (f) => f.days.filter((d) => !d.past);
    const tot = (f, n) => fut(f).slice(0, n).reduce((s, d) => s + (d.snow || 0), 0);
    const big = fut(a).reduce((m, d) => (d.snow > (m?.snow || 0) ? d : m), null);
    const bigB = fut(b).find((d) => d.date === big?.date);
    log(`${lvl}: next 7 days ${tot(a, 7).toFixed(0)}" -> ${tot(b, 7).toFixed(0)}", 15 days ${tot(a, 15).toFixed(0)}" -> ${tot(b, 15).toFixed(0)}"; biggest day ${big?.date} ${big?.snow.toFixed(1)}" -> ${bigB?.snow.toFixed(1)}"`);
  }
  for (const id of ['1108906', '1168204']) {
    const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: id, datetime: '2026-11-24/2026-12-14', limit: '1000', properties: 'LOCAL_DATE,TOTAL_PRECIPITATION,SNOW_ON_GROUND' });
    const j = await (await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`)).json();
    const rows = Object.fromEntries(j.features.map((f) => [f.properties.LOCAL_DATE.slice(0, 10), f.properties]));
    const water = {}, snow = {};
    for (const [d, p] of Object.entries(rows)) {
      if (p.TOTAL_PRECIPITATION != null) water[d] = p.TOTAL_PRECIPITATION;
      const pv = rows[NEW.addDays(d, -1)]?.SNOW_ON_GROUND;
      if (p.SNOW_ON_GROUND != null && pv != null) { const g = (p.SNOW_ON_GROUND - pv) / 2.54; snow[d] = g >= 1 && g <= 36 ? +g.toFixed(1) : 0; }
    }
    log(`station ${id}: water days ${Object.keys(water).length}, snow days ${Object.keys(snow).length}; snow ${JSON.stringify(snow)}`);
  }
  fs.writeFileSync('scratch/whistler3.txt', out.join('\n') + '\n');
})();
