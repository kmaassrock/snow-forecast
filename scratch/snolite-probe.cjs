const H=3600e3; const stamp=(ms)=>new Date(ms-7*H).toISOString().slice(0,16).replace('T',' ');
(async()=>{
  for (const id of ['1245:OR:SNTLT','1229:OR:SNTLT','1220:OR:SNTLT','1311:MT:SNTL','376:WA:SNTL']) {
    for (const [dur,b] of [['HOURLY',stamp(Date.now()-48*H)],['DAILY','2026-10-01']]) {
      const q=new URLSearchParams({stationTriplets:id,elements:'SNWD,WTEQ,PREC,TOBS',duration:dur,beginDate:b,endDate:dur==='HOURLY'?stamp(Date.now()+H):new Date().toISOString().slice(0,10)});
      const r=await fetch('https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data?'+q); const d=await r.json();
      for (const el of d[0]?.data||[]) { const v=el.values.filter(x=>x.value!=null); console.log(id,dur,el.stationElement.elementCode,v.length,JSON.stringify(v.slice(-3))); }
    }
  }
})();
