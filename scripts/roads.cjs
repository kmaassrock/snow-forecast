#!/usr/bin/env node
// Current status of the main road(s) to each mountain, for the "Getting There" section,
// from official road-condition feeds that need no key or sign-up. Writes data/roads.json.
// Runs on each deploy (every 3 hours).
//
//   node scripts/roads.cjs
//
// Sources (all free and keyless):
//   Caltrans  chain-control signs, cwwp2.dot.ca.gov (JSON per district, updated every minute)
//   WSDOT     mountain pass reports, WSDOT's public GIS server (data.wsdot.wa.gov)
//   MDT       Montana alerts, closures and interstate conditions (feeds linked from mdt.mt.gov)
//   DriveBC   Open511 events for Highway 99 (api.open511.gov.bc.ca)
//   UDOT      Cottonwood Canyons status posts (cottonwoodcanyons.udot.utah.gov/feed/)
// Colorado, Oregon, Idaho, Utah's statewide 511 and WSDOT's own API need a (free) key;
// Wyoming publishes no data feed. Those mountains keep the road-condition links only.
//
// A source that fails keeps its entries from the last published file (SITE_URL) for up to
// 12 hours; otherwise its mountains just have no status. This script never fails the deploy.

const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');

const UA = 'snow-forecast (personal; github.com/kmaassrock/snow-forecast)';
const OUT = path.join(__dirname, '..', 'data', 'roads.json');
const KEEP_MS = 12 * 3600e3;

// Severity: 0 open / no restrictions, 1 advisory, 2 chains or traction rules required,
// 3 closed (or chains on every vehicle). null: free text we don't grade (UDOT posts).

// ---------- which road(s) to each mountain ----------
// Caltrans: worst chain-control sign on `route` within `km` of the base area.
// WSDOT: the pass report named `pass`. MDT: alerts on `route` within `km`, plus the
// interstate condition segment `segment` where one is given. DriveBC: Highway 99 events
// inside `bbox`. UDOT: canyon posts mentioning `route`.
const SEA_TO_SKY = [-123.32, 49.33, -122.85, 50.2]; // Horseshoe Bay to Whistler
const ROADS = {
  // California
  'badger-pass': [{ src: 'caltrans', route: 'SR-41', km: 25, name: 'SR-41 to Yosemite' }],
  'bear-mountain': [{ src: 'caltrans', route: 'SR-18', km: 10, name: 'SR-18 Big Bear' }, { src: 'caltrans', route: 'SR-330', km: 30, name: 'SR-330 Running Springs' }],
  'snow-summit': [{ src: 'caltrans', route: 'SR-18', km: 10, name: 'SR-18 Big Bear' }, { src: 'caltrans', route: 'SR-330', km: 30, name: 'SR-330 Running Springs' }],
  'snow-valley': [{ src: 'caltrans', route: 'SR-18', km: 10, name: 'SR-18 Rim of the World' }, { src: 'caltrans', route: 'SR-330', km: 15, name: 'SR-330 Running Springs' }],
  'bear-valley': [{ src: 'caltrans', route: 'SR-4', km: 25, name: 'SR-4 to Bear Valley' }],
  'boreal': [{ src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'soda-springs': [{ src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'sugar-bowl': [{ src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'donner-ski-ranch': [{ src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'northstar': [{ src: 'caltrans', route: 'SR-267', km: 10, name: 'SR-267 Truckee–Northstar' }, { src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'palisades-tahoe-olympic-valley': [{ src: 'caltrans', route: 'SR-89', km: 10, name: 'SR-89 Truckee–Tahoe City' }, { src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'palisades-tahoe-alpine-meadows': [{ src: 'caltrans', route: 'SR-89', km: 10, name: 'SR-89 Truckee–Tahoe City' }, { src: 'caltrans', route: 'I-80', km: 25, name: 'I-80 Donner Summit' }],
  'homewood': [{ src: 'caltrans', route: 'SR-89', km: 12, name: 'SR-89 West Shore' }],
  'heavenly': [{ src: 'caltrans', route: 'US-50', km: 20, name: 'US-50 Echo Summit' }],
  'sierra-at-tahoe': [{ src: 'caltrans', route: 'US-50', km: 25, name: 'US-50 Echo Summit' }],
  'kirkwood': [{ src: 'caltrans', route: 'SR-88', km: 25, name: 'SR-88 Carson Pass' }],
  'dodge-ridge': [{ src: 'caltrans', route: 'SR-108', km: 20, name: 'SR-108 to Pinecrest' }],
  'china-peak': [{ src: 'caltrans', route: 'SR-168', km: 30, name: 'SR-168 to Huntington Lake' }],
  'mammoth-mountain': [{ src: 'caltrans', route: 'SR-203', km: 10, name: 'SR-203 Mammoth Lakes' }, { src: 'caltrans', route: 'US-395', km: 25, name: 'US-395 near Mammoth' }],
  'june-mountain': [{ src: 'caltrans', route: 'SR-158', km: 5, name: 'SR-158 June Lake' }, { src: 'caltrans', route: 'US-395', km: 25, name: 'US-395 near June Lake' }],
  'mount-waterman': [{ src: 'caltrans', route: 'SR-2', km: 15, name: 'SR-2 Angeles Crest' }],
  'mountain-high': [{ src: 'caltrans', route: 'SR-2', km: 15, name: 'SR-2 to Wrightwood' }, { src: 'caltrans', route: 'SR-138', km: 15, name: 'SR-138 Cajon' }],
  'mt-shasta': [{ src: 'caltrans', route: 'SR-89', km: 10, name: 'SR-89 McCloud' }, { src: 'caltrans', route: 'I-5', km: 20, name: 'I-5 Mt. Shasta' }],
  // Washington
  'summit-at-snoqualmie': [{ src: 'wsdot', pass: 'Snoqualmie Pass', name: 'I-90 Snoqualmie Pass' }],
  'alpental': [{ src: 'wsdot', pass: 'Snoqualmie Pass', name: 'I-90 Snoqualmie Pass' }],
  'stevens-pass': [{ src: 'wsdot', pass: 'Stevens Pass', name: 'US-2 Stevens Pass' }],
  'white-pass': [{ src: 'wsdot', pass: 'White Pass', name: 'US-12 White Pass' }],
  'crystal-mountain': [{ src: 'wsdot', pass: 'Crystal to Greenwater', name: 'SR-410 Greenwater–Crystal' }],
  'mt-baker': [{ src: 'wsdot', pass: 'Mt. Baker Hwy', name: 'SR-542 Mt. Baker Hwy' }],
  'mission-ridge': [{ src: 'wsdot', pass: 'Blewett Pass', name: 'US-97 Blewett Pass' }],
  'loup-loup-ski-bowl': [{ src: 'wsdot', pass: 'Loup Loup Pass', name: 'SR-20 Loup Loup Pass' }],
  // Montana (and the Idaho mountains on the Montana line, whose roads MDT reports)
  'big-sky': [{ src: 'mdt', route: 'US-191', km: 45, name: 'US-191 Gallatin Canyon' }],
  'bridger-bowl': [{ src: 'mdt', route: 'MT-86', km: 25, name: 'MT-86 Bridger Canyon' }],
  'red-lodge-mountain': [{ src: 'mdt', route: 'US-212', km: 25, name: 'US-212 Red Lodge' }],
  'showdown': [{ src: 'mdt', route: 'US-89', km: 30, name: 'US-89 Kings Hill' }],
  'discovery': [{ src: 'mdt', route: 'MT-1', km: 35, name: 'MT-1 Anaconda–Philipsburg' }],
  'whitefish': [{ src: 'mdt', route: 'US-93', km: 20, name: 'US-93 Whitefish' }],
  'great-divide': [{ src: 'mdt', route: 'MT-279', km: 25, name: 'MT-279 Helena' }],
  'maverick-mountain': [{ src: 'mdt', route: 'MT-278', km: 30, name: 'MT-278 Dillon' }],
  'lost-trail': [{ src: 'mdt', route: 'US-93', km: 25, name: 'US-93 Lost Trail Pass' }],
  'lookout-pass': [{ src: 'mdt', route: 'I-90', km: 25, segment: 'lookoutPassToTaft', name: 'I-90 Lookout Pass (MT side)' }],
  // British Columbia
  'whistler': [{ src: 'drivebc', bbox: SEA_TO_SKY, name: 'Hwy 99 Sea-to-Sky' }],
  // Utah: Cottonwood Canyons
  'alta': [{ src: 'udot', route: 'SR-210', name: 'SR-210 Little Cottonwood' }],
  'snowbird': [{ src: 'udot', route: 'SR-210', name: 'SR-210 Little Cottonwood' }],
  'brighton': [{ src: 'udot', route: 'SR-190', name: 'SR-190 Big Cottonwood' }],
  'solitude': [{ src: 'udot', route: 'SR-190', name: 'SR-190 Big Cottonwood' }],
};

// ---------- helpers ----------
const byId = Object.fromEntries(RESORTS.map((r) => [r.id, r]));
const km = (lat1, lon1, lat2, lon2) => {
  const t = Math.PI / 180;
  const a = Math.sin(((lat2 - lat1) * t) / 2) ** 2 + Math.cos(lat1 * t) * Math.cos(lat2 * t) * Math.sin(((lon2 - lon1) * t) / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(a));
};
async function get(url, as = 'json') {
  const res = await fetch(url, { headers: { 'User-Agent': UA }, signal: AbortSignal.timeout(30e3) });
  if (!res.ok) throw new Error(`HTTP ${res.status} ${url}`);
  return as === 'json' ? res.json() : res.text();
}
const decode = (s) => s
  .replace(/<img[^>]*alt="([^"]*)"[^>]*>/g, '$1')
  .replace(/<[^>]+>/g, ' ')
  .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&#8217;|&rsquo;/g, '’').replace(/&#8220;|&#8221;|&quot;/g, '"')
  .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(+n)).replace(/&lt;/g, '<').replace(/&gt;/g, '>')
  .replace(/\s+/g, ' ').trim();
const clip = (s, n) => (s.length > n ? `${s.slice(0, n - 1).replace(/\s+\S*$/, '')}…` : s);
// A Pacific-time wall clock ("2026-12-14", "08:35:02") as an ISO instant.
function pacific(date, time) {
  const guess = Date.parse(`${date}T${time}Z`);
  const wall = new Date(guess).toLocaleString('sv-SE', { timeZone: 'America/Los_Angeles' }).replace(' ', 'T');
  return new Date(guess + (guess - Date.parse(`${wall}Z`))).toISOString();
}

// ---------- Caltrans chain controls ----------
// Status codes from cwwp2.dot.ca.gov/documentation/cc/cc-chart.htm.
const CC = {
  'R-0': [0, 'No chain controls'],
  'W': [1, 'No chain controls; watch for snow on the road'],
  'R-1 MODIFIED': [1, 'Chains or snow tires required on trucks and vehicles towing (R-1 modified)'],
  'R-1': [2, 'Chains or snow tires required; 4WD/AWD exempt (R-1)'],
  'R-2': [2, 'Chains required; 4WD/AWD with snow tires exempt (R-2)'],
  'R-3': [3, 'Chains required on all vehicles, no exceptions (R-3)'],
  'VM': [1, 'Traffic being metered at the chain checkpoint'],
  'ESC': [2, 'CHP escorting all traffic (weather)'],
  'HT': [3, 'All traffic held at the chain checkpoint'],
  'RC': [3, 'Closed'],
  'ROAD CLOSED': [3, 'Closed'],
};
for (const c of ['TH', 'TS', 'TTA', 'TTS', 'TTSD', 'MIN', 'MAX']) CC[c] = [1, 'Truck chain restrictions'];
// Gates for roads that close all winter beyond the ski area (Ebbetts, Sonora, Monitor and
// Tioga passes, Reds Meadow): not a status for the drive to the mountain.
const SEASONAL = /winter closure gate|closure gate in park|ebbetts|sonora pass|monitor pass|tioga/i;
const CALTRANS_DISTRICTS = [2, 3, 6, 7, 8, 9, 10];

async function caltrans() {
  const signs = [];
  for (const d of CALTRANS_DISTRICTS) {
    const dd = String(d).padStart(2, '0');
    const j = await get(`https://cwwp2.dot.ca.gov/data/d${d}/cc/ccStatusD${dd}.json`);
    for (const { cc } of j.data) signs.push(cc);
  }
  const at = signs.map((s) => pacific(s.recordTimestamp.recordDate, s.recordTimestamp.recordTime)).sort().at(-1);
  return (road, r) => {
    let worst = null;
    for (const s of signs) {
      const code = s.statusData?.status?.toUpperCase();
      if (s.location.route !== road.route || s.inService !== 'true' || !CC[code] || SEASONAL.test(s.location.locationName)) continue;
      if (km(r.base[0], r.base[1], +s.location.latitude, +s.location.longitude) > road.km) continue;
      if (!worst || CC[code][0] > CC[worst.code][0]) worst = { code, s };
    }
    if (!worst) return null;
    const [severity, status] = CC[worst.code];
    const t = worst.s.statusData.statusTimestamp;
    return {
      status, severity, at,
      since: severity > 0 && t?.statusDate ? pacific(t.statusDate, t.statusTime) : undefined,
      where: severity > 0 ? worst.s.location.locationName.replace(/[\s_]{3,}.*$/, '').trim() : undefined,
      source: 'Caltrans', url: 'https://quickmap.dot.ca.gov/',
    };
  };
}

// ---------- WSDOT mountain pass reports ----------
async function wsdot() {
  const j = await get('https://data.wsdot.wa.gov/arcgis/rest/services/TravelInformation/TravelInfoMtPassReports/FeatureServer/0/query?where=1%3D1&outFields=*&returnGeometry=false&f=json');
  if (!j.features?.length) throw new Error('no pass reports');
  const at = new Date().toISOString(); // the layer's own report time is empty
  const passes = j.features.map((f) => f.attributes);
  return (road) => {
    const p = passes.find((x) => x.PassName?.trim().startsWith(road.pass));
    if (!p) return null;
    const dirs = [[p.TravelDirection1, p.PublicMessage1], [p.TravelDirection2, p.PublicMessage2]].filter(([, m]) => m && m !== 'null');
    const tidy = (m) => m.replace(/\s+/g, ' ').trim().replace(/\.$/, '');
    const msgs = [...new Set(dirs.map(([, m]) => tidy(m)))];
    let status = msgs.length === 1 ? msgs[0] : dirs.map(([d, m]) => `${d}: ${tidy(m)}`).join('; ');
    const severity = /closed/i.test(status) ? 3 : /required|chains/i.test(status) ? 2 : /advised|prohibited|caution/i.test(status) ? 1 : 0;
    if (!status) status = severity === 3 ? 'Closed' : 'No restrictions reported';
    const cond = (p.RoadCondition || '').trim().replace(/\.$/, '');
    return {
      status: clip(status, 160), severity, at,
      detail: cond && !/closed/i.test(status) ? clip(cond, 120) : undefined,
      source: 'WSDOT', url: 'https://wsdot.com/travel/real-time/mountainpasses',
    };
  };
}

// ---------- MDT (Montana) ----------
async function mdt() {
  const ev = await get('https://mt.cdn.iteris-atis.com/geojson/icons/metadata/icons.events.geojson');
  let segs = [];
  try {
    const kml = await get('https://mt.cdn.iteris-atis.com/kml/mdt_conditions.kml', 'text');
    for (const pm of kml.match(/<Placemark[\s\S]*?<\/Placemark>/g) || []) {
      const v = (name) => pm.match(new RegExp(`${name}[\\s\\S]*?value&amp;gt;([^&]*)&amp;lt;`))?.[1].trim();
      segs.push({ condition: v('condition'), location: v('location') });
    }
  } catch (e) { console.error(`MDT conditions: ${e.message}`); }
  const at = new Date().toISOString();
  const COND = { dry: 'Dry', wet: 'Wet', icy: 'Icy', icy_patches: 'Icy patches', packed_snow: 'Packed snow', packed_snow_patches: 'Packed snow patches', snow: 'Snow', reduced_vis: 'reduced visibility', slushy: 'Slushy', scattered_snow: 'Scattered snow' };
  return (road, r) => {
    const hits = ev.features.filter((f) => {
      const [lon, lat] = f.geometry.coordinates.map(Number);
      return f.properties.route === road.route && km(r.base[0], r.base[1], lat, lon) <= road.km;
    }).map((f) => {
      const p = f.properties;
      const text = decode((p.report || '').replace(/^Travelers can expect the following:\s*/i, '')).replace(/ until further notice\.?/i, '.');
      const severity = /closed/i.test(text) ? 3 : p.category === 'incd' ? 2 : 1;
      return { severity, text: `${p.location_description}: ${clip(text, 140)}` };
    }).sort((a, b) => b.severity - a.severity);
    const seg = road.segment && segs.find((s) => s.location?.replace(/\s/g, '').toLowerCase().startsWith(road.segment.toLowerCase()));
    const cond = seg?.condition && seg.condition.split(',').map((c) => COND[c] || c.replace(/_/g, ' ')).join(', ');
    const condSev = /icy|snow/i.test(cond || '') ? 1 : 0;
    if (!hits.length) {
      return { status: cond || 'No closures or warnings reported', severity: condSev, at, source: 'MDT', url: 'https://www.511mt.net/', detail: cond ? 'No closures or warnings reported' : undefined };
    }
    return {
      status: hits[0].text, severity: Math.max(hits[0].severity, condSev), at,
      detail: [cond && `Road surface: ${cond.toLowerCase()}`, hits.length > 1 && `+${hits.length - 1} more alert${hits.length > 2 ? 's' : ''}`].filter(Boolean).join(' · ') || undefined,
      source: 'MDT', url: 'https://www.511mt.net/',
    };
  };
}

// ---------- DriveBC (Open511) ----------
async function drivebc() {
  const j = await get(`https://api.open511.gov.bc.ca/events?format=json&status=ACTIVE&road_name=${encodeURIComponent('Highway 99')}&limit=200`);
  const at = new Date().toISOString();
  return (road) => {
    const [x0, y0, x1, y1] = road.bbox;
    const inBox = (e) => {
      const c = e.geography?.type === 'Point' ? [e.geography.coordinates] : e.geography?.coordinates || [];
      return c.some(([x, y]) => x >= x0 && x <= x1 && y >= y0 && y <= y1);
    };
    const now = Date.now();
    // Each interval is "start/end" (end may be missing). Only an interval that contains now counts.
    const inEffect = (e) => !e.schedule?.intervals?.length || e.schedule.intervals.some((iv) => {
      const [a, b] = iv.split('/');
      return Date.parse(a) <= now && (!b || !(Date.parse(b) <= now));
    });
    const graded = j.events.filter(inBox).filter(inEffect).map((e) => {
      const state = e.roads?.[0]?.state || '';
      const severity = state === 'CLOSED' ? 3
        : e.severity === 'MAJOR' && e.event_type !== 'CONSTRUCTION' ? 2
          : e.event_type === 'ROAD_CONDITION' || (state && state !== 'ALL_LANES_OPEN' && e.event_type !== 'CONSTRUCTION') ? 1 : 0;
      return { severity, e };
    }).filter((g) => g.severity > 0).sort((a, b) => b.severity - a.severity);
    if (!graded.length) return { status: 'No closures or road-condition reports', severity: 0, at, source: 'DriveBC', url: 'https://www.drivebc.ca/' };
    const { severity, e } = graded[0];
    const first = decode(e.description || e.headline).split(/(?<=\.)\s/)[0];
    return {
      status: clip(`${severity === 3 ? 'Closed: ' : ''}${first}`, 170), severity, at,
      detail: graded.length > 1 ? `+${graded.length - 1} more report${graded.length > 2 ? 's' : ''}` : undefined,
      source: 'DriveBC', url: 'https://www.drivebc.ca/',
    };
  };
}

// ---------- UDOT Cottonwood Canyons ----------
// The canyon site shows a post for each active alert and removes it when it's over; its
// RSS feed carries the same posts. No posts = no active alerts, closures or traction rules.
async function udot() {
  const xml = await get('https://cottonwoodcanyons.udot.utah.gov/feed/', 'text');
  if (!/<rss/.test(xml)) throw new Error('not an RSS feed');
  const posts = (xml.match(/<item>[\s\S]*?<\/item>/g) || []).map((it) => {
    const html = it.match(/<content:encoded><!\[CDATA\[([\s\S]*?)\]\]><\/content:encoded>/)?.[1] || '';
    const text = decode(html.replace(/<figure[\s\S]*?<\/figure>/g, '').replace(/<\/p>/g, ' </p>'))
      .replace(/^\d{1,2}\/\d{1,2}\s+\d{1,2}:\d{2}\s*[ap]m\s*/i, ''); // the date line; we show the time
    return { text, at: new Date(it.match(/<pubDate>([^<]*)<\/pubDate>/)?.[1]).toISOString(), link: it.match(/<link>([^<]*)<\/link>/)?.[1] };
  }).filter((p) => p.text).sort((a, b) => b.at.localeCompare(a.at));
  const checked = new Date().toISOString();
  return (road) => {
    // Posts write the route as SR-210 or SR210, so match either spelling.
    const own = new RegExp(`\\bSR-?\\s?${road.route.replace(/\D/g, '')}\\b`, 'i');
    const mine = posts.filter((p) => own.test(p.text) || !/\bSR-?\s?(190|210)\b/i.test(p.text));
    if (!mine.length) return { status: 'No active alerts, closures or traction restrictions', severity: 0, at: checked, source: 'UDOT', url: 'https://cottonwoodcanyons.udot.utah.gov/road-information/' };
    const key = mine.find((p) => /traction|closed|closure|chain|restrict|reopen|open/i.test(p.text)) || mine[0];
    return {
      status: clip(key.text, 200), severity: null, at: key.at,
      detail: mine.length > 1 ? `${mine.length - 1} more UDOT update${mine.length > 2 ? 's' : ''}` : undefined,
      source: 'UDOT', url: 'https://cottonwoodcanyons.udot.utah.gov/road-information/',
    };
  };
}

// ---------- run ----------
async function previous() {
  const site = process.env.SITE_URL;
  if (!site) return {};
  try { return (await (await fetch(`${site.replace(/\/$/, '')}/data/roads.json`, { signal: AbortSignal.timeout(20e3) })).json()).mountains || {}; } catch { return {}; }
}

(async () => {
  const out = { generated: new Date().toISOString(), sources: {}, mountains: {} };
  const SOURCES = { caltrans, wsdot, mdt, drivebc, udot };
  const lookups = {};
  for (const [name, load] of Object.entries(SOURCES)) {
    try {
      lookups[name] = await load();
      out.sources[name] = 'ok';
    } catch (e) {
      out.sources[name] = `failed: ${e.message}`;
      console.error(`${name}: ${e.message}`);
    }
  }
  const prev = Object.values(out.sources).some((s) => s !== 'ok') ? await previous() : {};
  for (const [id, roads] of Object.entries(ROADS)) {
    const r = byId[id];
    if (!r) { console.error(`unknown mountain ${id}`); continue; }
    const list = [];
    roads.forEach((road, i) => {
      let entry = null;
      if (lookups[road.src]) {
        try { entry = lookups[road.src](road, r); } catch (e) { console.error(`${id} ${road.name}: ${e.message}`); }
      } else {
        const old = prev[id]?.find((x) => x.road === road.name);
        if (old && Date.now() - Date.parse(old.checked || old.at) < KEEP_MS) entry = old;
      }
      if (entry) list.push({ road: road.name, checked: out.generated, ...entry });
    });
    if (list.length) out.mountains[id] = list;
  }
  for (const [id, list] of Object.entries(out.mountains)) for (const e of list) console.log(`${id.padEnd(30)} ${e.road}: ${e.status} [${e.severity}] ${e.source}`);
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, JSON.stringify(out) + '\n');
  console.log(`Wrote ${OUT}: ${Object.keys(out.mountains).length} mountains; sources ${JSON.stringify(out.sources)}`);
})().catch((e) => {
  // Never block the deploy: write an empty file so the page falls back to the links.
  console.error(e);
  try { fs.writeFileSync(OUT, JSON.stringify({ generated: new Date().toISOString(), sources: {}, mountains: {} }) + '\n'); } catch {}
});
