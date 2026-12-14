#!/usr/bin/env node
// Writes the mountain list the iPhone app reads: data/resorts.json (served with the site,
// so new mountains show up without an app update) and ios/Shared/resorts.json (bundled in
// the app, used until the first download). Run by the deploy and iPhone app workflows.
const fs = require('fs');
const path = require('path');
const { RESORTS } = require('../resorts.js');

const list = RESORTS.map(({ id, name, region, state, lat, lon, tz }) => ({ id, name, region, state, lat, lon, tz }));
const json = JSON.stringify(list) + '\n';
for (const f of ['data/resorts.json', 'ios/Shared/resorts.json']) {
  const out = path.join(__dirname, '..', f);
  if (fs.existsSync(path.dirname(out))) fs.writeFileSync(out, json);
}
console.log(`${list.length} mountains`);
