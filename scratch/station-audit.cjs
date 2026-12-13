// Scratch audit (not for main): how well each mountain's snow station stands in
// for the mountain, and which nearby stations would do better.
// Measures, for last winter (Nov 1 2025 to Mar 31 2026):
//   obs     station's measured precipitation (gauge or snow pillow, whichever is larger)
//   mSta    weather-model precipitation at the station's spot and height
//   mMtn    weather-model precipitation at the mountain's mid height
// and for this season so far, the sum of daily snow-depth gains.
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const W0 = '2025-11-01', W1 = '2026-03-31', S0 = '2026-10-01';
const TODAY = new Date().toISOString().slice(0, 10);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const km = (a, b, c, d) => { const R = 6371, p = Math.PI / 180; const x = Math.sin((c - a) * p / 2) ** 2 + Math.cos(a * p) * Math.cos(c * p) * Math.sin((d - b) * p / 2) ** 2; return 2 * R * Math.asin(Math.sqrt(x)); };
async function getJSON(url, tries = 4) {
  for (let i = 0; ; i++) {
    try { const r = await fetch(url); if (!r.ok) throw new Error(r.status + ' ' + (await r.text()).slice(0, 200)); return await r.json(); }
    catch (e) { if (i >= tries) throw e; await sleep(3000 * (i + 1)); }
  }
}
const addDay = (d, n = 1) => new Date(Date.parse(d + 'T00:00:00Z') + n * 86400000).toISOString().slice(0, 10);

async function snotelList() {
  const all = [];
  for (const st of ['CO', 'UT', 'CA', 'WA', 'OR', 'ID', 'MT', 'WY', 'NV']) {
    const q = new URLSearchParams({ stationTriplets: `*:${st}:SNTL`, returnForecastPointMetadata: 'false', returnReservoirMetadata: 'false', returnStationElements: 'false' });
    all.push(...(await getJSON(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/stations?${q}`)));
  }
  return all.filter((s) => s.endDate.startsWith('2100') && s.beginDate < '2025-10-01')
    .map((s) => ({ source: 'snotel', id: s.stationTriplet, name: s.name, lat: +s.latitude.toFixed(4), lon: +s.longitude.toFixed(4), elev: Math.round(s.elevation * 0.3048) }));
}

async function snotelData(ids) {
  const out = {};
  for (let i = 0; i < ids.length; i += 10) {
    const q = new URLSearchParams({ stationTriplets: ids.slice(i, i + 10).join(','), elements: 'PREC,WTEQ,SNWD', duration: 'DAILY', beginDate: addDay(W0, -1), endDate: TODAY });
    const data = await getJSON(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
    for (const st of data) {
      const s = {};
      for (const el of st.data) s[el.stationElement.elementCode] = Object.fromEntries(el.values.map((v) => [v.date, v.value]));
      let obs = 0, days = 0, gain = 0, gdays = 0;
      for (let d = W0; d <= W1; d = addDay(d)) {
        const pv = addDay(d, -1);
        const g = s.PREC?.[d] != null && s.PREC?.[pv] != null ? s.PREC[d] - s.PREC[pv] : null;
        const p = s.WTEQ?.[d] != null && s.WTEQ?.[pv] != null ? s.WTEQ[d] - s.WTEQ[pv] : null;
        if (g == null || g < 0 || g > 5) continue;
        obs += Math.max(g, p > 0 && p < 5 ? p : 0); days++;
      }
      for (let d = S0; d <= TODAY; d = addDay(d)) {
        const pv = addDay(d, -1);
        if (s.SNWD?.[d] == null || s.SNWD?.[pv] == null) continue;
        gdays++; const x = s.SNWD[d] - s.SNWD[pv]; if (x > 0 && x < 40) gain += x;
      }
      const depthNow = Object.entries(s.SNWD || {}).filter(([d]) => d >= S0).sort().at(-1)?.[1] ?? null;
      out[st.stationTriplet] = { obsIn: +obs.toFixed(1), obsDays: days, gainIn: gain, gainDays: gdays, depthNow };
    }
    await sleep(500);
  }
  return out;
}

// Model precipitation (inches) last winter at many points, 10 per request.
async function modelPrecip(points) {
  const out = [];
  for (let i = 0; i < points.length; i += 10) {
    const b = points.slice(i, i + 10);
    const q = new URLSearchParams({
      latitude: b.map((p) => p.lat).join(','), longitude: b.map((p) => p.lon).join(','), elevation: b.map((p) => p.elev).join(','),
      start_date: W0, end_date: W1, daily: 'precipitation_sum', timezone: 'GMT', precipitation_unit: 'inch',
    });
    let data = await getJSON(`https://historical-forecast-api.open-meteo.com/v1/forecast?${q}`);
    if (!Array.isArray(data)) data = [data];
    for (const d of data) out.push(+(d.daily.precipitation_sum.reduce((s, x) => s + (x ?? 0), 0)).toFixed(1));
    await sleep(2500);
  }
  return out;
}

(async () => {
  const all = await snotelList();
  console.log('active SNOTEL', all.length);
  const audit = [];
  const stationIds = new Set();
  for (const r of RESORTS) {
    const b = r.base || [r.lat, r.lon];
    const e = r.elevations;
    const cur = r.stations[0] || null;
    const cands = all.map((s) => ({ ...s, km: +km(b[0], b[1], s.lat, s.lon).toFixed(1) }))
      .filter((s) => s.km <= 30 && s.elev >= e.base - 300 && s.elev <= e.summit + 200)
      .sort((x, y) => x.km - y.km).slice(0, 6);
    if (cur && cur.source === 'snotel' && !cands.some((c) => c.id === cur.id)) cands.push({ ...cur, km: +km(b[0], b[1], cur.lat, cur.lon).toFixed(1) });
    cands.forEach((c) => stationIds.add(c.id));
    audit.push({ id: r.id, name: r.name, state: r.state, base: e.base, mid: e.mid, summit: e.summit, cur: cur && { source: cur.source, id: cur.id, name: cur.name }, mtnPoint: { lat: r.lat, lon: r.lon, elev: e.mid }, cands });
  }
  console.log('stations to read', stationIds.size);
  const obs = await snotelData([...stationIds]);
  fs.mkdirSync('scratch', { recursive: true });
  fs.writeFileSync('scratch/station-obs.json', JSON.stringify(obs));
  // Model points: each mountain's mid, and each candidate station.
  const staList = [...stationIds].map((id) => all.find((s) => s.id === id)).filter(Boolean);
  const pts = [...audit.map((a) => a.mtnPoint), ...staList];
  const m = await modelPrecip(pts);
  audit.forEach((a, i) => { a.mMtn = m[i]; });
  const mSta = Object.fromEntries(staList.map((s, i) => [s.id, m[audit.length + i]]));
  for (const a of audit) for (const c of a.cands) Object.assign(c, obs[c.id] || {}, { mSta: mSta[c.id] });
  fs.writeFileSync('scratch/station-audit.json', JSON.stringify({ generated: new Date().toISOString(), winter: `${W0} to ${W1}`, season: `${S0} to ${TODAY}`, audit }, null, 1));
  console.log('done', audit.length);
})().catch((e) => { console.error(e); process.exit(1); });
