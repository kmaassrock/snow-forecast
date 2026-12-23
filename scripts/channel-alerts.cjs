#!/usr/bin/env node
// Public per-resort powder alerts on ntfy (topics in alert-topics.js; subscribe from
// the site's Alerts page). Runs every evening after scripts/alerts.cjs.
//
// Reads the published data/upcoming.json (the same forecast as the Upcoming Snow page)
// and, for each resort and size channel (4", 8", 12"), alerts when a ski day in the
// next 3 reaches that size. At most two alerts per powder day per channel: a heads-up
// the first evening it shows up, and a final call the evening before.
// Remembers what it sent in ALERT_STATE (default data/alert-state.json; the workflow
// keeps it in the Actions cache, not the repo).
//
//   SITE_URL=https://you.github.io/snow/ node scripts/channel-alerts.cjs           # dry run
//   SEND=1 SITE_URL=https://you.github.io/snow/ node scripts/channel-alerts.cjs    # send

const { RESORTS } = require('../resorts.js');
const { ALERT_TIERS, alertTopic } = require('../alert-topics.js');
const { publishAll } = require('./ntfy.cjs');
const { addDays, alertSlot, loadState, saveState } = require('./alert-time.cjs');

const SITE = (process.env.SITE_URL || 'https://kmaassrock.github.io/snow-forecast/').replace(/\/?$/, '/');
const PRIORITY = { 4: 3, 8: 4, 12: 4 }; // ntfy: 3 default, 4 high (subscribers can filter)
const weekday = (d) => new Date(d + 'T12:00:00Z').toLocaleDateString('en-US', { weekday: 'short', timeZone: 'UTC' });
const fmt = (x) => `${x < 1 ? x.toFixed(1) : Math.round(x)}"`;
// A ski day's whole snow: what's still coming plus what fell since 4 pm the day before.
const whole = (d) => d.snow + (d.fell || 0);

(async () => {
  const slot = alertSlot();
  if (!slot) return console.log('Not alert time.');
  const state = loadState();
  const send = !!process.env.SEND;
  const evenings = (state.channels ||= {});
  if (send && evenings[slot.evening]) return console.log(`Already done for the evening of ${slot.evening}.`);
  const r = await fetch(`${SITE}data/upcoming.json`, { cache: 'no-store' });
  if (!r.ok) throw new Error(`upcoming.json ${r.status}`);
  const up = await r.json();
  // GitHub often skips the 3-hourly site rebuild, so the list can be hours old. Past 12 h,
  // skip this run with a warning instead of failing (a failure emails the owner every time).
  if (Date.now() - Date.parse(up.generated) > 12 * 3600e3) {
    console.log(`::warning::upcoming.json is stale (${up.generated}); skipping channel alerts this run`);
    return;
  }

  const due = [];
  for (const resort of RESORTS) {
    const e = up.resorts?.[resort.id];
    if (!e?.days || e.stale) continue;
    // Tomorrow, or today when the job only got to run after midnight.
    const next = slot.first;
    const nextName = next === slot.today ? 'today' : 'tomorrow';
    const by9 = (d) => d.n ?? (d.date === addDays(e.todayStr, 1) ? e.tomorrowBy9 : 0);
    const next3 = e.days.filter((d) => d.date >= next).slice(0, 3).map((d) => ({ ...d, snow: whole(d) }));
    for (const tier of ALERT_TIERS) {
      const topic = alertTopic(resort.id, tier);
      const seen = (state[topic] ||= {});
      const hits = next3.filter((d) => d.snow >= tier);
      if (!hits.length) continue;
      // New powder day on this channel, or the next morning's powder day without its final call yet.
      const fresh = hits.filter((d) => !seen[d.date]);
      const finalCall = hits.find((d) => d.date === next && seen[d.date] !== 'eve');
      if (!fresh.length && !finalCall) continue;

      const parts = next3.filter((d) => d.snow >= 0.5).map((d) =>
        `${weekday(d.date)} ${fmt(d.snow)}${d.date === next && by9(d) >= 0.5 ? ` (${fmt(by9(d))} by 9 am)` : ''}`);
      const total = next3.reduce((s, d) => s + d.snow, 0);
      const big = hits.reduce((a, b) => (b.snow > a.snow ? b : a));
      const msg = {
        topic,
        title: `❄️ ${resort.name}: ${fmt(big.snow)} ${big.date === next ? nextName : weekday(big.date)}`,
        message: `${parts.join(' · ')}\nNext 3 days: ${fmt(total)}${finalCall ? '' : ' (heads-up, forecasts can change)'}`,
        tags: ['snowflake'],
        priority: PRIORITY[tier] || 3,
        click: `${SITE}#${resort.id}`,
      };
      console.log(`${topic}: ${msg.title} | ${msg.message.replace('\n', ' | ')}`);
      due.push({ name: topic, msg, seen, hits, next, finalCall: !!finalCall });
    }
  }
  // Final calls first: a heads-up that doesn't get out is tried again tomorrow, a final call isn't.
  due.sort((a, b) => b.finalCall - a.finalCall);
  let sent = 0;
  if (send) {
    sent = await publishAll(due, ({ seen, hits, next }) => {
      for (const d of hits) seen[d.date] = d.date === next ? 'eve' : seen[d.date] || 'first';
      saveState(state); // after every send, so a failure later doesn't repeat this one
    });
  }
  // Forget days that have passed.
  for (const t of Object.keys(state)) {
    for (const d of Object.keys(state[t])) if (d < addDays(new Date().toISOString().slice(0, 10), -2)) delete state[t][d];
    if (!Object.keys(state[t]).length) delete state[t];
  }
  // Anything unsent leaves the evening open, so a later start that night tries it again.
  if (send && sent === due.length) (state.channels ||= {})[slot.evening] = 'sent';
  if (send) saveState(state);
  console.log(send ? `Sent ${sent} channel alerts.` : '(dry run; set SEND=1 to send)');
})().catch((e) => { console.error(e); process.exit(1); });
