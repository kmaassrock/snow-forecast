// Lists every downhill area in the new states with its size, to review the filter.
const fs = require('fs');
const geo = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const want = ['US-WA', 'US-OR', 'US-ID', 'US-MT', 'US-WY', 'US-NV', 'US-AK'];
for (const f of geo.features) {
  const p = f.properties;
  const place = (p.places || []).find((x) => want.includes(x.iso3166_2));
  if (!place || !(p.activities || []).includes('downhill')) continue;
  const s = p.statistics || {};
  const runs = Object.values(s.runs?.byActivity?.downhill?.byDifficulty || {}).reduce((n, x) => n + (x.count || 0), 0);
  console.log([place.iso3166_2, p.status, JSON.stringify(p.name), runs, Math.round((s.maxElevation || 0) - (s.minElevation || 0)), (p.websites || [])[0] || ''].join('\t'));
}
