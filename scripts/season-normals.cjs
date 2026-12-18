// Average snow depth through a season at each resort's primary station, over every
// past season on record, for the History chart's "average" line. Writes
// data/season-normals.json. Past seasons don't change, so this runs once a month
// (and when this script changes), not on page views or the 3-hourly deploy. It only
// asks the station networks (SNOTEL, California's CDEC, BC's snow stations, NOAA's cooperative
// stations, Environment Canada), never Open-Meteo.
const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');
const { stationChoices } = require('../core.js');
const { cdec, cleanDepth, endOfDay } = require('./cdec.cjs');
const extra = require('./stations-extra.cjs');

const OUT = path.join(__dirname, '..', 'data', 'season-normals.json');
const MIN_SEASONS = 5; // fewer than this and an "average" is mostly one or two winters
const COVERAGE = 0.8; // a season counts when the station reported on at least 80% of its days

// Season days Oct 1 to Jun 30 as "MM-DD" keys, Feb 29 included (leap years only fill it).
const KEYS = [];
for (let t = Date.UTC(2023, 9, 1); t <= Date.UTC(2024, 5, 30); t += 864e5) KEYS.push(new Date(t).toISOString().slice(5, 10));

const lastSeason = (() => { const d = new Date(); const y = d.getUTCMonth() >= 6 ? d.getUTCFullYear() : d.getUTCFullYear() - 1; return y - 1; })();
const seasonOf = (date) => { const y = +date.slice(0, 4), m = +date.slice(5, 7); return m >= 10 ? y : m <= 6 ? y - 1 : null; };

function normals(values) {
  // values: [{ date: 'YYYY-MM-DD', value: inches }]
  const bySeason = new Map();
  for (const v of values) {
    if (v.value == null || v.value < 0 || v.value > 400) continue;
    const s = seasonOf(v.date);
    if (s == null || s > lastSeason) continue;
    if (!bySeason.has(s)) bySeason.set(s, new Map());
    bySeason.get(s).set(v.date.slice(5, 10), v.value);
  }
  const seasons = [...bySeason.entries()].filter(([, m]) => m.size >= COVERAGE * 273).sort((a, b) => a[0] - b[0]);
  if (seasons.length < MIN_SEASONS) return { seasons: seasons.length, first: seasons[0]?.[0] ?? null, last: seasons.at(-1)?.[0] ?? null, avg: null };
  const avg = KEYS.map((k) => {
    const vals = seasons.map(([, m]) => m.get(k)).filter((v) => v != null);
    return vals.length >= Math.min(MIN_SEASONS, seasons.length) ? Math.round((10 * vals.reduce((a, b) => a + b, 0)) / vals.length) / 10 : null;
  });
  return { seasons: seasons.length, first: seasons[0][0], last: seasons.at(-1)[0], avg, ...powderNormals(seasons.map(([, m]) => m)) };
}

// Powder days: the average number of days with a depth gain of 6"+ (p6) and 12"+ (p12) from
// Oct 1 through the end of each 7-day block of KEYS (block b ends on KEYS[7b + 6]), so the
// History tab can say "normal by now". A day's gain is worked out exactly as history.js's
// seasonSeries does it: end-of-day depth minus the last earlier reading this season, gains
// under 1" or over 36" ignored, rounded to the inch before comparing. The flat end of the
// season (no more powder days on average) is left off.
const WEEK = 7;
function powderNormals(seasons) {
  const blocks = Math.ceil(KEYS.length / WEEK);
  const out = {};
  for (const t of [6, 12]) {
    const sums = new Array(blocks).fill(0);
    for (const m of seasons) {
      let prev = null, n = 0;
      KEYS.forEach((k, i) => {
        const v = m.get(k);
        if (v != null) {
          const g = prev != null ? v - prev : 0;
          if (g >= 1 && g <= 36 && Math.round(g) >= t) n++;
          prev = v;
        }
        if (i % WEEK === WEEK - 1 || i === KEYS.length - 1) sums[Math.floor(i / WEEK)] += n;
      });
    }
    // Stored compactly: tenths of a day added in each block (the page adds them back up), so
    // "p6":[0,10,3] is an average of 0, 1.0 and 1.3 days by the ends of the first three weeks.
    const tenths = sums.map((x) => Math.round((10 * x) / seasons.length));
    const steps = tenths.map((x, i) => x - (i ? tenths[i - 1] : 0));
    while (steps.length > 1 && steps.at(-1) === 0) steps.pop();
    out[`p${t}`] = steps;
  }
  return out;
}

async function snotel(ids) {
  const out = {};
  for (let i = 0; i < ids.length; i += 8) {
    const batch = ids.slice(i, i + 8);
    const q = new URLSearchParams({ stationTriplets: batch.join(','), elements: 'SNWD', duration: 'DAILY', beginDate: '1978-10-01', endDate: `${lastSeason + 1}-06-30` });
    for (let tries = 1; ; tries++) {
      try {
        const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
        if (!r.ok) throw new Error(`SNOTEL ${r.status}`);
        for (const st of await r.json()) out[st.stationTriplet] = normals(st.data?.[0]?.values || []);
        break;
      } catch (e) {
        if (tries >= 3) { console.error(`${batch.join(',')}: ${e.message}`); break; }
        await new Promise((ok) => setTimeout(ok, 5000 * tries));
      }
    }
  }
  return out;
}

async function eccc(id) {
  const values = [];
  for (let offset = 0; ; offset += 10000) {
    const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: id, datetime: `1978-10-01/${lastSeason + 1}-06-30`, limit: '10000', offset: String(offset), properties: 'LOCAL_DATE,SNOW_ON_GROUND', sortby: 'LOCAL_DATE' });
    const r = await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`);
    if (!r.ok) throw new Error(`Environment Canada ${r.status}`);
    const data = await r.json();
    for (const f of data.features) if (f.properties.SNOW_ON_GROUND != null) values.push({ date: f.properties.LOCAL_DATE.slice(0, 10), value: f.properties.SNOW_ON_GROUND / 2.54 });
    if (data.features.length < 10000) break;
  }
  return normals(values);
}

if (require.main !== module) module.exports = { normals, powderNormals, KEYS, WEEK };
else (async () => {
  // Every station a mountain can be measured at (default and alternates), so a picked station has its average too.
  const stations = [...new Map(RESORTS.flatMap(stationChoices).map((s) => [s.id, s])).values()];
  const out = { generated: new Date().toISOString(), lastSeason, minSeasons: MIN_SEASONS, keys: 'Oct 1 to Jun 30, Feb 29 included', powder: 'p6/p12: avg 6"+/12"+ depth-gain days added in each 7-day block from Oct 1, in tenths of a day', stations: {} };
  Object.assign(out.stations, await snotel(stations.filter((s) => s.source === 'snotel').map((s) => s.id)));
  // California's state snow sensors: the average, plus each station's daily depth for the past
  // eight seasons (data/cdec-history.json), since browsers can't ask CDEC for History.
  const cdecIds = stations.filter((s) => s.source === 'cdec').map((s) => s.id);
  if (cdecIds.length) {
    try {
      const histFile = path.join(path.dirname(OUT), 'cdec-history.json');
      let old = {};
      try { old = JSON.parse(fs.readFileSync(histFile, 'utf8')).stations || {}; } catch { /* first run */ }
      const hist = { generated: out.generated, stations: {} };
      const data = await cdec(cdecIds, [18], 'D', '1990-10-01', `${lastSeason + 1}-06-30`);
      for (const id of cdecIds) {
        const vals = endOfDay(cleanDepth(data[id]?.[18] || [], 36));
        // Keep last month's history for a station that sent nothing this time.
        if (!vals.length) { console.error(`${id}: no CDEC readings`); if (old[id]) hist.stations[id] = old[id]; continue; }
        out.stations[id] = normals(vals);
        hist.stations[id] = Object.fromEntries(vals.filter((v) => seasonOf(v.date) >= lastSeason - 7).map((v) => [v.date, v.value]));
      }
      fs.writeFileSync(histFile, JSON.stringify(hist) + '\n');
    } catch (e) { console.error(`CDEC: ${e.message}`); }
  }
  // BC's snow stations and NOAA's cooperative stations: the average, plus eight seasons of daily
  // depth (data/stations-extra-history.json) for History, since browsers can't ask them directly.
  const extraStations = stations.filter((s) => s.source === 'asws' || s.source === 'acis');
  if (extraStations.length) {
    const histFile = path.join(path.dirname(OUT), 'stations-extra-history.json');
    let old = {};
    try { old = JSON.parse(fs.readFileSync(histFile, 'utf8')).stations || {}; } catch { /* first run */ }
    const hist = { generated: out.generated, stations: {} };
    const tzOf = Object.fromEntries(RESORTS.flatMap((r) => stationChoices(r).map((s) => [s.id, r.tz])));
    const bc = extraStations.filter((s) => s.source === 'asws').map((s) => s.id);
    let sd = {};
    if (bc.length) { try { sd = await extra.asws('SD', bc, { archive: true }); } catch (e) { console.error(`BC stations: ${e.message}`); } }
    for (const s of extraStations) {
      try {
        let daily;
        if (s.source === 'asws') daily = extra.endOfLocalDay(extra.aswsDepthIn(sd[s.id] || []), extra.stdOffset(tzOf[s.id]));
        else daily = extra.acisDepth(await extra.acis(s.id, '1978-10-02', `${lastSeason + 1}-07-01`));
        const vals = Object.entries(daily).map(([date, value]) => ({ date, value })).sort((a, b) => a.date.localeCompare(b.date));
        if (!vals.length) { console.error(`${s.id}: no readings`); if (old[s.id]) hist.stations[s.id] = old[s.id]; continue; }
        out.stations[s.id] = normals(vals);
        hist.stations[s.id] = Object.fromEntries(vals.filter((v) => seasonOf(v.date) != null && seasonOf(v.date) >= lastSeason - 7 && seasonOf(v.date) <= lastSeason).map((v) => [v.date, Math.round(v.value * 10) / 10]));
      } catch (e) { console.error(`${s.id}: ${e.message}`); if (old[s.id]) hist.stations[s.id] = old[s.id]; }
    }
    fs.writeFileSync(histFile, JSON.stringify(hist) + '\n');
  }
  for (const s of stations.filter((x) => x.source === 'eccc')) {
    try { out.stations[s.id] = await eccc(s.id); } catch (e) { console.error(`${s.id}: ${e.message}`); }
  }
  const got = Object.values(out.stations);
  if (!got.some((s) => s.avg)) throw new Error('No station averages');
  // Keep last month's numbers for any station that failed this time.
  try {
    const old = JSON.parse(fs.readFileSync(OUT, 'utf8')).stations || {};
    for (const [id, v] of Object.entries(old)) if (!(id in out.stations)) out.stations[id] = v;
  } catch {}
  fs.writeFileSync(OUT, JSON.stringify(out) + '\n');
  const counts = got.map((s) => s.seasons).sort((a, b) => a - b);
  console.log(`Wrote ${path.relative(process.cwd(), OUT)}: ${got.filter((s) => s.avg).length} of ${stations.length} stations with an average; seasons on record min ${counts[0]}, median ${counts[Math.floor(counts.length / 2)]}, max ${counts.at(-1)}`);
  for (const [id, s] of Object.entries(out.stations)) console.log(`${id}\t${s.seasons} seasons\t${s.first ?? '-'}–${s.last ?? '-'}\t${s.avg ? 'avg' : 'too short'}`);
})().catch((e) => { console.error(e); process.exit(1); });
