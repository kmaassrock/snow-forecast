// Avalanche rating dates (avalancheStatus in core.js):  node --test scripts/avalanche.test.cjs
const test = require('node:test');
const assert = require('node:assert');
const { avalancheStatus } = require('../core.js');

const zone = (start_date, end_date, danger_level = 3) => ({ start_date, end_date, danger_level, timezone: 'America/Denver' });
const at = Date.parse;

test('times are read as UTC, not the zone\'s own time', () => {
  const s = avalancheStatus(zone('2026-12-22T23:30:00', '2026-12-23T23:30:00'), at('2026-12-23T20:00:00Z'));
  assert.deepEqual(s, { issued: at('2026-12-22T23:30:00Z'), expires: at('2026-12-23T23:30:00Z'), past: false, status: 'current' });
  assert.equal(avalancheStatus(zone(null, '2026-12-23T16:30:00-07:00')).expires, at('2026-12-23T23:30:00Z'));
});
test('a rating expires at its expiry, to the minute', () => {
  const p = zone('2026-12-22T23:30:00', '2026-12-23T23:30:00');
  assert.equal(avalancheStatus(p, at('2026-12-23T23:29:59Z')).status, 'current');
  assert.equal(avalancheStatus(p, at('2026-12-23T23:30:00Z')).status, 'expired');
});
test('a rating without a readable expiry is undated', () => {
  for (const end of [null, undefined, '', 'tomorrow']) assert.equal(avalancheStatus(zone('2026-12-23T13:00:00', end)).status, 'undated');
});
test('no rating is neither current nor expired', () => {
  for (const level of [-1, 0, null]) assert.equal(avalancheStatus(zone('2026-12-22T23:30:00', '2026-12-23T23:30:00', level), at('2026-12-25T00:00:00Z')).status, 'none');
});
