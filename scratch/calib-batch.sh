#!/usr/bin/env bash
# One mountain per pass, 20 s apart: about 110 weighted API calls a pass,
# so roughly 300 a minute and under 3,000 for a batch of 26.
n=${1:-0}
count() { node -e "const c=require('./data/calibration.json').resorts;console.log(Object.values(c).filter(x=>!x.borrowedFrom).length)"; }
for i in $(seq 1 "$n"); do
  before=$(count)
  CALIBRATE_MAX=1 node scripts/calibrate.cjs 2>&1 | grep -v "borrows\|uncalibrated" || true
  after=$(count)
  echo "pass $i: calibrated $before -> $after"
  if [ "$after" = "$before" ]; then echo "No progress on pass $i, stopping this batch."; break; fi
  sleep 20
done
