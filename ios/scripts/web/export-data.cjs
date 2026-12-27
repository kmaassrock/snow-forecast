#!/usr/bin/env node
// Usage: node export-data.cjs <web repo> <output folder> [--fetch https://site/base/]
// Turns the web app's JS tables into JSON for the app bundle. Reads the web repo, never writes to it.
const fs = require('fs'), path = require('path'), vm = require('vm');
const [web, out, flag, site] = process.argv.slice(2);
if (!web || !out) { console.error('usage: export-data.cjs <web repo> <out> [--fetch <site>]'); process.exit(2); }
const resolvedWeb = path.resolve(web), resolvedOut = path.resolve(out), resolvedIOS = path.join(resolvedWeb, 'ios') + path.sep;
if (resolvedOut.startsWith(resolvedWeb + path.sep) && !resolvedOut.startsWith(resolvedIOS)) throw new Error('refusing to write outside ios/ inside the web repo');
fs.mkdirSync(out, { recursive: true });
const src = (f) => fs.readFileSync(path.join(web, f), 'utf8');
// Top-level const tables, read in a fresh context (report-links.js has no module.exports, so require() can't be used).
const table = (file, names) => vm.runInNewContext(`${src(file)}\n;({${names.join(',')}})`, {}, { filename: file });
// One const table cut out of app.js, which can't run without a page.
const slice = (name) => {
  const m = new RegExp(`^const ${name} = (\\[.*\\]|{[\\s\\S]*?^});`, 'm').exec(src('app.js'));
  if (!m) throw new Error(`app.js: ${name} not found`);
  return vm.runInNewContext(`(${m[1]})`);
};
const R = table('resorts.js', ['RESORTS', 'STATE_NAMES', 'DEFAULT_RESORT', 'LIFTS_OPEN', 'LIFTS_CLOSE']);
const { CAMS, CAM_PAGES } = table('cams.js', ['CAMS', 'CAM_PAGES']);
const { PASSES } = table('passes.js', ['PASSES']);
const { REPORT_LINKS } = table('report-links.js', ['REPORT_LINKS']);
const A = table('alert-topics.js', ['ALERT_TOPIC_PREFIX', 'ALERT_TIERS', 'WEEKEND_REGIONS']);
const ROAD_SITES = slice('ROAD_SITES'), COTTONWOODS = slice('COTTONWOODS');

const ids = new Set(R.RESORTS.map((r) => r.id)), bad = [];
const need = (ok, msg) => { if (!ok) bad.push(msg); };
need(ids.size === R.RESORTS.length, 'duplicate resort id');
for (const r of R.RESORTS) {
  need(r.elevations.base <= r.elevations.mid && r.elevations.mid <= r.elevations.summit, `${r.id}: elevations out of order`);
  need(R.STATE_NAMES[r.state], `${r.id}: unknown state ${r.state}`);
  need(ROAD_SITES[r.state], `${r.id}: no road site for ${r.state}`);
  need(r.base?.length === 2, `${r.id}: no base point`);
  try { new Intl.DateTimeFormat('en', { timeZone: r.tz }); } catch { bad.push(`${r.id}: bad time zone ${r.tz}`); }
}
for (const [n, list] of [['cams', Object.keys(CAMS)], ['camPages', Object.keys(CAM_PAGES)], ['reportLinks', Object.keys(REPORT_LINKS)], ['cottonwoods', COTTONWOODS],
  ...Object.entries(PASSES).map(([k, p]) => [`pass ${k}`, p.resorts])]) for (const id of list) need(ids.has(id), `${n}: unknown resort ${id}`);
for (const c of Object.values(CAMS).flat()) need(/^https:/.test(c.img), `cam not https: ${c.img}`);
if (bad.length) { console.error(bad.join('\n')); process.exit(1); }

const save = (name, v) => { const s = JSON.stringify(v); fs.writeFileSync(path.join(out, name), s); console.log(`${name}  ${(s.length / 1024).toFixed(0)} KB`); };
const order = Object.keys(R.STATE_NAMES);
save('catalog.json', { schema: 1, defaultResort: R.DEFAULT_RESORT, liftsOpen: R.LIFTS_OPEN, liftsClose: R.LIFTS_CLOSE,
  states: order.map((code) => ({ code, name: R.STATE_NAMES[code] })), // an array, because the order matters
  resorts: R.RESORTS.map((r) => ({ ...r, skimapIds: r.skimapIds || [], alts: r.alts || [] })) });
save('cams.json', { cams: CAMS, pages: CAM_PAGES });
save('passes.json', Object.entries(PASSES).map(([key, p]) => ({ key, ...p }))); // order: epic, ikon, indy
save('report-links.json', REPORT_LINKS);
save('alert-topics.json', { prefix: A.ALERT_TOPIC_PREFIX, tiers: A.ALERT_TIERS, weekendRegions: A.WEEKEND_REGIONS });
save('road-sites.json', { sites: Object.fromEntries(Object.entries(ROAD_SITES).map(([k, l]) => [k, l.map(([name, url]) => ({ name, url }))])), cottonwoods: COTTONWOODS });
for (const f of ['calibration', 'lead-bias', 'season-normals', 'seasons', 'trail-maps', 'about', 'scoreboard', 'storm-check', 'cdec-history', 'stations-extra-history'])
  save(`${f}.json`, JSON.parse(src(`data/${f}.json`)));
(async () => {
  if (flag !== '--fetch') return;
  const r = await fetch(new URL('data/upcoming.json', site.replace(/\/?$/, '/')), { signal: AbortSignal.timeout(30e3) });
  if (!r.ok) throw new Error(`upcoming.json: ${r.status}`);
  save('upcoming.json', await r.json());
})().catch((e) => { console.error(e.message); process.exit(1); });
