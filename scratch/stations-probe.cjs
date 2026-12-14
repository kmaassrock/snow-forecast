const fs=require('fs'); const out=[]; const log=(...a)=>{const s=a.map(x=>typeof x==='string'?x:JSON.stringify(x)).join(' ');console.log(s);out.push(s)};
const IDS=['2F10P','3A30P','2A06P','2C09Q'];
async function scan(url){ // stream big CSV, report header, row count, first/last dates and values for our columns
  const r=await fetch(url); log('==',url,r.status,r.headers.get('content-length'));
  if(!r.ok) return;
  const txt=await r.text(); const lines=txt.split(/\r?\n/).filter(Boolean);
  const head=lines[0].split(','); log('header cols',head.length,'first',head.slice(0,3), 'rows',lines.length);
  log('row1',lines[1].slice(0,120)); log('rowN',lines.at(-1).slice(0,120));
  for(const id of IDS){const i=head.findIndex(h=>h.replace(/"/g,'').startsWith(id)); if(i<0){log(id,'no column');continue;}
    const vals=lines.slice(1).map(l=>l.split(',')).filter(c=>c[i]!==''&&c[i]!=null&&c[i]!=='NA');
    log(id,head[i],'n',vals.length,'first',vals[0]?.[0],vals[0]?.[i],'last',vals.at(-1)?.[0],vals.at(-1)?.[i]);}
}
async function acis(){
  for(const sid of ['435416','276818','468308']){
    const meta=await (await fetch('https://data.rcc-acis.org/StnMeta',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({sids:sid,meta:'name,sids,ll,elev,valid_daterange',elems:'snwd,snow,pcpn'})})).json();
    log('ACIS meta',sid,meta);
    const d=await (await fetch('https://data.rcc-acis.org/StnData',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({sid,sdate:'2022-11-01',edate:'2026-12-14',elems:[{name:'pcpn'},{name:'snow'},{name:'snwd'},{name:'obst'}]})})).json();
    const rows=d.data||[]; const cnt=(k)=>rows.filter(r=>r[k+1]!=='M'&&r[k+1]!=null).length;
    log('ACIS data',sid,d.meta?.name,'rows',rows.length,'pcpn',cnt(0),'snow',cnt(1),'snwd',cnt(2),'last',rows.slice(-4));
    const ws=rows.filter(r=>{const m=+r[0].slice(5,7);return m>=11||m<=4}); log('in-season pcpn days',ws.filter(r=>r[1]!=='M').length);
  }
}
(async()=>{
  for(const f of ['SD','PC']) await scan(`https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/${f}.csv`).catch(e=>log('err',e.message));
  for(const u of ['https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/PC_Archive.csv','https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/SD_Archive.csv','https://www.env.gov.bc.ca/wsd/data_searches/snow/asws/data/SW_DailyArchive.csv']) await scan(u).catch(e=>log('err',u,e.message));
  try{const r=await fetch('https://pub.data.gov.bc.ca/datasets/5e7acd31-b242-4f09-8a64-000af872d68f/daily_asp_archive.csv'); log('== daily_asp_archive',r.status,r.headers.get('content-length')); const t=await r.text(); const L=t.split(/\r?\n/); log('head',L[0].slice(0,300)); log('r1',L[1]?.slice(0,200)); for(const id of IDS){const m=L.filter(l=>l.includes(id)); log(id,'rows',m.length,'first',m[0]?.slice(0,160),'last',m.at(-1)?.slice(0,160));}}catch(e){log('err daily',e.message)}
  await acis().catch(e=>log('acis err',e.message));
  fs.writeFileSync('scratch/stations-probe.txt',out.join('\n'));
})();
