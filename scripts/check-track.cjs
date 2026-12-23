#!/usr/bin/env node
// Checks the recording made by the iPhone app workflow's pretend ride: the app went to the
// background, was killed for about 30 seconds and was opened again, all in one recording.
const fs = require('fs');

const files = process.argv.slice(2);
const fail = (why) => { console.error(`::error::Recorder check: ${why}`); process.exit(1); };
if (files.length !== 1) fail(`expected one recording, found ${files.length}`);

const lines = fs.readFileSync(files[0], 'utf8').split('\n').filter(Boolean);
const events = lines.flatMap((l) => { try { return [JSON.parse(l)]; } catch { return []; } });
const at = (text) => events.find((e) => e.k === 'note' && e.text === text)?.t;
const background = at('background'), reopened = at('reopened');
const fixes = events.filter((e) => e.k === 'gps').map((e) => e.t);
const longestGap = (list) => Math.max(0, ...list.slice(1).map((t, i) => t - list[i]));

console.log(`${lines.length} lines, ${lines.length - events.length} damaged, ${fixes.length} GPS readings`);
if (events[0]?.k !== 'start') fail('the first line is not the start');
if (lines.length - events.length > 1) fail('more than one damaged line');
if (!background) fail('the app never went to the background');
if (!reopened) fail('the recording was not picked up after the app was killed');

// Split by place in the file, not by time: on reopening, iOS first hands over its latest known
// position, which was read a moment before the app wrote "reopened".
const line = events.findIndex((e) => e.k === 'note' && e.text === 'reopened');
const gps = (list) => list.filter((e) => e.k === 'gps').map((e) => e.t);
const hidden = gps(events.slice(0, line)).filter((t) => t > background);
const after = gps(events.slice(line));
if (after.length) console.log(`First reading after reopening: ${(after[0] - reopened).toFixed(1)} s from the reopened line`);
console.log(`In the background: ${hidden.length} readings, longest gap ${longestGap(hidden).toFixed(1)} s. After reopening: ${after.length}.`);
if (hidden.length < 40) fail('too few readings in the background');
if (longestGap(hidden) > 5) fail('a gap in the background');
if (after.length < 10) fail('too few readings after reopening');
if (reopened - hidden.at(-1) > 50) fail('lost more than a few seconds before the kill');
