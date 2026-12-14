// Scratch: size and nearest stations for current mountains and candidate adds.
const fs = require('fs');
const { RESORTS } = require('./resorts-main.js');
const km = (a, b, c, d) => 6371 * 2 * Math.asin(Math.sqrt(Math.sin(((c - a) * Math.PI) / 360) ** 2 + Math.cos((a * Math.PI) / 180) * Math.cos((c * Math.PI) / 180) * Math.sin(((d - b) * Math.PI) / 360) ** 2));
const CANDS = JSON.parse(fs.readFileSync(__dirname + '/candidates.json', 'utf8'));
function centroid(g) {
  const pts = []; const walk = (c) => (typeof c[0] === 'number' ? pts.push(c) : c.forEach(walk)); walk(g.coordinates);
  return [pts.reduce((s, p) => s + p[0], 0) / pts.length, pts.reduce((s, p) => s + p[1], 0) / pts.length];
}
const norm = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
function stats(p) {
  const s = p.statistics || {}; const d = s.runs?.byActivity?.downhill?.byDifficulty || {};
  const runs = Object.values(d).reduce((n, x) => n + (x.count || 0), 0);
  const runKm = Math.round(Object.values(d).reduce((n, x) => n + (x.lengthInKm || 0), 0));
  const lifts = Object.values(s.lifts?.byType || {}).reduce((n, x) => n + (x.count || 0), 0);
  return { runs, runKm, lifts, vert: Math.round((s.maxElevation || 0) - (s.minElevation || 0)), min: Math.round(s.minElevation || 0), max: Math.round(s.maxElevation || 0) };
}
(async () => {
  const geo = JSON.parse(fs.readFileSync('/tmp/ski_areas.geojson', 'utf8'));
  const feats = geo.features.filter((f) => (f.properties.activities || []).includes('downhill') && f.properties.name).map((f) => ({ f, c: centroid(f.geometry), n: norm(f.properties.name), iso: (f.properties.places || []).map((x) => x.iso3166_2).filter(Boolean) }));
  // SNOTEL, every western state + AK
  const sn = [];
  for (const st of ['CO', 'UT', 'CA', 'WA', 'OR', 'ID', 'MT', 'WY', 'NV', 'NM', 'AZ', 'AK']) {
    const q = new URLSearchParams({ stationTriplets: `*:${st}:SNTL`, returnForecastPointMetadata: 'false', returnReservoirMetadata: 'false', returnStationElements: 'false' });
    try { const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/stations?${q}`); sn.push(...(await r.json())); } catch (e) { console.error(st, e.message); }
  }
  const snotel = sn.filter((s) => s.endDate.startsWith('2100')).map((s) => ({ src: 'snotel', id: s.stationTriplet, name: s.name, lat: s.latitude, lon: s.longitude, elev: Math.round(s.elevation * 0.3048), since: s.beginDate.slice(0, 4) }));
  console.error('snotel', snotel.length);
  const near = (lat, lon, list, max) => list.map((s) => ({ ...s, d: Math.round(km(lat, lon, s.lat, s.lon) * 10) / 10 })).filter((s) => s.d <= max).sort((a, b) => a.d - b.d).slice(0, 3);
  async function eccc(lat, lon) {
    const bbox = [lon - 0.45, lat - 0.3, lon + 0.45, lat + 0.3].join(',');
    try {
      const r = await fetch(`https://api.weather.gc.ca/collections/climate-stations/items?f=json&limit=200&bbox=${bbox}`);
      const j = await r.json();
      return (j.features || []).map((f) => ({ src: 'eccc', id: f.properties.CLIMATE_IDENTIFIER, name: f.properties.STATION_NAME, lat: f.geometry.coordinates[1], lon: f.geometry.coordinates[0], elev: Math.round(+f.properties.ELEVATION), hourlyTo: (f.properties.HLY_LAST_DATE || '').slice(0, 10), dailyTo: (f.properties.DLY_LAST_DATE || '').slice(0, 10) }))
        .filter((s) => (s.dailyTo >= '2026' || s.hourlyTo >= '2026'))
        .map((s) => ({ ...s, d: Math.round(km(lat, lon, s.lat, s.lon) * 10) / 10 })).filter((s) => s.d <= 30).sort((a, b) => a.d - b.d).slice(0, 4);
    } catch (e) { return [{ err: e.message }]; }
  }
  const out = { current: [], cands: [] };
  for (const r of RESORTS) {
    let best = null;
    for (const x of feats) { const d = km(r.lat, r.lon, x.c[1], x.c[0]); if (d < 6 && (!best || d < best.d)) best = { d, x }; }
    out.current.push({ id: r.id, st: r.state, osm: best?.x.f.properties.name, ...(best ? stats(best.x.f.properties) : {}), snotel: near(r.lat, r.lon, snotel, 40).map((s) => `${s.name} ${s.d}km ${s.elev}m`) });
  }
  for (const c of CANDS) {
    const want = norm(c.match || c.name);
    const opts = feats.filter((x) => x.n.includes(want) && (!c.iso || x.iso.some((i) => i.startsWith(c.iso))));
    opts.sort((a, b) => stats(b.f.properties).runs - stats(a.f.properties).runs);
    const x = opts[0];
    if (!x) { out.cands.push({ ...c, found: false }); continue; }
    const [lon, lat] = x.c; const s = stats(x.f.properties);
    const row = { ...c, osm: x.f.properties.name, osmId: x.f.properties.id, lat: +lat.toFixed(4), lon: +lon.toFixed(4), ...s, iso: x.iso[0] };
    if (/^US-(CO|UT|CA|WA|OR|ID|MT|WY|NV|NM|AZ|AK)/.test(row.iso || '')) row.snotel = near(lat, lon, snotel, 40).map((t) => ({ name: t.name, id: t.id, d: t.d, elev: t.elev, since: t.since }));
    if (/^CA-/.test(row.iso || '')) row.eccc = await eccc(lat, lon);
    out.cands.push(row);
  }
  fs.writeFileSync(__dirname + '/mountain-audit.json', JSON.stringify(out, null, 1));
})();
