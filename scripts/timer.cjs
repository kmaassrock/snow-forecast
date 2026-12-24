#!/usr/bin/env node
// One tick of the site's own timer (.github/workflows/timer.yml): starts whichever jobs are due,
// then queues the next tick. GitHub's schedule can't be relied on: asked for a start every half
// hour, it gave one about every 7 hours.
//
// The wait between ticks is the "timer" environment's wait timer (repository Settings >
// Environments), which holds a job without using a runner. If that isn't set up, ticks would
// follow each other without a pause, so a run that didn't wait never queues another.

const { alertSlot, weekendSlot } = require('./alert-time.cjs');
const { dataDue } = require('./data-age.cjs');
const { scoreDue } = require('./score-due.cjs');

const MIN_WAIT_MIN = 10;
const API = `${process.env.GITHUB_API_URL}/repos/${process.env.GITHUB_REPOSITORY}/actions`;

async function api(path, body) {
  const res = await fetch(`${API}/${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { Authorization: `Bearer ${process.env.GITHUB_TOKEN}`, Accept: 'application/vnd.github+json', 'User-Agent': 'snow-forecast-timer' },
    body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(30e3),
  });
  if (!res.ok) throw new Error(`GitHub ${res.status} for ${path}: ${(await res.text()).slice(0, 200)}`);
  return res.status === 204 ? null : res.json().catch(() => null);
}
const start = (workflow, inputs = {}) => api(`workflows/${workflow}/dispatches`, { ref: 'main', inputs });

async function main() {
  const run = await api(`runs/${process.env.GITHUB_RUN_ID}`);
  const waited = (Date.now() - Date.parse(run.created_at)) / 60e3;
  // The next tick first, so nothing below can stop the timer.
  if (waited >= MIN_WAIT_MIN) await start('timer.yml');
  else console.log(`::warning::This run waited ${waited.toFixed(1)} min, so the next one isn't queued. Set the "timer" environment's wait timer to 20 minutes.`);

  const due = [
    ['deploy.yml', await dataDue()],
    ['verify.yml', scoreDue()],
    ['powder-alerts.yml', !!(alertSlot() || weekendSlot()), { timer: 'true' }], // it sends once an evening, whatever starts it
  ];
  for (const [workflow, isDue, inputs] of due) {
    if (!isDue) continue;
    try {
      await start(workflow, inputs);
      console.log(`Started ${workflow}`);
    } catch (e) { console.log(`::warning::${e.message}; the next tick tries again`); }
  }
}
main().catch((e) => { console.error(e); process.exit(1); });
