#!/usr/bin/env node
// Daily forecast scorekeeping (runs every morning, .github/workflows/verify.yml):
//  1. Logs today's raw (uncorrected) blend forecast of daily precipitation water at
//     every SNOTEL station, 1–15 days ahead: data/forecast-log/<date>.json.
//  2. Scores earlier logs against what each station measured, by days ahead.
//  3. Writes data/lead-bias.json: the correction factors core.js applies. Each
//     lead's factor blends its measured ratio with the backtest starting factor,
//     weighted by how many separate snowy dates were scored (PRIOR_DATES), so one
//     storm can't swing it. Factors never go above 1: a correction only trims.
//     It also compares the ensemble median with the blend (ensembleCheck), from
//     the ensemble medians each log keeps alongside the blend.
//  4. Writes data/forecast-trend.json: how each station's forecast for every
//     upcoming day has changed across the daily logs (trend arrows on the site).
//  5. Writes data/storm-check.json: each station's last few storms, measured snow
//     vs. what the site showed 1 and 3 days ahead ("How did we do?" on the site).
//  6. Writes data/scoreboard.json: the same comparison for every storm this season,
//     plus snowy days caught and false alarms, for the accuracy scoreboard page
//     (scoreboard.html), from data/scoreboard-days.json, a day-by-day record that
//     keeps accumulating past the 75-day log window until Aug 1.
//
//   node scripts/verify-forecasts.cjs
//   SCORE_ONLY=1 node scripts/verify-forecasts.cjs   # re-score without a new log

const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');
const { getForecast, addDays, DEFAULT_LEAD_FACTORS, ENSEMBLE_PARENT } = require('../core.js');
const extra = require('./stations-extra.cjs');

const DATA = path.join(__dirname, '..', 'data');
const LOG_DIR = path.join(DATA, 'forecast-log');
const KEEP_DAYS = 75; // rolling window of logs kept and scored
const SNOWY_MM = 4; // a "snowy day": forecast of at least ~4 mm water (a few inches of snow)
// The backtest factor counts as this many snowy dates. Dates, not station-days: one
// storm soaks dozens of stations at once, so station-days overstate the evidence
// (two November storms once pushed the factors to +15%).
const PRIOR_DATES = 30;
const MAX_FACTOR = 1; // never scale snow up; the backtest found over-forecasting at every lead
const STORM_MIN_MM = 7.6; // a storm: consecutive wet days totalling at least 0.3" of water
const WET_DAY_MM = 1; // a wet day (the gauge reads in 0.1" steps, so anything above noise)
const STORMS_KEPT = 5;
const readJSON = (f) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };

async function withRetry(fn, tries = 3, waitMs = 2000) {
  for (let i = 1; ; i++) {
    try { return await fn(); } catch (e) { if (i >= tries) throw e; await new Promise((ok) => setTimeout(ok, waitMs * i)); }
  }
}

// Networks scored here: SNOTEL, plus BC's snow stations and NOAA's cooperative stations
// (scripts/stations-extra.cjs). Only SNOTEL sets the lead-time corrections (lead-bias.json),
// which every mountain uses; the others are scored for their own mountains.
// Environment Canada stations (eccc) post a week or more late, so their days are scored
// once the data arrives, from logs still inside the 75-day window.
const GRADED = ['snotel', 'asws', 'acis', 'eccc'];
const SOURCE = Object.fromEntries(RESORTS.flatMap((r) => [...(r.stations || []), ...(r.alts || [])].map((s) => [s.id, s.source])));
const sourceOf = (id) => (id.includes(':') ? 'snotel' : SOURCE[id] || (/^\d[A-Z]\d\d[A-Z]$/.test(id) ? 'asws' : 'acis'));
const tzOfStation = Object.fromEntries(RESORTS.flatMap((r) => (r.stations || []).map((s) => [s.id, r.tz])));

// Daily water (mm) or new snow (in) at BC and NOAA stations, by the day it fell.
async function extraObserved(ids, from, to, kind) {
  const out = {};
  const bc = ids.filter((id) => sourceOf(id) === 'asws'), us = ids.filter((id) => sourceOf(id) === 'acis');
  for (const id of ids.filter((x) => sourceOf(x) === 'eccc')) {
    // Daily precipitation (mm) and snow-on-ground (cm), by local day.
    try {
      const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: id, datetime: `${addDays(from, -1)}/${to}`, limit: '1000', properties: 'LOCAL_DATE,TOTAL_PRECIPITATION,SNOW_ON_GROUND' });
      const r = await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`);
      if (!r.ok) throw new Error(`Environment Canada ${r.status}`);
      const rows = Object.fromEntries((await r.json()).features.map((f) => [f.properties.LOCAL_DATE.slice(0, 10), f.properties]));
      out[id] = {};
      for (const [d, p] of Object.entries(rows)) {
        if (d < from || d > to) continue;
        if (kind === 'water') { if (p.TOTAL_PRECIPITATION != null) out[id][d] = p.TOTAL_PRECIPITATION; continue; }
        const pv = rows[addDays(d, -1)]?.SNOW_ON_GROUND;
        if (p.SNOW_ON_GROUND == null || pv == null) continue;
        const g = (p.SNOW_ON_GROUND - pv) / 2.54;
        out[id][d] = g >= 1 && g <= 36 ? g : 0;
      }
    } catch (e) { console.error(`${id}: ${e.message}`); }
  }
  if (bc.length) {
    const data = await extra.asws(kind === 'water' ? 'PC' : 'SD', bc);
    for (const id of bc) {
      const off = extra.stdOffset(tzOfStation[id] || 'America/Vancouver');
      let days;
      if (kind === 'water') days = extra.aswsDailyPrecip(data[id] || [], off);
      else {
        const depth = extra.endOfLocalDay(extra.aswsDepthIn(data[id] || []), off);
        days = {};
        for (const d of Object.keys(depth)) { const pv = depth[addDays(d, -1)]; if (pv != null) { const g = depth[d] - pv; days[d] = g >= 1 && g <= 36 ? g : 0; } }
      }
      out[id] = Object.fromEntries(Object.entries(days).filter(([d]) => d >= from && d <= to));
    }
  }
  for (const id of us) {
    try {
      const rows = await extra.acis(id, addDays(from, 1), addDays(to, 1));
      if (kind === 'water') out[id] = extra.acisDailyPrecip(rows);
      else {
        // Measured snowfall where the observer records it, else depth gains (Mount Mansfield reads depth only).
        const depth = extra.acisDepth(rows);
        out[id] = {};
        for (const x of rows) {
          const d = extra.dayBefore(x.date);
          if (x.snow != null) out[id][d] = x.snow;
          else if (depth[d] != null && depth[addDays(d, -1)] != null) { const g = depth[d] - depth[addDays(d, -1)]; out[id][d] = g >= 1 && g <= 36 ? g : 0; }
        }
      }
    } catch (e) { console.error(`${id}: ${e.message}`); }
  }
  return out;
}

// One forecast per SNOTEL station (several resorts share one), at the station itself,
// like the calibration: the raw blend's water per calendar day, 1–15 days ahead.
async function logToday() {
  const calibration = readJSON(path.join(DATA, 'calibration.json'))?.resorts || {};
  const byStation = new Map();
  for (const r of RESORTS) {
    const st = r.stations[0];
    if (GRADED.includes(st?.source) && !byStation.has(st.id)) byStation.set(st.id, { r, st });
  }
  const log = { made: null, stations: {}, ensemble: {} };
  for (const { r, st } of byStation.values()) {
    try {
      const f = await withRetry(() => getForecast({ ...r, lat: st.lat, lon: st.lon }, st.elev, calibration[r.id], { ensemble: false, lean: true, leanDays: 16, correct: false }));
      log.made ||= f.todayStr;
      const water = {}, hours = {};
      for (const h of f.days.flatMap((d) => d.hours)) {
        water[h.date] = (water[h.date] || 0) + h.swe + h.rain;
        hours[h.date] = (hours[h.date] || 0) + 1;
      }
      const days = {};
      for (const [date, mm] of Object.entries(water)) {
        const lead = Math.round((Date.parse(date) - Date.parse(f.todayStr)) / 86400e3);
        if (lead >= 1 && lead <= 15 && hours[date] === 24) days[date] = Math.round(mm * 10) / 10;
      }
      log.stations[st.id] = days;
    } catch (e) {
      console.error(`${st.name}: ${e.message.split('\n')[0]}`);
      continue;
    }
    try {
      log.ensemble[st.id] = await withRetry(() => ensembleMedian(st, r.tz, calibration[r.id], log.made));
    } catch (e) {
      console.error(`${st.name} ensemble: ${e.message.split('\n')[0]}`);
    }
  }
  if (!log.made) throw new Error('No forecasts logged');
  fs.mkdirSync(LOG_DIR, { recursive: true });
  fs.writeFileSync(path.join(LOG_DIR, `${log.made}.json`), JSON.stringify(log) + '\n');
  console.log(`Logged ${Object.keys(log.stations).length} station forecasts (${Object.keys(log.ensemble).length} with ensemble) for ${log.made}`);
  return log.made;
}

// Median of the 82 ensemble runs (GEFS + ECMWF), water per calendar day 1–15 days
// ahead, with each run scaled by its parent model's calibration like the site does.
// Logged so the daily scoring can show whether the median beats the blend far out.
async function ensembleMedian(st, tz, calib, made) {
  const q = new URLSearchParams({
    latitude: st.lat, longitude: st.lon, elevation: st.elev, hourly: 'precipitation',
    models: 'gfs_seamless,ecmwf_ifs025', forecast_days: 16, timezone: tz,
  });
  const r = await fetch(`https://ensemble-api.open-meteo.com/v1/ensemble?${q}`, { signal: AbortSignal.timeout(30e3) });
  if (!r.ok) throw new Error(`ensemble ${r.status}`);
  const h = (await r.json()).hourly;
  const byDate = {};
  for (const key of Object.keys(h)) {
    const m = key.match(/^precipitation(_member\d+)?_(.+)$/);
    if (!m) continue;
    const k = calib?.models?.[ENSEMBLE_PARENT[m[2]]]?.ratio ?? 1;
    const water = {}, hours = {};
    h.time.forEach((t, i) => {
      if (h[key][i] == null) return;
      const d = t.slice(0, 10);
      water[d] = (water[d] || 0) + h[key][i] * k;
      hours[d] = (hours[d] || 0) + 1;
    });
    for (const [d, mm] of Object.entries(water)) if (hours[d] === 24) (byDate[d] ||= []).push(mm);
  }
  const days = {};
  for (const [date, vals] of Object.entries(byDate)) {
    const lead = Math.round((Date.parse(date) - Date.parse(made)) / 86400e3);
    if (lead < 1 || lead > 15 || vals.length < 10) continue;
    vals.sort((a, b) => a - b);
    const mid = (vals.length - 1) / 2;
    days[date] = Math.round(((vals[Math.floor(mid)] + vals[Math.ceil(mid)]) / 2) * 10) / 10;
  }
  return days;
}

// Measured daily precipitation (mm) per station, same method as calibration: the
// larger of the gauge and the snow-pillow gain (the gauge undercatches wind-blown snow).
async function observed(allIds, from, to) {
  const ids = allIds.filter((id) => sourceOf(id) === 'snotel');
  const others = allIds.filter((id) => sourceOf(id) !== 'snotel');
  const ext = others.length ? await extraObserved(others, from, to, 'water').catch((e) => { console.error(`BC/NOAA: ${e.message}`); return {}; }) : {};
  if (!ids.length) return ext;
  const q = new URLSearchParams({ stationTriplets: ids.join(','), elements: 'PREC,WTEQ', duration: 'DAILY', beginDate: addDays(from, -1), endDate: to });
  const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
  if (!r.ok) throw new Error(`SNOTEL ${r.status}`);
  const out = {};
  for (const st of await r.json()) {
    const series = {};
    for (const el of st.data || []) series[el.stationElement.elementCode] = Object.fromEntries(el.values.map((v) => [v.date, v.value]));
    const days = (out[st.stationTriplet] = {});
    for (const d of Object.keys(series.PREC || {})) {
      const pv = addDays(d, -1);
      if (series.PREC[pv] == null || series.PREC[d] == null) continue;
      const g = series.PREC[d] - series.PREC[pv];
      const p = series.WTEQ?.[d] != null && series.WTEQ?.[pv] != null ? series.WTEQ[d] - series.WTEQ[pv] : 0;
      if (g < 0 || g > 5) continue; // gauge resets / bad readings
      days[d] = Math.max(g, p > 0 && p < 5 ? p : 0) * 25.4;
    }
  }
  return { ...out, ...ext };
}

async function score(today) {
  // Drop logs past the window, then load the rest.
  const files = fs.readdirSync(LOG_DIR).filter((f) => /^\d{4}-\d{2}-\d{2}\.json$/.test(f)).sort();
  for (const f of files) if (f.slice(0, 10) < addDays(today, -KEEP_DAYS)) fs.unlinkSync(path.join(LOG_DIR, f));
  const logs = fs.readdirSync(LOG_DIR).filter((f) => f.endsWith('.json')).map((f) => readJSON(path.join(LOG_DIR, f))).filter(Boolean);
  writeTrends(logs, today); // needs no station data, so it updates even if SNOTEL is down
  const yesterday = addDays(today, -1);
  const leads = {};
  const dates = {}, ensCheck = {};
  for (let L = 1; L <= 15; L++) {
    leads[L] = { snowyDays: 0, snowyDates: 0, forecastMm: 0, measuredMm: 0, allForecastMm: 0, allMeasuredMm: 0 };
    dates[L] = new Set();
    ensCheck[L] = { days: 0, blendErrMm: 0, ensErrMm: 0 };
  }
  const scorable = logs.filter((l) => l.made < yesterday);
  let obs = null;
  if (scorable.length) {
    const ids = [...new Set(scorable.flatMap((l) => Object.keys(l.stations)))];
    // SNOTEL's API has outages (502s) lasting minutes: 5 tries, waiting 15, 30, 45, 60 s.
    obs = await withRetry(() => observed(ids, scorable.map((l) => l.made).sort()[0], yesterday), 5, 15000);
    for (const log of scorable) {
      for (const [id, days] of Object.entries(log.stations)) {
        if (sourceOf(id) !== 'snotel') continue; // lead corrections come from SNOTEL only
        for (const [date, fc] of Object.entries(days)) {
          const o = obs[id]?.[date];
          if (date > yesterday || o == null) continue;
          const L = Math.round((Date.parse(date) - Date.parse(log.made)) / 86400e3);
          const s = leads[L];
          if (!s) continue;
          s.allForecastMm += fc; s.allMeasuredMm += o;
          if (fc >= SNOWY_MM) { s.snowyDays++; s.forecastMm += fc; s.measuredMm += o; dates[L].add(date); }
          const ens = log.ensemble?.[id]?.[date];
          if (ens != null) { const e = ensCheck[L]; e.days++; e.blendErrMm += Math.abs(fc - o); e.ensErrMm += Math.abs(ens - o); }
        }
      }
    }
  }
  // Blend measured and backtest factors by sample size: with n separate snowy dates
  // the measured ratio gets weight n / (n + PRIOR_DATES). Days 8–15 start from day 7's.
  const factors = {}, measuredShare = {};
  for (let L = 1; L <= 15; L++) {
    const s = leads[L];
    s.ratio = s.forecastMm ? Math.round((1000 * s.measuredMm) / s.forecastMm) / 1000 : null;
    for (const k of ['forecastMm', 'measuredMm', 'allForecastMm', 'allMeasuredMm']) s[k] = Math.round(s[k]);
    const prior = DEFAULT_LEAD_FACTORS[L] ?? factors[7];
    s.snowyDates = dates[L].size;
    const w = s.ratio == null ? 0 : s.snowyDates / (s.snowyDates + PRIOR_DATES);
    factors[L] = Math.round(1000 * Math.min(MAX_FACTOR, Math.max(0.5, w * s.ratio + (1 - w) * prior))) / 1000;
    measuredShare[L] = Math.round(100 * w);
  }
  const out = {
    updated: today, logsSince: logs.map((l) => l.made).sort()[0] || today, snowyMm: SNOWY_MM, priorDates: PRIOR_DATES,
    factors, measuredShare, leads,
    // Average miss per station-day (mm of water), blend vs ensemble median, by lead.
    ensembleCheck: Object.fromEntries(Object.entries(ensCheck).filter(([, e]) => e.days).map(([L, e]) => [L, {
      days: e.days, blendMaeMm: Math.round((10 * e.blendErrMm) / e.days) / 10, ensMaeMm: Math.round((10 * e.ensErrMm) / e.days) / 10,
    }])),
  };
  fs.writeFileSync(path.join(DATA, 'lead-bias.json'), JSON.stringify(out, null, 2) + '\n');
  console.log(`Scored ${scorable.length} logs; measured share by lead: ${Object.values(measuredShare).join(' ')}%`);
  return { logs, obs, factors };
}

// For every station and upcoming day: the forecast water from each daily log,
// oldest first, so the site can show whether a day's snow is growing or fading.
function writeTrends(logs, today) {
  const out = { updated: today, stations: {} };
  for (const log of [...logs].sort((a, b) => (a.made < b.made ? -1 : 1))) {
    for (const [id, days] of Object.entries(log.stations)) {
      for (const [date, mm] of Object.entries(days)) {
        if (date <= today) continue;
        ((out.stations[id] ||= {})[date] ||= []).push([log.made, mm]);
      }
    }
  }
  fs.writeFileSync(path.join(DATA, 'forecast-trend.json'), JSON.stringify(out) + '\n');
}

// Measured new snow (inches) per station and day: gains in daily snow depth. Gains
// under 1" (sensor jitter) or over 36" (bad readings) count as none, like upcoming.cjs.
async function measuredSnow(allIds, from, to) {
  const ids = allIds.filter((id) => sourceOf(id) === 'snotel');
  const others = allIds.filter((id) => sourceOf(id) !== 'snotel');
  const ext = others.length ? await extraObserved(others, from, to, 'snow').catch((e) => { console.error(`BC/NOAA: ${e.message}`); return {}; }) : {};
  if (!ids.length) return ext;
  const q = new URLSearchParams({ stationTriplets: ids.join(','), elements: 'SNWD', duration: 'DAILY', beginDate: addDays(from, -1), endDate: to });
  const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
  if (!r.ok) throw new Error(`SNOTEL ${r.status}`);
  const out = {};
  for (const st of await r.json()) {
    const depth = Object.fromEntries((st.data?.[0]?.values || []).filter((v) => v.value != null).map((v) => [v.date, v.value]));
    const days = (out[st.stationTriplet] = {});
    for (const d of Object.keys(depth)) {
      const pv = depth[addDays(d, -1)];
      if (pv == null) continue;
      const g = depth[d] - pv;
      days[d] = g >= 1 && g <= 36 ? g : 0;
    }
  }
  return { ...out, ...ext };
}

// Runs of consecutive wet days with at least STORM_MIN_MM in all, oldest first.
function findStorms(days) {
  const storms = [];
  let run = null;
  for (const d of Object.keys(days).sort()) {
    if (days[d] >= WET_DAY_MM) {
      if (run && run.dates.at(-1) === addDays(d, -1)) run.dates.push(d);
      else storms.push((run = { dates: [d] }));
    } else run = null;
  }
  return storms.filter((s) => s.dates.reduce((a, d) => a + days[d], 0) >= STORM_MIN_MM);
}

// The correction the site applied to that forecast (correctForLead in core.js): the lead's
// factor in full from ~4 mm of water a day, fading to none at 1 mm.
const shownFactor = (F, mm) => 1 - (1 - F) * Math.min(1, Math.max(0, (mm - 1) / 3));

// For each station's recent storms: measured snow, and what was forecast 1 and 3 days
// ahead, in inches of snow. Forecasts are logged as water, so they're converted with
// the storm's own measured snow/water ratio (6–25, else 12) to compare like with like.
async function writeStormCheck({ logs, obs, factors }, today) {
  if (!obs) return;
  const ids = Object.keys(obs);
  const from = logs.map((l) => l.made).sort()[0];
  const snow = await withRetry(() => measuredSnow(ids, from, addDays(today, -1)), 5, 15000);
  const byMade = Object.fromEntries(logs.map((l) => [l.made, l.stations]));
  const r1 = (x) => Math.round(x * 10) / 10;
  const out = { updated: today, stations: {} };
  for (const id of ids) {
    const storms = [];
    for (const { dates } of findStorms(obs[id] || {})) {
      if (!snow[id] || dates.some((d) => snow[id][d] == null)) continue; // depth sensor gap
      const waterIn = dates.reduce((a, d) => a + obs[id][d], 0) / 25.4;
      const measuredIn = dates.reduce((a, d) => a + snow[id][d], 0);
      const ratio = waterIn < 0.05 ? 12 : Math.min(25, Math.max(6, measuredIn / waterIn));
      // Forecast for the storm L days ahead: each day from the log made L days before it.
      const ahead = (L) => {
        let mm = 0;
        for (const d of dates) {
          const fc = byMade[addDays(d, -L)]?.[id]?.[d];
          if (fc == null) return null; // that log is missing or past the window
          mm += fc * shownFactor(factors[L], fc);
        }
        return r1((mm / 25.4) * ratio);
      };
      storms.push({ from: dates[0], to: dates.at(-1), measuredIn: r1(measuredIn), waterIn: Math.round(waterIn * 100) / 100, ratio: r1(ratio), ahead1In: ahead(1), ahead3In: ahead(3) });
    }
    const scored = storms.filter((s) => s.ahead1In != null || s.ahead3In != null).slice(-STORMS_KEPT).reverse();
    if (scored.length) out.stations[id] = scored;
  }
  fs.writeFileSync(path.join(DATA, 'storm-check.json'), JSON.stringify(out, null, 1) + '\n');
  console.log(`Storm check: ${Object.keys(out.stations).length} stations with scored storms`);
  try { writeScoreboard({ logs, obs, factors }, snow, today); } catch (e) {
    console.error(`Scoreboard failed; kept the last scoreboard.json. ${e.message}`);
    process.exitCode = 1;
  }
}

// Season-long scoring for the accuracy scoreboard (scoreboard.html).
// data/scoreboard-days.json is the record: per station and day, only days with
// something to score (rain/snow measured, or forecast): [measured water mm, measured
// new snow in (null if the depth sensor had a gap), forecast water mm as the site
// showed it 1 day ahead, same 3 days ahead (null if that day's log is missing)].
// Days the station has no reading for are left out. The logs only reach back 75
// days, so days older than this run's window are kept from the previous record;
// everything resets on Aug 1.
// data/scoreboard.json is what the page loads: each station's storms this season,
// found and scored like the storm check (forecasts turned into inches with each
// storm's measured snow-to-water ratio), and its snowy days caught and false alarms.
const CAUGHT_MM = SNOWY_MM / 2; // a snowy day counts as caught if the forecast showed at least half a snowy day
function writeScoreboard({ logs, obs, factors }, snow, today) {
  const recFile = path.join(DATA, 'scoreboard-days.json');
  const seasonStart = `${today.slice(5) >= '08-01' ? today.slice(0, 4) : +today.slice(0, 4) - 1}-08-01`;
  const prev = readJSON(recFile);
  const keepPrev = prev?.seasonStart === seasonStart ? prev.stations || {} : {};
  const rescored = logs.map((l) => l.made).sort()[0]; // obs were fetched from here on
  const byMade = Object.fromEntries(logs.map((l) => [l.made, l.stations]));
  const r1 = (x) => Math.round(x * 10) / 10;
  const shown = (id, d, L) => {
    const fc = byMade[addDays(d, -L)]?.[id]?.[d];
    return fc == null ? null : r1(fc * shownFactor(factors[L], fc));
  };
  const record = { updated: today, seasonStart, stations: {} };
  for (const id of new Set([...Object.keys(keepPrev), ...Object.keys(obs)])) {
    // Earlier days are kept unless this run has a new reading for that date, so a station
    // SNOTEL skipped, or a single missing reading, never drops a day that was already scored.
    const now = obs[id] || {};
    const old = keepPrev[id] || {};
    const days = {};
    for (const [d, rec] of Object.entries(old)) if (d >= seasonStart && (d < rescored || !(d in now))) days[d] = rec;
    for (const [d, mm] of Object.entries(now)) {
      if (d < rescored || d < seasonStart) continue;
      // The first days of the window have lost their older logs: keep what was scored then.
      const was = old[d] || [];
      const rec = [r1(mm), snow[id]?.[d] ?? was[1] ?? null, shown(id, d, 1) ?? was[2] ?? null, shown(id, d, 3) ?? was[3] ?? null];
      if (rec[0] >= WET_DAY_MM || rec[1] >= 1 || rec[2] >= 1 || rec[3] >= 1) days[d] = rec;
    }
    if (Object.keys(days).length) record.stations[id] = Object.fromEntries(Object.entries(days).sort());
  }
  fs.writeFileSync(recFile, JSON.stringify(record) + '\n');

  const out = { updated: today, seasonStart, since: null, snowyMm: SNOWY_MM, caughtMm: CAUGHT_MM, stations: {} };
  for (const [id, days] of Object.entries(record.stations)) {
    const storms = [];
    const water = Object.fromEntries(Object.entries(days).map(([d, rec]) => [d, rec[0]]));
    for (const { dates } of findStorms(water)) {
      if (dates.some((d) => days[d][1] == null)) continue; // depth sensor gap
      const waterIn = dates.reduce((a, d) => a + days[d][0], 0) / 25.4;
      const measuredIn = dates.reduce((a, d) => a + days[d][1], 0);
      const ratio = waterIn < 0.05 ? 12 : Math.min(25, Math.max(6, measuredIn / waterIn));
      const ahead = (i) => (dates.some((d) => days[d][i] == null) ? null : r1((dates.reduce((a, d) => a + days[d][i], 0) / 25.4) * ratio));
      const s = { from: dates[0], to: dates.at(-1), measuredIn: r1(measuredIn), waterIn: Math.round(waterIn * 100) / 100, ratio: r1(ratio), ahead1In: ahead(2), ahead3In: ahead(3) };
      if (s.ahead1In != null || s.ahead3In != null) storms.push(s);
    }
    // Day by day, 1 and 3 days ahead: snowy days measured, how many the forecast
    // caught, and false alarms (a snowy day forecast, next to nothing fell).
    const dayCheck = {};
    for (const [L, i] of [[1, 2], [3, 3]]) {
      const c = { scored: 0, snowyDays: 0, caught: 0, falseAlarms: 0 };
      for (const rec of Object.values(days)) {
        if (rec[i] == null) continue;
        c.scored++;
        if (rec[0] >= SNOWY_MM) { c.snowyDays++; if (rec[i] >= CAUGHT_MM) c.caught++; }
        if (rec[i] >= SNOWY_MM && rec[0] < WET_DAY_MM) c.falseAlarms++;
      }
      dayCheck[L] = c;
    }
    out.stations[id] = { from: Object.keys(days)[0], storms, days: dayCheck };
  }
  out.since = Object.values(out.stations).map((s) => s.from).sort()[0] || today;
  fs.writeFileSync(path.join(DATA, 'scoreboard.json'), JSON.stringify(out) + '\n');
  console.log(`Scoreboard: ${Object.keys(out.stations).length} stations, ${Object.values(out.stations).reduce((a, s) => a + s.storms.length, 0)} storms this season`);
}

// SCORE_ONLY=1 re-scores existing logs without logging a new forecast (local testing).
// If scoring fails (usually a SNOTEL outage), today's log and the trends are already
// written: the workflow still commits them, lead-bias.json keeps yesterday's factors,
// and the run is marked failed so it gets noticed. The storm check runs last, on its
// own: if it fails, storm-check.json keeps the last good version and nothing else is lost.
(async () => {
  const today = process.env.SCORE_ONLY ? fs.readdirSync(LOG_DIR).sort().at(-1).slice(0, 10) : await logToday();
  let scored;
  try { scored = await score(today); } catch (e) {
    console.error(`Scoring failed; kept today's log and yesterday's factors. ${e.message}`);
    process.exitCode = 1;
    return;
  }
  try { await writeStormCheck(scored, today); } catch (e) {
    console.error(`Storm check failed; kept the last storm-check.json. ${e.message}`);
    process.exitCode = 1;
  }
})().catch((e) => { console.error(e); process.exit(1); });
