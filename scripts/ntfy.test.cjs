// Runs the real alert scripts against a fake site and a fake ntfy on this machine, so
// nothing reaches the public channels:  node --test scripts/ntfy.test.cjs
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');
const { RESORTS } = require('../resorts.js');

// Thursday 6 pm Mountain, unless a test sets another clock.
const THU_6PM = '2026-12-25T01:00:00Z';
const today = '2026-12-24';
const day = (n) => new Date(Date.parse(today + 'T12:00:00Z') + n * 86400e3).toISOString().slice(0, 10);
const [A, B, C] = RESORTS.map((r) => r.id);
const topic = (id) => `snowfc-c3b361-${id}-4in`;
const limited = (code) => [429, { code, http: 429, error: 'limit reached' }];

// Snow by days from today, e.g. { 1: 5 } = 5" tomorrow.
const forecast = (snow) => ({
  todayStr: today,
  days: Array.from({ length: 9 }, (_, i) => ({ date: day(i), snow: snow[i] || 0 })),
});

// answer(topic, nth try for that topic) -> [status, body, headers], or nothing to accept it.
async function run(script, resorts, answer, { state, env = {} } = {}) {
  const got = [];
  const tries = {};
  const server = http.createServer((req, res) => {
    if (req.method === 'GET') return res.end(JSON.stringify({ generated: new Date().toISOString(), resorts }));
    let body = '';
    req.on('data', (c) => { body += c; }).on('end', () => {
      const t = JSON.parse(body).topic;
      tries[t] = (tries[t] || 0) + 1;
      const [status, json, headers] = answer(t, tries[t]) || [200, {}];
      if (status === 200) got.push(t);
      res.writeHead(status, headers).end(JSON.stringify(json));
    });
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  const url = `http://127.0.0.1:${server.address().port}/`;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'alerts-'));
  const file = path.join(dir, 'state.json');
  if (state) fs.writeFileSync(file, JSON.stringify(state));
  const child = spawn(process.execPath, [path.join(__dirname, script)], {
    env: { PATH: process.env.PATH, SEND: '1', SITE_URL: url, NTFY_URL: url, ALERT_STATE: file, ALERT_NOW: THU_6PM, ...env },
  });
  let log = '';
  child.stdout.on('data', (c) => { log += c; });
  child.stderr.on('data', (c) => { log += c; });
  const code = await new Promise((ok) => child.on('close', ok));
  server.close();
  const saved = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
  fs.rmSync(dir, { recursive: true });
  return { got, tries, code, log, saved };
}

const three = { [A]: forecast({ 1: 5 }), [B]: forecast({ 1: 5 }), [C]: forecast({ 1: 5 }) };

test('a refused alert does not stop the others, is not recorded, and fails the run', async () => {
  const r = await run('channel-alerts.cjs', three, (t) => t === topic(B) && [500, { error: 'no' }]);
  assert.deepStrictEqual(r.got, [topic(A), topic(C)]);
  assert.deepStrictEqual(Object.keys(r.saved), [topic(A), topic(C), 'channels']);
  assert.strictEqual(r.saved.channels[today], 1); // one try used, not done
  assert.strictEqual(r.code, 1);
  assert.match(r.log, new RegExp(`::error::1 of 3 alerts not sent: ${topic(B)}`));
});

test('an unsent alert goes out on the next run, and sent ones do not repeat', async () => {
  const first = await run('channel-alerts.cjs', three, (t) => t === topic(B) && [500, {}]);
  const next = await run('channel-alerts.cjs', three, () => null, { state: first.saved });
  assert.deepStrictEqual(next.got, [topic(B)]);
  assert.strictEqual(next.code, 0);
});

test('waits as long as Retry-After says, then sends', async () => {
  const at = [];
  const r = await run('channel-alerts.cjs', three, (t, n) => {
    if (t !== topic(B)) return null;
    at.push(Date.now());
    return n === 1 && [...limited(42911), { 'Retry-After': '2' }];
  });
  assert.deepStrictEqual(r.got, [topic(A), topic(B), topic(C)]);
  assert.ok(at[1] - at[0] >= 2000);
  assert.strictEqual(r.code, 0);
});

test('a topic that stays rate limited is given up on after 5 tries, and the rest go out', async () => {
  const r = await run('channel-alerts.cjs', three, (t) => t === topic(A) && [...limited(42911), { 'Retry-After': '1' }]);
  assert.strictEqual(r.tries[topic(A)], 5);
  assert.deepStrictEqual(r.got, [topic(B), topic(C)]);
  assert.strictEqual(r.code, 1);
});

test('stops at the daily limit, with final calls sent before heads-ups', async () => {
  const mixed = { [A]: forecast({ 3: 5 }), [B]: forecast({ 1: 5 }), [C]: forecast({ 1: 5 }) };
  // B already had its heads-up, so tonight is its final call; C is new but also for tomorrow.
  const r = await run('channel-alerts.cjs', mixed, (t) => t === topic(C) && limited(42908), { state: { [topic(B)]: { [day(1)]: 'first' } } });
  assert.deepStrictEqual(r.got, [topic(B)]);
  assert.strictEqual(r.tries[topic(A)], undefined);
  assert.strictEqual(r.saved[topic(B)][day(1)], 'eve');
  assert.match(r.log, /::error::2 of 3 alerts not sent/);
  assert.strictEqual(r.code, 1);
});

test('gives up instead of waiting past the time limit', async () => {
  const r = await run('channel-alerts.cjs', three, (t) => t === topic(B) && [...limited(42911), { 'Retry-After': '60' }], { env: { NTFY_WAIT_MIN: '0.1' } });
  assert.deepStrictEqual(r.got, [topic(A)]);
  assert.match(r.log, /::error::2 of 3 alerts not sent/);
  assert.strictEqual(r.code, 1);
});

test('weekend alerts: a refused region does not stop the rest, and the private topic stays out of the log', async () => {
  const all = Object.fromEntries(RESORTS.map((r) => [r.id, forecast({ 1: 3, 2: 3, 3: 3, 4: 3, 5: 3, 6: 3, 7: 3 })]));
  const r = await run('weekend-alert.cjs', all, (t) => (t.endsWith('-ut') || t === 'secret-topic') && [500, { error: 'no' }], { env: { NTFY_TOPIC: 'secret-topic' } });
  assert.strictEqual(r.got.length, 9);
  assert.ok(r.got.includes('snowfc-c3b361-weekend-all'));
  assert.strictEqual(r.code, 1);
  assert.match(r.log, /::error::2 of 11 alerts not sent/);
  assert.ok(!r.log.includes('secret-topic'));
});

// ---------- when alerts go out (scripts/alert-time.cjs) ----------

const { mountainTime, alertSlot, weekendSlot } = require('./alert-time.cjs');
const slotAt = (iso) => alertSlot(mountainTime(Date.parse(iso)), false);
const weekendAt = (iso) => weekendSlot(mountainTime(Date.parse(iso)), false);

test('alerts wait for 5 pm Mountain, and after midnight still count for that evening', () => {
  assert.strictEqual(slotAt('2026-12-24T23:59:00Z'), null); // 4:59 pm
  assert.deepStrictEqual(slotAt('2026-12-25T00:00:00Z'), { evening: '2026-12-24', today: '2026-12-24', first: '2026-12-25' });
  assert.deepStrictEqual(slotAt('2026-12-25T07:30:00Z'), { evening: '2026-12-24', today: '2026-12-25', first: '2026-12-25' });
  assert.strictEqual(slotAt('2026-12-25T16:00:00Z'), null); // 9 am
  assert.strictEqual(slotAt('2027-07-01T22:59:00Z'), null); // 4:59 pm in summer time
  assert.ok(slotAt('2027-07-01T23:00:00Z'));
});

test('the weekend outlook runs Thursday 5 pm to Friday noon, for the coming Saturday', () => {
  assert.strictEqual(weekendAt('2026-12-24T23:00:00Z'), null);
  for (const t of ['2026-12-25T01:00:00Z', '2026-12-25T08:00:00Z', '2026-12-25T18:59:00Z']) {
    assert.deepStrictEqual(weekendAt(t), { evening: '2026-12-24', sat: '2026-12-26' });
  }
  assert.strictEqual(weekendAt('2026-12-25T19:00:00Z'), null);
});

test('a run after midnight sends the powder due that same morning, called today', async () => {
  const late = { ALERT_NOW: '2026-12-25T08:00:00Z' }; // Friday 1 am
  for (const todayStr of [today, day(1)]) { // forecast file built before or after midnight
    const f = { ...forecast({ 1: 5 }), todayStr };
    if (todayStr === day(1)) f.days = f.days.slice(1).map((d, i) => (i ? d : { ...d, snow: 2, fell: 3 }));
    const r = await run('channel-alerts.cjs', { [A]: f }, () => null, { env: late });
    assert.deepStrictEqual(r.got, [topic(A)]);
    assert.match(r.log, /5" today/);
  }
});

test('an evening is sent once: a second start stops, and the next evening sends again', async () => {
  const first = await run('channel-alerts.cjs', { [A]: forecast({ 2: 5 }) }, () => null);
  assert.deepStrictEqual(first.got, [topic(A)]);
  const bigger = { [A]: forecast({ 1: 9, 2: 5 }) };
  const again = await run('channel-alerts.cjs', bigger, () => null, { state: first.saved, env: { ALERT_NOW: '2026-12-25T09:00:00Z' } });
  assert.deepStrictEqual(again.got, []);
  const next = await run('channel-alerts.cjs', bigger, () => null, { state: first.saved, env: { ALERT_NOW: '2026-12-26T01:00:00Z' } });
  assert.deepStrictEqual(next.got, [topic(A)]); // Saturday's final call
  assert.match(next.log, /tomorrow/);
});

test('a channel that keeps being refused is tried 3 times an evening, and fails only 2 runs', async () => {
  const codes = [];
  let state, tried = 0;
  for (let i = 0; i < 5; i++) {
    const r = await run('channel-alerts.cjs', three, (t) => t === topic(B) && [500, {}], { state });
    codes.push(r.code);
    tried += r.tries[topic(B)] || 0;
    state = r.saved;
  }
  assert.deepStrictEqual(codes, [1, 0, 1, 0, 0]);
  assert.strictEqual(tried, 3);
  const next = await run('channel-alerts.cjs', { [B]: forecast({ 2: 5 }) }, () => null, { state, env: { ALERT_NOW: '2026-12-26T01:00:00Z' } });
  assert.deepStrictEqual(next.got, [topic(B)]); // a new evening starts afresh
});

test('nothing is sent in the daytime', async () => {
  const r = await run('channel-alerts.cjs', three, () => null, { env: { ALERT_NOW: '2026-12-24T20:00:00Z' } });
  assert.deepStrictEqual(r.got, []);
});

test('weekend outlook: a retry sends only the regions that were refused', async () => {
  const all = Object.fromEntries(RESORTS.map((r) => [r.id, forecast({ 1: 3, 2: 3, 3: 3 })]));
  const first = await run('weekend-alert.cjs', all, (t) => t.endsWith('-ut') && [500, {}]);
  const next = await run('weekend-alert.cjs', all, () => null, { state: first.saved, env: { ALERT_NOW: '2026-12-25T15:00:00Z' } });
  assert.deepStrictEqual(next.got, ['snowfc-c3b361-weekend-ut']);
});

test('your own alert: covers this morning after midnight, once', async () => {
  // A stand-in weather service: 1 mm of snow water an hour on the 24 hours to 4 pm on Dec 25.
  const stub = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'stub-')), 'stub.cjs');
  fs.writeFileSync(stub, `
    const RealDate = Date, now = RealDate.parse(process.env.ALERT_NOW);
    globalThis.Date = class extends RealDate { constructor(...a) { super(...(a.length ? a : [now])); } static now() { return now; } };
    const real = globalThis.fetch;
    globalThis.fetch = async (url, opts) => {
      if (!String(url).includes('open-meteo.com')) return real(url, opts);
      const q = new URL(url).searchParams, hourly = { time: [] };
      for (let t = RealDate.UTC(2026, 11, 21); t < RealDate.UTC(2026, 11, 31); t += 36e5) hourly.time.push(new RealDate(t).toISOString().slice(0, 16));
      if (!String(url).includes('ensemble')) for (const m of q.get('models').split(',')) for (const v of q.get('hourly').split(',')) {
        hourly[v + '_' + m] = hourly.time.map((t) => (v === 'precipitation' || v === 'snowfall' ? (t >= '2026-12-24T17' && t < '2026-12-25T16' ? (v === 'snowfall' ? 0.7 : 1) : 0) : -8));
      }
      return new Response(JSON.stringify({ hourly }), { headers: { 'content-type': 'application/json' } });
    };`);
  const env = { NODE_OPTIONS: `--require ${stub}`, NTFY_TOPIC: 'secret-topic', ALERT_RESORTS: 'purgatory:4', ALERT_NOW: '2026-12-25T08:00:00Z' };
  const first = await run('alerts.cjs', {}, () => null, { env });
  assert.deepStrictEqual(first.got, ['secret-topic'], first.log);
  assert.match(first.log, /Purgatory: Fri/);
  const again = await run('alerts.cjs', {}, () => null, { env, state: first.saved });
  assert.deepStrictEqual(again.got, []);
});

test('wind on either side of north averages to north', () => {
  const { avgDir } = require('../core.js');
  const near = (a, b) => assert.ok(Math.abs(((a - b + 540) % 360) - 180) < 0.01, `${a} is not ${b}`);
  near(avgDir([{ dir: 350, wind: 10 }, { dir: 10, wind: 10 }]), 0);
  near(avgDir([{ dir: 260, wind: 10 }, { dir: 280, wind: 10 }]), 270);
  assert.strictEqual(avgDir([]), null);
});

test('forecasts are scored once a day, on the first start from 7 am Mountain', () => {
  const { scoreDue } = require('./score-due.cjs');
  const at = (iso, logs = []) => scoreDue(mountainTime(Date.parse(iso)), (d) => logs.includes(d));
  assert.strictEqual(at('2026-12-24T13:59:00Z'), false); // 6:59 am
  assert.strictEqual(at('2026-12-24T14:00:00Z'), true);
  assert.strictEqual(at('2026-12-25T06:59:00Z', ['2026-12-23']), true); // 11:59 pm, still that day
  assert.strictEqual(at('2026-12-24T20:00:00Z', ['2026-12-24']), false); // done already
  assert.strictEqual(at('2026-12-25T08:00:00Z', ['2026-12-24']), false); // after midnight waits for morning
});

// Runs one timer tick against a fake GitHub and a fake site; returns the workflows it started.
async function tick({ waitedMin, now, ageH, refuse }) {
  const started = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; }).on('end', () => {
      const json = (x, status = 200) => res.writeHead(status).end(JSON.stringify(x));
      if (req.url.includes('/data/upcoming.json')) return json({ generated: new Date(Date.now() - ageH * 3600e3).toISOString() });
      if (req.url.endsWith('/actions/runs/7')) return json({ created_at: new Date(Date.now() - waitedMin * 60e3).toISOString() });
      const w = req.url.match(/workflows\/([^/]+)\/dispatches$/)[1];
      if (w === refuse) return json({}, 500);
      started.push([w, JSON.parse(body).inputs]);
      res.writeHead(204).end();
    });
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  const url = `http://127.0.0.1:${server.address().port}`;
  const child = spawn(process.execPath, [path.join(__dirname, 'timer.cjs')], {
    env: { PATH: process.env.PATH, GITHUB_API_URL: url, GITHUB_REPOSITORY: 'a/b', GITHUB_RUN_ID: '7', GITHUB_TOKEN: 'x', SITE_URL: url, ALERT_NOW: now },
  });
  const code = await new Promise((ok) => child.on('close', ok));
  server.close();
  return { code, started };
}

test('timer: starts what is due and queues the next tick', async () => {
  // Feb 1, 2099 has no forecast log, so scoring is due from 7 am on.
  const evening = await tick({ waitedMin: 20, now: '2099-02-02T00:05:00Z', ageH: 3 });
  assert.deepStrictEqual(evening.started, [['timer.yml', {}], ['deploy.yml', {}], ['verify.yml', {}], ['powder-alerts.yml', { timer: 'true' }]]);
  const noon = await tick({ waitedMin: 20, now: '2099-02-01T19:00:00Z', ageH: 1 });
  assert.deepStrictEqual(noon.started.map(([w]) => w), ['timer.yml', 'verify.yml']);
});

test('timer: a run that did not wait does the work but never queues another', async () => {
  const r = await tick({ waitedMin: 0.5, now: '2099-02-02T00:05:00Z', ageH: 1 });
  assert.deepStrictEqual(r.started.map(([w]) => w), ['verify.yml', 'powder-alerts.yml']);
});

test('timer: one job that fails to start does not stop the others or the timer', async () => {
  const r = await tick({ waitedMin: 20, now: '2099-02-02T00:05:00Z', ageH: 3, refuse: 'deploy.yml' });
  assert.deepStrictEqual(r.started.map(([w]) => w), ['timer.yml', 'verify.yml', 'powder-alerts.yml']);
  assert.strictEqual(r.code, 0);
});
