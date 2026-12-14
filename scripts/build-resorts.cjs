#!/usr/bin/env node
// Builds resorts.js from OpenSkiMap's ski area data (https://openskimap.org)
// and matches each resort to its best nearby NRCS SNOTEL station.
//
//   curl -o /tmp/ski_areas.geojson https://tiles.openskimap.org/geojson/ski_areas.geojson
//   curl -o /tmp/lifts.geojson https://tiles.openskimap.org/geojson/lifts.geojson
//   node scripts/build-resorts.cjs /tmp/ski_areas.geojson /tmp/lifts.geojson
//
// Each resort gets a `base` [lat, lon] (its main base area, used for drive times;
// the ski-area center can sit on the mountain and snap to a back road).

const fs = require('fs');
const path = require('path');

// Order here is the order states appear in the mountain picker and region filters.
const STATES = {
  CO: 'Colorado', UT: 'Utah', CA: 'California', WA: 'Washington', OR: 'Oregon',
  ID: 'Idaho', MT: 'Montana', WY: 'Wyoming',
};
const TZ = {
  CO: 'America/Denver', UT: 'America/Denver', CA: 'America/Los_Angeles', WA: 'America/Los_Angeles',
  OR: 'America/Los_Angeles', MT: 'America/Denver', WY: 'America/Denver', ID: 'America/Boise',
};
// North Idaho is on Pacific time; Lost Trail (45.7° N, on the Montana line) and everything south is Mountain.
const tzFor = (st, lat) => (st === 'ID' && lat > 46 ? 'America/Los_Angeles' : TZ[st]);
const MIN_VERTICAL_M = 150;
const MIN_RUNS = 8;
// Not public ski resorts: private clubs, terrain park, training venue, sledding hill.
const EXCLUDE = [
  'Wasatch Peaks Ranch', 'Woodward', 'Utah Olympic Park', 'Hoedown Hill', 'Cimarron Mountain Club',
  'Three Forks Ranch', 'Black Mountain (formerly Evergreen Basin, now private)', 'Yellowstone Club',
  // Guest-ranch and school hills; a summer-only snowfield; Summit West is already part of the
  // Summit at Snoqualmie ("Three Summits").
  'Green Mountain', 'Bear Canyon', 'Beartooth Basin Summer Ski Area', 'Summit West',
];
// Real public resorts whose mapped runs fall under the size filter (mostly ungroomed terrain).
const INCLUDE = ['Silverton Mountain'];
// Taken off the site in Dec 2026 to keep the list to mountains with good data: small hills
// (under about 1,000 ft of vertical) and mountains with no snow station near enough to check
// the forecast against. Ids, as this script makes them.
const REMOVED = [
  'sitzmark-ski-hill', 'boreal', 'soda-springs', 'badger-pass', 'hurricane-ridge', 'hogadon-basin', 'echo-mountain', 'magic-mountain',
  'hesperus', 'ferguson-ridge', 'bald-mountain', 'donner-ski-ranch', 'warner-canyon', 'blizzard-mountain', 'sleeping-giant', 'meadowlark',
  'anthony-lakes', 'granby-ranch', 'bear-paw-ski-bowl', 'snowy-range', 'kelly-canyon', 'white-pine', 'teton-pass', 'pomerelle',
  'antelope-butte', 'dollar-mountain', 'mount-waterman', 'mountain-high', 'mt-baldy', 'loup-loup-ski-bowl', '49-north', 'sunlight',
  'silver-mountain',
];
// Mountains outside the eight states above (Nevada, Arizona, New Mexico, Alaska, Canada and the
// East: the Ikon and Epic resorts plus big ones with a snow station on the mountain) were added
// by hand in Dec 2026 with these same rules. Like the hand-checked stations and alternates added
// since, they live only in resorts.js, so edit that file rather than re-running this script.

// Hand-checked details that OpenSkiMap lacks or that older links depend on (ids).
const OVERRIDES = {
  'Purgatory Resort': {
    region: 'Durango, CO', elevations: { base: 2680, mid: 2987, summit: 3298 },
    stations: [
      // First station is used for the history chart; Spud is closer to Purgatory's upper mountain.
      { source: 'snotel', id: '780:CO:SNTL', name: 'Spud Mountain', lat: 37.6988, lon: -107.7784, elev: 3250 },
      { source: 'snotel', id: '387:CO:SNTL', name: 'Cascade #2', lat: 37.6575, lon: -107.8029, elev: 2740 },
    ],
  },
  'Park City Mountain Resort': { name: 'Park City' },
  'Silverton Mountain': { region: 'Silverton, CO', elevations: { base: 3170, mid: 3640, summit: 4111 } },
  'Aspen Snowmass': { name: 'Snowmass' },
  'Howelson Hill Ski Area': { name: 'Howelsen Hill' },
  'Northstar at Tahoe Resort': { name: 'Northstar' },
  'Three Summits': { name: 'Summit at Snoqualmie' },
  'Sun Valley - Bald Mountain': { name: 'Sun Valley' },
  'Sun Valley - Dollar Mountain': { name: 'Dollar Mountain' },
  'Bogus Basin Mountain Recreation Area': { name: 'Bogus Basin' },
  'Silver Mountain Resort': { name: 'Silver Mountain' },
  'Magic Mountain Resort': { name: 'Magic Mountain' },
  'Mt Baker': { name: 'Mt. Baker' },
  'Timberline Lodge Ski Area': { name: 'Timberline' },
  'Sleeping Giant Winter Sports Area': { name: 'Sleeping Giant' },
  'Snow King Mountain': { name: 'Snow King' },
};

const WHISTLER = {
  id: 'whistler', name: 'Whistler', region: 'Whistler, BC', state: 'BC',
  lat: 50.067, lon: -122.947, base: [50.115, -122.948], website: 'https://www.whistlerblackcomb.com/', skimapIds: [28], tz: 'America/Vancouver',
  elevations: { base: 675, mid: 1850, summit: 2182 },
  stations: [{ source: 'eccc', id: '1108906', name: 'Whistler Roundhouse', lat: 50.0678, lon: -122.9472, elev: 1835 }],
};

const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const cleanName = (n) => n.replace(/\s*\(.*\)$/, '').replace(/ (Mountain Resort|Ski Resort|Downhill Ski Area|Ski Area|Ski Park|Resort)$/, '');
const km = (a, b, c, d) => 6371 * 2 * Math.asin(Math.sqrt(Math.sin(((c - a) * Math.PI) / 360) ** 2 + Math.cos((a * Math.PI) / 180) * Math.cos((c * Math.PI) / 180) * Math.sin(((d - b) * Math.PI) / 360) ** 2));
const r4 = (x) => Math.round(x * 1e4) / 1e4;

function centroid(geom) {
  if (geom.type === 'Point') return geom.coordinates;
  const rings = geom.type === 'Polygon' ? [geom.coordinates[0]] : geom.coordinates.map((p) => p[0]);
  const pts = rings.flat();
  return [pts.reduce((s, p) => s + p[0], 0) / pts.length, pts.reduce((s, p) => s + p[1], 0) / pts.length];
}

// Bottom station of each lift (the lower end), grouped by ski area id.
function liftBottoms(path) {
  const out = {};
  if (!path) return out;
  for (const f of JSON.parse(fs.readFileSync(path, 'utf8')).features) {
    if (f.geometry?.type !== 'LineString' || f.properties.status !== 'operating') continue;
    const c = f.geometry.coordinates, a = c[0], b = c[c.length - 1];
    const bottom = (a[2] ?? 0) <= (b[2] ?? 0) ? a : b;
    for (const sa of f.properties.skiAreas || []) (out[sa.properties.id] ||= []).push(bottom);
  }
  return out;
}

// Main base area: among lift bottoms within 150 m (elevation) of the lowest one,
// the one with the most other lift bottoms within 500 m (the base village),
// rather than a lone lift at the back of the mountain.
function baseArea(bottoms) {
  if (!bottoms?.length) return null;
  const minZ = Math.min(...bottoms.map((p) => p[2] ?? 0));
  const near = (p) => bottoms.filter((q) => km(p[1], p[0], q[1], q[0]) <= 0.5).length;
  const best = bottoms.filter((p) => (p[2] ?? 0) <= minZ + 150)
    .map((p) => ({ p, n: near(p) }))
    .sort((x, y) => y.n - x.n || (x.p[2] ?? 0) - (y.p[2] ?? 0))[0].p;
  return [r4(best[1]), r4(best[0])];
}

async function snotelStations() {
  const all = [];
  for (const st of [...Object.keys(STATES), 'NV']) {
    const q = new URLSearchParams({ stationTriplets: `*:${st}:SNTL`, returnForecastPointMetadata: 'false', returnReservoirMetadata: 'false', returnStationElements: 'false' });
    const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/stations?${q}`);
    all.push(...(await r.json()));
  }
  // Active stations with data covering the calibration period.
  return all.filter((s) => s.endDate.startsWith('2100') && s.beginDate < '2022-10-01').map((s) => ({
    source: 'snotel', id: s.stationTriplet, name: s.name, lat: r4(s.latitude), lon: r4(s.longitude), elev: Math.round(s.elevation * 0.3048),
  }));
}

// Closest station within 25 km whose elevation is within the resort's skiable range.
function bestStation(r, stations) {
  let best = null;
  for (const s of stations) {
    const d = km(r.lat, r.lon, s.lat, s.lon);
    if (d > 25 || s.elev < r.elevations.base - 250 || s.elev > r.elevations.summit + 150) continue;
    const score = d + Math.abs(s.elev - r.elevations.mid) / 150;
    if (!best || score < best.score) best = { s, score };
  }
  return best ? [best.s] : [];
}

(async () => {
  const geo = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
  const bottoms = liftBottoms(process.argv[3]);
  const stations = await snotelStations();
  const resorts = [];
  for (const f of geo.features) {
    const p = f.properties;
    const place = (p.places || []).find((x) => Object.keys(STATES).map((k) => `US-${k}`).includes(x.iso3166_2));
    if (!place || !p.name || p.status !== 'operating' || !(p.activities || []).includes('downhill') || EXCLUDE.includes(p.name)) continue;
    const s = p.statistics || {};
    const runs = Object.values(s.runs?.byActivity?.downhill?.byDifficulty || {}).reduce((n, x) => n + (x.count || 0), 0);
    const big = runs >= MIN_RUNS && (s.maxElevation || 0) - (s.minElevation || 0) >= MIN_VERTICAL_M;
    if (!big && !INCLUDE.includes(p.name)) continue;
    const st = place.iso3166_2.slice(3);
    const o = OVERRIDES[p.name] || {};
    const name = o.name || cleanName(p.name);
    if (REMOVED.includes(slug(name))) continue;
    const [lon, lat] = centroid(f.geometry);
    const locality = place.localized?.en?.locality;
    const r = {
      id: slug(name), name, region: o.region || (locality ? `${locality}, ${st}` : STATES[st]), state: st,
      lat: r4(lat), lon: r4(lon), base: baseArea(bottoms[p.id]) || [r4(lat), r4(lon)], tz: tzFor(st, lat),
      ...(p.websites?.[0] ? { website: p.websites[0] } : {}),
      // skimap.org ski areas (its archive of the resort's own trail maps; scripts/trail-maps.cjs).
      // Some resorts link several (old names, merged areas); trail-maps.cjs checks them all.
      ...((ids) => (ids.length ? { skimapIds: ids } : {}))((p.sources || []).filter((x) => x.type === 'skimap.org').map((x) => +x.id)),
      elevations: o.elevations || { base: Math.round(s.minElevation), mid: Math.round((s.minElevation + s.maxElevation) / 2), summit: Math.round(s.maxElevation) },
    };
    r.stations = o.stations || bestStation(r, stations);
    resorts.push(r);
  }
  const order = Object.keys(STATES);
  resorts.sort((a, b) => order.indexOf(a.state) - order.indexOf(b.state) || a.name.localeCompare(b.name));
  resorts.push(WHISTLER);

  const lines = resorts.map((r) => `  ${JSON.stringify(r)},`).join('\n');
  const out = `// Mountains the site knows about, generated by scripts/build-resorts.cjs from
// OpenSkiMap data. Elevations are meters; stations are the nearby weather
// stations used for calibration and snowfall history (first = history chart).
const RESORTS = [
${lines}
];

const STATE_NAMES = { ${Object.entries({ ...STATES, BC: 'British Columbia' }).map(([k, v]) => `${k}: '${v}'`).join(', ')} };
const DEFAULT_RESORT = 'purgatory';

// Lift hours used for the overnight / lifts-open snow split.
const LIFTS_OPEN = 9;
const LIFTS_CLOSE = 16;

if (typeof module !== 'undefined') module.exports = { RESORTS, STATE_NAMES, DEFAULT_RESORT, LIFTS_OPEN, LIFTS_CLOSE };
`;
  fs.writeFileSync(path.join(__dirname, '..', 'resorts.js'), out);
  console.log(`${resorts.length} resorts, ${resorts.filter((r) => r.stations.length).length} with a station`);
  for (const r of resorts) console.log(`${r.state} ${r.name.padEnd(32)} ${r.id.padEnd(30)} ${r.stations.map((s) => s.name).join(' + ') || '—'}`);
})();
