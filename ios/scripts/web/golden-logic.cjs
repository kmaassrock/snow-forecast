#!/usr/bin/env node
// Usage: node golden-logic.cjs <web repo> <output folder>
// Input + answer pairs for the rules that work on published feeds, station readings and notices.
const fs = require('fs'), path = require('path'), load = require('./load-web.cjs');
const [web, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const data = (f) => JSON.parse(fs.readFileSync(path.join(web, 'data', f), 'utf8'));
const save = (n, v) => { fs.writeFileSync(path.join(out, n), JSON.stringify(v)); console.log(n, (JSON.stringify(v).length / 1024).toFixed(0) + ' KB'); };
const rng = (seed) => () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const r1 = (x) => Math.round(x * 10) / 10;
const NOW = '2026-12-23T19:00:00Z', now = Date.parse(NOW), H = 3600e3; // a Wednesday; run with TZ=America/Denver
const w = load(web, NOW), g = w.get, state = g('state');
const add = g('addDays'), RES = g('RESORTS');

// ---- a made-up upcoming.json: every resort, 7 days, plus the awkward shapes ----
const rand = rng(5), today = '2026-12-23', resorts = {}, stations = {};
RES.forEach((r, i) => {
  const wet = 0.2 + 3 * Math.max(0, Math.sin(i / 9));
  const days = Array.from({ length: 7 }, (_, k) => {
    const snow = r1(Math.max(0, wet * (k >= 2 && k <= 4 ? 2.2 : 0.4) * rand() * 2 - 0.3)), n = r1(snow * rand());
    return { date: add(today, k), snow, q: 't-light', n, l: r1(snow - n), g: Math.round(15 + 50 * rand()) };
  });
  resorts[r.id] = { todayStr: today, days, next7: r1(days.reduce((s, d) => s + d.snow, 0)), tomorrowBy9: days[1].n,
    recent24: { inches: r1(3 * rand()), source: `${r.stations[0]?.name || 'Model'} station`, ...(r.stations.length ? {} : { est: true, source: 'Model estimate' }) },
    recent48: { inches: r1(6 * rand()), source: i % 3 ? `${r.stations[0]?.name} station` : 'Resort report' }, recent7: null,
    season: { inches: Math.round(120 * rand()), source: `${r.stations[0]?.name} station` }, depth: { inches: Math.round(70 * rand()), source: `${r.stations[0]?.name} station` }, pctNormal: Math.round(60 + 80 * rand()) };
  for (const s of g('stationChoices')(r)) if (rand() > 0.15) stations[s.id] = { g24: r1(3 * rand()), g48: rand() > 0.3 ? r1(6 * rand()) : null, g7: r1(12 * rand()), season: Math.round(100 * rand()), depth: Math.round(60 * rand()), ...(s.source === 'snotel' ? { pctNormal: 90 } : {}) };
});
delete resorts.alta.days[1].n; delete resorts.alta.days[1].l; delete resorts.alta.days[1].g; // an old-format day
delete resorts.vail; // a mountain with no entry
resorts.snowbird.days = resorts.snowbird.days.slice(0, 2); // too short for a storm
const upcoming = { generated: '2026-12-23T17:00:00.000Z', resorts, stations };
const clone = (x) => JSON.parse(JSON.stringify(x));
vmSet('seasons', data('seasons.json').resorts); vmSet('seasonName', '2026–27');
function vmSet(name, v) { globalThis.__v = v; g(`((v) => { ${name} = v; })`)(v); }
const drive = { times: Object.fromEntries(RES.map((r, i) => [r.id, i % 11 === 0 ? null : Math.round(1800 + 30000 * rand())])) };

const feed = { now: NOW, viewerTimeZone: process.env.TZ || null, upcoming: clone(upcoming), drive, seasons: data('seasons.json') };
state.upcoming = clone(upcoming); state.drive = null;
feed.storms = { all: g('findStorms')(RES.map((r) => r.id)), utah: g('findStorms')(RES.filter((r) => r.state === 'UT').map((r) => r.id)) };
feed.planDays = g('planDays')(); feed.planDefault = g('planDefaultDay')(feed.planDays);
const plan = (date) => g('planRows')(date).map((x) => [x.r.id, x.by9, x.day, x.wind?.short ?? null, x.score]);
feed.plan = {};
for (const pass of ['any', 'ikon']) for (const d of [null, drive]) { state.upPass = pass; state.drive = d; feed.plan[`${pass}|${d ? 'drive' : 'none'}`] = Object.fromEntries(feed.planDays.map((dt) => [dt, plan(dt)])); }
feed.sorts = {};
for (const s of Object.keys(g('UP_SORTS'))) { Object.assign(state, { upSort: s, upPass: 'any', upFilter: 'all', upDrive: 0 }); feed.sorts[s] = g('upcomingRows')().map((x) => x.r.id); }
Object.assign(state, { upSort: 'next7', upDrive: 3, upFilter: 'CO', upPass: 'epic' }); feed.filtered = g('upcomingRows')().map((x) => x.r.id);
feed.openOn = RES.flatMap((r) => [today, '2027-04-20', '2027-06-01'].map((d) => [r.id, d, g('openOn')(r.id, d)])).filter(([, , ok]) => !ok);
feed.seasonInfo = RES.flatMap((r) => [today, '2027-04-20'].map((d) => [r.id, d, g('seasonInfo')(r.id, d)])).filter(([, , s]) => s);
feed.stormMap = [null, 0, 0.94, 0.95, 1, 2.5, 5.5, 11.5, 12, 60].map((v) => [v, g('stormBucket')(v ?? 0)[1], g('stormRadius')(v)]);
// a visitor's station picks
const picks = {};
for (const r of RES) { const all = g('stationChoices')(r); if (all.length > 1) picks[r.id] = all[all.length - 1].id; }
{ const w2 = load(web, NOW, { storage: { stationPick: JSON.stringify(picks) } }), s2 = w2.get('state');
  s2.upcoming = clone(upcoming); w2.get('applyStationPicks')(); feed.stationPicks = { picks, resorts: Object.fromEntries(Object.keys(picks).map((id) => [id, s2.upcoming.resorts[id] ?? null])) }; }
save('logic-feeds.json', feed);

// ---- station readings ----
const hist = (seed, start, n, base) => { const r = rng(seed), o = {}; let d = base; for (let i = 0; i < n; i++) { d = Math.max(0, d + (r() > 0.75 ? 9 * r() : -0.6)); if (i % 23) o[add(start, i)] = Math.round(d); } return o; };
const stamp = (ms) => new Date(ms).toISOString().slice(0, 16).replace('T', ' ');
const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') + 7 * H; // Mountain standard time
const hoursOf = (seed, ageH) => { const r = rng(seed); return Array.from({ length: 30 }, (_, i) => ({ date: stamp(now - 7 * H - (29 - i + ageH) * H), value: Math.round(40 + i / 5 + r()) })); };
const depthByDate = hist(3, '2026-09-30', 85, 0), st = { id: 'x', name: 'Test', source: 'snotel' };
const report = [['fresh', 1], ['old-hourly', 9], ['none', null]].map(([name, age]) => {
  const hours = age == null ? [] : hoursOf(8, age), temp = { date: stamp(now - 7 * H - 2 * H), value: 21 };
  const x = g('buildReport')(st, { depthByDate, hours, temp, toMs, today, pctNormal: 88 });
  return { name, utcOffsetHours: -7, depthByDate, hours, temp, today, expect: x };
});
const normals = data('season-normals.json'), sid = Object.keys(normals.stations).find((k) => normals.stations[k].p6 && normals.stations[k].avg);
const depths = hist(4, '2025-09-30', 450, 0), cur = g('seasonSeries')(depths, 2026), prev = g('seasonSeries')(depths, 2025), n = normals.stations[sid];
const near = (name, kind, raw, t) => ({ name, kind, raw, tempF: t, expect: (({ st: _, ...x }) => x)(g('nearbyStats')(st, kind, raw, t)) });
const hourly = (count, end) => { const r = rng(6); return Array.from({ length: count }, (_, i) => ({ t: now - (count - 1 - i + end) * H, depth: 30 + Math.floor(i / 8) + (r() > 0.5 ? 1 : 0) })); };
const dailyPts = [3, 2, 1, 0].map((k) => ({ t: Date.parse('2026-12-23T07:00:00Z') - k * 24 * H, depth: 30 - 2 * k, day: true }));
save('logic-stations.json', { now: NOW, report,
  season: { depths, station: { id: sid, ...n }, current: cur, previous: prev, average: g('avgSeries')(n.avg, cur), powder6: g('powderDays')(cur, 6), powder12: g('powderDays')(cur, 12),
    normal6: cur.map((d) => g('powderNormal')(n.p6, d.date)), normal12: cur.map((d) => g('powderNormal')(n.p12, d.date)) },
  nearby: [near('hourly', 'hourly', hourly(72, 1), 18), near('mixed', 'mixed', [...dailyPts.slice(0, 3), ...hourly(30, 1)], null), near('daily', 'daily', dailyPts, null), near('too-old', 'hourly', hourly(20, 80), null), near('empty', 'hourly', [], null)],
  distanceKm: RES.slice(0, 40).flatMap((r) => r.stations.map((s) => [r.id, s.id, g('kmBetween')(r.base[0], r.base[1], s.lat, s.lon)])),
});

// ---- last 3 runs, forecast trend, past weather ----
{
  const ids = ['ncep_hrrr_conus', 'ecmwf_ifs', 'gfs_global', 'icon_seamless', 'ukmo_seamless'], r = rng(12), nowKey = g('nowLocalHour')('America/Denver');
  const time = Array.from({ length: 168 }, (_, i) => `${add(today, Math.floor(i / 24))}T${String(i % 24).padStart(2, '0')}:00`), h = { time }, ours = {};
  const reach = { ncep_hrrr_conus: [48, 40, 20], ecmwf_ifs: [168, 168, 168], gfs_global: [168, 168, 168], icon_seamless: [168, 156, 132], ukmo_seamless: [30, 20, 10] };
  time.forEach((t) => { ours[t] = { perModel: {} }; });
  for (const id of ids) reach[id].forEach((n2, k) => { h[`snowfall${k ? `_previous_day${k}` : ''}_${id}`] = time.map((t, i) => { const v = i < n2 ? +(Math.max(0, Math.sin(i / 14)) * r() * (id === 'gfs_global' ? 0.001 : 1 + k / 3)).toFixed(2) : null; if (!k && v != null) ours[t].perModel[id] = v * 0.55; return v; }); });
  const runs = g('lastRuns')(h, ids, ours, nowKey);
  // trend: [name, log rows for the day, rows for the day before]
  const target = add(today, 3), sid2 = RES.find((x) => x.id === 'alta').stations[0].id, made = (k) => add(today, k);
  const trends = [['bigger', [[made(-4), 4], [made(-3), 5], [made(0), 14]], [[made(-4), 1], [made(-3), 1], [made(0), 3]]], ['smaller', [[made(-3), 20], [made(0), 6]], [[made(-3), 2], [made(0), 1]]],
    ['new', [[made(-3), 0.2], [made(0), 9]], [[made(-3), 0], [made(0), 1]]], ['steady', [[made(-3), 10], [made(0), 11]], [[made(-3), 1], [made(0), 1]]], ['tiny', [[made(-3), 0.5], [made(0), 1.5]], [[made(-3), 0.2], [made(0), 0.4]]],
    ['one-log', [[made(0), 9]], [[made(0), 1]]], ['no-common-log', [[made(-3), 4], [made(0), 9]], [[made(-2), 1], [made(-1), 1]]]].map(([name, a, b]) => {
    state.resortId = 'alta'; state.trend = { stations: { [sid2]: { [target]: a, [add(target, -1)]: b } } };
    const t = g('trendOf')({ date: target });
    return { name, day: a, before: b, date: target, expect: t, text: t && g('trendText')(t) };
  });
  const past = (name, f) => { const time2 = Array.from({ length: 384 }, (_, i) => `${add(today, Math.floor(i / 24) - 15)}T${String(i % 24).padStart(2, '0')}:00`), q = rng(20);
    const hh = { time: time2, temperature_2m: time2.map((_, i) => r1(f(i))), precipitation: time2.map(() => (q() > 0.8 ? r1(3 * q()) : 0)) };
    hh.snowfall = hh.precipitation.map((p, i) => +(hh.temperature_2m[i] < 0.5 ? p * 0.7 : 0).toFixed(2)); hh.wind_speed_10m = time2.map(() => r1(30 * q()));
    const hours = g('pastWxHours')({ hourly: hh }, 'America/Denver');
    return { name, hourly: hh, hours, thaws: g('pastThaws')(hours).map((t) => ({ from: t.from.time, to: t.to?.time ?? null, early: !!t.early, peak: t.peak })) }; };
  save('logic-runs.json', { now: NOW, nowKey, runs: { hourly: h, ours, ids, expect: Object.fromEntries(Object.entries(runs).map(([k, v]) => [k, { ...v, word: g('runTrendWord')(v) }])) }, trends,
    pastWeather: [past('cycles', (i) => -2 + 5 * Math.sin((i - 9) / 3.82)), past('hover-at-32', (i) => 0.4 * Math.sin(i / 3)), past('starts-warm', (i) => 4 - i / 40), past('always-warm', () => 5), past('always-cold', () => -8)] });
}

// ---- weather service notes and alerts ----
const AFD = `000\nFXUS65 KXXX 232011\nAFDXXX\n\nArea Forecast Discussion\nNational Weather Service Sample Town CO\n111 PM MST Wed Dec 23 2026\n\n.KEY MESSAGES...\n\n- Heavy snow from Thursday night\n  through Friday.\n\n- Gusty winds on ridges.\n\n&&\n\n.SHORT TERM /Tonight through Thursday/...\nIssued at 110 PM MST Wed Dec 23 2026\n\n...Strong Storm Arrives...\n\nA cold front moves in. Snow levels fall\nto valley floors.\n\nPASS     THU     FRI\nVail     4-8     6-10\nLoveland 5-9     7-12\n\n&&\n\n.LONG TERM (After 12Z Fri)...Drier air follows.\n\n&&\n\n.AVIATION (18Z TAFS)...\nVFR.\n\n&&\n\n.XXX WATCHES/WARNINGS/ADVISORIES...\nCO...Winter Storm Warning from 5 PM Thursday to 5 PM MST Friday for\n     COZ010-031.\nUT...None.\n&&\n\n$$\nABC\n`;
const N = require(path.join(web, 'nws.js'));
const quiet = AFD.replace(/CO\.\.\.Winter[\s\S]*?COZ010-031\./, 'CO...None.');
const al = (id, event, o = {}) => ({ properties: { id, event, status: 'Actual', messageType: 'Alert', severity: 'Moderate', onset: '2026-12-23T18:00:00Z', ends: '2026-12-24T12:00:00Z', expires: '2026-12-24T12:00:00Z', headline: `${event} issued`, description: `* WHAT...Snow.\n\n* WHERE...Above 9,000\nfeet.`, instruction: 'Slow down.', senderName: 'NWS Sample', web: 'http://www.weather.gov', references: [], ...o } });
const alerts = { features: [al('a', 'Winter Weather Advisory'), al('b', 'Winter Storm Warning', { severity: 'Severe', onset: '2026-12-24T12:00:00Z', ends: '2026-12-25T12:00:00Z' }), al('c', 'Winter Storm Warning', { severity: 'Severe', onset: '2026-12-24T12:00:00Z', ends: '2026-12-25T12:00:00Z' }),
  al('d', 'Avalanche Warning', { severity: 'Extreme', ends: null }), al('e', 'Red Flag Warning'), al('f', 'Wind Advisory', { ends: '2026-12-23T18:30:00Z' }), al('g', 'High Wind Watch', { messageType: 'Cancel' }), al('h', 'High Wind Watch', { status: 'Test' }),
  al('i', 'Wind Chill Advisory', { references: [{ identifier: 'a' }] }), al('j', 'Special Weather Statement'), al('k', 'Storm Warning')] };
const long = 'A long paragraph of words. '.repeat(40);
save('logic-nws.json', { now: NOW, afd: [['full', AFD], ['nothing-in-effect', quiet], ['empty', '']].map(([name, text]) => { const p = N.parseAfd(text); return { name, text, expect: p, headline: N.nwsHeadline(p) }; }),
  alerts: { input: alerts, expect: N.pickAlerts(alerts, now).map((a) => ({ ...a, when: N.nwsAlertWhen(a, 'America/Denver', now) })) },
  paragraphs: [[alerts.features[0].properties.description, 700], [long, 700], [`${long}\n\nMore.`, 500], ['...WARNING IN EFFECT...\n\n* IMPACTS...Slick\nroads.', 700]].map(([t, m]) => [t, m, N.nwsAlertParas(t, m)]),
  links: [['https://www.weather.gov/bou/x', 39.5, -105.5], ['http://www.weather.gov', 39.5, -105.5], ['https://evil.example/weather.gov/x', 39.5, -105.5], ['', null, null]].map((a) => [...a, N.nwsAlertLink(...a)]) });

// ---- scoreboard ----
{
  const SB = require(path.join(web, 'scoreboard.js')), board = data('scoreboard.json'), check = data('storm-check.json');
  const answer = (b, c) => { const { partial, stations: s } = SB.stationsFrom(b, c), rows = SB.build(RES, s);
    return { partial, kinds: Object.fromEntries(rows.map((x) => [x.r.id, x.kind])), sharedWith: Object.fromEntries(rows.filter((x) => x.sharedWith?.length).map((x) => [x.r.id, x.sharedWith])), ranked: SB.rank(rows).map((x) => [x.r.id, x.sc.grade, x.sc.share, x.sc.lean, x.sc.a1, x.sc.a3, x.sc.storms, x.sc.skipped]), overall: SB.overall(rows, s) }; };
  save('logic-scoreboard.json', { inputs: ['scoreboard.json', 'storm-check.json'], full: answer(board, null), fallback: answer(null, check) });
}
