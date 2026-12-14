// Scratch probe: which road-condition feeds answer without a key, and with CORS?
const fs = require('fs');
const O = 'https://kmaassrock.github.io';
const U = [
  ['CA-D3', 'https://cwwp2.dot.ca.gov/data/d3/cc/ccStatusD03.json'],
  ['CA-D9', 'https://cwwp2.dot.ca.gov/data/d9/cc/ccStatusD09.json'],
  ['CA-D10', 'https://cwwp2.dot.ca.gov/data/d10/cc/ccStatusD10.json'],
  ['CA-D8', 'https://cwwp2.dot.ca.gov/data/d8/cc/ccStatusD08.json'],
  ['CA-D7', 'https://cwwp2.dot.ca.gov/data/d7/cc/ccStatusD07.json'],
  ['CA-D6', 'https://cwwp2.dot.ca.gov/data/d6/cc/ccStatusD06.json'],
  ['CA-D2', 'https://cwwp2.dot.ca.gov/data/d2/cc/ccStatusD02.json'],
  ['CA-chart', 'https://cwwp2.dot.ca.gov/documentation/cc/cc-chart.htm'],
  ['CA-cou', 'https://dot.ca.gov/conditions-of-use'],
  ['BC-99', 'https://api.open511.gov.bc.ca/events?format=json&status=ACTIVE&road_name=Highway%2099&limit=100'],
  ['BC-help', 'https://api.open511.gov.bc.ca/help'],
  ['CO-cotrip', 'https://data.cotrip.org/api/v1/roadConditions'],
  ['CO-cotrip2', 'https://data.cotrip.org/api/v1/incidents'],
  ['CO-site', 'https://www.cotrip.org/'],
  ['UT-api', 'https://udottraffic.utah.gov/api/v2/get/mountainpasses'],
  ['UT-ccwp', 'https://cottonwoodcanyons.udot.utah.gov/wp-json/wp/v2/posts?per_page=5'],
  ['UT-ccfeed', 'https://cottonwoodcanyons.udot.utah.gov/feed/'],
  ['UT-ccgen', 'https://cottonwoodcanyons.udot.utah.gov/category/general-alert/feed/'],
  ['UT-ccroad', 'https://cottonwoodcanyons.udot.utah.gov/road-information/'],
  ['WA-rest', 'https://wsdot.wa.gov/Traffic/api/MountainPassConditions/MountainPassConditionsREST.svc/GetMountainPassConditionsAsJson'],
  ['WA-gis', 'https://data.wsdot.wa.gov/arcgis/rest/services/TravelInformation/TravelInfoMtPassReports/FeatureServer/0/query?where=1%3D1&outFields=*&returnGeometry=true&outSR=4326&f=json'],
  ['OR-api', 'https://api.odot.state.or.us/tripcheck/Incidents'],
  ['OR-guide', 'https://www.tripcheck.com/pdfs/TripCheckAPI_Getting_Started_GuideV5.pdf'],
  ['ID-api', 'https://511.idaho.gov/api/v2/get/mountainpasses'],
  ['MT-events', 'https://mt.cdn.iteris-atis.com/geojson/icons/metadata/icons.events.geojson'],
  ['MT-restr', 'https://mt.cdn.iteris-atis.com/geojson/icons/metadata/icons.restrictions.geojson'],
  ['MT-cond', 'https://mt.cdn.iteris-atis.com/kml/mdt_conditions.kml'],
  ['MT-rss', 'https://www.mdt.mt.gov/mdt/rss.aspx'],
  ['WY-closures', 'https://wyoroad.info/highway/conditions/roadclosures.html'],
  ['WY-map', 'https://map.wyoroad.info/'],
];
(async () => {
  const out = {};
  for (const [k, u] of U) {
    const t0 = Date.now();
    try {
      const res = await fetch(u, { headers: { Origin: O, 'User-Agent': 'snow-forecast road probe' }, signal: AbortSignal.timeout(30000) });
      const body = await res.text();
      const h = Object.fromEntries(res.headers);
      out[k] = { url: u, status: res.status, ms: Date.now() - t0, type: h['content-type'], acao: h['access-control-allow-origin'] || null, len: body.length, head: body.slice(0, 2500) };
      fs.writeFileSync(`scratch/roads/${k}.txt`, body.slice(0, 400000));
    } catch (e) { out[k] = { url: u, error: String(e) }; }
    console.log(k, out[k].status || out[k].error, out[k].acao, out[k].len);
  }
  fs.writeFileSync('scratch/roads-probe.json', JSON.stringify(out, null, 1));
})();
