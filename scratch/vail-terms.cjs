const fs=require('fs');
(async()=>{const r=await fetch('https://www.vail.com/policies?tc_1=0',{headers:{'User-Agent':'snow-forecast (personal; github.com/kmaassrock/snow-forecast)'}});const h=await r.text();
const t=h.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g,' ').replace(/<[^>]+>/g,' ').replace(/&[a-z#0-9]+;/g,' ').replace(/\s+/g,' ');
const i=t.indexOf('WEBSITE TERMS AND CONDITIONS Welcome');
fs.writeFileSync('scratch/vail-terms.txt', r.status+'\n'+t.slice(i, i+60000).replace(/\. /g,'.\n'));})();
