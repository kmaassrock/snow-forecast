// California's state snow sensors (CDEC, the Department of Water Resources' California Data
// Exchange Center), for California mountains with no SNOTEL station nearby. The state publishes
// the readings free as public data; they are provisional and can be revised. CDEC sends no CORS
// header, so browsers can't read it: the 3-hourly build (scripts/upcoming.cjs) reads it and
// publishes data/cdec.json, and the monthly job (scripts/season-normals.cjs) keeps past seasons
// in data/cdec-history.json. CDEC times are Pacific Standard Time all year.
//
// Sensors: 18 snow depth (in), 3 snow water (in), 2 precipitation since Oct 1 (in), 4 air temp (°F).

const API = 'https://cdec.water.ca.gov/dynamicapp/req/JSONDataServlet';
const PST = -8;

// "2026-12-5 0:00" -> "2026-12-05 00:00"
function stamp(s) {
  const m = /^(\d{4})-(\d{1,2})-(\d{1,2}) (\d{1,2}):(\d{2})/.exec(s || '');
  return m && `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')} ${m[4].padStart(2, '0')}:${m[5]}`;
}
const toMs = (s) => Date.parse(s.replace(' ', 'T') + ':00Z') - PST * 3600e3;
const pstDay = (ms) => new Date(ms + PST * 3600e3).toISOString().slice(0, 10);

// { stationId: { sensorNum: [{ date: 'YYYY-MM-DD HH:MM', value }] } }, missing readings dropped.
async function cdec(ids, sensors, dur, start, end) {
  const out = {};
  for (let i = 0; i < ids.length; i += 10) {
    const q = `Stations=${ids.slice(i, i + 10).join(',')}&SensorNums=${sensors.join(',')}&dur_code=${dur}&Start=${start}&End=${end}`;
    let rows;
    for (let tries = 1; ; tries++) {
      try {
        const r = await fetch(`${API}?${q}`);
        if (!r.ok) throw new Error(`CDEC ${r.status}`);
        rows = await r.json();
        break;
      } catch (e) {
        if (tries >= 3) throw e;
        await new Promise((ok) => setTimeout(ok, 3000 * tries));
      }
    }
    for (const v of rows) {
      const date = stamp(v.date);
      if (!date || v.value == null || v.value <= -9000) continue;
      ((out[v.stationId] ||= {})[v.SENSOR_NUM] ||= []).push({ date, value: v.value });
    }
  }
  for (const s of Object.values(out)) for (const vals of Object.values(s)) vals.sort((a, b) => a.date.localeCompare(b.date));
  return out;
}

// Depth sensors here throw spikes (156" in a 39" snowpack, 2,880") and read negative when they
// fail. maxStep is the most depth can change between readings (inches): a reading further than
// that from the last good one counts only once the next two readings agree with it, so a lone
// spike at the end of the record is dropped too. Negative readings are dropped. Then each reading
// becomes the median of itself and two neighbors either side, which smooths the inch-or-two jitter.
function cleanDepth(vals, maxStep) {
  const ok = vals.filter((v) => v.value >= 0 && v.value <= 400);
  if (!ok.length) return [];
  const sorted = ok.slice(0, 5).map((v) => v.value).sort((a, b) => a - b);
  let ref = sorted[Math.floor(sorted.length / 2)];
  const kept = [];
  for (let i = 0; i < ok.length; i++) {
    const v = ok[i].value;
    const agrees = (j) => ok[j] && Math.abs(ok[j].value - v) <= 3;
    if (Math.abs(v - ref) <= maxStep || (agrees(i + 1) && agrees(i + 2))) { kept.push(ok[i]); ref = v; }
  }
  return kept.map((v, i) => {
    const w = kept.slice(Math.max(0, i - 2), i + 3).map((x) => x.value).sort((a, b) => a - b);
    return { date: v.date, value: w[Math.floor(w.length / 2)] };
  });
}

// A depth sensor that read negative for over a third of its last n readings is out of order
// right now (Mammoth Pass's reads -183"). For live readings only: past seasons stay usable.
// Keep n short (48 hours, or 6 days) so a repaired sensor counts as working again soon.
const sensorOut = (vals, n = 48) => {
  const recent = vals.slice(-n);
  return recent.length > 0 && recent.filter((v) => v.value < 0).length > recent.length / 3;
};

// A daily reading is the one taken at midnight as the day starts, so it closes the day before.
// The site reads daily depth as end-of-day, so file each reading under the previous day.
const endOfDay = (vals) => vals.map((v) => {
  const d = new Date(`${v.date.slice(0, 10)}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return { date: d.toISOString().slice(0, 10), value: v.value };
});

module.exports = { cdec, cleanDepth, sensorOut, endOfDay, toMs, pstDay, PST };
