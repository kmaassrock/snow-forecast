#!/usr/bin/env bash
# One mountain per pass, 20 s apart: about 110 weighted API calls a pass,
# so roughly 300 a minute and under 3,000 for a batch of 26.
# A mountain that fails gets one retry a minute later, then is skipped.
n=${1:-0}; tries=0; done_n=0
export FAILED_FILE=/tmp/failed.txt; : > $FAILED_FILE; touch scratch/skipped.txt
count() { node -e "const c=require('./data/calibration.json').resorts;console.log(Object.values(c).filter(x=>!x.borrowedFrom).length)"; }
while [ "$done_n" -lt "$n" ] && [ "$tries" -lt $((n + 8)) ]; do
  tries=$((tries + 1))
  before=$(count)
  SKIP=$(sort -u scratch/skipped.txt | paste -sd,) CALIBRATE_MAX=1 node scripts/calibrate.cjs 2>&1 | grep -v "borrows\|uncalibrated\|^Wrote" || true
  after=$(count)
  if [ "$after" != "$before" ]; then done_n=$((done_n + 1)); echo "pass $tries: ok ($after calibrated)"; sleep 20; continue; fi
  id=$(tail -1 $FAILED_FILE)
  if [ "$(grep -cx "$id" $FAILED_FILE)" -ge 2 ]; then echo "pass $tries: $id failed twice, skipping it"; echo "$id" >> scratch/skipped.txt; sleep 20
  else echo "pass $tries: $id failed, retrying in a minute"; sleep 60; fi
done
echo "batch done: $done_n calibrated in $tries passes"
