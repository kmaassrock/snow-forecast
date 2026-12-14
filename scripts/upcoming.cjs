#!/usr/bin/env node
// Writes data/upcoming.json: for every resort, the next 7 days of snow (lean
// model blend at mid-mountain), snow measured in the last 48 hours, and the
// season so far (the resort's own report when available, otherwise its SNOTEL
// station). Powers the Upcoming Snow page, snow map, season leaderboard and the
// 48-hour number on favorite cards.
// Runs on each deploy, after scripts/reports.cjs.
//
//   node scripts/upcoming.cjs

const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');
const { getForecast, snowType, sum, nowLocalHour, stationChoices } = require('../core.js');
const { cdec, cleanDepth, sensorOut, endOfDay, toMs, pstDay } = require('./cdec.cjs');
const extra = require('./stations-extra.cjs');

const DATA = path.join(__dirname, '..', 'data');
const H = 3600e3;
const r1 = (x) => Math.round(x * 10) / 10;
const readJSON = (f) => { try { return JSON.parse(fs.readFileSync(path.join(DATA, f), 'utf8')); } catch { return null; } };

// Every SNOTEL station a mountain can be measured at (its default and the alternates visitors can pick).
const SNOTEL_IDS = [...new Set(RESORTS.flatMap(stationChoices).filter((s) => s.source === 'snotel').map((s) => s.id))];

// AWDB answers for many stations, fetched 60 at a time so no request gets too large.
async function awdb(params, ids = SNOTEL_IDS) {
  const all = [];
  for (let i = 0; i < ids.length; i += 60) {
    const q = new URLSearchParams({ ...params, stationTriplets: ids.slice(i, i + 60).join(',') });
    const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
    if (!r.ok) throw new Error(`SNOTEL ${r.status}`);
    all.push(...(await r.json()));
  }
  return all;
}

// New snow over the last 24 hours, 48 hours and 7 days at every station.
async function stationSnow() {
  // SNOTEL hours are local standard time: Pacific, Alaska or Mountain, from the resort that uses the station
  // (Idaho has both).
  const tzOf = Object.fromEntries(RESORTS.flatMap((r) => stationChoices(r).map((s) => [s.id, r.tz])));
  const offset = (id) => ({ 'America/Los_Angeles': -8, 'America/Anchorage': -9 }[tzOf[id]] ?? -7);
  const stamp = (ms) => new Date(ms - 7 * H).toISOString().slice(0, 16).replace('T', ' ');
  const data = await awdb({ elements: 'SNWD', duration: 'HOURLY', beginDate: stamp(Date.now() - 176 * H), endDate: stamp(Date.now() + H) });
  const out = {};
  for (const st of data) {
    const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') - offset(st.stationTriplet) * H;
    const snow = snowFrom((st.data?.[0]?.values || []).filter((v) => v.value != null), toMs, tzOf[st.stationTriplet]);
    if (snow) out[st.stationTriplet] = snow;
  }
  return out;
}

// New snow from one station's hourly depth readings (oldest first), or null when they've gone stale.
function snowFrom(vals, toMs, tz) {
  const last = vals.at(-1);
  if (!last || Date.now() - toMs(last.date) > 8 * H) return null;
  // Depth gained since a time; the sensors jitter by about an inch, so smaller gains count as none.
  const gain = (hrs) => {
    const from = vals.find((v) => toMs(v.date) >= toMs(last.date) - hrs * H);
    const g = from ? last.value - from.value : 0;
    return g >= 1 ? g : 0;
  };
  // A week of snow: add up each day's gain, so a storm early in the week still counts after it settles.
  let g7 = 0;
  for (let d = 0; d < 7; d++) {
    const at = (hrs) => vals.findLast((v) => toMs(v.date) <= toMs(last.date) - hrs * H);
    const a = at((d + 1) * 24), b = d ? at(d * 24) : last;
    if (a && b && b.value - a.value >= 1 && b.value - a.value <= 36) g7 += b.value - a.value;
  }
  const oldest = vals[0] && toMs(last.date) - toMs(vals[0].date) >= 6.5 * 24 * H;
  // Overnight is judged by the resort's clock (daylight time included), like the cards in the app.
  const civil = vals.map((v) => ({ date: civilTime(toMs(v.date), tz), value: v.value }));
  return { g24: gain(24), g48: gain(48), g7: oldest ? g7 : null, night: overnight(civil, tz) };
}

// Overnight new snow the way a resort reports it: lift close (4 pm) to opening (9 am) on the
// resort's own clock, from the same hourly depth readings (already converted to that clock).
// Before 9 am it's the night so far; 9 am to 4 pm, last night's total; after 4 pm, tonight so far.
const civilFmt = {};
function civilTime(ms, tz) {
  civilFmt[tz] ??= new Intl.DateTimeFormat('sv-SE', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
  return civilFmt[tz].format(ms).replace(',', '');
}
function overnight(vals, tz) {
  const nowL = civilTime(Date.now(), tz);
  const today = nowL.slice(0, 10), hr = +nowL.slice(11, 13);
  const yday = new Date(Date.parse(today + 'T00:00Z') - 24 * H).toISOString().slice(0, 10);
  const start = hr >= 16 ? `${today} 16:00` : `${yday} 16:00`;
  const end = hr >= 16 ? null : `${today} 09:00`;
  const inWin = vals.filter((v) => v.date >= start && (!end || v.date <= end));
  if (inWin.length < 2 || inWin[0].date.slice(11, 13) !== '16') return null;
  const g = inWin.at(-1).value - inWin[0].value;
  return { inches: g >= 1 ? g : 0, start: start.replace(' ', 'T'), done: hr >= 9 && hr < 16, asOf: inWin.at(-1).date.replace(' ', 'T') };
}

// Season so far at every station, in one request: new snow (sum of daily depth
// gains since Oct 1), current depth, and snow water vs. the 1991–2020 median.
async function stationSeason() {
  const day = (ms) => new Date(ms).toISOString().slice(0, 10);
  const now = new Date();
  const seasonStart = `${now.getUTCMonth() >= 7 ? now.getUTCFullYear() : now.getUTCFullYear() - 1}-09-30`;
  const data = await awdb({ elements: 'SNWD,WTEQ', duration: 'DAILY', beginDate: seasonStart, endDate: day(Date.now()), centralTendencyType: 'MEDIAN' });
  const out = {};
  for (const st of data) {
    const el = (code) => (st.data || []).find((e) => e.stationElement.elementCode === code)?.values.filter((v) => v.value != null) || [];
    const swe = el('WTEQ').at(-1);
    out[st.stationTriplet] = {
      ...seasonFrom(el('SNWD')),
      pctNormal: swe?.median > 0.1 ? Math.round((100 * swe.value) / swe.median) : null,
    };
  }
  return out;
}

// Season new snow (sum of daily depth gains) and current depth, from daily readings since Sep 30.
function seasonFrom(depth) {
  let season = 0;
  // Daily values are end-of-day; jitter under 1" and jumps over 36" are ignored.
  for (let i = 1; i < depth.length; i++) { const g = depth[i].value - depth[i - 1].value; if (g >= 1 && g <= 36) season += g; }
  return { season, depth: depth.at(-1)?.value ?? null };
}

// California's state snow sensors (see scripts/cdec.cjs): the same numbers as SNOTEL's above, plus
// data/cdec.json, which the browser reads for the Snow Report and History (it can't ask CDEC itself).
// CDEC skips days now and then; fill gaps of up to 5 days in a straight line, so a storm that
// fell during a gap still counts as new snow in the browser (which compares consecutive days).
function fillGaps(days) {
  const out = [];
  for (const d of days) {
    const prev = out.at(-1);
    if (prev) {
      const gap = Math.round((Date.parse(d.date) - Date.parse(prev.date)) / 864e5);
      for (let k = 1; k < gap && gap <= 6; k++) {
        out.push({ date: new Date(Date.parse(prev.date) + k * 864e5).toISOString().slice(0, 10), value: Math.round(prev.value + ((d.value - prev.value) * k) / gap), filled: true });
      }
    }
    out.push(d);
  }
  return out;
}
const CDEC_IDS = [...new Set(RESORTS.flatMap(stationChoices).filter((s) => s.source === 'cdec').map((s) => s.id))];
async function cdecStations() {
  const snow = {}, season = {}, pub = {};
  if (!CDEC_IDS.length) return { snow, season };
  const now = Date.now();
  const y = new Date(now).getUTCMonth() >= 7 ? new Date(now).getUTCFullYear() : new Date(now).getUTCFullYear() - 1;
  const [hourly, daily] = await Promise.all([
    cdec(CDEC_IDS, [18, 4], 'H', pstDay(now - 176 * H), pstDay(now + 24 * H)),
    // Last season too, so History can draw it next to this one.
    cdec(CDEC_IDS, [18, 3], 'D', `${y - 1}-09-30`, pstDay(now + 24 * H)),
  ]);
  for (const id of CDEC_IDS) {
    const rawHours = hourly[id]?.[18] || [];
    const hrs = sensorOut(rawHours) ? [] : cleanDepth(rawHours, 8).filter((v) => toMs(v.date) <= now);
    const days = fillGaps(endOfDay(cleanDepth(daily[id]?.[18] || [], 36)));
    // A sensor that's out now still has good past readings for History, so keep them but show
    // no current depth or season total.
    const down = sensorOut(daily[id]?.[18] || [], 6) || sensorOut(rawHours);
    const tz = 'America/Los_Angeles';
    const s = snowFrom(hrs, toMs, tz);
    if (s) snow[id] = s;
    const thisSeason = days.filter((d) => d.date >= `${y}-09-30`);
    // A depth reading more than 3 days old is a sensor that's out, so show no season or depth for it
    // (Mammoth Pass's has sat at one value since October).
    const fresh = !down && thisSeason.length && thisSeason.at(-1).date >= pstDay(now - 3 * 24 * H);
    if (fresh) season[id] = { ...seasonFrom(thisSeason), pctNormal: null };
    const temp = (hourly[id]?.[4] || []).filter((v) => v.value > -60 && v.value < 120).at(-1);
    pub[id] = {
      hourly: hrs.filter((v) => toMs(v.date) >= now - 30 * H).map((v) => [v.date, v.value]),
      daily: Object.fromEntries(days.map((d) => [d.date, d.value])),
      swe: daily[id]?.[3]?.at(-1)?.value ?? null,
      temp: temp ? [temp.date, temp.value] : null,
      ...(down ? { down: true } : {}),
    };
  }
  fs.writeFileSync(path.join(DATA, 'cdec.json'), JSON.stringify({ generated: new Date(now).toISOString(), timeZone: 'PST (UTC-8) all year', stations: pub }) + '\n');
  return { snow, season };
}

// BC's snow stations (hourly) and NOAA's cooperative stations (daily), see scripts/stations-extra.cjs:
// the same numbers as SNOTEL's above, plus data/stations-extra.json for the browser's Snow Report
// and History. ASWS times stay in UTC there; ACIS days are the day the snow fell.
const stationsOf = (src) => {
  const m = new Map();
  for (const r of RESORTS) for (const s of stationChoices(r)) if (s.source === src && !m.has(s.id)) m.set(s.id, r.tz);
  return m;
};
async function extraStations() {
  const snow = {}, season = {}, pub = {};
  const now = Date.now();
  const y = new Date(now).getUTCMonth() >= 7 ? new Date(now).getUTCFullYear() : new Date(now).getUTCFullYear() - 1;
  const bc = stationsOf('asws'), us = stationsOf('acis');
  if (bc.size) {
    const ids = [...bc.keys()];
    const [sd, sw, ta] = await Promise.all(['SD', 'SW', 'TA'].map((el) => extra.asws(el, ids)));
    for (const id of ids) {
      const tz = bc.get(id), off = extra.stdOffset(tz);
      const hrs = extra.aswsDepthIn(sd[id] || []).filter((v) => extra.utcMs(v.date) <= now);
      const s = snowFrom(hrs, extra.utcMs, tz);
      if (s) snow[id] = s;
      const daily = extra.endOfLocalDay(hrs, off);
      const days = Object.entries(daily).map(([date, value]) => ({ date, value }));
      const localToday = extra.utcStamp(now + off * H).slice(0, 10);
      const fresh = days.length && days.at(-1).date >= new Date(Date.parse(localToday) - 3 * 864e5).toISOString().slice(0, 10);
      if (fresh) season[id] = { ...seasonFrom(days.filter((d) => d.date >= `${y}-09-30`)), pctNormal: null };
      const t = (ta[id] || []).filter((v) => v.value > -50 && v.value < 45).at(-1);
      const w = (sw[id] || []).at(-1);
      pub[id] = {
        utc: true,
        hourly: hrs.filter((v) => extra.utcMs(v.date) >= now - 30 * H).map((v) => [v.date, Math.round(v.value * 10) / 10]),
        daily: Object.fromEntries(days.map((d) => [d.date, Math.round(d.value * 10) / 10])),
        swe: w ? Math.round((w.value / 25.4) * 10) / 10 : null,
        temp: t ? [t.date, Math.round(t.value * 1.8 + 32)] : null,
      };
    }
  }
  for (const [id, tz] of us) {
    try {
      const rows = await extra.acis(id, `${y - 1}-10-01`, new Date(now + 864e5).toISOString().slice(0, 10));
      const depth = extra.acisDepth(rows);
      const days = Object.entries(depth).map(([date, value]) => ({ date, value }));
      // New snow by the morning it was read: the observer's measured snowfall, else the gain in
      // depth since the morning before (only when both mornings were read). Days nobody read stay
      // missing, so a skipped day never lands in a later window.
      const byDate = new Map(rows.map((x) => [x.date, x]));
      const prev = (d) => new Date(Date.parse(d + 'T00:00:00Z') - 864e5).toISOString().slice(0, 10);
      const newOn = (d) => {
        const x = byDate.get(d);
        if (!x) return null;
        if (x.snow != null) return x.snow;
        const p = byDate.get(prev(d));
        if (x.snwd == null || p?.snwd == null) return null;
        const g = x.snwd - p.snwd;
        return g >= 1 ? g : 0;
      };
      const read = rows.filter((x) => newOn(x.date) != null);
      const last = rows.filter((x) => x.snow != null || x.snwd != null).at(-1);
      const localToday = extra.utcStamp(now + extra.stdOffset(tz) * H).slice(0, 10);
      const yday = prev(localToday);
      // A window counts only when every morning in it was read.
      const windowSum = (end, k) => {
        let sum = 0;
        for (let i = 0, d = end; i < k; i++, d = prev(d)) { const v = newOn(d); if (v == null) return null; sum += v; }
        return sum;
      };
      const lastRead = read.at(-1)?.date;
      if (lastRead && lastRead >= yday) {
        snow[id] = { g24: newOn(lastRead), g48: windowSum(lastRead, 2), g7: windowSum(lastRead, 7), night: null };
      }
      const thisSeason = days.filter((d) => d.date >= `${y}-09-30`);
      // Season so far, morning by morning: measured snowfall where recorded, else the gain in depth
      // since the last morning depth was read, so a storm across unread days still counts.
      // Snowfall already counted since the last depth reading is taken off a later depth gain,
      // so the same storm isn't counted twice.
      let seasonTotal = null, prevDepth = null, measuredSince = 0;
      for (const x of rows) {
        if (x.date < `${y}-10-01`) { if (x.snwd != null) { prevDepth = x.snwd; measuredSince = 0; } continue; }
        if (x.snow != null) { seasonTotal = (seasonTotal || 0) + x.snow; measuredSince += x.snow; }
        else if (x.snwd != null && prevDepth != null) {
          const g = x.snwd - prevDepth;
          seasonTotal = (seasonTotal || 0) + (g >= 1 && g <= 36 ? Math.max(0, g - measuredSince) : 0);
        }
        if (x.snwd != null) { prevDepth = x.snwd; measuredSince = 0; }
      }
      if (thisSeason.length && thisSeason.at(-1).date >= new Date(Date.parse(localToday) - 3 * 864e5).toISOString().slice(0, 10)) {
        // Day by day: measured snowfall where the observer recorded it, else that day's depth gain.
        season[id] = { ...seasonFrom(thisSeason), ...(seasonTotal != null ? { season: seasonTotal } : {}), pctNormal: null };
      }
      pub[id] = {
        daily: Object.fromEntries(days.map((d) => [d.date, d.value])),
        snowfall: Object.fromEntries(read.map((x) => [extra.dayBefore(x.date), newOn(x.date)])),
        readAt: last?.date || null,
        season: seasonTotal,
      };
    } catch (e) { console.error(`ACIS ${id}: ${e.message}`); }
  }
  fs.writeFileSync(path.join(DATA, 'stations-extra.json'), JSON.stringify({ generated: new Date(now).toISOString(), stations: pub }) + '\n');
  return { snow, season };
}

// Network hiccups on the build server are common; retry a few times before giving up.
async function withRetry(fn, tries = 3) {
  for (let i = 1; ; i++) {
    try { return await fn(); } catch (e) {
      if (i >= tries) throw e;
      await new Promise((ok) => setTimeout(ok, 2000 * i));
    }
  }
}

// The currently published file, used for any resort whose forecast still fails.
async function publishedUpcoming() {
  const site = process.env.SITE_URL;
  if (!site) return {};
  try { return (await (await fetch(`${site.replace(/\/$/, '')}/data/upcoming.json`)).json()).resorts || {}; } catch { return {}; }
}

async function inBatches(items, size, fn) {
  const results = [];
  for (let i = 0; i < items.length; i += size) results.push(...(await Promise.all(items.slice(i, i + size).map(fn))));
  return results;
}

(async () => {
  const calibration = readJSON('calibration.json')?.resorts || {};
  const reports = readJSON('reports.json')?.resorts || {};
  const leadBias = readJSON('lead-bias.json');
  const [stations, seasons, previous, ca] = await Promise.all([
    withRetry(stationSnow).catch((e) => { console.error(e.message); return {}; }),
    withRetry(stationSeason).catch((e) => { console.error(e.message); return {}; }),
    publishedUpcoming(),
    withRetry(cdecStations).catch((e) => { console.error(`CDEC: ${e.message}`); return { snow: {}, season: {} }; }),
  ]);
  Object.assign(stations, ca.snow);
  Object.assign(seasons, ca.season);
  const ex = await withRetry(extraStations).catch((e) => { console.error(`BC/NOAA stations: ${e.message}`); return { snow: {}, season: {} }; });
  Object.assign(stations, ex.snow);
  Object.assign(seasons, ex.season);
  const out = { generated: new Date().toISOString(), resorts: {} };

  await inBatches(RESORTS, 3, async (r) => {
    const entry = {};
    const rep = reports[r.id], st = r.stations[0];
    const sn = st && stations[st.id];
    if (rep?.new24 != null) entry.recent24 = { inches: rep.new24, source: 'resort report' };
    else if (sn?.g24 != null) entry.recent24 = { inches: r1(sn.g24), source: `${st.name} station` };
    if (rep?.new48 != null) entry.recent48 = { inches: rep.new48, source: 'resort report' };
    else if (sn?.g48 != null) entry.recent48 = { inches: r1(sn.g48), source: `${st.name} station` };
    if (sn?.g7 != null) entry.recent7 = { inches: r1(sn.g7), source: `${st.name} station` };
    if (st && stations[st.id]?.night) entry.overnight = { ...stations[st.id].night, inches: r1(stations[st.id].night.inches), source: `${st.name} station` };
    const ss = st && seasons[st.id];
    if (rep?.season != null) entry.season = { inches: rep.season, source: 'resort report' };
    else if (ss) entry.season = { inches: r1(ss.season), source: `${st.name} station` };
    if (rep?.baseDepth != null) entry.depth = { inches: rep.baseDepth, source: 'resort report' };
    else if (ss?.depth != null) entry.depth = { inches: ss.depth, source: `${st.name} station` };
    if (ss?.pctNormal != null) entry.pctNormal = ss.pctNormal;
    try {
      // Mountains without a station get the models' estimate of recent snow, so they need a week (plus a day) of past hours.
      const needPast = !entry.recent24 || !entry.recent48 || !entry.recent7;
      const f = await withRetry(() => getForecast(r, r.elevations.mid, calibration[r.id], { ensemble: false, lean: true, leadBias, leanPast: needPast ? 8 : 1 }));
      const nowH = nowLocalHour(r.tz), hours = f.days.flatMap((d) => d.hours || []);
      const since = (hrs) => new Date(Date.parse(nowH + ':00Z') - hrs * H).toISOString().slice(0, 16);
      const modeled = (hrs) => ({ inches: r1(sum(hours.filter((h) => h.time >= since(hrs) && h.time < nowH).map((h) => h.snow))), source: 'forecast models (no station)', est: true });
      if (!entry.recent24) entry.recent24 = modeled(24);
      if (!entry.recent48) entry.recent48 = modeled(48);
      if (!entry.recent7 && needPast && hours[0]?.time <= since(168)) entry.recent7 = modeled(168);
      const ti = f.days.findIndex((d) => d.date === f.todayStr);
      const days = f.days.slice(ti, ti + 7);
      // Today's snow that already fell (since 4 pm yesterday) is listed apart, so totals count only what's still coming.
      const ahead = (d) => Math.max(0, d.snow - (d.fallen || 0));
      // For "Plan a day": n = snow by first chair (4 pm the day before to 9 am), l = snow while lifts
      // are open (9 am to 4 pm), g = strongest lift-hours gust in mph (wind-hold risk). Unlike snow,
      // n and l count today's snow that already fell, since it's all there for first chair.
      entry.days = days.map((d) => ({
        date: d.date, snow: r1(ahead(d)), q: d.slr && d.snow >= 0.5 ? snowType(d.slr).cls : null,
        ...(d.fallen >= 0.1 ? { fell: r1(d.fallen) } : {}),
        n: r1(d.overnight), l: r1(d.lifts), ...(d.liftGust != null ? { g: Math.round(d.liftGust) } : {}),
      }));
      entry.next7 = r1(days.reduce((s, d) => s + ahead(d), 0));
      entry.tomorrowBy9 = days[1] ? r1(days[1].overnight) : null;
      entry.todayStr = f.todayStr;
      // The next 24 hours from now, hour by hour (the storm map's shortest window). Hours carry the snow that ends at their label, so this is (now, now+24].
      entry.next24 = r1(sum(hours.filter((h) => h.time > nowH && h.time <= since(-24)).map((h) => h.snow)));
    } catch (e) {
      console.error(`${r.name}: ${e.message.split('\n')[0]}`);
      const old = previous[r.id];
      if (old?.days) Object.assign(entry, { days: old.days, next7: old.next7, tomorrowBy9: old.tomorrowBy9, todayStr: old.todayStr, stale: true });
    }
    out.resorts[r.id] = entry;
  });

  const ok = Object.values(out.resorts).filter((e) => e.days).length;
  if (!ok) throw new Error('No forecasts');
  // Each station's own numbers, so a visitor who picks another station for a mountain sees that station's snow.
  out.stations = {};
  for (const id of [...SNOTEL_IDS, ...CDEC_IDS]) {
    const sn = stations[id], ss = seasons[id];
    if (!sn && !ss) continue;
    out.stations[id] = {
      ...(sn ? { g24: sn.g24 == null ? null : r1(sn.g24), g48: sn.g48 == null ? null : r1(sn.g48), g7: sn.g7 == null ? null : r1(sn.g7), ...(sn.night ? { night: { ...sn.night, inches: r1(sn.night.inches) } } : {}) } : {}),
      ...(ss ? { season: r1(ss.season), depth: ss.depth, pctNormal: ss.pctNormal } : {}),
    };
  }
  fs.writeFileSync(path.join(DATA, 'upcoming.json'), JSON.stringify(out) + '\n');
  const stale = Object.values(out.resorts).filter((e) => e.stale).length;
  console.log(`Wrote data/upcoming.json: ${ok} forecasts (${stale} reused from the last run), ${Object.values(out.resorts).filter((e) => e.recent48).length} with recent snow data`);
})().catch((e) => { console.error(e); process.exit(1); });
