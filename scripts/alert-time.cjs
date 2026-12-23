#!/usr/bin/env node
// When alerts may go out. GitHub starts scheduled jobs hours late, so the alert workflow is
// started many times a day and each start asks here whether it's time. An evening's alerts go
// out once, on the first start from 5 pm Mountain. If none lands that evening, a start before
// 9 am still sends them, about the ski day that is just beginning instead of the one after it.
//
//   node scripts/alert-time.cjs    # prints go=true or go=false (a workflow step output)
//
// ALERT_FORCE=1 (a run started by hand) sends at any hour. ALERT_NOW sets the clock in tests.

const fs = require('fs');
const path = require('path');

const TZ = 'America/Denver';
const EVENING_FROM = 17, MORNING_UNTIL = 9;
const WEEKEND_UNTIL = 12; // the weekend outlook is still useful on Friday morning
const addDays = (d, n) => new Date(Date.parse(d + 'T12:00:00Z') + n * 86400e3).toISOString().slice(0, 10);

function mountainTime(ms = process.env.ALERT_NOW ? Date.parse(process.env.ALERT_NOW) : Date.now()) {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', {
    timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23',
  }).formatToParts(ms).map((x) => [x.type, x.value]));
  const date = `${p.year}-${p.month}-${p.day}`;
  return { date, hour: +p.hour, dow: new Date(date + 'T12:00:00Z').getUTCDay() };
}

// { evening, today, first }: the evening these alerts belong to, and the first ski day they
// cover (tomorrow in the evening, today after midnight). Null when it isn't time.
function alertSlot(now = mountainTime(), force = !!process.env.ALERT_FORCE) {
  if (now.hour < MORNING_UNTIL) return { evening: addDays(now.date, -1), today: now.date, first: now.date };
  if (now.hour >= EVENING_FROM || force) return { evening: now.date, today: now.date, first: addDays(now.date, 1) };
  return null;
}

// { evening, sat } from Thursday 5 pm to Friday noon, else null.
function weekendSlot(now = mountainTime(), force = !!process.env.ALERT_FORCE_WEEKEND) {
  if (now.dow === 4 && now.hour >= EVENING_FROM) return { evening: now.date, sat: addDays(now.date, 2) };
  if (now.dow === 5 && now.hour < WEEKEND_UNTIL) return { evening: addDays(now.date, -1), sat: addDays(now.date, 1) };
  return force ? { evening: now.date, sat: addDays(now.date, (6 - now.dow + 7) % 7) } : null;
}

// What was already sent: { name: { date: mark } }. The workflow keeps it in the Actions cache.
const STATE_FILE = process.env.ALERT_STATE || path.join(__dirname, '..', 'data', 'alert-state.json');
function loadState() { try { return JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')); } catch { return {}; } }
function saveState(state) {
  fs.mkdirSync(path.dirname(STATE_FILE), { recursive: true });
  fs.writeFileSync(STATE_FILE, JSON.stringify(state) + '\n');
}

// Runs one alert script's work at most once an evening. work(state) returns true when everything
// went out, false when something didn't, and null for "not yet" (stale data), which doesn't count.
// A failure is tried again on later starts, up to MAX_TRIES. Each failed run emails the owner, so
// only the first and the last failure fail the run; the ones between are warnings.
const MAX_TRIES = 3;
async function onceAnEvening(name, evening, record, work) {
  const state = loadState();
  const was = state[name]?.[evening];
  if (record && was === 'sent') return console.log(`Already done for the evening of ${evening}.`);
  if (record && was >= MAX_TRIES) return console.log(`Gave up for the evening of ${evening} after ${was} tries.`);
  let done, error;
  try { done = await work(state); } catch (e) { done = false; error = e; }
  if (error) console.error(error);
  if (!record) { if (error) process.exitCode = 1; return; }
  if (done === null) return;
  const tries = (was || 0) + 1;
  (state[name] ||= {})[evening] = done ? 'sent' : tries;
  saveState(state);
  if (done) return;
  const loud = tries === 1 || tries >= MAX_TRIES;
  console.log(`::${loud ? 'error' : 'warning'}::Try ${tries} of ${MAX_TRIES} this evening did not send everything.`);
  process.exitCode = loud ? 1 : 0;
}

if (require.main === module) console.log(`go=${!!(alertSlot() || weekendSlot())}`);
module.exports = { addDays, mountainTime, alertSlot, weekendSlot, saveState, onceAnEvening };
