// One-off (not for main): snow ratio before/after, on the Dec 22 storm and this season's storms.
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const NEW = require('../core.js');
const OLD = require('./core-old.js');
const cal = require('../data/calibration.json').resorts;
const leadBias = require('../data/lead-bias.json');
const sb = require('../data/scoreboard.json').stations;
const out = []; const log = (...a) => { const s = a.join(' '); console.log(s); out.push(s); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const DATE = '2026-12-22';
const IDS = ['purgatory', 'wolf-creek', 'telluride', 'vail', 'breckenridge', 'steamboat', 'alta', 'mammoth-mountain', 'mt-baker'];
const kuOld = (t) => { const tK = t + 273.15; let s = tK > 271.16 ? 12 + (271.16 - tK) : 12 + 2 * (271.16 - tK); return Math.min(25, Math.max(4, s)); };
const kuNew = (t) => { const tK = t + 273.15; return Math.min(18, Math.max(4, 12 + (271.16 - tK))); };
const wind = (s, w) => (w > 15 ? s * Math.max(0.75, 1 - (w - 15) * 0.01) : s);
(async () => {
  log(`== ${DATE}, mid-mountain, today's run`);
  for (const id of IDS) {
    const r = RESORTS.find((x) => x.id === id); if (!r) { log(id, 'not found'); continue; }
    try {
      const a = await OLD.getForecast(r, r.elevations.mid, cal[id], { leadBias });
      const b = await NEW.getForecast(r, r.elevations.mid, cal[id], { leadBias });
      const da = a.days.find((x) => x.date === DATE), db = b.days.find((x) => x.date === DATE);
      log(`${id}: before ${da.snow.toFixed(1)}" (${da.slr?.toFixed(0)}:1)  after ${db.snow.toFixed(1)}" (${db.slr?.toFixed(0)}:1)  water ${(db.swe / 25.4).toFixed(2)}"  ensemble median before ${da.range?.p50?.toFixed(1)} after ${db.range?.p50?.toFixed(1)}`);
    } catch (e) { log(id, 'error', e.message); }
    await sleep(4000);
  }
  // This season's storms at the snow stations: the water forecast a day ahead (from the
  // scoreboard), turned into snow with each ratio, against the snow the station measured.
  const st = {}; for (const r of RESORTS) for (const s of [...r.stations, ...(r.alts || [])]) st[s.id] ||= { ...s, tz: r.tz };
  const rows = [];
  for (const [sid, v] of Object.entries(sb)) {
    const s = st[sid]; if (!s || s.source && s.source !== 'snotel') continue;
    for (const x of v.storms || []) {
      if (x.ahead1In == null || x.waterIn < 0.3 || !(x.measuredIn > 0)) continue;
      rows.push({ sid, s, x });
    }
  }
  log(`== ${rows.length} storms this season (water at least 0.3")`);
  let M = 0, FO = 0, FN = 0, W = 0; const so = [], sn = [];
  for (const { s, x } of rows) {
    const q = new URLSearchParams({ latitude: s.lat, longitude: s.lon, elevation: s.elev, hourly: 'temperature_2m,temperature_700hPa,precipitation,wind_speed_10m', start_date: x.from, end_date: x.to, timezone: s.tz, wind_speed_unit: 'mph', models: 'best_match' });
    try {
      const j = await (await fetch(`https://historical-forecast-api.open-meteo.com/v1/forecast?${q}`)).json();
      const h = j.hourly; let pw = 0, so1 = 0, sn1 = 0;
      for (let i = 0; i < h.time.length; i++) {
        const p = h.precipitation[i] || 0; if (p <= 0 || h.temperature_2m[i] == null) continue;
        const t = h.temperature_700hPa?.[i] == null ? h.temperature_2m[i] : Math.max(h.temperature_2m[i], h.temperature_700hPa[i]);
        if (t > 2) continue; // rain
        pw += p; so1 += p * wind(kuOld(t), h.wind_speed_10m[i] || 0); sn1 += p * wind(kuNew(t), h.wind_speed_10m[i] || 0);
      }
      if (!pw) continue;
      const ro = so1 / pw, rn = sn1 / pw, water = x.ahead1In / x.ratio;
      so.push(ro); sn.push(rn); M += x.measuredIn; W += x.waterIn; FO += water * ro; FN += water * rn;
    } catch (e) { log('archive error', e.message); }
    await sleep(700);
  }
  const med = (a) => { const b = [...a].sort((p, q) => p - q); return b[b.length >> 1]; };
  log(`storms scored ${so.length}: ratio median before ${med(so).toFixed(1)}:1, after ${med(sn).toFixed(1)}:1; station measured ${(M / W).toFixed(1)}:1 (daily depth gain, which settles, so a floor)`);
  log(`day-ahead snow summed: before ${FO.toFixed(0)}", after ${FN.toFixed(0)}", stations measured ${M.toFixed(0)}"`);
  fs.writeFileSync('scratch/ratio.txt', out.join('\n') + '\n');
})();
