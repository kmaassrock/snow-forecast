// Scratch: snow stations near the forecast-only mountains (BC ASWS, BC MoTI, ECCC, NOAA ACIS).
const fs = require('fs');
const km = (a, b, c, d) => 6371 * 2 * Math.asin(Math.sqrt(Math.sin(((c - a) * Math.PI) / 360) ** 2 + Math.cos((a * Math.PI) / 180) * Math.cos((c * Math.PI) / 180) * Math.sin(((d - b) * Math.PI) / 360) ** 2));
const R = JSON.parse(fs.readFileSync(__dirname + '/new-mountains.json', 'utf8')).resorts.filter((r) => !r.stations.length || ['sun-peaks', 'silverstar'].includes(r.id));
const out = { log: [] };
const log = (...a) => { const s = a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' '); out.log.push(s); console.log(s); };
async function get(url, type = 'json') {
  for (let t = 1; t <= 3; t++) {
    try { const r = await fetch(url, { signal: AbortSignal.timeout(60000), headers: { 'User-Agent': 'snow-forecast (personal; github.com/kmaassrock/snow-forecast)' } }); if (!r.ok) throw new Error('HTTP ' + r.status); return type === 'json' ? await r.json() : await r.text(); }
    catch (e) { if (t === 3) { log('FAIL', url.slice(0, 120), e.message); return null; } await new Promise((ok) => setTimeout(ok, 5000 * t)); }
  }
}
function parseCSV(t) {
  const rows = []; let row = [], f = '', q = false;
  for (let i = 0; i < t.length; i++) { const c = t[i];
    if (q) { if (c === '"' && t[i + 1] === '"') { f += '"'; i++; } else if (c === '"') q = false; else f += c; }
    else if (c === '"') q = true; else if (c === ',') { row.push(f); f = ''; } else if (c === '\n') { row.push(f.replace(/\r$/, '')); rows.push(row); row = []; f = ''; } else f += c; }
  if (f || row.length) { row.push(f); rows.push(row); }
  return rows;
}
(async () => {
  // 1. BC: CKAN metadata for the ASWS datasets
  for (const id of ['ebe546aa-ac34-491c-a828-fdc87fb70610', '3a34bdd1-61b2-4687-8b55-c5db5e13ff50']) {
    const j = await get(`https://open.canada.ca/data/api/action/package_show?id=${id}`);
    out[id] = j?.result?.resources?.map((r) => ({ name: r.name, format: r.format, url: r.url })) || null;
    log('CKAN', id, j?.result?.title, j?.result?.license_title, out[id]);
  }
  // locations: try each resource that looks like csv/geojson/json
  let stns = [];
  for (const r of out['ebe546aa-ac34-491c-a828-fdc87fb70610'] || []) {
    if (!/csv|json/i.test(r.format + r.url)) continue;
    const t = await get(r.url, 'text'); if (!t) continue;
    log('LOC resource', r.url, t.slice(0, 400).replace(/\n/g, ' | '));
    if (/^\s*\{/.test(t)) { try { const g = JSON.parse(t); for (const f of g.features || []) stns.push({ ...f.properties, lon: f.geometry?.coordinates?.[0], lat: f.geometry?.coordinates?.[1] }); } catch {} }
    else { const rows = parseCSV(t); const h = rows[0]; for (const x of rows.slice(1)) { const o = {}; h.forEach((k, i) => (o[k] = x[i])); stns.push(o); } }
    if (stns.length) break;
  }
  if (!stns.length) {
    const g = await get('https://openmaps.gov.bc.ca/geo/pub/wfs?service=WFS&version=2.0.0&request=GetFeature&typeName=pub:WHSE_WATER_MANAGEMENT.SSL_SNOW_ASWS_STNS_SP&outputFormat=json&srsName=EPSG:4326');
    for (const f of g?.features || []) stns.push({ ...f.properties, lon: f.geometry?.coordinates?.[0], lat: f.geometry?.coordinates?.[1] });
    log('WFS features', stns.length);
  }
  log('ASWS station fields', Object.keys(stns[0] || {}));
  const num = (v) => (v == null || v === '' ? NaN : +v);
  const latOf = (s) => num(s.lat ?? s.LATITUDE ?? s.Latitude), lonOf = (s) => num(s.lon ?? s.LONGITUDE ?? s.Longitude);
  out.asws = {};
  for (const r of R.filter((x) => x.state === 'BC' || x.state === 'AB')) {
    out.asws[r.id] = stns.map((s) => ({ s, d: km(r.lat, r.lon, latOf(s), lonOf(s)) })).filter((x) => x.d <= 40).sort((a, b) => a.d - b.d).slice(0, 4)
      .map(({ s, d }) => ({ d: Math.round(d * 10) / 10, ...Object.fromEntries(Object.entries(s).filter(([k]) => /ID|NAME|ELEV|STATUS|STATION|LOCATION|lat|lon/i.test(k))) }));
    log('ASWS near', r.id, `base ${r.elevations.base} summit ${r.elevations.summit}`, out.asws[r.id]);
  }
  // current-season ASWS data files: list headers (station ids with data)
  for (const r of out['3a34bdd1-61b2-4687-8b55-c5db5e13ff50'] || []) {
    if (!/csv/i.test(r.format + r.url)) continue;
    const t = await get(r.url, 'text'); if (!t) continue;
    const lines = t.split('\n'); log('DATA', r.name, r.url, 'rows', lines.length, 'header', lines[0].slice(0, 600), 'last', (lines.at(-1) || lines.at(-2)).slice(0, 200));
  }
  // 2. BC MoTI weather stations
  const moti = await get('https://prdoas6.pub-apps.th.gov.bc.ca/saw-paws/weatherstation', 'text');
  log('MOTI page', moti ? moti.slice(0, 300).replace(/\s+/g, ' ') : null);
  // 3. ECCC climate stations with snow on ground, for AB and QC mountains
  out.eccc = {};
  for (const r of R.filter((x) => ['AB', 'QC', 'BC'].includes(x.state))) {
    const bbox = [r.lon - 0.4, r.lat - 0.25, r.lon + 0.4, r.lat + 0.25].join(',');
    const j = await get(`https://api.weather.gc.ca/collections/climate-stations/items?f=json&limit=200&bbox=${bbox}`);
    const list = (j?.features || []).filter((f) => (f.properties.DLY_LAST_DATE || '') >= '2026-01').map((f) => ({ id: f.properties.CLIMATE_IDENTIFIER, name: f.properties.STATION_NAME, elev: Math.round(+f.properties.ELEVATION), d: Math.round(km(r.lat, r.lon, f.geometry.coordinates[1], f.geometry.coordinates[0]) * 10) / 10, last: (f.properties.DLY_LAST_DATE || '').slice(0, 10) })).sort((a, b) => a.d - b.d).slice(0, 5);
    for (const s of list.filter((x) => x.d <= 25)) {
      const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: s.id, datetime: '2025-11-01/2026-04-30', limit: '400', properties: 'LOCAL_DATE,SNOW_ON_GROUND' });
      const d = await get(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`);
      s.sogDays2026 = (d?.features || []).filter((x) => x.properties.SNOW_ON_GROUND != null).length;
    }
    out.eccc[r.id] = list; log('ECCC', r.id, `base ${r.elevations.base} summit ${r.elevations.summit}`, list);
  }
  // 4. US East: NOAA ACIS stations reporting snow depth
  out.acis = {};
  for (const r of R.filter((x) => ['VT', 'NH', 'ME', 'NY', 'WV'].includes(x.state))) {
    const bbox = [r.lon - 0.3, r.lat - 0.22, r.lon + 0.3, r.lat + 0.22].map((v) => v.toFixed(3)).join(',');
    const j = await get(`https://data.rcc-acis.org/StnMeta?bbox=${bbox}&elems=snwd&sdate=2025-12-01&edate=2026-03-31&meta=name,sids,ll,elev,valid_daterange`);
    const list = (j?.meta || []).map((m) => ({ name: m.name, sid: m.sids?.[0], elev: Math.round((m.elev || 0) * 0.3048), d: Math.round(km(r.lat, r.lon, m.ll[1], m.ll[0]) * 10) / 10, range: m.valid_daterange?.[0] })).sort((a, b) => a.d - b.d).slice(0, 4);
    out.acis[r.id] = list; log('ACIS', r.id, `base ${r.elevations.base} summit ${r.elevations.summit}`, list);
  }
  fs.writeFileSync(__dirname + '/canada-east-probe.json', JSON.stringify(out, null, 1));
})();
