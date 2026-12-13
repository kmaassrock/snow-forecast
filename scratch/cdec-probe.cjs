const fs = require('fs');
const urls = {
  search: 'https://cdec.water.ca.gov/dynamicapp/staSearch?sta=&sensor_chk=on&sensor=18&dur_chk=on&dur=D&active_chk=on&active=Y&display=sta',
  search2: 'https://cdec.water.ca.gov/dynamicapp/staSearch?sensor_chk=on&sensor=18&active_chk=on&active=Y',
  json: 'https://cdec.water.ca.gov/dynamicapp/req/JSONDataServlet?Stations=MHP&SensorNums=18,3,82&dur_code=D&Start=2026-12-01&End=2026-12-13',
  meta: 'https://cdec.water.ca.gov/dynamicapp/staMeta?station_id=MHP',
  dataset: 'https://data.ca.gov/api/3/action/package_show?id=california-snow-data',
};
(async () => {
  const out = {};
  for (const [k, u] of Object.entries(urls)) {
    try { const r = await fetch(u); const t = await r.text(); out[k] = { status: r.status, len: t.length, head: t.slice(0, 3000) }; fs.writeFileSync(`scratch/cdec-${k}.txt`, t); }
    catch (e) { out[k] = { err: e.message }; }
  }
  console.log(JSON.stringify(out, null, 1).slice(0, 20000));
})();
