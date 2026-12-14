// Scratch (not for main): candidate snow stations for the mountains with none.
// SNOTEL + SNOLITE (NRCS) and NWS co-op stations (ACIS), with data completeness last
// winter and weather-model precipitation at each spot vs the mountain.
const fs = require('fs');
const { RESORTS } = require('../resorts.js');
const W0 = '2025-11-01', W1 = '2026-03-31', S0 = '2026-10-01';
const TODAY = new Date().toISOString().slice(0, 10);
const IDS = (process.env.IDS || 'hesperus,sunlight,49-north,anthony-lakes,ferguson-ridge,warner-canyon,kelly-canyon,whitefish').split(',');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const km = (a, b, c, d) => { const R = 6371, p = Math.PI / 180; const x = Math.sin((c - a) * p / 2) ** 2 + Math.cos(a * p) * Math.cos(c * p) * Math.sin((d - b) * p / 2) ** 2; return 2 * R * Math.asin(Math.sqrt(x)); };
const addDay = (d, n = 1) => new Date(Date.parse(d + 'T00:00:00Z') + n * 86400000).toISOString().slice(0, 10);
async function getJSON(url, opts, tries = 4) {
  for (let i = 0; ; i++) {
    try { const r = await fetch(url, opts); if (!r.ok) throw new Error(r.status + ' ' + (await r.text()).slice(0, 200)); return await r.json(); }
    catch (e) { if (i >= tries) throw e; await sleep(3000 * (i + 1)); }
  }
}
const acis = (fn, body) => getJSON(`https://data.rcc-acis.org/${fn}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });

async function nrcsList() {
  const all = [];
  for (const st of ['CO', 'WA', 'OR', 'ID', 'MT', 'WY', 'NV', 'UT']) for (const net of ['SNTL', 'SNTLT']) {
    const q = new URLSearchParams({ stationTriplets: `*:${st}:${net}`, returnForecastPointMetadata: 'false', returnReservoirMetadata: 'false', returnStationElements: 'false' });
    try { all.push(...(await getJSON(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/stations?${q}`))); } catch (e) { console.log('list', st, net, e.message); }
  }
  return all.filter((s) => s.endDate.startsWith('2100'))
    .map((s) => ({ source: 'snotel', net: s.stationTriplet.split(':')[2], id: s.stationTriplet, name: s.name, lat: +s.latitude.toFixed(4), lon: +s.longitude.toFixed(4), elev: Math.round(s.elevation * 0.3048), since: s.beginDate }));
}
async function nrcsData(id) {
  const q = new URLSearchParams({ stationTriplets: id, elements: 'PREC,WTEQ,SNWD', duration: 'DAILY', beginDate: addDay(W0, -1), endDate: TODAY });
  const data = await getJSON(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
  const s = {};
  for (const el of data[0]?.data || []) s[el.stationElement.elementCode] = Object.fromEntries(el.values.map((v) => [v.date, v.value]));
  let obs = 0, days = 0, gain = 0, gdays = 0;
  for (let d = W0; d <= W1; d = addDay(d)) {
    const pv = addDay(d, -1);
    const g = s.PREC?.[d] != null && s.PREC?.[pv] != null ? s.PREC[d] - s.PREC[pv] : null;
    const p = s.WTEQ?.[d] != null && s.WTEQ?.[pv] != null ? s.WTEQ[d] - s.WTEQ[pv] : null;
    if (g == null || g < 0 || g > 5) { if (p != null && p >= 0 && p < 5 && !s.PREC) { obs += p; days++; } continue; }
    obs += Math.max(g, p > 0 && p < 5 ? p : 0); days++;
  }
  for (let d = S0; d <= TODAY; d = addDay(d)) {
    const pv = addDay(d, -1);
    if (s.SNWD?.[d] == null || s.SNWD?.[pv] == null) continue;
    gdays++; const x = s.SNWD[d] - s.SNWD[pv]; if (x > 0 && x < 40) gain += x;
  }
  const depthNow = Object.entries(s.SNWD || {}).filter(([d]) => d >= S0).sort().at(-1) ?? null;
  return { elements: Object.keys(s), obsIn: +obs.toFixed(1), obsDays: days, gainIn: gain, gainDays: gdays, depthNow };
}
async function acisList(r) {
  const [la, lo] = [r.lat, r.lon];
  const bbox = [lo - 0.8, la - 0.6, lo + 0.8, la + 0.6].map((x) => x.toFixed(2)).join(',');
  const m = await acis('StnMeta', { bbox, elems: 'snow', meta: 'name,ll,elev,sids,valid_daterange', sdate: W0, edate: W1 });
  return (m.meta || []).filter((s) => s.ll).map((s) => ({ source: 'acis', id: (s.sids || [])[0], sids: s.sids, name: s.name, lat: s.ll[1], lon: s.ll[0], elev: Math.round((s.elev || 0) * 0.3048), range: s.valid_daterange }));
}
async function acisData(sid) {
  const d = await acis('StnData', { sid, sdate: W0, edate: TODAY, elems: 'pcpn,snow,snwd' });
  let snow = 0, sdays = 0, pcpn = 0, pdays = 0, cur = { snow: 0, days: 0 };
  for (const [date, p, sn] of d.data || []) {
    const num = (v) => (v === 'T' ? 0 : v === 'M' || v == null ? null : parseFloat(v));
    if (date <= W1) { const a = num(sn); if (a != null) { snow += a; sdays++; } const b = num(p); if (b != null) { pcpn += b; pdays++; } }
    if (date >= S0) { const a = num(sn); if (a != null) { cur.snow += a; cur.days++; } }
  }
  return { winterSnowIn: +snow.toFixed(1), snowDays: sdays, winterPcpnIn: +pcpn.toFixed(1), pcpnDays: pdays, seasonSnowIn: +cur.snow.toFixed(1), seasonDays: cur.days, last: d.data?.at(-1) };
}
async function modelPrecip(points) {
  const out = [];
  for (let i = 0; i < points.length; i += 10) {
    const b = points.slice(i, i + 10);
    const q = new URLSearchParams({ latitude: b.map((p) => p.lat).join(','), longitude: b.map((p) => p.lon).join(','), elevation: b.map((p) => p.elev).join(','),
      start_date: W0, end_date: W1, daily: 'precipitation_sum,snowfall_sum', timezone: 'GMT', precipitation_unit: 'inch' });
    let data = await getJSON(`https://historical-forecast-api.open-meteo.com/v1/forecast?${q}`);
    if (!Array.isArray(data)) data = [data];
    for (const d of data) out.push({ p: +d.daily.precipitation_sum.reduce((s, x) => s + (x ?? 0), 0).toFixed(1), sn: +(d.daily.snowfall_sum.reduce((s, x) => s + (x ?? 0), 0) / 2.54).toFixed(0) });
    await sleep(2500);
  }
  return out;
}
(async () => {
  const nrcs = await nrcsList();
  console.log('nrcs active', nrcs.length);
  const res = [];
  for (const id of IDS) {
    const r = RESORTS.find((x) => x.id === id);
    const e = r.elevations;
    const near = nrcs.map((s) => ({ ...s, km: +km(r.lat, r.lon, s.lat, s.lon).toFixed(1) })).filter((s) => s.km <= 80).sort((a, b) => a.km - b.km).slice(0, 8);
    for (const s of near) { try { Object.assign(s, await nrcsData(s.id)); } catch (err) { s.err = err.message; } await sleep(300); }
    let coop = [];
    try { coop = (await acisList(r)).map((s) => ({ ...s, km: +km(r.lat, r.lon, s.lat, s.lon).toFixed(1) })).sort((a, b) => a.km - b.km).slice(0, 8); } catch (err) { console.log('acis', id, err.message); }
    for (const s of coop) { try { Object.assign(s, await acisData(s.id)); } catch (err) { s.err = err.message; } await sleep(300); }
    res.push({ id, name: r.name, state: r.state, lat: r.lat, lon: r.lon, base: e.base, mid: e.mid, summit: e.summit, near, coop });
    console.log(id, near.length, coop.length);
  }
  const pts = [];
  for (const x of res) { pts.push({ lat: x.lat, lon: x.lon, elev: x.mid }); for (const s of [...x.near, ...x.coop]) pts.push({ lat: s.lat, lon: s.lon, elev: s.elev }); }
  try {
    const m = await modelPrecip(pts); let i = 0;
    for (const x of res) { x.model = m[i++]; for (const s of [...x.near, ...x.coop]) s.model = m[i++]; }
  } catch (err) { console.log('model', err.message); }
  fs.writeFileSync('scratch/nostation.json', JSON.stringify({ generated: new Date().toISOString(), res }, null, 1));
  console.log('done');
})().catch((e) => { console.error(e); process.exit(1); });
