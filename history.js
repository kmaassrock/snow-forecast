// Season snow depth and new-snow history from the resort's primary station
// (NRCS SNOTEL in the US, California's state snow sensors where SNOTEL has none, BC's
// snow stations and NOAA's cooperative stations, Environment Canada for Whistler).

const histState = { season: null, resortId: null, seq: 0 };

// Season is named by the year it starts (Oct 1 – Jun 30).
function currentSeason() {
  const d = new Date();
  return d.getMonth() >= 7 ? d.getFullYear() : d.getFullYear() - 1;
}

async function stationDepths(st, from, to) {
  const out = {}; // date -> depth in inches
  if (st.source === 'snotel') {
    const q = new URLSearchParams({ stationTriplets: st.id, elements: 'SNWD', duration: 'DAILY', beginDate: from, endDate: to });
    const r = await fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`);
    if (!r.ok) throw new Error(`SNOTEL ${r.status}`);
    const data = await r.json();
    for (const v of data[0]?.data?.[0]?.values || []) if (v.value != null) out[v.date] = v.value;
  } else if (st.source === 'cdec') {
    // Past seasons from the monthly file, this and last season from the 3-hourly one.
    const [hist, now] = await Promise.all([loadCdecHistory(), loadCdec()]);
    for (const src of [hist?.stations?.[st.id], now?.stations?.[st.id]?.daily]) {
      for (const [d, v] of Object.entries(src || {})) if (d >= from && d <= to) out[d] = v;
    }
  } else if (st.source === 'asws' || st.source === 'acis') {
    // Past seasons from the monthly file, this season from the 3-hourly one.
    const [hist, now] = await Promise.all([loadExtraHistory(), loadExtra()]);
    for (const src of [hist?.stations?.[st.id], now?.stations?.[st.id]?.daily]) {
      for (const [d, v] of Object.entries(src || {})) if (d >= from && d <= to) out[d] = v;
    }
  } else {
    const q = new URLSearchParams({ f: 'json', CLIMATE_IDENTIFIER: st.id, datetime: `${from}/${to}`, limit: '1000', properties: 'LOCAL_DATE,SNOW_ON_GROUND' });
    const r = await fetch(`https://api.weather.gc.ca/collections/climate-daily/items?${q}`);
    if (!r.ok) throw new Error(`Environment Canada ${r.status}`);
    const data = await r.json();
    for (const f of data.features) {
      const v = f.properties.SNOW_ON_GROUND;
      if (v != null) out[f.properties.LOCAL_DATE.slice(0, 10)] = v / 2.54;
    }
  }
  return out;
}

// Measured snapshot from the resort's station: new snow for each of the past 15 days,
// the last 24 hours, current depth, season total, and snowpack (snow water) vs. the
// 1991–2020 normal (SNOTEL only). Null when there's no current station (Environment
// Canada data lags about a month).
async function stationReport(resort) {
  const st = pickedStation(resort);
  if (st?.source === 'cdec') return cdecReport(st);
  if (st?.source === 'asws' || st?.source === 'acis') return extraReport(st, resort);
  if (!st || st.source !== 'snotel') return null;
  const H = 3600e3, now = Date.now();
  // SNOTEL timestamps are local standard time (no daylight saving): Pacific, Alaska or Mountain.
  const offset = { 'America/Los_Angeles': -8, 'America/Anchorage': -9 }[resort.tz] ?? -7;
  const stamp = (ms) => new Date(ms + offset * H).toISOString().slice(0, 16).replace('T', ' ');
  const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') - offset * H;
  const today = stamp(now).slice(0, 10);
  const seasonStart = `${currentSeason()}-10-01`;
  const from = [addDays(seasonStart, -1), addDays(today, -17)].sort()[0];
  const api = 'https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?';
  const [daily, hourly] = await Promise.all([
    fetch(api + new URLSearchParams({ stationTriplets: st.id, elements: 'SNWD,WTEQ', duration: 'DAILY', beginDate: from, endDate: today, centralTendencyType: 'MEDIAN' })),
    fetch(api + new URLSearchParams({ stationTriplets: st.id, elements: 'SNWD,TOBS', duration: 'HOURLY', beginDate: stamp(now - 30 * H), endDate: stamp(now) })),
  ].map((p) => p.then((r) => (r.ok ? r.json() : null)).catch(() => null)));
  if (!daily) return null;

  const series = {};
  for (const el of daily[0]?.data || []) series[el.stationElement.elementCode] = el.values.filter((v) => v.value != null);
  const hourlyEl = (code) => (hourly?.[0]?.data || []).find((e) => e.stationElement.elementCode === code)?.values.filter((v) => v.value != null) || [];
  const swe = (series.WTEQ || []).at(-1);
  return buildReport(st, {
    depthByDate: Object.fromEntries((series.SNWD || []).map((v) => [v.date, v.value])),
    hours: hourlyEl('SNWD'), temp: hourlyEl('TOBS').at(-1), toMs, today,
    pctNormal: swe?.median > 0.1 ? Math.round((100 * swe.value) / swe.median) : null,
  });
}

// California's state snow sensors (CDEC): the build job publishes their readings in
// data/cdec.json, since browsers can't ask CDEC directly. Times are PST all year.
// Kept for 10 minutes, so a page left open (or the Home Screen app resuming) picks up the job's
// 3-hourly updates; a failed fetch isn't kept at all.
const cached = (url, opts) => {
  let req = null, at = 0;
  return () => {
    if (!req || Date.now() - at > 10 * 60e3) {
      at = Date.now();
      req = fetch(url, opts).then((r) => (r.ok ? r.json() : null)).catch(() => null)
        .then((j) => { if (!j) req = null; return j; });
    }
    return req;
  };
};
const loadCdec = cached('data/cdec.json', { cache: 'no-cache' });
const loadCdecHistory = cached('data/cdec-history.json');
async function cdecReport(st) {
  const data = (await loadCdec())?.stations?.[st.id];
  if (!data) return null;
  const H = 3600e3;
  const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') + 8 * H;
  const hours = (data.hourly || []).map(([date, value]) => ({ date, value }));
  const temp = data.temp && { date: data.temp[0], value: data.temp[1] };
  const today = new Date(Date.now() - 8 * H).toISOString().slice(0, 10);
  const r = buildReport(st, { depthByDate: data.daily || {}, hours, temp, toMs, today, pctNormal: null });
  // A depth reading more than 3 days old is a sensor that's out, so its depth and season total
  // aren't today's (Mammoth Pass's has sat at one value since October).
  const lastDay = Object.keys(data.daily || {}).sort().at(-1);
  if (data.down || (!r.asOf && (!lastDay || lastDay < addDays(today, -3)))) { r.depth = null; r.season = null; }
  return r;
}

// BC's snow stations (hourly, UTC times) and NOAA's cooperative stations (one reading a day),
// published by the build in data/stations-extra.json.
const loadExtra = cached('data/stations-extra.json', { cache: 'no-cache' });
const loadExtraHistory = cached('data/stations-extra-history.json');
async function extraReport(st, resort) {
  const data = (await loadExtra())?.stations?.[st.id];
  // A station with nothing that measures snow (Mount Revelstoke has no depth sensor) has no report.
  if (!data || (!Object.keys(data.daily || {}).length && !(data.hourly || []).length && !Object.keys(data.snowfall || {}).length)) return null;
  const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z');
  const hours = (data.hourly || []).map(([date, value]) => ({ date, value }));
  const temp = data.temp && { date: data.temp[0], value: data.temp[1] };
  const today = new Date().toLocaleDateString('sv-SE', { timeZone: resort.tz });
  const r = buildReport(st, { depthByDate: data.daily || {}, hours, temp, toMs, today, pctNormal: null });
  const lastDay = Object.keys(data.daily || {}).sort().at(-1);
  if (st.source === 'acis') {
    // One reading a day: the morning's 24-hour snowfall, when it's this morning's or yesterday's.
    const fresh = data.readAt && data.readAt >= addDays(today, -1);
    const fall = data.snowfall || {};
    // snowfall holds the new snow by the day it fell: the observer's measured snowfall, else that
    // day's depth gain, and nothing for a day nobody read. Read around 7 am Eastern; noon UTC
    // stands in for the morning reading's time.
    if (fresh) { r.h24 = fall[addDays(data.readAt, -1)] ?? null; r.asOf = Date.parse(`${data.readAt}T12:00:00Z`); }
    r.past = r.past.map((p) => (fall[p.date] != null ? { ...p, newSnow: fall[p.date], known: true } : { ...p, newSnow: 0, known: false }));
    if (data.season != null) r.season = data.season;
  }
  if (!lastDay || lastDay < addDays(today, -3)) { r.depth = null; r.season = null; }
  return r;
}

// The parts of the report every network shares. depthByDate: daily depth (in) by date;
// hours: the last ~30 hours of depth readings, oldest first; toMs reads their time stamps.
function buildReport(st, { depthByDate, hours, temp, toMs, today, pctNormal }) {
  const H = 3600e3, now = Date.now();
  const seasonStart = `${currentSeason()}-10-01`;
  // Daily values are end-of-day readings; jitter under 1" and jumps over 36" are ignored.
  const newSnow = (d) => {
    const a = depthByDate[addDays(d, -1)], b = depthByDate[d];
    const g = a != null && b != null ? b - a : 0;
    return g >= 1 && g <= 36 ? g : 0;
  };
  const past = Array.from({ length: 15 }, (_, i) => addDays(today, i - 15)).map((date) => ({ date, newSnow: newSnow(date), known: date in depthByDate }));
  let season = 0;
  for (let d = seasonStart; d <= today; d = addDays(d, 1)) season += newSnow(d);

  const last = hours[hours.length - 1];
  const fresh = last && now - toMs(last.date) < 8 * H;
  let h24 = null;
  if (fresh) {
    const start = hours.find((v) => toMs(v.date) >= toMs(last.date) - 24 * H);
    const g = start ? last.value - start.value : 0;
    h24 = g >= 1 ? g : 0;
  }
  // Hourly snow depth over the last 24 hours, for the "when it fell" chart.
  const hourlyDepth = fresh ? hours.map((v) => ({ t: toMs(v.date), depth: v.value })).filter((v) => v.t >= toMs(last.date) - 24 * H) : null;
  const lastDay = Object.keys(depthByDate).sort().at(-1);
  return {
    station: st.name,
    past,
    h24,
    hourlyDepth,
    asOf: fresh ? toMs(last.date) : null,
    depth: fresh ? last.value : lastDay ? depthByDate[lastDay] : null,
    season,
    pctNormal,
    tempF: temp && now - toMs(temp.date) < 3 * H ? temp.value : null, // air temperature, °F
  };
}

// One entry per day of the season; values are end-of-day readings.
function seasonSeries(depths, startYear) {
  const start = `${startYear}-10-01`, end = `${startYear + 1}-06-30`;
  const today = new Date().toISOString().slice(0, 10);
  const days = [];
  for (let d = start, prev = null; d <= end; d = addDays(d, 1)) {
    const depth = d <= today ? depths[d] ?? null : null;
    const gain = depth != null && prev != null ? depth - prev : 0;
    // Depth sensors jitter by about an inch; very large jumps are sensor errors.
    days.push({ date: d, depth, newSnow: gain >= 1 && gain <= 36 ? gain : 0 });
    if (depth != null) prev = depth;
  }
  return days;
}

// Average depth through the season over every past season on record, worked out once a
// month by scripts/season-normals.cjs, so a page view costs one small file, not decades of data.
let normalsReq = null;
const loadNormals = () => (normalsReq ??= fetch('data/season-normals.json').then((r) => (r.ok ? r.json() : null)).catch(() => null));
const NORMAL_KEYS = [];
for (let d = '2023-10-01'; d <= '2024-06-30'; d = addDays(d, 1)) NORMAL_KEYS.push(d.slice(5));
function avgSeries(avg, days) {
  const raw = days.map((d) => avg[NORMAL_KEYS.indexOf(d.date.slice(5))] ?? null);
  // A 7-day running mean keeps the line smooth; single-day sensor jitter isn't the story.
  return days.map((d, i) => {
    const near = raw.slice(Math.max(0, i - 3), i + 4).filter((v) => v != null);
    return { date: d.date, depth: raw[i] == null || !near.length ? null : near.reduce((a, v) => a + v, 0) / near.length };
  });
}

// Powder days: days the station's depth rose 6"+ (or 12"+) from one daily reading to the next,
// rounded to the inch like "Biggest day". scripts/season-normals.cjs counts its normal the same way.
const powderDays = (days, t) => days.filter((d) => Math.round(d.newSnow) >= t).length;
// The station's average count from Oct 1 through date, from its p6 or p12 in season-normals.json
// (tenths of a day added in each 7-day block from Oct 1), read between block ends. Null when absent.
function powderNormal(p, date) {
  const i = NORMAL_KEYS.indexOf(date.slice(5));
  if (!Array.isArray(p) || i < 0) return null;
  const through = (b) => (b < 0 ? 0 : p.slice(0, b + 1).reduce((a, x) => a + x, 0) / 10);
  const b = Math.floor(i / 7), lo = through(b - 1), len = Math.min(7, NORMAL_KEYS.length - 7 * b); // the last block is 1 day
  return lo + ((through(b) - lo) * (i - 7 * b + 1)) / len;
}
const fmtCount = (v) => (v >= 9.95 ? String(Math.round(v)) : String(Math.round(v * 10) / 10));

function renderHistoryChart(cur, prev, startYear, avg = []) {
  const W = 760, padL = 34, padR = 10, depthH = 170, snowH = 70, gap = 26, top = 12;
  const H = top + depthH + gap + snowH + 22;
  const n = cur.length;
  const x = (i) => padL + ((W - padL - padR) * i) / (n - 1);
  const maxDepth = Math.max(24, ...cur.map((d) => d.depth ?? 0), ...prev.map((d) => d.depth ?? 0), ...avg.map((d) => d.depth ?? 0));
  const dStep = maxDepth > 120 ? 40 : maxDepth > 60 ? 20 : 12;
  const dTop = Math.ceil(maxDepth / dStep) * dStep;
  const yd = (v) => top + depthH * (1 - v / dTop);
  const maxNew = Math.max(6, ...cur.map((d) => d.newSnow));
  const nTop = Math.ceil(maxNew / 6) * 6;
  const sTop = top + depthH + gap;
  const ys = (v) => sTop + snowH * (1 - v / nTop);

  const line = (series) => {
    let p = '', pen = false;
    series.forEach((d, i) => {
      if (d.depth == null) { pen = false; return; }
      p += `${pen ? 'L' : 'M'}${x(i).toFixed(1)},${yd(d.depth).toFixed(1)}`;
      pen = true;
    });
    return p;
  };

  let s = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Season snow depth and new snow">`;
  for (let v = 0; v <= dTop; v += dStep) s += `<line class="grid" x1="${padL}" x2="${W - padR}" y1="${yd(v)}" y2="${yd(v)}"/><text x="${padL - 6}" y="${yd(v) + 4}" text-anchor="end">${v}"</text>`;
  s += `<text x="${padL}" y="${top - 2}">Snow depth</text>`;
  for (let v = 0; v <= nTop; v += nTop / 2) s += `<line class="grid" x1="${padL}" x2="${W - padR}" y1="${ys(v)}" y2="${ys(v)}"/><text x="${padL - 6}" y="${ys(v) + 4}" text-anchor="end">${v}"</text>`;
  s += `<text x="${padL}" y="${sTop - 6}">New snow per day</text>`;
  // Month ticks
  cur.forEach((d, i) => {
    if (d.date.endsWith('-01')) {
      const mon = new Date(d.date + 'T12:00:00').toLocaleDateString('en-US', { month: 'short' });
      s += `<line class="grid" x1="${x(i)}" x2="${x(i)}" y1="${top}" y2="${sTop + snowH}" stroke-dasharray="2 4"/><text x="${x(i) + 3}" y="${H - 6}">${mon}</text>`;
    }
  });
  if (avg.length) s += `<path class="depth-avg" d="${line(avg)}"/>`;
  s += `<path class="depth-prev" d="${line(prev)}"/><path class="depth" d="${line(cur)}"/>`;
  const bw = Math.max(1.5, (W - padL - padR) / n - 0.6);
  cur.forEach((d, i) => {
    if (d.newSnow > 0) s += `<rect class="newsnow" x="${x(i) - bw / 2}" y="${ys(d.newSnow)}" width="${bw}" height="${ys(0) - ys(d.newSnow)}"><title>${d.date}: +${Math.round(d.newSnow)}"</title></rect>`;
  });
  return s + '</svg>';
}

async function loadHistory(resort) {
  const seq = ++histState.seq;
  const sel = document.getElementById('seasonSel');
  // A new mountain starts at this season; the picked season only sticks for the same mountain.
  if (histState.resortId !== resort.id || histState.season == null) {
    histState.resortId = resort.id;
    histState.season = currentSeason();
  }
  const cs = currentSeason();
  sel.innerHTML = Array.from({ length: 8 }, (_, k) => cs - k)
    .map((y) => `<option value="${y}" ${y === histState.season ? 'selected' : ''}>${y}–${String(y + 1).slice(2)} season</option>`).join('');
  sel.onchange = () => { histState.season = +sel.value; loadHistory(resort); };

  const st = pickedStation(resort);
  const y = histState.season;
  document.getElementById('historyStats').innerHTML = '';
  document.getElementById('historyNote').textContent = '';
  if (!st) {
    document.getElementById('history').innerHTML = `<p class="hint">There's no snow station near ${resort.name}, so no history is available.</p>`;
    return true;
  }
  document.getElementById('history').innerHTML = '<p class="hint">Loading station history…</p>';
  try {
    const [depths, normals] = await Promise.all([stationDepths(st, `${y - 1}-09-30`, `${y + 1}-06-30`), loadNormals()]);
    if (seq !== histState.seq) return;
    const cur = seasonSeries(depths, y), prev = seasonSeries(depths, y - 1);
    const norm = normals?.stations?.[st.id];
    const avg = norm?.avg ? avgSeries(norm.avg, cur) : [];
    const total = sum(cur.map((d) => d.newSnow));
    const known = cur.filter((d) => d.depth != null);
    const last = known[known.length - 1];
    const peak = known.reduce((m, d) => (d.depth > (m?.depth ?? -1) ? d : m), null);
    const biggest = cur.reduce((m, d) => (d.newSnow > (m?.newSnow ?? 0) ? d : m), null);
    const sameDayPrev = last ? prev[cur.indexOf(last)] : null;
    const sameDayAvg = last ? avg[cur.indexOf(last)] : null;
    const fmtDate = (d) => new Date(d + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
    const isNow = y === currentSeason();
    // "By now" only while the latest reading is current; otherwise name the day it's counted to.
    const byWhen = last && (isNow && last.date >= addDays(new Date().toISOString().slice(0, 10), -2) ? 'by now' : `by ${fmtDate(last.date)}`);
    const powderCell = (t) => {
      const normal = last ? powderNormal(norm?.[`p${t}`], last.date) : null;
      return { k: `Powder days (${t}"+)`, v: last ? String(powderDays(cur, t)) : '–', r: normal != null ? `${last.date.endsWith('-06-30') ? 'season normal' : `normal ${byWhen}`} ${fmtCount(normal)}` : `measured at ${escHtml(st.name)}` };
    };
    const hasPowderNormal = !!(last && Array.isArray(norm?.p6));
    const cells = [
      { k: 'Season new snow', v: `${Math.round(total)}"`, r: 'from depth gains' },
      { k: last ? `Depth ${fmtDate(last.date)}` : 'Depth', v: last ? `${Math.round(last.depth)}"` : '–', r: [sameDayPrev?.depth != null && `last season ${Math.round(sameDayPrev.depth)}"`, sameDayAvg?.depth != null && `avg ${Math.round(sameDayAvg.depth)}"`].filter(Boolean).join(' · ') },
      { k: 'Peak depth', v: peak ? `${Math.round(peak.depth)}"` : '–', r: peak ? fmtDate(peak.date) : '' },
      { k: 'Biggest day', v: biggest ? `${Math.round(biggest.newSnow)}"` : '–', r: biggest ? fmtDate(biggest.date) : '' },
      powderCell(6),
      powderCell(12),
    ];
    document.getElementById('historyStats').innerHTML = cells.map((c) =>
      `<div class="stat"><div class="k">${c.k}</div><div class="v">${c.v}</div><div class="r">${c.r}</div></div>`).join('');
    const yy = (n) => `${n}–${String(n + 1).slice(2)}`;
    const key = [
      `<span><i class="k-cur"></i>${isNow ? 'This season' : yy(y)}</span>`,
      `<span><i class="k-prev"></i>${isNow ? 'Last season' : yy(y - 1)}</span>`,
      avg.length ? `<span><i class="k-avg"></i>Avg of ${norm.seasons} seasons</span>`
        : `<span class="k-none">${norm ? `Only ${norm.seasons} full season${norm.seasons === 1 ? '' : 's'} on record, too few for an average` : 'No long-term average for this station yet'}</span>`,
    ].join('');
    document.getElementById('history').innerHTML = `<div class="hist-key">${key}</div>` + renderHistoryChart(cur, prev, y, avg);
    const latest = Object.keys(depths).sort().at(-1);
    const stale = latest && (Date.now() - Date.parse(latest)) / 86400000 > 3 ? ` Latest station reading: ${fmtDate(latest)} ${latest.slice(0, 4)}.` : '';
    document.getElementById('historyNote').textContent =
      `Station: ${st.name} (${Math.round(mToFt(st.elev)).toLocaleString()} ft).${avg.length ? ` Average covers ${norm.seasons} seasons, ${yy(norm.first)} to ${yy(norm.last)}.` : ''}${stale} Powder days are days the depth there rose 6" or 12" or more from one daily reading to the next${hasPowderNormal ? ', and the normal is counted the same way' : ''}. Snow settles as it piles up, so depth gains miss some of what fell. Resorts measure new snow on a cleared board several times a day, so their reported totals usually run higher than this.`;
    return true;
  } catch (e) {
    console.error(e);
    if (seq === histState.seq) document.getElementById('history').innerHTML = `<p class="status err">Couldn't load station history: ${e.message}</p>`;
    return false;
  }
}

// ---------- every nearby station, hour by hour (Mountain tab, "Nearby stations") ----------
// Runs only once a visitor opens that section. SNOTEL is asked from the browser, one small
// request per station (the same hourly call the Snow Report makes, over 3 days); CDEC and BC
// stations come from the data files the Snow Report already reads, so they cost nothing new.

// A time zone's standard-time offset from UTC, in hours. Stations keep standard time all year.
function stdOffsetOf(tz) {
  const jan = new Date(Date.UTC(new Date().getUTCFullYear(), 0, 15, 12));
  const local = new Date(jan.toLocaleString('en-US', { timeZone: tz }));
  const utc = new Date(jan.toLocaleString('en-US', { timeZone: 'UTC' }));
  return Math.round((local - utc) / 3600e3);
}

// SNOTEL's hourly answer per station, kept 20 minutes so reopening the section (or coming back
// to the mountain) doesn't ask again. A failed request isn't kept, so the next open retries.
const nearbySnotel = new Map(); // station id -> { at, req }
function nearbySnotelHours(st, offset) {
  const hit = nearbySnotel.get(st.id);
  if (hit && Date.now() - hit.at < 20 * 60e3) return hit.req;
  const H = 3600e3, now = Date.now();
  const stamp = (ms) => new Date(ms + offset * H).toISOString().slice(0, 16).replace('T', ' ');
  const q = new URLSearchParams({ stationTriplets: st.id, elements: 'SNWD,TOBS', duration: 'HOURLY', beginDate: stamp(now - 72 * H), endDate: stamp(now) });
  const entry = { at: now, req: null };
  entry.req = fetch(`https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?${q}`)
    .then((r) => (r.ok ? r.json() : null)).catch(() => null)
    .then((j) => { if (!j && nearbySnotel.get(st.id) === entry) nearbySnotel.delete(st.id); return j; });
  nearbySnotel.set(st.id, entry);
  return entry.req;
}

// One station's last ~3 days. Returns { st, kind, pts, last, depth, d24, d48, approx24, approx48, tempF, readDay }
// with kind 'hourly' (SNOTEL), 'mixed' (hourly for 30 hours, daily before: CDEC, BC) or 'daily'
// (NOAA observers), or { st, missing } with a short reason when there's nothing recent.
async function nearbyStation(st, resort) {
  const H = 3600e3, now = Date.now(), off = stdOffsetOf(resort.tz);
  // A daily value is the end-of-day reading: midnight local standard time as the next day starts.
  const endOfDay = (d, o) => Date.parse(`${addDays(d, 1)}T00:00:00Z`) - o * H;
  const okDepth = (v) => v != null && v >= 0 && v < 600;
  if (st.source === 'snotel') {
    const j = await nearbySnotelHours(st, off);
    if (!j) return { st, missing: "couldn't reach SNOTEL" };
    const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') - off * H;
    const el = (code) => (j[0]?.data || []).find((e) => e.stationElement?.elementCode === code)?.values.filter((v) => v.value != null) || [];
    const pts = el('SNWD').filter((v) => okDepth(v.value)).map((v) => ({ t: toMs(v.date), depth: v.value }));
    const t = el('TOBS').at(-1);
    return nearbyStats(st, 'hourly', pts, t && now - toMs(t.date) < 3 * H ? t.value : null);
  }
  if (st.source === 'cdec' || st.source === 'asws') {
    const data = (await (st.source === 'cdec' ? loadCdec() : loadExtra()))?.stations?.[st.id];
    if (!data) return { st, missing: 'no recent readings' };
    if (data.down) return { st, missing: 'its depth sensor is out' };
    if (!(data.hourly || []).length && !Object.keys(data.daily || {}).length) return { st, missing: "doesn't measure snow depth" };
    // CDEC's times are PST all year; BC's are UTC.
    const o = st.source === 'cdec' ? -8 : 0;
    const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') - o * H;
    const hourly = (data.hourly || []).filter(([, v]) => okDepth(v)).map(([d, v]) => ({ t: toMs(d), depth: v }));
    // Daily readings fill in before the hourly ones start (the file keeps only 30 hours of those).
    const dayOff = st.source === 'cdec' ? -8 : off;
    const firstHour = hourly[0]?.t ?? Infinity;
    const daily = Object.entries(data.daily || {}).filter(([, v]) => okDepth(v))
      .map(([d, v]) => ({ t: endOfDay(d, dayOff), depth: v, day: true }))
      .filter((p) => p.t >= now - 80 * H && p.t < firstHour - 1800e3 && p.t <= now)
      .sort((a, b) => a.t - b.t);
    const temp = data.temp && now - toMs(data.temp[0]) < 3 * H ? data.temp[1] : null;
    return nearbyStats(st, 'mixed', [...daily, ...hourly], temp);
  }
  if (st.source === 'acis') {
    const data = (await loadExtra())?.stations?.[st.id];
    const today = new Date().toLocaleDateString('sv-SE', { timeZone: resort.tz });
    if (!data?.readAt || data.readAt < addDays(today, -3)) return { st, missing: 'no reading in the last 3 days' };
    const pts = Object.entries(data.daily || {}).filter(([, v]) => okDepth(v))
      .map(([d, v]) => ({ t: endOfDay(d, off), depth: v, day: true }))
      .filter((p) => p.t >= now - 100 * H).sort((a, b) => a.t - b.t);
    // New snow by the day it fell, as the observer measured it (read the next morning).
    const fall = data.snowfall || {};
    const a = fall[addDays(data.readAt, -1)], b = fall[addDays(data.readAt, -2)];
    const last = pts.at(-1);
    return {
      st, kind: 'daily', pts, last: last?.t ?? null, depth: last?.depth ?? null,
      d24: a ?? null, d48: a != null && b != null ? a + b : null, tempF: null, readDay: data.readAt,
    };
  }
  if (st.source === 'eccc') return { st, missing: 'Environment Canada posts readings a week or more late' };
  return { st, missing: 'no live readings' };
}

// Depth now, and its change over 24 and 48 hours, from readings oldest first. Hourly readings
// wobble by an inch or so, so they're smoothed over 3 hours (daily ones are left alone).
function nearbyStats(st, kind, raw, tempF) {
  const H = 3600e3;
  const pts = raw.map((p, i) => {
    if (p.day) return p;
    const w = raw.slice(Math.max(0, i - 1), i + 2).filter((x) => !x.day);
    return { t: p.t, depth: w.reduce((s, x) => s + x.depth, 0) / w.length };
  });
  const last = pts.at(-1);
  if (!last || Date.now() - last.t > 3 * 24 * H) return { st, missing: 'no readings in the last 3 days' };
  // The reading nearest a moment: within 3 hours for hourly ones, 12 for daily ones (marked approx).
  const near = (t) => {
    const p = pts.reduce((m, x) => (Math.abs(x.t - t) < Math.abs(m.t - t) ? x : m), pts[0]);
    const gap = Math.abs(p.t - t);
    return gap <= 3 * H || (p.day && gap <= 12 * H) ? p : null;
  };
  const change = (h) => { const p = near(last.t - h * H); return p ? { v: last.depth - p.depth, approx: !!p.day } : null; };
  const c24 = change(24), c48 = change(48);
  return {
    st, kind, pts, last: last.t, depth: last.depth, tempF,
    d24: c24?.v ?? null, d48: c48?.v ?? null, approx24: !!c24?.approx, approx48: !!c48?.approx,
  };
}

// Every station the app knows for a mountain (default first, then the alternates), in parallel.
function nearbyStations(resort, stations) {
  return Promise.all(stations.map((st) => nearbyStation(st, resort).catch((e) => {
    console.warn(`Nearby station ${st.id}`, e);
    return { st, missing: "couldn't load" };
  })));
}
