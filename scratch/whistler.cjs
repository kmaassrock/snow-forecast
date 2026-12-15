// One-off (not for main): Whistler forecast before/after the ratio fix, and what its station still reports.
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const NEW = require('../core.js');
const OLD = require('./core-old.js');
const cal = require('../data/calibration.json').resorts;
const leadBias = require('../data/lead-bias.json');
const out = []; const log = (...a) => { const s = a.join(' '); console.log(s); out.push(s); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const r = RESORTS.find((x) => x.id === 'whistler');
const f1 = (x) => (x == null ? '-' : Number(x).toFixed(1));
(async () => {
  for (const lvl of ['base', 'mid', 'summit']) {
    const el = r.elevations[lvl];
    const a = await OLD.getForecast(r, el, cal.whistler, { leadBias }); await sleep(3000);
    const b = await NEW.getForecast(r, el, cal.whistler, { leadBias }); await sleep(3000);
    log(`== ${lvl} ${el} m`);
    let ta = 0, tb = 0;
    for (const db of b.days) {
      const da = a.days.find((x) => x.date === db.date) || {};
      if (db.past) continue;
      ta += da.snow || 0; tb += db.snow || 0;
      log(`${db.date} before ${f1(da.snow)}" (${f1(da.slr)}:1) after ${f1(db.snow)}" (${f1(db.slr)}:1) water ${f1(db.swe / 25.4 * 10)}/10" rain ${f1(db.rainIn)}" snowlevel ${db.snowLevel == null ? '-' : Math.round(db.snowLevel)} ft  ens p50 ${f1(db.range?.p50)} p90 ${f1(db.range?.p90)}`);
    }
    log(`total before ${ta.toFixed(0)}" after ${tb.toFixed(0)}"`);
    if (lvl === 'mid') { const pm = {}; for (const d of b.days.filter((x) => !x.past).slice(0, 7)) for (const [k, v] of Object.entries(d.perModel || {})) pm[k] = (pm[k] || 0) + v; log('per model next 7 days (raw):', JSON.stringify(Object.fromEntries(Object.entries(pm).map(([k, v]) => [k, Math.round(v)])))); }
  }
  // The station: latest days it reported.
  for (const id of ['1108906', '1108914', '1108910']) {
    const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: id, datetime: '2025-10-01/2026-12-15', limit: '1000', properties: 'LOCAL_DATE,STATION_NAME,TOTAL_PRECIPITATION,TOTAL_SNOW,SNOW_ON_GROUND', sortby: '-LOCAL_DATE' });
    try {
      const j = await (await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`)).json();
      const fs_ = j.features.map((f) => f.properties).filter((p) => p.TOTAL_PRECIPITATION != null || p.TOTAL_SNOW != null);
      log(`station ${id}: ${fs_.length} days with data since Oct 2025; latest ${fs_[0]?.LOCAL_DATE?.slice(0, 10)} ${fs_[0]?.STATION_NAME || ''}`);
      for (const p of fs_.slice(0, 5)) log(`  ${p.LOCAL_DATE.slice(0, 10)} precip ${p.TOTAL_PRECIPITATION} snow ${p.TOTAL_SNOW} ground ${p.SNOW_ON_GROUND}`);
    } catch (e) { log(id, 'error', e.message); }
  }
  fs.writeFileSync('scratch/whistler.txt', out.join('\n') + '\n');
})();
