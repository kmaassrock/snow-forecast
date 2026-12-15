// One-off check: how the site builds each mountain's Dec 22 number (not for main).
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const { getForecast, MODELS } = require('../core.js');
const cal = require('../data/calibration.json').resorts;
const leadBias = require('../data/lead-bias.json');
const out = [];
const log = (...a) => { const s = a.join(' '); console.log(s); out.push(s); };
const ids = (process.env.IDS || 'purgatory').split(',');
const DATE = process.env.DATE || '2026-12-22';
(async () => {
  for (const id of ids) {
    const r = RESORTS.find((x) => x.id === id);
    for (const lvl of ['base', 'mid', 'summit']) {
      try {
        const f = await getForecast(r, r.elevations[lvl], cal[id], { ensemble: true, leadBias });
        const d = f.days.find((x) => x.date === DATE);
        if (!d) { log(id, lvl, 'no day'); continue; }
        const water = d.swe / 25.4;
        const pm = Object.entries(d.perModel || {}).map(([k, v]) => `${k}=${v.toFixed(1)}`).join(' ');
        log(`${id} ${lvl} ${r.elevations[lvl]}m: snow ${d.snow.toFixed(1)}" (before lead trim ${(d.rawSnow ?? d.snow).toFixed(1)}", trim x${(d.leadFactor ?? 1).toFixed(2)}) water ${water.toFixed(2)}" ratio ${d.slr?.toFixed(1)}:1 hi ${Math.round(d.hi)}F lo ${Math.round(d.lo)}F range ${JSON.stringify(d.range)}`);
        log(`   models (calibrated snow, before trim): ${pm}`);
        if (lvl === 'mid') {
          // Same day with calibration switched off, to see what tuning adds.
          const g = await getForecast(r, r.elevations[lvl], null, { ensemble: false, leadBias });
          const e = g.days.find((x) => x.date === DATE);
          log(`   untuned mid: snow ${e.snow.toFixed(1)}" water ${(e.swe / 25.4).toFixed(2)}" ratio ${e.slr?.toFixed(1)}:1`);
        }
      } catch (e) { log(id, lvl, 'error', e.message); }
      await new Promise((res) => setTimeout(res, 3000));
    }
  }
  fs.writeFileSync('scratch/purg.txt', out.join('\n') + '\n');
})();
