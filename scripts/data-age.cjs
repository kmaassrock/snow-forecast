#!/usr/bin/env node
// Whether the site's forecasts are due for a rebuild. GitHub drops or delays many scheduled
// starts, so deploy.yml asks for a rebuild every half hour and this skips those that come too soon.
//
//   node scripts/data-age.cjs    # prints go=true or go=false (a workflow step output)

const SITE = (process.env.SITE_URL || 'https://kmaassrock.github.io/snow-forecast/').replace(/\/?$/, '/');
const MIN_AGE_H = 2.5; // aims for every 3 hours, which also stays inside the weather service's daily limit

async function dataDue() {
  let age = Infinity; // no readable forecast file: rebuild
  try {
    const r = await fetch(`${SITE}data/upcoming.json?t=${Date.now()}`, { cache: 'no-store', signal: AbortSignal.timeout(30e3) });
    const ms = Date.parse((await r.json()).generated);
    if (Number.isFinite(ms)) age = (Date.now() - ms) / 3600e3;
  } catch (e) { console.error(`Could not read the published forecasts: ${e.message}`); }
  console.error(`Published forecasts are ${age.toFixed(1)} h old.`);
  return age >= MIN_AGE_H;
}

if (require.main === module) dataDue().then((due) => console.log(`go=${due}`));
module.exports = { dataDue };
