#!/usr/bin/env node
// Checks each mountain's forecast and sends a phone notification through
// ntfy (https://ntfy.sh) when a powder day is coming. Sends once an evening (scripts/alert-time.cjs).
//
//   NTFY_TOPIC=your-secret-topic node scripts/alerts.cjs
//
// Without NTFY_TOPIC it only prints what it would send.
// ALERT_RESORTS picks the mountains to watch (default: purgatory), e.g. purgatory,wolf-creek.
// Add an amount to alert for a mountain only when a day in the next 3 gets at least that many
// inches, e.g. purgatory:6,wolf-creek:10 (entries without one use the thresholds below).
// Optional: SITE_URL=https://you.github.io/snow/

const fs = require('fs');
const path = require('path');
const { RESORTS, DEFAULT_RESORT } = require('../resorts.js');
const { getForecast } = require('../core.js');
const { alertSlot, loadState, saveState } = require('./alert-time.cjs');
const { publish } = require('./ntfy.cjs');

const OVERNIGHT_IN = +(process.env.OVERNIGHT_IN || 4); // snow by 9 am tomorrow
const DAY_IN = +(process.env.DAY_IN || 6); // any single ski day in the next 3
const STORM_IN = +(process.env.STORM_IN || 12); // 3-day total

const fmt = (x) => `${x < 1 ? x.toFixed(1) : Math.round(x)}"`;
const weekday = (d) => new Date(d + 'T12:00:00Z').toLocaleDateString('en-US', { weekday: 'short', timeZone: 'UTC' });

// "purgatory:6, wolf-creek" -> [{ id: 'purgatory', dayIn: 6 }, { id: 'wolf-creek', dayIn: null }]
function parseAlertResorts(str) {
  return str.split(',').map((s) => s.trim()).filter(Boolean).map((entry) => {
    const [id, amount] = entry.split(':').map((s) => s.trim());
    const n = amount === undefined || amount === '' ? NaN : Number(amount);
    if (amount !== undefined && !(n > 0)) console.error(`ALERT_RESORTS: "${entry}" has no usable amount; using the default thresholds`);
    return { id, dayIn: n > 0 ? n : null };
  });
}

// The alert line for one mountain's next 3 ski days, or null. With dayIn (an amount picked in
// ALERT_RESORTS) only a day reaching it counts; otherwise the default thresholds apply.
function alertLine(name, next3, dayIn = null) {
  const total = next3.reduce((s, d) => s + d.snow, 0);
  const hit = dayIn != null
    ? next3.some((d) => d.snow >= dayIn)
    : next3.some((d, i) => d.snow >= DAY_IN || (i === 0 && d.overnight >= OVERNIGHT_IN)) || total >= STORM_IN;
  if (!hit) return null;
  const days = next3.filter((d) => d.snow >= 0.5).map((d) => `${weekday(d.date)} ${fmt(d.snow)} (${fmt(d.overnight)} by 9am)`);
  return `${name}: ${days.join(', ')}; 3-day ${fmt(total)}`;
}

async function check(resort, calib, leadBias, dayIn, first) {
  // Retry network hiccups so a blip on the build server doesn't skip an alert.
  let f;
  for (let i = 1; !f; i++) {
    try { f = await getForecast(resort, resort.elevations.mid, calib, { leadBias }); } catch (e) {
      if (i >= 3) throw e;
      await new Promise((ok) => setTimeout(ok, 3000 * i));
    }
  }
  // The 3 ski days from tomorrow, or from today when the job only got to run after midnight.
  const next3 = f.days.filter((d) => d.date >= first).slice(0, 3);
  return alertLine(resort.name, next3, dayIn);
}

async function main() {
  const slot = alertSlot();
  if (!slot) return console.log('Not alert time.');
  const state = loadState();
  const sent = (state.private ||= {});
  if (sent[slot.evening]) return console.log(`Already done for the evening of ${slot.evening}.`);
  const done = () => { if (process.env.NTFY_TOPIC) { sent[slot.evening] = 'sent'; saveState(state); } };
  const calibration = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'data', 'calibration.json'), 'utf8'));
  let leadBias = null;
  try { leadBias = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'data', 'lead-bias.json'), 'utf8')); } catch {}
  const wanted = parseAlertResorts(process.env.ALERT_RESORTS || DEFAULT_RESORT);
  const dayIn = Object.fromEntries(wanted.map((w) => [w.id, w.dayIn]));
  const resorts = RESORTS.filter((r) => r.id in dayIn);

  const lines = [];
  let failed = 0;
  for (const r of resorts) {
    try {
      const line = await check(r, calibration.resorts[r.id], leadBias, dayIn[r.id], slot.first);
      console.log(`${r.name}: ${line ? 'ALERT' : 'no alert'}`);
      if (line) lines.push(line);
    } catch (e) {
      failed++;
      console.error(`${r.name}: forecast failed`, e.message);
    }
  }
  if (!lines.length) {
    if (!failed) done(); // with a failed forecast, a later start tries again
    return console.log('Nothing to send.');
  }

  const msg = {
    title: '❄️ Powder alert',
    message: lines.join('\n'),
    tags: ['snowflake'],
    priority: 4,
  };
  const site = process.env.SITE_URL;
  if (site) msg.click = resorts.length === 1 ? `${site}#${resorts[0].id}` : site;
  console.log(msg.message);

  const topic = process.env.NTFY_TOPIC;
  if (!topic) return console.log('(NTFY_TOPIC not set; not sent)');
  await publish({ topic, ...msg });
  done();
  console.log('Sent.');
}

if (require.main === module) main().catch((e) => { console.error(e); process.exit(1); });
module.exports = { parseAlertResorts, alertLine };
