#!/usr/bin/env node
// usage: node scripts/sync-bundled-data.mjs [--golden]     web source: $SNOW_FORECAST_SRC or ..
import { execFileSync as run } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..'), web = resolve(process.env.SNOW_FORECAST_SRC ?? join(root, '..'));
const out = join(root, 'Resources/BundledData'), golden = join(root, 'Tests/SnowForecastTests/Golden'), CAP = 1.5e6;
if (!existsSync(join(web, 'core.js'))) throw new Error(`no web app at ${web}; set SNOW_FORECAST_SRC`);
const node = (script, dest, env = {}) => run(process.execPath, [join(root, 'scripts/web', script), web, dest], { stdio: 'inherit', env: { ...process.env, ...env } });

node('export-data.cjs', out);
const about = join(out, 'about.json'), a = JSON.parse(readFileSync(about)); delete a.conflicts; writeFileSync(about, JSON.stringify(a)); // editors' notes, never shown
const n = JSON.parse(readFileSync(join(out, 'catalog.json'))).resorts.length, size = readdirSync(out).reduce((s, f) => s + statSync(join(out, f)).size, 0);
if (n < 135) throw new Error(`only ${n} mountains`);
if (size > CAP) throw new Error(`bundled data is ${size} bytes, over the ${CAP} cap`);
console.log(`${n} mountains, ${(size / 1024).toFixed(0)} KB`);
if (process.argv.includes('--golden')) { node('golden.cjs', golden); node('golden-logic.cjs', golden, { TZ: 'America/Denver' }); }
