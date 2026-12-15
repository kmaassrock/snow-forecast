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
// Candidate article titles, best first. Search hits are only candidates: gather() keeps the first
// one whose article has a ski area infobox, and the elevation check later drops a wrong match.
async function wpTitles(r, area) {
  const qid = area?.properties?.wikidataID || area?.properties?.wikidataId || area?.properties?.wikidata;
  if (qid) {
    const j = await (await get(`https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${qid}&props=sitelinks&sitefilter=enwiki&format=json`)).json();
    const t = j.entities?.[qid]?.sitelinks?.enwiki?.title;
    if (t) return { titles: [t], linked: true };
  }
  const q = new URLSearchParams({ action: 'query', list: 'search', srsearch: `${r.name} ski area`, srlimit: '5', format: 'json' });
  const j = await (await get(`${WP}?${q}`)).json();
  // "Pass" and "Lake" usually mean a highway or a lake article, unless the resort's own name has them.
  const odd = ['pass', 'lake'].filter((w) => !new RegExp(`\\b${w}\\b`, 'i').test(r.name));
  const oddRe = odd.length ? new RegExp(`\\b(${odd.join('|')})\\b`, 'i') : null;
  const titles = (j.query?.search || []).map((h) => h.title)
    .filter((t) => overlap(t, r.name) > 0 && !/list of|valley airport/i.test(t) && !(oddRe && oddRe.test(t))).slice(0, 3);
  return { titles, linked: false };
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
// Lifts: infoboxes list them by kind, one per line ("7 chairlifts<br>– 1 six<br>– 2 quads<br>2 surface
// lifts"), sometimes with a total ("17 lifts: ..."). Use the total when given; else add up the
// kinds, leaving out breakdown lines (a dash, or chair types that add up to a chairlift count)
// and magic carpets, which OpenStreetMap doesn't count either.
function liftsOf(v) {
  if (!v) return null;
  const raw = String(v).replace(/<ref[^>]*\/>/g, '').replace(/<ref[\s\S]*?<\/ref>/g, '')
    .replace(/\{\{\s*(?:plain|unbulleted |flat)list\s*\|/gi, '').replace(/\}\}\s*$/, '').replace(/^\s*\*/gm, '<br>');
  // A count up front ("36<br>…", "15 (…)", "7: (…)", "12 Total (…)") is the total.
  const lead = raw.replace(/^(?:\s|<br\s*\/?>)+/i, '').match(/^(\d{1,2})\s*(?:$|:|\(|<br|total\b|lifts?\b)/i);
  if (lead) return +lead[1];
  // "16 chairs: 5 high-speed quads, 6 fixed grip quads, 1 triple, 1 double, 3 surface lifts": the
  // count before the colon is the total when the list after it adds up to it, or the chairlift
  // count when only the chair kinds do (then the other kinds are added to it).
  const colon = plain(raw.replace(/<br\s*\/?>/gi, ' ')).match(/^(\d{1,3})\s+[^:\d]{0,40}:\s*(.+)$/);
  if (colon) {
    const n = +colon[1];
    const parts = colon[2].split(/,|;|\band\b/i).map((x) => x.trim().match(/^(\d{1,2})\s+(.*)$/)).filter(Boolean)
      .map((m) => ({ n: +m[1], what: m[2].toLowerCase() })).filter((x) => !/magic|carpet|conveyor/.test(x.what));
    const all = parts.reduce((t, x) => t + x.n, 0);
    const chairKinds = parts.filter((x) => /quad|triple|double|six|pack|high.?speed|detach|fixed|express|chair|gondola/.test(x.what)).reduce((t, x) => t + x.n, 0);
    if (all === n || !parts.length) return n;
    if (chairKinds === n) return n + all - chairKinds;
    return n;
  }
  const pieces = raw.split(/<br\s*\/?>|\n|;|,(?![^(]*\))/i).map((x) => x.trim()).filter((x) => x && !/^[–—-]/.test(x)).map((x) => plain(x).replace(/\([^)]*\)/g, '').trim());
  for (const x of pieces) { const m = x.match(/^(\d+)\s*(?:lifts?\b|total\b)/i) || x.match(/^total\D{0,6}(\d+)/i); if (m) return +m[1]; }
  const items = pieces.map((x) => { const m = x.match(/^(\d{1,2})\s+(.*)$/); return m ? { n: +m[1], what: m[2].toLowerCase() } : null; }).filter(Boolean)
    .filter((x) => !/magic|carpet|conveyor/.test(x.what));
  if (!items.length) return null;
  let sum = items.reduce((t, x) => t + x.n, 0);
  const chairs = items.find((x) => /^chair/.test(x.what));
  const kinds = items.filter((x) => x !== chairs && /quad|triple|double|six|pack|high.?speed|detach|fixed|express/.test(x.what)).reduce((t, x) => t + x.n, 0);
  if (chairs && kinds === chairs.n) sum -= kinds;
  return sum;
}
const year = (v) => { const m = String(v || '').replace(/<ref[\s\S]*?<\/ref>/g, '').match(/\b(1[89]\d\d|20[0-2]\d)\b/); return m ? +m[1] : null; };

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

// What each source said, kept in data/about-sources.json so the checks below can be rerun
// without asking Wikipedia again (node scripts/about.cjs --cached).
const SRC = path.join(__dirname, '..', 'data', 'about-sources.json');
const KEEP = ['top_elevation', 'summit_elevation', 'elevation_top', 'base_elevation', 'elevation_base', 'vertical', 'vertical_drop', 'skiable_area', 'area',
  'trails', 'runs', 'number_trails', 'lift_system', 'lifts', 'snowfall', 'annual_snowfall', 'nearest_city', 'nearest_town', 'location', 'opened', 'established'];
async function gather() {
  const [areas, ports] = await Promise.all([skiAreas(), airports()]);
  console.log(`${areas.length} downhill ski areas, ${ports.length} airports`);
  const src = {};
  for (const r of RESORTS) {
    const a = matchArea(r, areas);
    let wiki = null, ib = null;
    try {
      const { titles, linked } = await wpTitles(r, a);
      for (const t of titles) {
        const w = await wikitext(t); const full = infobox(w.text);
        // A search hit is only trusted when its infobox lists an elevation, so the elevation check
        // against the mapped mountain can catch an article about some other place.
        const hasElev = full && ['top_elevation', 'summit_elevation', 'elevation_top', 'base_elevation', 'elevation_base'].some((k) => full[k]);
        if (full && (linked || hasElev)) { wiki = { title: w.title, url: `https://en.wikipedia.org/wiki/${encodeURIComponent(w.title.replace(/ /g, '_'))}` }; ib = Object.fromEntries(KEEP.filter((k) => full[k]).map((k) => [k, full[k]])); break; }
        await sleep(1000);
      }
    } catch (e) { console.error(`${r.id} wikipedia: ${e.message}`); }
    await sleep(1000);
    const osm = a ? {
      name: a.properties.name,
      runs: runCount(a) || null,
      byDifficulty: Object.fromEntries(Object.entries(a.properties.statistics?.runs?.byActivity?.downhill?.byDifficulty || {}).map(([k, v]) => [k, v.count || 0])),
      lifts: liftCount(a),
    } : null;
    const ap = ports.map((p) => ({ ...p, d: km(r.lat, r.lon, p.lat, p.lon) })).sort((x, y) => x.d - y.d);
    const near = ap[0], big = ap.find((p) => p.large);
    const port = (p) => p && { name: p.name, iata: p.iata, miles: Math.round(p.d * 0.621371) };
    src[r.id] = { wiki, ib, osm, airport: port(near), bigAirport: big && big !== near && big.d < 400 ? port(big) : null };
  }
  fs.writeFileSync(SRC, JSON.stringify({ generated: new Date().toISOString(), resorts: src }) + '\n');
  return src;
}

(async () => {
  const src = process.argv.includes('--cached') ? JSON.parse(fs.readFileSync(SRC, 'utf8')).resorts : await gather();
  const out = {}, conflicts = {};
  for (const r of RESORTS) {
    const g = src[r.id] || {};
    let wiki = g.wiki || null;
    const ib = g.ib || null, osm = g.osm || null;
    const w = ib ? {
      top: feet(ib.top_elevation || ib.summit_elevation || ib.elevation_top),
      base: feet(ib.base_elevation || ib.elevation_base),
      vertical: feet(ib.vertical || ib.vertical_drop),
      acres: acres(ib.skiable_area || ib.area),
      runs: count(ib.trails || ib.runs || ib.number_trails),
      lifts: liftsOf(ib.lift_system || ib.lifts),
      snowfall: inches(ib.snowfall || ib.annual_snowfall),
      town: plain(ib.nearest_city || ib.nearest_town || ib.location).split(/[;(–—]|\s-\s|\s\d/)[0].replace(/,\s*(U\.?S\.?A?\.?|United States)$/i, '').replace(/[:,]\s*$/, '').trim() || null,
      opened: year(ib.opened || ib.established),
    } : {};
    // Our elevations come from OpenSkiMap's mapped lifts and runs, so the summit is the highest
    // lift or run, which can sit below a resort's listed (hike-to) summit.
    const ours = { top: Math.round(r.elevations.summit * 3.28084), base: Math.round(r.elevations.base * 3.28084) };
    const facts = {}, why = [];
    const take = (key, value, source, extra) => { if (value != null) facts[key] = { value, source, ...(extra || {}) }; };
    // An article whose elevations are far from the mapped mountain is about some other place.
    const offBy = (k) => w[k] != null && Math.abs(w[k] - ours[k]) > 1500;
    if (offBy('top') || offBy('base')) {
      why.push(`Wikipedia article "${wiki?.title}" doesn't match the mapped mountain (summit ${w.top} vs ${ours.top} ft), so it isn't used`);
      wiki = null; for (const k of Object.keys(w)) delete w[k];
    }
    // Elevations: the listed numbers from Wikipedia, which the mapped lifts confirm to within
    // 1,000 ft (hike-to summits sit above the lifts); otherwise the mapped ones.
    for (const k of ['top', 'base']) {
      if (w[k] != null && Math.abs(w[k] - ours[k]) <= 1000) take(k, w[k], 'wikipedia', k === 'top' && ours.top < w.top - 150 ? { lifts: ours.top } : null);
      else { take(k, ours[k], 'osm'); if (w[k] != null) why.push(`${k} elevation: Wikipedia ${w[k]} ft, mapped ${ours[k]} ft`); }
    }
    const vert = facts.top.value - facts.base.value;
    take('vertical', vert, facts.top.source === facts.base.source ? facts.top.source : 'both');
    // Runs: resorts count named runs; OpenStreetMap maps run pieces, so it only catches a count
    // that's far off. Lifts: both count lifts, so they should be close.
    if (w.runs != null) {
      if (osm?.runs && (w.runs > osm.runs * 1.5 || w.runs < osm.runs / 4)) why.push(`runs: Wikipedia ${w.runs}, OpenStreetMap ${osm.runs} mapped pieces`);
      else take('runs', w.runs, osm?.runs ? 'both' : 'wikipedia');
    }
    if (w.lifts != null) {
      if (osm?.lifts != null && !(Math.abs(w.lifts - osm.lifts) <= Math.max(3, 0.4 * Math.max(w.lifts, osm.lifts)))) why.push(`lifts: Wikipedia ${w.lifts}, OpenStreetMap ${osm.lifts}`);
      else take('lifts', w.lifts, osm?.lifts != null ? 'both' : 'wikipedia');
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
    if (g.airport) facts.airport = { value: g.airport, source: 'ourairports' };
    if (g.bigAirport) facts.bigAirport = { value: g.bigAirport, source: 'ourairports' };
    out[r.id] = { ...(wiki ? { wiki } : {}), facts };
    if (why.length) conflicts[r.id] = why;
    console.log(r.id, wiki?.title || '-', osm?.name || '-', JSON.stringify(w), why.join(' | '));
  }
  fs.writeFileSync(OUT, JSON.stringify({ generated: new Date().toISOString(), resorts: out, conflicts }) + '\n');
  console.log(`Wrote data/about.json: ${Object.keys(out).length} mountains, ${Object.values(out).filter((x) => x.wiki).length} with a Wikipedia article, ${Object.keys(conflicts).length} with conflicts`);
})().catch((e) => { console.error(e); process.exit(1); });
