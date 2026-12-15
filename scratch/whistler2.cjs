// One-off (not for main): Whistler and Sun Peaks, Dec 1-14: what the models said a day ahead vs what the station measured.
const fs = require('fs');
const { MODELS } = require('../core.js');
const cal = require('../data/calibration.json').resorts;
const out = []; const log = (...a) => { const s = a.join(' '); console.log(s); out.push(s); };
const kuOld = (t) => { const tK = t + 273.15; const s = tK > 271.16 ? 12 + (271.16 - tK) : 12 + 2 * (271.16 - tK); return Math.min(25, Math.max(4, s)); };
const kuNew = (t) => Math.min(18, Math.max(4, 12 + (271.16 - (t + 273.15))));
const wind = (s, w) => (w > 15 ? s * Math.max(0.75, 1 - (w - 15) * 0.01) : s);
const SITES = [
  { id: 'whistler', st: '1108906', lat: 50.0678, lon: -122.9472, elev: 1850, tz: 'America/Vancouver' },
  { id: 'sun-peaks', st: '1168204', lat: 50.88, lon: -119.88, elev: 1644, tz: 'America/Vancouver' },
];
const FROM = '2026-11-25', TO = '2026-12-14';
(async () => {
  for (const s of SITES) {
    const k = cal[s.id]?.models || {};
    const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: s.st, datetime: `${FROM}/${TO}`, limit: '100', properties: 'LOCAL_DATE,TOTAL_PRECIPITATION,TOTAL_SNOW,SNOW_ON_GROUND,MAX_TEMPERATURE,MIN_TEMPERATURE' });
    const st = {};
    try { const j = await (await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`)).json(); for (const f of j.features) st[f.properties.LOCAL_DATE.slice(0, 10)] = f.properties; } catch (e) { log('station error', e.message); }
    const ids = MODELS.filter((m) => !m.ref).map((m) => m.id);
    const hq = new URLSearchParams({ latitude: s.lat, longitude: s.lon, elevation: s.elev, hourly: 'temperature_2m,temperature_700hPa,precipitation,snowfall,wind_speed_10m', models: ids.join(','), start_date: FROM, end_date: TO, timezone: s.tz, wind_speed_unit: 'mph' });
    const j = await (await fetch(`https://historical-forecast-api.open-meteo.com/v1/forecast?${hq}`)).json();
    if (!j.hourly) { log(s.id, 'no hourly', JSON.stringify(j).slice(0, 200)); continue; }
    const h = j.hourly; const day = {};
    for (let i = 0; i < h.time.length; i++) {
      const d = h.time[i].slice(0, 10); day[d] ||= { pm: {}, oldS: 0, newS: 0, w: 0, n: 0 };
      let W = 0, so = 0, sn = 0, wat = 0;
      for (const m of ids) {
        const p = h[`precipitation_${m}`]?.[i], sf = h[`snowfall_${m}`]?.[i], t2 = h[`temperature_2m_${m}`]?.[i];
        if (p == null || sf == null || t2 == null) continue;
        const kk = k[m]?.ratio ?? 1, t7 = h[`temperature_700hPa_${m}`]?.[i];
        const swe = Math.min(sf / 0.7, p) * kk; const t = t7 == null ? t2 : Math.max(t2, t7); const ws = h[`wind_speed_10m_${m}`]?.[i] || 0;
        const so1 = swe / 25.4 * wind(kuOld(t), ws), sn1 = swe / 25.4 * wind(kuNew(t), ws);
        day[d].pm[m] = (day[d].pm[m] || 0) + so1;
        W++; so += so1; sn += sn1; wat += p * kk;
      }
      if (W) { day[d].oldS += so / W; day[d].newS += sn / W; day[d].w += wat / W; }
    }
    log(`== ${s.id} mid ${s.elev} m vs station ${s.st} (station snow cm, ground cm, precip mm)`);
    for (const d of Object.keys(day).sort()) {
      const x = day[d], p = st[d] || {};
      log(`${d} models: old ${x.oldS.toFixed(1)}" new ${x.newS.toFixed(1)}" water ${(x.w / 25.4).toFixed(2)}" | station precip ${p.TOTAL_PRECIPITATION ?? '-'}mm (${p.TOTAL_PRECIPITATION != null ? (p.TOTAL_PRECIPITATION / 25.4).toFixed(2) : '-'}") snow ${p.TOTAL_SNOW ?? '-'}cm ground ${p.SNOW_ON_GROUND ?? '-'}cm temp ${p.MIN_TEMPERATURE ?? '-'}..${p.MAX_TEMPERATURE ?? '-'}C | per model old: ${Object.entries(x.pm).map(([m, v]) => m.split('_')[0] + ' ' + v.toFixed(0)).join(', ')}`);
    }
  }
  fs.writeFileSync('scratch/whistler2.txt', out.join('\n') + '\n');
})();
