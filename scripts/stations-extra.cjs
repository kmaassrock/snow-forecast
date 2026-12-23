// Two more station networks, for mountains with no SNOTEL station nearby:
//
//  asws  British Columbia's Automated Snow Weather Stations (BC Ministry of Water, Land and
//        Resource Stewardship, Open Government Licence – British Columbia). Hourly snow depth
//        (cm), snow water (mm), precipitation since the gauge was last emptied (mm) and air
//        temperature (°C), one CSV per element with a column per station. Times are UTC. The
//        current files hold this water year (from Oct 1); the *_Archive files hold earlier ones.
//  acis  NOAA's daily cooperative weather stations, through the Applied Climate Information
//        System (ACIS, NOAA's Regional Climate Centers). Daily precipitation, new snowfall and
//        snow depth (inches), read once a day, usually in the morning, so a value dated D
//        mostly fell on D-1.
//
// Neither sends CORS headers the browser can rely on, so like California's sensors
// (scripts/cdec.cjs) the build reads them: scripts/upcoming.cjs publishes
// data/stations-extra.json every 3 hours, and scripts/season-normals.cjs keeps past seasons
// in data/stations-extra-history.json.

const { cleanDepth } = require('./cdec.cjs');

const ASWS = 'https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/';
const ACIS = 'https://data.rcc-acis.org/StnData';
const H = 3600e3;
const UA = { 'User-Agent': 'snow-forecast (personal; github.com/kmaassrock/snow-forecast)' };

async function get(url, opts = {}) {
  for (let tries = 1; ; tries++) {
    try {
      const r = await fetch(url, { ...opts, headers: { ...UA, ...(opts.headers || {}) } });
      if (!r.ok) throw new Error(`${r.status} ${url}`);
      return r;
    } catch (e) {
      if (tries >= 3) throw e;
      await new Promise((ok) => setTimeout(ok, 4000 * tries));
    }
  }
}

// "YYYY-MM-DD HH:MM" in UTC <-> ms
const utcMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z');
const utcStamp = (ms) => new Date(ms).toISOString().slice(0, 16).replace('T', ' ');

// One ASWS element for some stations: { id: [{ date: 'YYYY-MM-DD HH:MM' (UTC), value }] }.
// archive: also read the earlier water years (tens of MB, so only the monthly and weekly jobs do).
const aswsCache = {};
async function asws(el, ids, { archive = false } = {}) {
  const files = [...(archive ? [`${el}_Archive.csv`] : []), `${el}.csv`];
  const out = Object.fromEntries(ids.map((id) => [id, []]));
  for (const f of files) {
    aswsCache[f] ??= get(ASWS + f).then((r) => r.text());
    const lines = (await aswsCache[f]).split(/\r?\n/);
    const head = lines[0].split(',').map((h) => h.replace(/"/g, '').trim());
    const cols = ids.map((id) => [id, head.findIndex((h) => h.split(' ')[0] === id)]).filter(([, i]) => i > 0);
    for (let n = 1; n < lines.length; n++) {
      const c = lines[n].split(',');
      if (c.length < 2) continue;
      for (const [id, i] of cols) {
        const v = c[i];
        if (v === '' || v == null || v === 'NA') continue;
        const x = +v;
        if (Number.isFinite(x)) out[id].push({ date: c[0].slice(0, 16), value: x });
      }
    }
  }
  for (const vals of Object.values(out)) vals.sort((a, b) => a.date.localeCompare(b.date));
  return out;
}

// Hourly snow depth in inches, cleaned of spikes the way California's sensors are.
const aswsDepthIn = (vals) => cleanDepth(vals.map((v) => ({ date: v.date, value: v.value / 2.54 })), 8);

// End-of-day values (the last reading of each local day), from hourly UTC readings.
// offset: the resort's standard-time offset from UTC in hours (no daylight saving, like the stations).
function endOfLocalDay(vals, offset) {
  const out = {};
  for (const v of vals) out[utcStamp(utcMs(v.date) + offset * H).slice(0, 10)] = v.value;
  return out;
}

// Daily precipitation (mm) by local date from the cumulative gauge: the change between
// local midnights. The gauge is emptied each fall, so drops (and jumps over 125 mm) are skipped.
function aswsDailyPrecip(vals, offset) {
  const at = {};
  for (const v of vals) {
    const ms = utcMs(v.date) + offset * H; // local standard time
    if (new Date(ms).getUTCHours() === 0) at[new Date(ms).toISOString().slice(0, 10)] = v.value;
  }
  const out = {};
  for (const d of Object.keys(at).sort()) {
    const next = new Date(Date.parse(d) + 864e5).toISOString().slice(0, 10);
    if (at[next] == null) continue;
    const g = at[next] - at[d];
    if (g >= 0 && g <= 125) out[d] = g;
  }
  return out;
}

// ACIS daily data for one station: [{ date, pcpn, snow, snwd }] in inches. "T" (a trace)
// counts as 0, "M" (missing) as null; flags after a number ("0.12A") are dropped.
async function acis(sid, sdate, edate) {
  const r = await get(ACIS, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ sid, sdate, edate, elems: [{ name: 'pcpn' }, { name: 'snow' }, { name: 'snwd' }] }),
  });
  const j = await r.json();
  if (j.error) throw new Error(`ACIS ${sid}: ${j.error}`);
  const num = (v) => (v === 'T' ? 0 : v == null || v === 'M' || v === 'S' ? null : Number.isFinite(parseFloat(v)) ? parseFloat(v) : null);
  return (j.data || []).map(([date, p, s, d]) => ({ date, pcpn: num(p), snow: num(s), snwd: num(d) }));
}

// A reading dated D closes day D-1 (morning observers), the same way CDEC's daily values do.
const dayBefore = (d) => new Date(Date.parse(d + 'T00:00:00Z') - 864e5).toISOString().slice(0, 10);

// Daily precipitation (mm) by the day it mostly fell.
const acisDailyPrecip = (rows) => Object.fromEntries(rows.filter((x) => x.pcpn != null && x.pcpn < 5).map((x) => [dayBefore(x.date), x.pcpn * 25.4]));
// End-of-day snow depth (in) by day.
const acisDepth = (rows) => Object.fromEntries(rows.filter((x) => x.snwd != null).map((x) => [dayBefore(x.date), x.snwd]));

// Standard-time UTC offset (hours) of a resort's time zone.
function stdOffset(tz) {
  const jan = new Date(Date.UTC(new Date().getUTCFullYear(), 0, 15, 12));
  const local = new Date(jan.toLocaleString('en-US', { timeZone: tz }));
  const utc = new Date(jan.toLocaleString('en-US', { timeZone: 'UTC' }));
  return Math.round((local - utc) / H);
}

module.exports = { asws, aswsDepthIn, aswsDailyPrecip, endOfLocalDay, acis, acisDailyPrecip, acisDepth, dayBefore, stdOffset, utcMs, utcStamp };
