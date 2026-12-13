const fs = require('fs');
const ids = ['STR','GIN','HNT','TMR','KSP','GNL','REL','AGP','GEM','DPO','MHP','SDF','PET'];
const B = 'https://cdec.water.ca.gov/dynamicapp/req/JSONDataServlet';
const get = async (q) => { const r = await fetch(`${B}?${q}`); if (!r.ok) throw new Error(r.status); return r.json(); };
(async () => {
  const out = { daily: {}, hourly: {}, sample: {} };
  for (const id of ids) {
    try {
      const d = await get(`Stations=${id}&SensorNums=2,3,18&dur_code=D&Start=2022-10-01&End=2026-12-14`);
      for (const v of d) {
        const k = `${id}:${v.SENSOR_NUM}`;
        const s = (out.daily[k] ||= { n: 0, ok: 0, first: null, last: null, lastVal: null, units: v.units });
        s.n++;
        if (v.value != null && v.value > -9000) { s.ok++; s.first ??= v.date; s.last = v.date; s.lastVal = v.value; }
      }
      const h = await get(`Stations=${id}&SensorNums=18,4,30&dur_code=H&Start=2026-12-10&End=2026-12-15`);
      for (const v of h) {
        const k = `${id}:${v.SENSOR_NUM}`;
        const s = (out.hourly[k] ||= { n: 0, ok: 0, last: null, lastVal: null, vals: [] });
        s.n++;
        if (v.value != null && v.value > -9000) { s.ok++; s.last = v.date; s.lastVal = v.value; }
        if (v.SENSOR_NUM === 18) s.vals.push(v.value);
      }
      out.sample[id] = h[0];
    } catch (e) { out.daily[id] = { error: e.message }; }
  }
  fs.writeFileSync('scratch/cdec-probe3.json', JSON.stringify(out, null, 1));
})();
