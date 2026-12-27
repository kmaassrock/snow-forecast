#!/usr/bin/env node
// Usage: node golden.cjs <web repo> <output folder>
// Runs the web app's own functions on made-up, seeded inputs and saves input + answer pairs for the Swift tests.
const fs = require('fs'), path = require('path'), load = require('./load-web.cjs');
const [web, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const data = (f) => JSON.parse(fs.readFileSync(path.join(web, 'data', f), 'utf8'));
const save = (n, v) => { fs.writeFileSync(path.join(out, n), JSON.stringify(v)); console.log(n, (JSON.stringify(v).length / 1024).toFixed(0) + ' KB'); };
const rng = (seed) => () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const round = (x, d) => (x == null ? null : +x.toFixed(d));
const strip = (h) => String(h).replace(/<svg[\s\S]*?<\/svg>/g, '').replace(/<[^>]+>/g, '').replace(/\s+/g, ' ').trim();

// ---- 1. single functions ----
{
  const w = load(web, '2026-12-23T19:00:00Z'), g = w.get;
  const range = (a, b, s) => Array.from({ length: Math.round((b - a) / s) + 1 }, (_, i) => a + i * s);
  const days = range(0, 1500, 1).map((i) => g('addDays')('2025-10-01', i));
  save('scalars.json', {
    snowRatio: range(-35, 6, 0.5).flatMap((t) => [0, 15, 15.1, 25, 40, 60].map((v) => [t, v, g('snowRatio')(t, v)])),
    snowType: [3, 7.99, 8, 11.49, 11.5, 14.99, 15, 18].map((x) => [x, g('snowType')(x).cls]),
    snowWaterMm: [[0.7, 1], [0.7, 0.5], [0.7, null], [0, 3]].map(([a, b]) => [a, b, g('snowWaterMm')(a, b)]),
    fmtIn: [null, 0, 0.049, 0.05, 0.25, 0.35, 0.45, 0.949, 0.95, 0.96, 0.999, 1, 1.49, 1.5, 2.5, 12.5].map((x) => [x, g('fmtIn')(x)]),
    ftLabel: [0, 100, 2466, 2997, 3527, 3803].map((x) => [x, g('ftLabel')(x)]),
    compass: range(0, 360, 7.5).map((x) => [x, g('compass')(x)]),
    wetBulbF: range(-20, 50, 5).flatMap((t) => [0, 3, 20, 50, 80, 99, 100].map((rh) => [t, rh, g('wetBulbF')(t, rh)])),
    niceStep: [1, 4, 6, 7, 13, 25, 40, 80, 150, 900, 2000].map((x) => [x, g('niceStep')(x)]),
    precipClass: [[0, 0], [0.04, 0.02], [1, 0.05], [1, 0.3], [6, 0], [3, 0.0333333]].map(([a, b]) => [a, b, g('precipClass')(a, b)]),
    skiDate: ['2026-12-23T15:00', '2026-12-23T16:00', '2026-12-31T23:00', '2028-02-28T16:00'].map((t) => [t, g('skiDate')(t)]),
    holidays: ['vail', 'whistler', 'tremblant'].map((id) => [id, days.map((d) => [d, g('holidayOf')(d, id)]).filter(([, h]) => h)]),
    search: ['mt', 'st', 'mount bachelor', 'ikon utah', 'aspen', 'quebec', 'big sky', 'zzz'].map((q) => {
      const words = g('pickNorm')(q).split(' ').filter(Boolean);
      return [q, g('RESORTS').map((r) => [r.id, g('pickScore')(r, words)]).filter(([, n]) => n)];
    }),
    seasonOf: ['2026-07-31', '2026-08-01', '2027-01-05'].map((d) => [d, g('seasonOf')(d)]),
  });
}

// ---- 2. whole forecasts, from made-up Open-Meteo answers ----
const VARS = { temperature_2m: 1, precipitation: 1, snowfall: 2, temperature_700hPa: 1, freezing_level_height: 0, cloud_cover: 0, wind_speed_10m: 1, wind_gusts_10m: 1, wind_direction_10m: 0, apparent_temperature: 1, relative_humidity_2m: 0 };
const REACH = { ncep_hrrr_conus: 132, ncep_nbm_conus: 348, ecmwf_ifs: 432, gfs_global: 432, gem_seamless: 318, icon_seamless: 258, ukmo_seamless: 246, ecmwf_aifs025_single: 432, ncep_aigfs025: 432 };
const NO_T700 = ['ncep_nbm_conus', 'ecmwf_ifs'], HAS_FZ = ['ncep_hrrr_conus', 'gfs_global', 'icon_seamless']; // as the live API answered on 2026-12-23
function fake(times, seed, warm, ensemble) {
  const rand = rng(seed), h = { time: times }, storms = times.map((_, i) => Math.max(0, Math.sin(i / 17 + seed) - 0.35) * 2.4);
  const cols = (tag, reach, id) => {
    const bias = 0.6 + rand() * 0.9, dt = (rand() - 0.5) * 4, off = Math.floor(rand() * 6);
    times.forEach((_, i) => {
      const put = (v, x) => (h[`${v}${tag}`] ||= [])[i] = i < reach && !(id === 'gfs_global' && i % 97 === 0) ? round(x, VARS[v] ?? 1) : null; // a few holes
      const t = warm + dt + 5 * Math.sin((i - 9) / 3.82) + 4 * Math.sin(i / 60), p = storms[Math.max(0, i - off)] * bias * (0.5 + rand());
      const frozen = Math.min(1, Math.max(0, (1.8 - t) / 2.5)), wind = 6 + 14 * rand() + 8 * storms[i];
      put('temperature_2m', t); put('precipitation', p); put('snowfall', p * frozen * 0.7); put('wind_speed_10m', wind);
      if (ensemble) return;
      put('wind_gusts_10m', wind * 1.7 + 4); put('wind_direction_10m', (300 + 90 * rand()) % 360); put('cloud_cover', Math.min(100, 30 * rand() + 60 * storms[i]));
      put('apparent_temperature', t - 5); put('relative_humidity_2m', 45 + 40 * rand());
      if (!NO_T700.includes(id)) put('temperature_700hPa', t - 1 + 2 * rand());
      if (HAS_FZ.includes(id)) put('freezing_level_height', Math.max(0, 2900 + t * 160));
    });
  };
  if (ensemble) for (const [m, n] of [['ncep_gefs_seamless', 31], ['ecmwf_ifs025_ensemble', 51]]) for (let k = 0; k < n; k++) cols(`${k ? `_member${String(k).padStart(2, '0')}` : ''}_${m}`, 432);
  else for (const id of Object.keys(REACH)) cols(`_${id}`, REACH[id], id);
  return { hourly: h };
}
const CASES = [ // name, resort, elevation, clock (UTC), typical °C, ensemble, models left out
  ['cold-10am', 'arapahoe-basin', 'mid', '2026-12-23T17:20:00Z', -9, true, []],
  ['trim-3am', 'whistler', 'base', '2026-12-24T11:05:00Z', 0, true, ['ncep_aigfs025']],
  ['after-close', 'alta', 'summit', '2027-01-15T23:30:00Z', -6, true, []],
  ['no-ensemble', 'purgatory', 'mid', '2027-02-13T15:00:00Z', -4, false, []],
  ['missing-group', 'mammoth-mountain', 'mid', '2027-01-02T19:00:00Z', -5, true, ['ecmwf_ifs', 'gfs_global']],
  ['no-calibration', 'tremblant', 'base', '2027-02-15T14:00:00Z', -2, true, []],
  ['hidden-model', 'sun-peaks', 'mid', '2026-12-30T07:30:00Z', -3, true, ['ncep_hrrr_conus']],
  ['clocks-forward', 'snowbird', 'mid', '2027-03-13T18:00:00Z', -1, true, []],
  ['clocks-back', 'arapahoe-basin', 'mid', '2026-10-31T18:00:00Z', -3, true, []],
  ['rain', 'stevens-pass', 'base', '2026-12-10T20:00:00Z', 2.5, true, []],
];
const calibration = data('calibration.json').resorts, leadBias = data('lead-bias.json');
CASES.forEach(([name, id, elev, clock, warm, withEns, without], n) => {
  const w = load(web, clock), g = w.get, r = g('RESORTS').find((x) => x.id === id);
  const first = g('addDays')(g('nowLocalHour')(r.tz).slice(0, 10), -3);
  // Open-Meteo's times are local wall-clock hours, 24 a day even when the clocks change.
  const times = Array.from({ length: 432 }, (_, i) => `${g('addDays')(first, Math.floor(i / 24))}T${String(i % 24).padStart(2, '0')}:00`);
  const det = fake(times, 11 + n, warm), ens = withEns ? fake(times, 11 + n, warm, true) : null;
  for (const m of without) for (const k of Object.keys(det.hourly)) if (k.endsWith('_' + m)) delete det.hourly[k];
  const cal = calibration[id];
  const f = g('buildForecast')(r, det, ens, cal, { leadBias, correct: true });
  Object.assign(g('state'), { resortId: id, elev, days: f.days, ens: f.ens, todayStr: f.todayStr, fetchedAt: Date.parse(clock), hasEnsemble: withEns });
  const ti = f.days.findIndex((d) => d.date === f.todayStr);
  save(`forecast-${name}.json`, {
    input: { resort: id, elevation: elev, clock, det, ens, calibration: cal || null, leadBias },
    expect: {
      todayStr: f.todayStr, nowKey: g('nowLocalHour')(r.tz),
      days: f.days.map((d) => ({ ...d, hours: d.hours.map(({ pmx, ...h }) => h),
        confidence: g('confidence')(d, f.days.indexOf(d) - ti), quality: g('powderQuality')(d)?.key ?? null,
        times: g('powderTimes')(d).map((t) => ({ key: t.key, level: t.q?.flakes ?? 0, fresh: t.fresh, gust: t.gust, wet: t.wet, score: t.score })),
        hold: g('windHold')(d), agreement: g('agreementOf')(d), crowd: g('crowdOf')(d, id), sky: g('skyOf')(d, f.days)?.key ?? null, rainLine: g('rainLine')(d, r),
        flags: g('dayFlags')(d), summary: g('daySummary')(d), snowmaking: g('snowmakingOf')(d), fallenNow: g('fallenOf')(d), aheadNow: g('aheadOf')(d) })),
      periods: [[0, 4], [5, 9], [10, 14]].map(([a, b]) => g('periodTotal')(f.days, f.ens, ti + a, ti + b)),
      best: (({ d, why, short } = {}) => ({ date: d?.date ?? null, why, short }))(g('bestDay')() || undefined),
      summaryLine: strip(g('summaryLineHTML')()), shareText: g('shareText')(),
      blocks: g('blocks')().map((b) => [b.part, b.hours.length, b.hours.reduce((s, h) => s + h.snow, 0)]),
      rangeWeather: Object.fromEntries(['t', 'w', 'g', 'sl'].map((k) => [k, g('rangeWeatherPoints')(k)])),
      ensembleSample: Object.fromEntries(Object.entries(f.ens).map(([d, m]) => [d, Object.keys(m).length])),
    },
  });
});
