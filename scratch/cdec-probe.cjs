const fs = require('fs');
const ids = ['MHP', 'AGP', 'TMR', 'HNT', 'GNL', 'STR', 'SDF', 'DPO', 'GIN'];
const B = 'https://cdec.water.ca.gov/dynamicapp/req/JSONDataServlet';
(async () => {
  const out = {};
  for (const [k, q] of Object.entries({
    hourly18: `Stations=${ids.join(',')}&SensorNums=18&dur_code=H&Start=2026-12-05&End=2026-12-14`,
    daily18: `Stations=${ids.join(',')}&SensorNums=18,3&dur_code=D&Start=2026-10-01&End=2026-12-14`,
    event18: `Stations=MHP&SensorNums=18&dur_code=E&Start=2026-12-12&End=2026-12-14`,
  })) {
    const r = await fetch(`${B}?${q}`, { headers: { Origin: 'https://kmaassrock.github.io' } });
    const t = await r.text();
    out[k] = { status: r.status, acao: r.headers.get('access-control-allow-origin'), len: t.length };
    let d = []; try { d = JSON.parse(t); } catch (e) { out[k].bad = t.slice(0, 300); }
    const s = {};
    for (const x of d) { const key = x.stationId + ':' + x.SENSOR_NUM; (s[key] ||= { n: 0, ok: 0, first: null, last: null, lastVal: null }); s[key].n++; if (x.value !== -9999) { s[key].ok++; s[key].first ||= x.date; s[key].last = x.date; s[key].lastVal = x.value; } }
    out[k].summary = s;
  }
  fs.writeFileSync('scratch/cdec-probe2.json', JSON.stringify(out, null, 1));
})();
