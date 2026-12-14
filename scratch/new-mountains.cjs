// Scratch: builds resorts.js entries for the 41 mountains Kyle okayed (Dec 14 2026),
// with the same rules as scripts/build-resorts.cjs, and checks Environment Canada
// snow-on-ground readings for the three Canadian stations.
const fs = require('fs');
const km = (a, b, c, d) => 6371 * 2 * Math.asin(Math.sqrt(Math.sin(((c - a) * Math.PI) / 360) ** 2 + Math.cos((a * Math.PI) / 180) * Math.cos((c * Math.PI) / 180) * Math.sin(((d - b) * Math.PI) / 360) ** 2));
const r4 = (x) => Math.round(x * 1e4) / 1e4;
const slug = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
// [display name, OpenSkiMap id prefix, station plan]
const ADDS = [
  ['Alyeska', 'aacaa8c5', 'snotel'], ['Taos', '8faa21d5', 'snotel'],
  ['Sun Peaks', '9f1d7996', ['1168204', '116Q20D', '116QK0M']], ['SilverStar', 'ca99961a', ['1128584']], ['Nakiska', '629f4173', ['305MGFF']],
  ['Mt. Rose', '7e9c9c28', 'snotel'], ['Arizona Snowbowl', 'baea9cfe', 'snotel'], ['Ski Santa Fe', '7ba787e5', 'snotel'],
  ['Ski Apache', 'b22870e1', 'snotel'], ['Diamond Peak', '3457f201', 'snotel'], ['Red River', 'bf6afe86', 'snotel'], ['Angel Fire', '34ac08b5', 'snotel'],
  ['Revelstoke', '6faaf565'], ['RED Mountain', 'd43bd0f1'], ['Cypress Mountain', '7599cb6e'], ['Panorama', '7f0f9748'],
  ['Sunshine Village', '2e930948'], ['Lake Louise', 'df5bcaa2'], ['Mt. Norquay', 'aedc10b0'], ['Fernie', 'ecea3ea3'],
  ['Kicking Horse', '64e116da'], ['Kimberley', '14471d68'], ['Le Massif', 'ef6c8dc1'], ['Mont-Sainte-Anne', 'c3223bf0'],
  ['Tremblant', 'b7cad93e'], ['Stoneham', 'be5907f3'],
  ['Killington', 'ac774efd'], ['Sugarloaf', 'ba6f009c'], ['Sugarbush', '51088afb'], ['Stowe', '1688ce1f'], ['Sunday River', '54bceeb6'],
  ['Loon Mountain', '84db6675'], ['Okemo', 'd4448911'], ['Wildcat', '0df6f263'], ['Pico', '5263141e'], ['Stratton', '29d4f325'],
  ['Attitash', '513237f9'], ['Mount Snow', '74dd4473'], ['Snowshoe', '1facaf3d'], ['Hunter Mountain', '0220b917'], ['Mount Sunapee', '8107ea0d'],
];
// Mountain-time BC resorts (Golden, Fernie, Kimberley, Invermere).
const MT_BC = ['Kicking Horse', 'Fernie', 'Kimberley', 'Panorama'];
const TZ = { AK: 'America/Anchorage', NM: 'America/Denver', AZ: 'America/Phoenix', NV: 'America/Los_Angeles', BC: 'America/Vancouver', AB: 'America/Edmonton',
  QC: 'America/Toronto', VT: 'America/New_York', NH: 'America/New_York', ME: 'America/New_York', NY: 'America/New_York', WV: 'America/New_York' };
const NAMES = { AK: 'Alaska', NM: 'New Mexico', AZ: 'Arizona', NV: 'Nevada', BC: 'British Columbia', AB: 'Alberta', QC: 'Quebec', VT: 'Vermont', NH: 'New Hampshire', ME: 'Maine', NY: 'New York', WV: 'West Virginia' };
function centroid(geom) {
  if (geom.type === 'Point') return geom.coordinates;
  const rings = geom.type === 'Polygon' ? [geom.coordinates[0]] : geom.coordinates.map((p) => p[0]);
  const pts = rings.flat();
  return [pts.reduce((s, p) => s + p[0], 0) / pts.length, pts.reduce((s, p) => s + p[1], 0) / pts.length];
}
function liftBottoms(file, ids) {
  const out = {};
  for (const f of JSON.parse(fs.readFileSync(file, 'utf8')).features) {
    if (f.geometry?.type !== 'LineString' || f.properties.status !== 'operating') continue;
    const c = f.geometry.coordinates, a = c[0], b = c[c.length - 1];
    const bottom = (a[2] ?? 0) <= (b[2] ?? 0) ? a : b;
    for (const sa of f.properties.skiAreas || []) if (ids.has(sa.properties.id)) (out[sa.properties.id] ||= []).push(bottom);
  }
  return out;
}
function baseArea(bottoms) {
  if (!bottoms?.length) return null;
  const minZ = Math.min(...bottoms.map((p) => p[2] ?? 0));
  const near = (p) => bottoms.filter((q) => km(p[1], p[0], q[1], q[0]) <= 0.5).length;
  const best = bottoms.filter((p) => (p[2] ?? 0) <= minZ + 150).map((p) => ({ p, n: near(p) })).sort((x, y) => y.n - x.n || (x.p[2] ?? 0) - (y.p[2] ?? 0))[0].p;
  return [r4(best[1]), r4(best[0])];
}
async function get(url) {
  for (let t = 1; ; t++) {
    try { const r = await fetch(url, { signal: AbortSignal.timeout(60000) }); if (!r.ok) throw new Error(r.status); return await r.json(); }
    catch (e) { if (t >= 5) throw e; console.error('retry', url.slice(0, 60), e.message); await new Promise((ok) => setTimeout(ok, 15000 * t)); }
  }
}
(async () => {
  const geo = JSON.parse(fs.readFileSync('/tmp/ski_areas.geojson', 'utf8'));
  const feats = ADDS.map(([name, pre]) => {
    const m = geo.features.filter((f) => f.properties.id.startsWith(pre));
    if (m.length !== 1) throw new Error(`${name}: ${m.length} matches`);
    return m[0];
  });
  const bottoms = liftBottoms('/tmp/lifts.geojson', new Set(feats.map((f) => f.properties.id)));
  const sn = [];
  for (const st of ['AK', 'NM', 'AZ', 'NV']) {
    const q = new URLSearchParams({ stationTriplets: `*:${st}:SNTL`, returnForecastPointMetadata: 'false', returnReservoirMetadata: 'false', returnStationElements: 'false' });
    sn.push(...(await get(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/stations?${q}`)));
  }
  const snotel = sn.filter((s) => s.endDate.startsWith('2100') && s.beginDate < '2022-10-01').map((s) => ({ source: 'snotel', id: s.stationTriplet, name: s.name, lat: r4(s.latitude), lon: r4(s.longitude), elev: Math.round(s.elevation * 0.3048) }));
  const report = [];
  const out = [];
  for (let i = 0; i < ADDS.length; i++) {
    const [name, , plan] = ADDS[i]; const f = feats[i]; const p = f.properties; const s = p.statistics || {};
    const place = (p.places || []).find((x) => /^(US|CA)-/.test(x.iso3166_2 || ''));
    const st = place.iso3166_2.slice(3);
    const [lon, lat] = centroid(f.geometry);
    const locality = place.localized?.en?.locality;
    const r = {
      id: slug(name), name, region: locality ? `${locality}, ${st}` : NAMES[st], state: st,
      lat: r4(lat), lon: r4(lon), base: baseArea(bottoms[p.id]) || [r4(lat), r4(lon)],
      tz: st === 'BC' && MT_BC.includes(name) ? 'America/Edmonton' : TZ[st],
      ...(p.websites?.[0] ? { website: p.websites[0] } : {}),
      ...((ids) => (ids.length ? { skimapIds: ids } : {}))((p.sources || []).filter((x) => x.type === 'skimap.org').map((x) => +x.id)),
      elevations: { base: Math.round(s.minElevation), mid: Math.round((s.minElevation + s.maxElevation) / 2), summit: Math.round(s.maxElevation) },
      stations: [],
    };
    if (plan === 'snotel') {
      const ok = snotel.map((x) => ({ x, d: km(r.lat, r.lon, x.lat, x.lon) }))
        .filter(({ x, d }) => d <= 25 && x.elev >= r.elevations.base - 250 && x.elev <= r.elevations.summit + 150)
        .map((o) => ({ ...o, score: o.d + Math.abs(o.x.elev - r.elevations.mid) / 150 })).sort((a, b) => a.score - b.score);
      r.stations = ok.slice(0, 1).map((o) => o.x);
      if (ok.length > 1) r.alts = ok.slice(1, 4).map((o) => o.x);
      report.push(`${name}: ${ok.map((o) => `${o.x.name} ${o.d.toFixed(1)}km ${o.x.elev}m`).join(' | ') || 'NONE'}`);
    } else if (Array.isArray(plan)) {
      const list = [];
      for (const id of plan) {
        const j = await get(`https://api.weather.gc.ca/collections/climate-stations/items?f=json&CLIMATE_IDENTIFIER=${id}`);
        const g = j.features[0];
        const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: id, datetime: '2023-10-01/2026-12-31', limit: '10000', properties: 'LOCAL_DATE,SNOW_ON_GROUND' });
        const d = await get(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`);
        const vals = (d.features || []).filter((x) => x.properties.SNOW_ON_GROUND != null);
        const bySeason = {};
        for (const v of vals) { const dt = v.properties.LOCAL_DATE.slice(0, 10); const y = +dt.slice(0, 4) + (+dt.slice(5, 7) >= 9 ? 1 : 0); bySeason[y] = (bySeason[y] || 0) + 1; }
        report.push(`${name} ${id} ${g.properties.STATION_NAME} ${g.properties.ELEVATION}m: snow-on-ground days by season ${JSON.stringify(bySeason)} last ${vals.at(-1)?.properties.LOCAL_DATE?.slice(0, 10)}`);
        if (vals.length) list.push({ source: 'eccc', id, name: g.properties.STATION_NAME.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase()), lat: r4(g.geometry.coordinates[1]), lon: r4(g.geometry.coordinates[0]), elev: Math.round(+g.properties.ELEVATION) });
      }
      r.stations = list.slice(0, 1);
      if (list.length > 1) r.alts = list.slice(1);
    }
    out.push(r);
  }
  fs.writeFileSync(__dirname + '/new-mountains.json', JSON.stringify({ report, resorts: out }, null, 1));
  console.log(report.join('\n'));
})();
