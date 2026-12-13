const fs = require('fs');
const B = 'https://cdec.water.ca.gov/dynamicapp/req/JSONDataServlet';
(async () => {
  const out = {};
  for (const [k, q] of Object.entries({
    H: 'Stations=STR,SDF,GNL&SensorNums=2,18&dur_code=H&Start=2026-11-20&End=2026-12-14',
    D: 'Stations=STR,SDF,GNL&SensorNums=2,18&dur_code=D&Start=2026-11-20&End=2026-12-14',
  })) {
    const r = await fetch(`${B}?${q}`);
    out[k] = (await r.json()).filter((v) => v.value > -9000).map((v) => [v.stationId, v.SENSOR_NUM, v.date, v.value]);
  }
  fs.writeFileSync('scratch/cdec-probe4.json', JSON.stringify(out));
})();
