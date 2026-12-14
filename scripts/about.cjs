#!/usr/bin/env node
// Builds data/about.json: the facts for each mountain's About tab, from open sources only.
//   - OpenSkiMap (OpenStreetMap data, ODbL): mapped runs by difficulty, lifts, elevations.
//   - Wikipedia (CC BY-SA): the article's ski area infobox (elevations, vertical, skiable area,
//     runs, lifts, average snowfall, nearest town, opened).
//   - OurAirports (public domain): the nearest airport with scheduled flights.
// Each fact keeps its source. Where Wikipedia and OpenSkiMap both give a number and they
// disagree, the fact is left out and the mountain is listed under conflicts, so the page never
// shows a number that two sources dispute. Run by .github/workflows/about.yml (rarely changes).
const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');

const UA = 'snow-forecast/1.0 (github.com/kmaassrock/snow-forecast)';
const OUT = path.join(__dirname, '..', 'data', 'about.json');
const r4 = (x) => Math.round(x * 1e4) / 1e4;
const km = (a, b, c, d) => {
  const t = Math.PI / 180, x = Math.sin(((c - a) * t) / 2) ** 2 + Math.cos(a * t) * Math.cos(c * t) * Math.sin(((d - b) * t) / 2) ** 2;
  return 12742 * Math.asin(Math.sqrt(x));
};
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
// Wikipedia and Wikidata ask bots to go one request at a time and to back off when told to (429).
async function get(url, opts = {}, tries = 6) {
  for (let i = 1; ; i++) {
    let wait = 1500 * i;
    try {
      const r = await fetch(url, { ...opts, headers: { 'user-agent': UA, ...(opts.headers || {}) } });
      if (r.status === 429) wait = Math.max(wait, (+r.headers.get('retry-after') || 10) * 1000);
      if (!r.ok) throw new Error(`${r.status} ${url}`);
      return r;
    } catch (e) { if (i >= tries) throw e; await sleep(wait); }
  }
}
const norm = (s) => (s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\b(ski|resort|area|mountain|mtn|the|at|and|bowl|basin)\b/g, ' ').replace(/[^a-z0-9]+/g, ' ').trim();
const words = (s) => new Set(norm(s).split(' ').filter((w) => w.length > 2));
const overlap = (a, b) => { const A = words(a), B = words(b); let n = 0; for (const w of A) if (B.has(w)) n++; return n; };

// ---------- OpenSkiMap ----------
function centroid(g) {
  const pts = [];
  const walk = (c) => (typeof c[0] === 'number' ? pts.push(c) : c.forEach(walk));
  walk(g.coordinates);
  return [pts.reduce((a, p) => a + p[0], 0) / pts.length, pts.reduce((a, p) => a + p[1], 0) / pts.length];
}
async function skiAreas() {
  const j = await (await get('https://tiles.openskimap.org/geojson/ski_areas.geojson')).json();
  return j.features.filter((f) => (f.properties.activities || []).includes('downhill'));
}
function matchArea(r, areas) {
  const ids = new Set((r.skimapIds || []).map(String));
  const bySkimap = areas.filter((f) => (f.properties.sources || []).some((s) => s.type === 'skimap.org' && ids.has(String(s.id))));
  // The area whose name matches best (a skimap.org map can cover two resorts), then the biggest.
  const pick = (list) => list.sort((a, b) => overlap(b.properties.name, r.name) - overlap(a.properties.name, r.name) || runCount(b) - runCount(a))[0];
  if (bySkimap.length) return pick(bySkimap);
  const near = areas.map((f) => ({ f, d: km(r.lat, r.lon, centroid(f.geometry)[1], centroid(f.geometry)[0]) })).filter((x) => x.d < 6 && overlap(x.f.properties.name, r.name) > 0);
  return near.length ? pick(near.map((x) => x.f)) : null;
}
const runCount = (f) => Object.values(f.properties.statistics?.runs?.byActivity?.downhill?.byDifficulty || {}).reduce((n, x) => n + (x.count || 0), 0);
function liftCount(f) {
  const l = f.properties.statistics?.lifts;
  if (!l) return null;
  const types = l.byType || {};
  // Magic carpets and rope tows aren't what resorts count as lifts.
  return Object.entries(types).filter(([t]) => !/magic_carpet|rope_tow/i.test(t)).reduce((n, [, v]) => n + (v.count || 0), 0) || null;
}

// ---------- Wikipedia ----------
const WP = 'https://en.wikipedia.org/w/api.php';
async function wpTitle(r, area) {
  const qid = area?.properties?.wikidataID || area?.properties?.wikidataId || area?.properties?.wikidata;
  if (qid) {
    const j = await (await get(`https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${qid}&props=sitelinks&sitefilter=enwiki&format=json`)).json();
    const t = j.entities?.[qid]?.sitelinks?.enwiki?.title;
    if (t) return t;
  }
  const q = new URLSearchParams({ action: 'query', list: 'search', srsearch: `${r.name} ski area`, srlimit: '5', format: 'json' });
  const j = await (await get(`${WP}?${q}`)).json();
  const hits = (j.query?.search || []).filter((h) => overlap(h.title, r.name) > 0 && !/list of|pass|lake|valley airport/i.test(h.title));
  return hits[0]?.title || null;
}
async function wikitext(title) {
  const q = new URLSearchParams({ action: 'parse', page: title, prop: 'wikitext', redirects: '1', format: 'json', formatversion: '2' });
  const j = await (await get(`${WP}?${q}`)).json();
  return { title: j.parse?.title || title, text: j.parse?.wikitext || '' };
}
function infobox(text) {
  const i = text.search(/\{\{\s*Infobox ski (area|resort)/i);
  if (i < 0) return null;
  let depth = 0, j = i;
  for (; j < text.length; j++) {
    if (text.startsWith('{{', j)) { depth++; j++; } else if (text.startsWith('}}', j)) { depth--; j++; if (!depth) break; }
  }
  const body = text.slice(i + 2, j - 1);
  const out = {};
  // Split on top-level pipes only.
  let d = 0, cur = '';
  const parts = [];
  for (let k = 0; k < body.length; k++) {
    const c2 = body.slice(k, k + 2);
    if (c2 === '{{' || c2 === '[[') { d++; cur += c2; k++; continue; }
    if (c2 === '}}' || c2 === ']]') { d--; cur += c2; k++; continue; }
    if (body[k] === '|' && d === 0) { parts.push(cur); cur = ''; continue; }
    cur += body[k];
  }
  parts.push(cur);
  for (const p of parts.slice(1)) {
    const m = p.match(/^\s*([a-z_ 0-9]+?)\s*=\s*([\s\S]*)$/i);
    if (m && m[2].trim()) out[m[1].trim().toLowerCase().replace(/ /g, '_')] = m[2].trim();
  }
  return out;
}
// Plain text of an infobox value: links to their label, templates dropped except convert's number.
function plain(v) {
  if (!v) return '';
  return v
    .replace(/<ref[^>]*\/>/g, '').replace(/<ref[\s\S]*?<\/ref>/g, '').replace(/<!--[\s\S]*?-->/g, '')
    .replace(/\{\{\s*(?:convert|cvt)\s*\|\s*([\d.,]+)\s*\|\s*([a-z0-9]+)[^}]*\}\}/gi, '$1 $2')
    .replace(/\{\{[^{}]*\}\}/g, '')
    .replace(/\[\[(?:[^|\]]*\|)?([^\]]*)\]\]/g, '$1').replace(/\[https?:\S+\s([^\]]*)\]/g, '$1')
    .replace(/<br\s*\/?>/gi, '; ').replace(/<[^>]+>/g, '').replace(/'''?/g, '').replace(/&nbsp;/g, ' ')
    .replace(/\s+/g, ' ').trim();
}
// A length in feet from text like "3,527 m", "11,570 ft (3,527 m)" or "3527 m".
function feet(v) {
  const s = plain(v).replace(/,/g, '');
  const m = s.match(/([\d.]+)\s*(ft|feet|foot|m|metres|meters)\b/i);
  if (!m) { const n = s.match(/^([\d.]+)/); return n ? null : null; }
  const n = parseFloat(m[1]);
  return /^m/i.test(m[2]) ? Math.round(n * 3.28084) : Math.round(n);
}
function inches(v) {
  const s = plain(v).replace(/,/g, '');
  const m = s.match(/([\d.]+)\s*(in|inches|cm|ft|feet)\b/i);
  if (!m) return null;
  const n = parseFloat(m[1]);
  return /^cm/i.test(m[2]) ? Math.round(n / 2.54) : /^f/i.test(m[2]) ? Math.round(n * 12) : Math.round(n);
}
function acres(v) {
  const s = plain(v).replace(/,/g, '');
  const m = s.match(/([\d.]+)\s*(acres?|ac|ha|hectares?|km2|km²)/i);
  if (!m) return null;
  const n = parseFloat(m[1]);
  return /^ha|hect/i.test(m[2]) ? Math.round(n * 2.47105) : /^km/i.test(m[2]) ? Math.round(n * 247.105) : Math.round(n);
}
const count = (v) => { const m = plain(v).replace(/,/g, '').match(/^(?:[^\d]*?)(\d+)/); return m ? +m[1] : null; };
const year = (v) => { const m = plain(v).match(/\b(1[89]\d\d|20[0-2]\d)\b/); return m ? +m[1] : null; };

// ---------- OurAirports ----------
async function airports() {
  const csv = await (await get('https://davidmegginson.github.io/ourairports-data/airports.csv')).text();
  const rows = csv.trim().split('\n');
  const head = rows[0].split(',').map((h) => h.replace(/"/g, ''));
  const col = (n) => head.indexOf(n);
  const parse = (line) => { const out = []; let cur = '', q = false; for (const c of line) { if (c === '"') q = !q; else if (c === ',' && !q) { out.push(cur); cur = ''; } else cur += c; } out.push(cur); return out; };
  return rows.slice(1).map(parse).filter((x) => /large_airport|medium_airport/.test(x[col('type')]) && x[col('scheduled_service')] === 'yes' && x[col('iata_code')])
    .map((x) => ({ name: x[col('name')], iata: x[col('iata_code')], lat: +x[col('latitude_deg')], lon: +x[col('longitude_deg')], large: x[col('type')] === 'large_airport' }));
}

const close = (a, b, tol) => a != null && b != null && Math.abs(a - b) <= tol;
const within = (a, b, frac) => a != null && b != null && Math.abs(a - b) <= Math.max(2, frac * Math.max(a, b));

(async () => {
  const [areas, ports] = await Promise.all([skiAreas(), airports()]);
  console.log(`${areas.length} downhill ski areas, ${ports.length} airports`);
  let shown = false;
  const out = {}, conflicts = {};
  for (const r of RESORTS) {
    const a = matchArea(r, areas);
    if (a && !shown) { console.log('OpenSkiMap properties:', Object.keys(a.properties).join(','), JSON.stringify(a.properties.statistics?.lifts || {}).slice(0, 300)); shown = true; }
    let wiki = null, ib = null;
    try {
      const t = await wpTitle(r, a);
      if (t) { const w = await wikitext(t); ib = infobox(w.text); if (ib) wiki = { title: w.title, url: `https://en.wikipedia.org/wiki/${encodeURIComponent(w.title.replace(/ /g, '_'))}` }; }
    } catch (e) { console.error(`${r.id} wikipedia: ${e.message}`); }
    await sleep(1000);
    const osm = a ? {
      runs: runCount(a) || null,
      byDifficulty: Object.fromEntries(Object.entries(a.properties.statistics?.runs?.byActivity?.downhill?.byDifficulty || {}).map(([k, v]) => [k, v.count || 0])),
      lifts: liftCount(a),
    } : null;
    const w = ib ? {
      top: feet(ib.top_elevation || ib.summit_elevation || ib.elevation_top),
      base: feet(ib.base_elevation || ib.elevation_base),
      vertical: feet(ib.vertical || ib.vertical_drop),
      acres: acres(ib.skiable_area || ib.area),
      runs: count(ib.trails || ib.runs || ib.number_trails),
      lifts: count(ib.lift_system || ib.lifts),
      snowfall: inches(ib.snowfall || ib.annual_snowfall),
      town: plain(ib.nearest_city || ib.nearest_town || ib.location).split(/[;(]/)[0].trim() || null,
      opened: year(ib.opened || ib.established),
    } : {};
    // Our elevations come from OpenSkiMap's mapped lifts and runs.
    const ours = { top: Math.round(r.elevations.summit * 3.28084), base: Math.round(r.elevations.base * 3.28084) };
    const facts = {}, why = [];
    const take = (key, value, source) => { if (value != null) facts[key] = { value, source }; };
    // Elevations: ours, confirmed by Wikipedia when it has them (within 250 ft).
    for (const k of ['top', 'base']) {
      if (w[k] == null) take(k, ours[k], 'osm');
      else if (close(w[k], ours[k], 250)) take(k, w[k], 'both');
      else { take(k, ours[k], 'osm'); why.push(`${k} elevation: Wikipedia ${w[k]} ft, mapped ${ours[k]} ft`); }
    }
    const vert = w.vertical ?? (w.top && w.base ? w.top - w.base : null);
    const oursVert = ours.top - ours.base;
    if (vert != null && close(vert, oursVert, 300)) take('vertical', vert, 'both');
    else { take('vertical', oursVert, 'osm'); if (vert != null) why.push(`vertical: Wikipedia ${vert} ft, mapped ${oursVert} ft`); }
    // Runs and lifts: Wikipedia's (resorts' own counts) when OpenStreetMap's mapping roughly agrees.
    for (const k of ['runs', 'lifts']) {
      if (w[k] != null && osm?.[k] != null) {
        if (within(w[k], osm[k], 0.35)) take(k, w[k], 'both');
        else why.push(`${k}: Wikipedia ${w[k]}, OpenStreetMap ${osm[k]}`);
      } else if (w[k] != null) take(k, w[k], 'wikipedia');
    }
    take('acres', w.acres, 'wikipedia');
    take('snowfall', w.snowfall, 'wikipedia');
    take('opened', w.opened, 'wikipedia');
    take('town', w.town, 'wikipedia');
    // Terrain mix from OpenStreetMap's runs, when enough are mapped to mean something.
    if (osm?.runs >= 10) {
      const d = osm.byDifficulty, g = (...k) => k.reduce((n, x) => n + (d[x] || 0), 0);
      const mix = { beginner: g('novice', 'easy'), intermediate: g('intermediate'), advanced: g('advanced'), expert: g('expert', 'freeride', 'extreme') };
      const tot = Object.values(mix).reduce((x, y) => x + y, 0);
      if (tot >= 10) facts.terrain = { value: Object.fromEntries(Object.entries(mix).map(([k, v]) => [k, Math.round((v / tot) * 100)])), source: 'osm' };
    }
    const ap = ports.map((p) => ({ ...p, d: km(r.lat, r.lon, p.lat, p.lon) })).sort((x, y) => x.d - y.d);
    const big = ap.find((p) => p.large);
    const near = ap[0];
    if (near) facts.airport = { value: { name: near.name, iata: near.iata, miles: Math.round(near.d * 0.621371) }, source: 'ourairports' };
    if (big && big !== near && big.d < 400) facts.bigAirport = { value: { name: big.name, iata: big.iata, miles: Math.round(big.d * 0.621371) }, source: 'ourairports' };
    out[r.id] = { ...(wiki ? { wiki } : {}), facts };
    if (why.length) conflicts[r.id] = why;
    console.log(r.id, wiki?.title || '-', a ? a.properties.name : '-', JSON.stringify(w), why.join(' | '));
  }
  fs.writeFileSync(OUT, JSON.stringify({ generated: new Date().toISOString(), resorts: out, conflicts }) + '\n');
  console.log(`Wrote data/about.json: ${Object.keys(out).length} mountains, ${Object.values(out).filter((x) => x.wiki).length} with a Wikipedia article, ${Object.keys(conflicts).length} with conflicts`);
})().catch((e) => { console.error(e); process.exit(1); });
