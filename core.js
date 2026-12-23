// Forecast engine shared by the website (app.js) and the powder-alert job
// (scripts/alerts.cjs): fetches models from Open-Meteo, applies station-based
// calibration, converts snow water to snow depth with a temperature-based
// ratio, and groups it into ski days.

const CFG = typeof RESORTS !== 'undefined' ? { RESORTS, LIFTS_OPEN, LIFTS_CLOSE } : require('./resorts.js');

const PAST_DAYS = 3;
const FORECAST_DAYS = 15;

// weight(leadHours) is the prior; calibration multiplies it by measured skill.
const MODELS = [
  // HRRR's map ends just short of these two: it answers zero there instead of blank, which would drag the blend down.
  { id: 'ncep_hrrr_conus', name: 'HRRR', note: '3 km · 2 days', weight: (h) => (h < 24 ? 2 : 1.5), hideAt: ['sun-peaks', 'lake-louise'] },
  { id: 'ncep_nbm_conus', name: 'NBM', note: '2.5 km · 11 days', weight: () => 1.5 },
  { id: 'ecmwf_ifs', name: 'ECMWF', note: '9 km · 15 days', weight: () => 1.5 },
  { id: 'gfs_global', name: 'GFS', note: '13 km · 16 days', weight: () => 1 },
  { id: 'gem_seamless', name: 'Canadian', note: '2.5–15 km · 10 days', weight: () => 1 },
  { id: 'icon_seamless', name: 'ICON', note: '13 km · 7 days', weight: () => 1 },
  { id: 'ukmo_seamless', name: 'UKMO', note: '10 km · 7 days', weight: () => 1 },
  // AI models: shown for reference but left out of the blend, because adding them
  // didn't improve backtested errors (AIFS since Feb 2025, AIGFS since Jan 2026).
  // AIGFS is hidden at Whistler: it has too little history to calibrate, and there it
  // runs ~2x wetter than the corrected models. Retest after the 2026–27 winter.
  { id: 'ecmwf_aifs025_single', name: 'ECMWF AI', note: 'AIFS · reference only', weight: () => 0, ref: true },
  { id: 'ncep_aigfs025', name: 'NOAA AI', note: 'AIGFS · reference only', weight: () => 0, ref: true, hideAt: ['whistler'] },
];

// Ensemble members borrow the calibration of their parent model.
const ENSEMBLE_PARENT = { ncep_gefs_seamless: 'gfs_global', ecmwf_ifs025_ensemble: 'ecmwf_ifs' };

const HOURLY_VARS = [
  'temperature_2m', 'precipitation', 'snowfall', 'temperature_700hPa', 'freezing_level_height',
  'cloud_cover', 'wind_speed_10m', 'wind_gusts_10m', 'wind_direction_10m', 'apparent_temperature',
  'relative_humidity_2m',
];

// ---------- snow physics ----------

// Snow-to-liquid ratio from the warmest temperature in the column (°C), after Kuchera.
// Kuchera's own formula climbs 2 points per degree below -2 °C, up to 25:1, which in
// the mountains turned almost every cold storm into 20–24:1 powder. Studies of measured
// mountain snow in the interior West put the average near 13–15:1, and storm totals
// above 20:1 are uncommon, so here it climbs 1 point per degree and stops at 18.
const SLR_MAX = 18;
function snowRatio(tMaxC, windMph) {
  const tK = tMaxC + 273.15;
  let slr = 12 + (271.16 - tK);
  slr = Math.min(SLR_MAX, Math.max(4, slr));
  // Strong winds fracture flakes and pack snow denser.
  if (windMph > 15) slr *= Math.max(0.75, 1 - (windMph - 15) * 0.01);
  return slr;
}

// Open-Meteo's snowfall (cm) is snow water (mm) × 0.7, so this recovers the water.
const snowWaterMm = (snowfallCm, precipMm) => Math.min(snowfallCm / 0.7, precipMm ?? Infinity);

function snowType(slr) {
  if (slr < 8) return { label: 'Heavy, wet', cls: 't-wet' };
  if (slr < 11.5) return { label: 'Medium density', cls: 't-med' };
  if (slr < 15) return { label: 'Light', cls: 't-light' };
  return { label: 'Light & dry powder', cls: 't-dry' };
}

// ---------- helpers ----------

const SNOW_BELOW_FREEZE_FT = 1000; // snow level ≈ freezing level minus this
const cToF = (c) => (c * 9) / 5 + 32;
const mToFt = (m) => m * 3.28084;
const mmToIn = (mm) => mm / 25.4;
const sum = (a) => a.reduce((s, x) => s + x, 0);
const avg = (a) => (a.length ? sum(a) / a.length : null);
// Average wind direction, each hour counted by its speed. Degrees can't be averaged as plain
// numbers: 350° and 10° are both about north, but their average, 180°, is south.
function avgDir(hs) {
  if (!hs.length) return null;
  const part = (f) => sum(hs.map((h) => (h.wind || 0.01) * f((h.dir * Math.PI) / 180)));
  return ((Math.atan2(part(Math.sin), part(Math.cos)) * 180) / Math.PI + 360) % 360;
}
const addDays = (date, n) => new Date(Date.parse(date + 'T00:00:00Z') + n * 86400000).toISOString().slice(0, 10);

function percentile(sorted, p) {
  if (!sorted.length) return null;
  const i = (sorted.length - 1) * p;
  const lo = Math.floor(i), hi = Math.ceil(i);
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (i - lo);
}

function nowLocalHour(tz) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23',
  }).formatToParts(new Date());
  const g = (t) => parts.find((p) => p.type === t).value;
  return `${g('year')}-${g('month')}-${g('day')}T${g('hour')}:00`;
}

// Snow after lifts close counts toward the next ski day.
const skiDate = (time) => (+time.slice(11, 13) >= CFG.LIFTS_CLOSE ? addDays(time.slice(0, 10), 1) : time.slice(0, 10));

// ---------- data fetch ----------

// AbortSignal.timeout is missing in Safari before iOS 16; without this fallback every
// forecast request there failed with "AbortSignal.timeout is not a function".
function timeoutSignal(ms) {
  if (AbortSignal.timeout) return AbortSignal.timeout(ms);
  const c = new AbortController();
  setTimeout(() => c.abort(), ms);
  return c.signal;
}

// Open-Meteo sometimes stalls for a minute or answers "Too many concurrent requests"
// (429). Give each try 30 seconds and retry twice on a stall, 429 or server error,
// so the page never waits forever.
async function fetchJSON(url, { tries = 3, timeoutMs = 30e3 } = {}) {
  for (let i = 1; ; i++) {
    let r;
    try {
      r = await fetch(url, { signal: timeoutSignal(timeoutMs) });
    } catch (e) {
      // Only the timeout aborts these requests (the fallback's abort reads as AbortError).
      if (i >= tries) throw new Error(e.name === 'TimeoutError' || e.name === 'AbortError' ? 'the weather service (Open-Meteo) is not responding' : e.message);
      await new Promise((ok) => setTimeout(ok, 1500 * i));
      continue;
    }
    if (r.ok) {
      const data = await r.json();
      // Offline, the site's service worker (sw.js) answers with its saved copy and says when it was saved.
      if (r.headers.get('x-offline')) data.savedCopy = { at: +r.headers.get('x-saved-at') || null };
      return data;
    }
    const body = await r.text();
    if (i >= tries || !(r.status === 429 || r.status >= 500)) throw new Error(`${r.status} ${body}`);
    await new Promise((ok) => setTimeout(ok, 2000 * i));
  }
}

// lean: only what snow totals and wind holds need (blend models, 6 variables, 8 days),
// a fraction of the API cost, for ranking every resort in the background job.
// Gusts feed the wind-hold warning in "Plan a day" (data/upcoming.json days[].g).
const LEAN_VARS = ['temperature_2m', 'precipitation', 'snowfall', 'temperature_700hPa', 'wind_speed_10m', 'wind_gusts_10m'];
// only: limit the request to these model ids (see MODEL_GROUPS).
function fetchDeterministic(resort, elevM, lean = false, leanDays = 8, only = null, leanPast = 1) {
  const q = new URLSearchParams({
    latitude: resort.lat, longitude: resort.lon, elevation: elevM,
    hourly: (lean ? LEAN_VARS : HOURLY_VARS).join(','),
    models: MODELS.filter((m) => (!lean || !m.ref) && !m.hideAt?.includes(resort.id) && (!only || only.includes(m.id))).map((m) => m.id).join(','),
    forecast_days: lean ? leanDays : FORECAST_DAYS, past_days: lean ? leanPast : PAST_DAYS, timezone: resort.tz, wind_speed_unit: 'mph',
  });
  return fetchJSON(`https://api.open-meteo.com/v1/forecast?${q}`);
}

function fetchEnsemble(resort, elevM) {
  const q = new URLSearchParams({
    latitude: resort.lat, longitude: resort.lon, elevation: elevM,
    hourly: 'temperature_2m,precipitation,snowfall,wind_speed_10m', models: 'gfs_seamless,ecmwf_ifs025',
    forecast_days: FORECAST_DAYS, past_days: PAST_DAYS, timezone: resort.tz, wind_speed_unit: 'mph',
  });
  return fetchJSON(`https://ensemble-api.open-meteo.com/v1/ensemble?${q}`);
}

// ---------- processing ----------

function processModels(data, nowKey, calib) {
  const h = data.hourly;
  const times = h.time;
  const nowIdx = Math.max(0, times.indexOf(nowKey));
  const get = (v, m, i) => h[`${v}_${m}`]?.[i] ?? null;

  return times.map((t, i) => {
    const lead = Math.max(0, i - nowIdx);
    const perModel = {}, perRain = {};
    // Per-model weather for the Models tab chart: temperature (°F), wind and gusts (mph),
    // snow level (ft). Reference models included. Not saved with the forecast (see saveForecast).
    const pmx = { t: {}, w: {}, g: {}, sl: {} };
    const acc = { w: 0, snow: 0, swe: 0, rain: 0, temp: 0, feels: 0, rh: 0, wind: 0, gust: 0, cloud: 0, u: 0, v: 0 };
    const fl = [];
    for (const m of MODELS) {
      const precipRaw = get('precipitation', m.id, i);
      const sf = get('snowfall', m.id, i);
      const t2 = get('temperature_2m', m.id, i);
      if (precipRaw == null || sf == null || t2 == null) continue;
      const cal = calib?.models?.[m.id];
      const k = cal?.ratio ?? 1;
      const precip = precipRaw * k;
      const t7 = get('temperature_700hPa', m.id, i);
      const wind = get('wind_speed_10m', m.id, i) ?? 0;
      const swe = snowWaterMm(sf, precipRaw) * k;
      const slr = snowRatio(t7 == null ? t2 : Math.max(t2, t7), wind);
      const snow = mmToIn(swe) * slr;
      perModel[m.id] = snow;
      perRain[m.id] = mmToIn(Math.max(0, precip - swe));
      pmx.t[m.id] = cToF(t2);
      const ws = get('wind_speed_10m', m.id, i), wg = get('wind_gusts_10m', m.id, i), fz = get('freezing_level_height', m.id, i);
      if (ws != null) pmx.w[m.id] = ws;
      if (wg != null) pmx.g[m.id] = wg;
      if (fz != null) pmx.sl[m.id] = Math.max(0, mToFt(fz) - SNOW_BELOW_FREEZE_FT); // a snow level below sea level reads as 0′
      if (m.ref) continue; // reference-only models don't feed the blend

      const w = m.weight(lead) * (cal?.weight ?? 1);
      acc.w += w;
      acc.snow += w * snow;
      acc.swe += w * swe;
      acc.rain += w * Math.max(0, precip - swe);
      acc.temp += w * t2;
      acc.feels += w * (get('apparent_temperature', m.id, i) ?? t2);
      acc.rh += w * (get('relative_humidity_2m', m.id, i) ?? 0);
      acc.wind += w * wind;
      acc.gust += w * (get('wind_gusts_10m', m.id, i) ?? wind);
      acc.cloud += w * (get('cloud_cover', m.id, i) ?? 0);
      const dir = get('wind_direction_10m', m.id, i);
      if (dir != null) {
        acc.u += w * wind * Math.sin((dir * Math.PI) / 180);
        acc.v += w * wind * Math.cos((dir * Math.PI) / 180);
      }
      const f = get('freezing_level_height', m.id, i);
      if (f != null) fl.push(f);
    }
    const base = { time: t, date: t.slice(0, 10), skiDate: skiDate(t), hour: +t.slice(11, 13), past: t <= nowKey /* its snow fell in the hour ending at t */, perModel, perRain, pmx };
    if (!acc.w) return { ...base, empty: true };
    const W = acc.w;
    return {
      ...base, nModels: MODELS.filter((m) => !m.ref && m.id in perModel).length,
      feelsF: cToF(acc.feels / W), rh: acc.rh / W,
      snow: acc.snow / W, swe: acc.swe / W, rain: acc.rain / W,
      tempF: cToF(acc.temp / W), wind: acc.wind / W, gust: acc.gust / W, cloud: acc.cloud / W,
      dir: ((Math.atan2(acc.u, acc.v) * 180) / Math.PI + 360) % 360,
      // Not every model returns a freezing level; the median of those that do
      // keeps one outlier from moving the rain/snow line.
      freezeFt: fl.length ? mToFt(percentile(fl.sort((a, b) => a - b), 0.5)) : null,
    };
  });
}

// Ski-day snow totals for each ensemble member: { skiDate: { memberKey: total } }
function processEnsemble(data, calib) {
  const h = data.hourly;
  const out = {};
  for (const key of Object.keys(h)) {
    const m = key.match(/^snowfall(_member\d+)?_(.+)$/);
    if (!m) continue;
    const suffix = (m[1] || '') + '_' + m[2];
    const k = calib?.models?.[ENSEMBLE_PARENT[m[2]]]?.ratio ?? 1;
    const sf = h[key], pr = h['precipitation' + suffix], t2 = h['temperature_2m' + suffix], ws = h['wind_speed_10m' + suffix];
    if (!pr || !t2) continue;
    const daily = {}, count = {};
    for (let i = 0; i < sf.length; i++) {
      if (sf[i] == null || t2[i] == null) continue;
      const d = skiDate(h.time[i]);
      daily[d] = (daily[d] || 0) + mmToIn(snowWaterMm(sf[i], pr[i]) * k) * snowRatio(t2[i], ws?.[i] ?? 0);
      count[d] = (count[d] || 0) + 1;
    }
    for (const d of Object.keys(daily)) {
      if (count[d] < 18) continue; // ignore partial days at the end of a member's range
      (out[d] ||= {})[suffix] = daily[d];
    }
  }
  return out;
}

// Chance of precipitation from the ensemble: share of members with measurable
// precipitation in each hour (≥ 0.1 mm) and in each ski day (≥ 0.25 mm, i.e. 0.01").
function ensembleChance(data) {
  const h = data.hourly;
  const members = Object.keys(h).filter((k) => /^precipitation(_member\d+)?_/.test(k));
  const hour = {}, day = {};
  h.time.forEach((t, i) => {
    const vals = members.map((k) => h[k][i]).filter((v) => v != null);
    if (vals.length >= 10) hour[t] = Math.round((100 * vals.filter((v) => v >= 0.1).length) / vals.length);
  });
  const totals = members.map((k) => {
    const byDay = {};
    h.time.forEach((t, i) => { if (h[k][i] != null) byDay[skiDate(t)] = (byDay[skiDate(t)] || 0) + h[k][i]; });
    return byDay;
  });
  for (const d of new Set(h.time.map(skiDate))) {
    const vals = totals.map((b) => b[d]).filter((v) => v != null);
    if (vals.length >= 10) day[d] = Math.round((100 * vals.filter((v) => v >= 0.25).length) / vals.length);
  }
  return { hour, day };
}

// The spread around the median is stretched by blend/median (capped) and centred on the blend.
function scaledRange(blend, members) {
  const vals = members ? Object.values(members) : [];
  if (vals.length < 10) return null;
  const s = vals.sort((a, b) => a - b);
  const p10 = percentile(s, 0.1), p50 = percentile(s, 0.5), p90 = percentile(s, 0.9);
  const f = p50 >= 0.3 ? Math.min(1.5, Math.max(0.5, blend / p50)) : 1;
  const lo = Math.max(0, blend - (p50 - p10) * f);
  const hi = blend + (p90 - p50) * f;
  return { lo, hi, p50, n: s.length };
}

function buildDays(hours, ens, todayStr) {
  const bySki = new Map(), byCal = new Map();
  for (const h of hours) {
    if (h.empty) continue;
    if (!bySki.has(h.skiDate)) bySki.set(h.skiDate, []);
    bySki.get(h.skiDate).push(h);
    if (!byCal.has(h.date)) byCal.set(h.date, []);
    byCal.get(h.date).push(h);
  }
  const days = [];
  for (const [date, hs] of bySki) {
    const cal = byCal.get(date);
    if (hs.length < 18 || !cal || cal.length < 12) continue;
    const overnight = hs.filter((h) => h.date !== date || h.hour < CFG.LIFTS_OPEN);
    const lifts = hs.filter((h) => h.date === date && h.hour >= CFG.LIFTS_OPEN);
    const snow = sum(hs.map((h) => h.snow));
    const swe = sum(hs.map((h) => h.swe));
    const rainIn = mmToIn(sum(hs.map((h) => h.rain)));
    const slr = swe > 0.25 ? snow / mmToIn(swe) : null;

    // Weather uses the calendar day; wind and cloud focus on lift hours.
    const open = cal.filter((h) => h.hour >= CFG.LIFTS_OPEN && h.hour < CFG.LIFTS_CLOSE);
    const temps = cal.map((h) => h.tempF);
    // Snow level only matters when something falls, so it uses the wet hours (≥ 0.1 mm).
    const flHours = hs.filter((h) => h.swe + h.rain > 0.1 && h.freezeFt != null);

    const perModel = {};
    for (const m of MODELS) {
      const vals = hs.map((h) => h.perModel[m.id]).filter((x) => x != null);
      if (vals.length >= 18) perModel[m.id] = sum(vals);
    }
    const mv = MODELS.filter((m) => !m.ref && m.id in perModel).map((m) => perModel[m.id]);

    days.push({
      date, hours: hs, past: date < todayStr, snow, swe, rainIn, slr,
      overnight: sum(overnight.map((h) => h.snow)), lifts: sum(lifts.map((h) => h.snow)),
      fallen: sum(hs.filter((h) => h.past).map((h) => h.snow)), // already fell, as of the fetch
      hi: Math.max(...temps), lo: Math.min(...temps),
      feelsHi: Math.max(...cal.map((h) => h.feelsF)), feelsLo: Math.min(...cal.map((h) => h.feelsF)),
      rh: avg(open.map((h) => h.rh)) ?? avg(cal.map((h) => h.rh)),
      wind: avg(open.map((h) => h.wind)) ?? avg(cal.map((h) => h.wind)),
      gust: Math.max(...cal.map((h) => h.gust)),
      liftGust: open.length ? Math.max(...open.map((h) => h.gust)) : null, // wind-hold risk
      dir: avgDir(open) ?? avgDir(cal),
      cloud: avg(open.map((h) => h.cloud)) ?? avg(cal.map((h) => h.cloud)),
      // Snow usually reaches ~1,000 ft below the freezing level. Feet; null on dry days.
      snowLevel: flHours.length ? avg(flHours.map((h) => h.freezeFt)) - SNOW_BELOW_FREEZE_FT : null,
      perModel, nModels: mv.length,
      modelMin: mv.length ? Math.min(...mv) : null, modelMax: mv.length ? Math.max(...mv) : null,
      range: scaledRange(snow, ens[date]),
    });
  }
  return days.sort((a, b) => (a.date < b.date ? -1 : 1));
}

function confidence(day, leadDays) {
  if (day.past) return null;
  const r = day.range;
  const spread = r ? (r.hi - r.lo) / Math.max(1, day.snow) : 1;
  if (leadDays <= 2 && spread < 1.2) return 'High';
  if (leadDays <= 6 && spread < 2) return 'Medium';
  return 'Low';
}

// Period totals with ranges from per-member sums.
function periodTotal(days, ens, from, to) {
  const ds = days.slice(Math.max(0, from), to + 1);
  if (!ds.length) return null;
  const snow = sum(ds.map((d) => d.snow));
  // Only members that cover every day in the period.
  const maps = ds.map((d) => ens[d.date] || {});
  const keys = Object.keys(maps[0]).filter((k) => maps.every((m) => k in m));
  const members = Object.fromEntries(keys.map((k) => [k, sum(maps.map((m) => m[k]))]));
  return { snow, range: scaledRange(snow, members), first: ds[0].date, last: ds[ds.length - 1].date };
}

// Full forecast for one resort and elevation. { ensemble: false } skips the
// ensemble request (no uncertainty ranges) for lightweight overviews; { lean: true }
// also trims the model request to snow totals only (see fetchDeterministic).
// leadBias (data/lead-bias.json) corrects for over-forecasting by lead time; pass
// correct: false for the raw blend (used when logging forecasts to score them).
// The resort page fetches the models in three requests instead of one, so a model that is
// slow or down at Open-Meteo only holds up its own group: the forecast shows with the
// models that came in, and fills in when the rest arrive.
const MODEL_GROUPS = [
  ['ncep_hrrr_conus', 'ncep_nbm_conus'],
  ['ecmwf_ifs', 'gfs_global'],
  ['gem_seamless', 'icon_seamless', 'ukmo_seamless', 'ecmwf_aifs025_single', 'ncep_aigfs025'],
];
const PARTIAL_AFTER_MS = 6000;
const RANGE_WAIT_MS = 15e3; // how long the likely range may trail the forecast before it's left out
const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// { offline, savedAt }: whether any of these responses is the service worker's offline copy,
// and when the oldest one was saved (null if it doesn't say).
function copyAge(responses) {
  const copies = responses.map((d) => d?.savedCopy).filter(Boolean);
  const ats = copies.map((c) => c.at).filter(Boolean);
  return { offline: copies.length > 0, savedAt: ats.length ? Math.min(...ats) : null };
}

// Short-term trims for mountains whose models ran much wetter this season than their
// station measured, applied on top of the calibration until the next full retune.
// Whistler: Nov 25 to Dec 8, 2026 the tuned blend forecast 5.2" of water a day ahead and
// the Roundhouse station measured 3.5" (0.68), though four past winters matched (0.99).
const SEASON_TRIM = { whistler: 0.7 };
function trimCalib(resort, calib) {
  const t = SEASON_TRIM[resort.id];
  if (!t || !calib?.models) return calib;
  const models = Object.fromEntries(Object.entries(calib.models).map(([id, m]) => [id, { ...m, ratio: (m.ratio ?? 1) * t }]));
  return { ...calib, models };
}

function buildForecast(resort, det, ensRaw, calib, { leadBias, correct }) {
  calib = trimCalib(resort, calib);
  const nowKey = nowLocalHour(resort.tz);
  const todayStr = nowKey.slice(0, 10);
  const hours = processModels(det, nowKey, calib);
  const ens = ensRaw ? processEnsemble(ensRaw, calib) : {};
  const chance = ensRaw ? ensembleChance(ensRaw) : { hour: {}, day: {} };
  for (const h of hours) h.pop = chance.hour[h.time] ?? null;
  const days = buildDays(hours, ens, todayStr);
  for (const d of days) d.pop = chance.day[d.date] ?? null;
  if (correct) correctForLead(days, ens, todayStr, leadBias);
  return { days, ens, todayStr, hasEnsemble: !!ensRaw };
}

// Full forecast for one resort and elevation. { ensemble: false } skips the
// ensemble request (no uncertainty ranges) for lightweight overviews; { lean: true }
// also trims the model request to snow totals only (see fetchDeterministic).
// leadBias (data/lead-bias.json) corrects for over-forecasting by lead time; pass
// correct: false for the raw blend (used when logging forecasts to score them).
// onPartial(forecast) gets an early forecast when some model groups are still loading
// after a few seconds; forecast.missing names the models that aren't in it.
// onRange: the forecast comes back as soon as the models are in, without waiting for the slower
// ensemble; onRange(forecast) then gets it with the likely range, or null if the range didn't
// come within RANGE_WAIT_MS.
// The forecast's offline and savedAt say whether it came from the offline copy, and how old it is.
async function getForecast(resort, elevM, calib, { ensemble = true, lean = false, leanDays, leanPast, leadBias = null, correct = true, onPartial = null, onRange = null } = {}) {
  const opts = { leadBias, correct };
  // Background jobs and overview cards (no onPartial) keep one request per resort, so
  // they don't multiply concurrent requests (Open-Meteo answers 429 when there are too many).
  if (lean || !onPartial) {
    const [det, ensRaw] = await Promise.all([
      fetchDeterministic(resort, elevM, lean, leanDays, null, leanPast),
      ensemble ? fetchEnsemble(resort, elevM).catch((e) => { console.warn('Ensemble failed', e); return null; }) : null,
    ]);
    return { ...buildForecast(resort, det, ensRaw, calib, opts), missing: [], ...copyAge([det]) };
  }
  let ensRaw = null, ensDone = !ensemble;
  const ensP = ensemble
    ? fetchEnsemble(resort, elevM).then((d) => { ensRaw = d; }, (e) => console.warn('Ensemble failed', e)).finally(() => { ensDone = true; })
    : Promise.resolve();
  const groups = MODEL_GROUPS.map((ids) => MODELS.filter((m) => ids.includes(m.id) && !m.hideAt?.includes(resort.id)).map((m) => m.id)).filter((g) => g.length);
  const parts = new Map(); // group index -> response
  const errors = [];
  const reqs = groups.map((g, i) => fetchDeterministic(resort, elevM, false, 0, g)
    .then((d) => {
      // With a single model Open-Meteo leaves the model name off the keys; add it back.
      if (g.length === 1) d.hourly = Object.fromEntries(Object.entries(d.hourly).map(([k, v]) => [k === 'time' ? k : `${k}_${g[0]}`, v]));
      parts.set(i, d);
    }, (e) => { errors.push(e); console.warn(`Models ${g.join(', ')} failed`, e); }));
  const all = Promise.all(reqs);
  const merged = () => {
    const list = [...parts.values()];
    return { hourly: Object.assign({}, ...list.map((d) => d.hourly)) };
  };
  const missingNames = () => MODELS.filter((m) => !m.ref && groups.some((g, i) => !parts.has(i) && g.includes(m.id))).map((m) => m.name);

  let finished = false;
  all.then(() => { finished = true; });
  await Promise.race([all, wait(PARTIAL_AFTER_MS)]);
  // Nothing in yet: show something as soon as the first group lands.
  if (!finished && !parts.size) {
    const firstIn = Promise.any(reqs.map((r, i) => r.then(() => { if (!parts.has(i)) throw new Error('failed'); }))).catch(() => {});
    await Promise.race([all, firstIn]);
  }
  if (!finished && parts.size) onPartial({ ...buildForecast(resort, merged(), ensDone ? ensRaw : null, calib, opts), missing: missingNames(), partial: true, ...copyAge([...parts.values()]) });
  await all;
  if (!parts.size) throw errors[0] || new Error('No forecast models loaded');
  const full = () => ({ ...buildForecast(resort, merged(), ensRaw, calib, opts), missing: missingNames(), ...copyAge([...parts.values()]) });
  if (!ensDone && onRange) {
    Promise.race([ensP, wait(RANGE_WAIT_MS)]).then(() => onRange(ensRaw ? full() : null));
    return { ...full(), rangePending: true };
  }
  await ensP;
  return full();
}

// Starting factors, from backtesting the calibrated blend against SNOTEL (winters
// 2024–25 and 2025–26): measured ÷ forecast on snowy days, by days ahead. Days 8–15
// had no archive to test, so they use day 7's until the daily scoring measures them.
const DEFAULT_LEAD_FACTORS = { 1: 0.85, 2: 0.87, 3: 0.91, 4: 0.89, 5: 0.89, 6: 0.87, 7: 0.84 };

// Past forecasts over-promised snowy days by 10–20%, so snow on snowy days is
// scaled by the factor for how many days ahead it is (light days barely change).
// From day 5 the blend also leans toward the ensemble median, which swings far
// less than a few model runs that can disagree wildly that far out: by day 10 the
// median counts more than the blend, and from day 12 it is 80% of the number.
function correctForLead(days, ens, todayStr, leadBias) {
  const ti = days.findIndex((d) => d.date === todayStr);
  if (ti < 0) return;
  const factors = { ...DEFAULT_LEAD_FACTORS, ...(leadBias?.factors || {}) };
  days.forEach((d, i) => {
    const lead = Math.max(1, i - ti);
    if (i < ti || d.snow < 0.05) return;
    const F = factors[lead] ?? factors[7];
    // Full correction from about 4 mm of snow water (~1/6") up, none below 1 mm.
    const strength = Math.min(1, Math.max(0, (d.swe - 1) / 3));
    let target = d.snow * (1 - (1 - F) * strength);
    const members = ens[d.date] ? Object.values(ens[d.date]).sort((a, b) => a - b) : [];
    if (lead >= 5 && members.length >= 10) {
      const w = Math.max(0.2, 1 - 0.1 * (lead - 4)); // blend share: 0.9 day 5, 0.7 day 7, 0.5 day 9, 0.2 from day 12
      target = w * target + (1 - w) * percentile(members, 0.5);
    }
    const k = target / d.snow;
    d.rawSnow = d.snow;
    d.leadFactor = k;
    for (const key of ['snow', 'overnight', 'lifts', 'swe', 'fallen']) d[key] *= k;
    for (const h of d.hours) { h.snow *= k; h.swe *= k; }
    d.range = scaledRange(d.snow, ens[d.date]);
  });
}

// Snow stations a mountain can be measured at: its default first, then nearby alternates
// (resorts.js "alts", picked in a station audit). The forecast's calibration always uses
// the default; a visitor's pick only changes which station the measured snow comes from.
function stationChoices(r) {
  const seen = new Set();
  return [...(r.stations || []), ...(r.alts || [])].filter((s) => !seen.has(s.id) && seen.add(s.id));
}
const STATION_PICK_KEY = 'stationPick';
function stationPicks() {
  try { return JSON.parse(localStorage.getItem(STATION_PICK_KEY)) || {}; } catch { return {}; }
}
// The station a visitor picked for this mountain, else its default (null when it has none).
function pickedStation(r) {
  const id = stationPicks()[r.id];
  return (id && stationChoices(r).find((s) => s.id === id)) || r.stations[0] || null;
}
function setPickedStation(r, id) {
  const p = stationPicks();
  if (!id || id === r.stations[0]?.id) delete p[r.id]; else p[r.id] = id;
  try { localStorage.setItem(STATION_PICK_KEY, JSON.stringify(p)); } catch {}
}

// An avalanche rating's issue and expiry times, and whether it may be shown as today's.
// avalanche.org writes both times in UTC without saying so ("2026-12-23T13:42:00" is 6:42 am in
// Denver), whatever the zone's own `timezone` says. A rating is 'current' only up to a stated
// expiry: past it it's 'expired', and with no readable expiry it's 'undated'. 'none' = no rating.
function avalancheStatus(p, now = Date.now()) {
  const ms = (t) => {
    if (typeof t !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d/.test(t)) return null;
    const v = Date.parse(/(Z|[+-]\d\d:?\d\d)$/i.test(t) ? t : `${t}Z`);
    return Number.isNaN(v) ? null : v;
  };
  const issued = ms(p.start_date), expires = ms(p.end_date);
  const past = expires != null && expires <= now;
  const status = !(p.danger_level >= 1 && p.danger_level <= 5) ? 'none' : past ? 'expired' : expires == null ? 'undated' : 'current';
  return { issued, expires, past, status };
}

if (typeof module !== 'undefined') {
  module.exports = { avgDir, stationChoices, SEASON_TRIM, MODELS, FORECAST_DAYS, DEFAULT_LEAD_FACTORS, ENSEMBLE_PARENT, getForecast, periodTotal, snowType, mmToIn, sum, addDays, nowLocalHour, avalancheStatus };
}
