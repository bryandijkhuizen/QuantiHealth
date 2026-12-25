{
const $=s=>document.querySelector(s), $$=s=>[...document.querySelectorAll(s)];
/* ---------- formatting ---------- */
const MON='Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' '),DAY='Mon Tue Wed Thu Fri Sat Sun'.split(' ');
const dt=d=>new Date(d*864e5), dm=d=>dt(d).getUTCDate()+' '+MON[dt(d).getUTCMonth()], wd=d=>DAY[(d+3)%7];
const yr=d=>dt(d).getUTCFullYear(), dmy=d=>dm(d)+(yr(d)===2026?'':' '+yr(d)), p2=n=>String(n).padStart(2,'0');
const num=(x,k=0)=>x.toLocaleString('en-US',{minimumFractionDigits:k,maximumFractionDigits:k});
const mmss=s=>{s=Math.round(s);return Math.floor(s/60)+':'+p2(s%60)}, clock=s=>{s=Math.round(s);return s>=3600?Math.floor(s/3600)+':'+p2(Math.floor(s%3600/60))+':'+p2(s%60):mmss(s)};
const hm=s=>{const m=Math.round(s/60);return m<60?m+' min':Math.floor(m/60)+' h '+p2(m%60)};
const km=x=>num(x,x<100?1:0), sum=(a,f)=>a.reduce((t,x)=>t+f(x),0), avg=(a,f)=>sum(a,f)/a.length;
const pl=(n,w)=>n+' '+w+(n===1?'':'s');
/* ---------- icons: one line style ---------- */
const P={overview:'<rect x="3.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.5"/>',
plan:'<rect x="3.5" y="5" width="17" height="15.5" rx="2.5"/><path d="M3.5 10h17M8 2.8v4M16 2.8v4M8.5 15l2.3 2.2 4.5-4.4"/>',
running:'<circle cx="15" cy="4.5" r="1.9"/><path d="M6.5 10.5l3-3 4 1.2-3 5 3.7 2.8-1.2 5M10.2 14.5l-1.8 3.2H4M13.5 8.7l2 3 3.5.3"/>',
cycling:'<circle cx="5.8" cy="16.5" r="3.8"/><circle cx="18.2" cy="16.5" r="3.8"/><path d="M5.8 16.5L9.5 9h6l2.7 7.5M9.5 9l3 7.5L15.5 9 14.6 6H17M7.8 6.8h3"/>',
strength:'<path d="M7 6v12M17 6v12M3.8 8.8v6.4M20.2 8.8v6.4M7 12h10"/>',
skating:'<path d="M6.5 3.5v11h11.7a1.3 1.3 0 0 0 1.3-1.6c-.4-1.7-1.8-2.6-3.6-3-2-.4-3-1.6-3.2-3.4l-.4-3zM8.5 14.5v3.7M16.5 14.5v3.7M4.5 18.2h14.2c1.2 0 2-.6 2.3-1.7M9.5 7.5h3"/>',
heart:'<path d="M12 20s-7.8-4.7-7.8-10.4A4.3 4.3 0 0 1 12 7.2a4.3 4.3 0 0 1 7.8 2.4C19.800 15.300 12 20 12 20z"/>',sleep:'<path d="M20 14.300A8.300 8.300 0 1 1 9.700 4a6.500 6.500 0 0 0 10.300 10.300z"/>',
recovery:'<path d="M4 12a8 8 0 0 1 14-5.300L20 9M20 4.500V9h-4.500M20 12a8 8 0 0 1-14 5.300L4 15M4 19.500V15h4.500"/>',body:'<circle cx="12" cy="5" r="2.200"/><path d="M6 9.500h12M12 9.500v5M12 14.500L9 21M12 14.500L15 21"/>',
all:'<path d="M8.500 6h12M8.500 12h12M8.500 18h12M4 6h.01M4 12h.01M4 18h.01"/>',settings:'<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2"/><circle cx="9" cy="17" r="2"/>',
check:'<path d="M5 12.500l4.500 4.500L19 7.500"/>',back:'<path d="M15 5.500L8.500 12l6.500 6.500"/>',ring:'<circle cx="12" cy="12" r="7"/>',dash:'<path d="M6 12h12"/>',off:'<path d="M4 4l16 16M8.500 15.500a5 5 0 0 1 5-1.300M5.200 12a10 10 0 0 1 4-2.300M13 9.200a10 10 0 0 1 5.800 2.800M12 19h.01"/>',
go:'<path d="M9 5.500l6.500 6.500L9 18.500"/>',up:'<path d="M12 19V5M6 11l6-6 6 6"/>',down:'<path d="M12 5v14M6 13l6 6 6-6"/>',same:'<path d="M5 12h14"/>',warn:'<path d="M12 4L2.800 20h18.400zM12 10v4.500M12 17.300h.01"/>',rec:'<path d="M7.500 4h9v5.500a4.500 4.500 0 0 1-9 0zM7.500 6H4.300c0 3 1.200 4.600 3.600 4.800M16.500 6h3.200c0 3-1.200 4.600-3.600 4.800M12 14v5M8.500 20h7"/>'};
const ic=(k,c)=>`<svg class="ic" viewBox="0 0 24 24" aria-hidden="true"${c?` style="color:var(--${c})"`:''}>${P[k]}</svg>`;
const SPORT={running:'Running',cycling:'Cycling',strength:'Strength',skating:'Skating'};
/* ---------- state ---------- */
const st={mode:'none',sc:'normal',per:'90',cmp:true,sort:{},all:{},flt:{},ex:'Bench press',lapId:null};
const LAST=TODAY-4;                                 // the day data stops in the "iPhone silent for 3 days" state
const asOf=()=>st.sc==='stale'?LAST:TODAY;
let log=LOG; const t0=performance.now();
const secs=()=>Math.floor((performance.now()-t0)/1000);
let base=14*3600+32*60, baseAt=0;                 // prototype clock starts at 14:32
const nowS=()=>base+secs()-baseAt;
/* ---------- periods ---------- */
const PER={30:'30 days',90:'90 days',year:'This year',all:'All time'};
function period(){const k=st.per;
  if(k==='year')return{s:D(2026,1,1),e:TODAY,ps:D(2025,1,1),pe:D(2025,12,24),prev:'same days in 2025',unit:'month'};
  if(k==='all')return{s:T0,e:TODAY,unit:'month'};
  const n=+k;return{s:TODAY-n+1,e:TODAY,ps:TODAY-2*n+1,pe:TODAY-n,prev:'previous '+n+' days',unit:'week'}}
const FLT={cycling:{out:['Outdoor',w=>!w.indoor],in:['Indoor',w=>w.indoor]},skating:{ice:['Ice',w=>w.ice],road:['Road',w=>!w.ice]}};
const flt=sp=>{const k=st.flt[sp];return k&&page()===sp?FLT[sp][k][1]:()=>true};
const inn=(sp,a,b)=>{const f=flt(sp);return log.filter(w=>(!sp||w.sport===sp)&&w.d>=a&&w.d<=b&&f(w))};
const cur=(sp,p)=>inn(sp,p.s,p.e), prv=(sp,p)=>p.ps!=null&&p.ps>=T0?inn(sp,p.ps,p.pe):[];
function delta(f,sp,p,kind){
  if(!st.cmp||st.per==='all')return'';
  const a=cur(sp,p),b=prv(sp,p); if(b.length<4||!a.length)return'Not enough data yet';
  const x=f(a),y=f(b); if(x==null||y==null)return'Not enough data yet';
  const A=(k)=>`<svg class="ic" style="width:13px;height:13px;vertical-align:-2px;margin-right:3px" viewBox="0 0 24 24" aria-hidden="true">${P[k]}</svg>`;
  if(kind==='pace'){const v=Math.round(y)-Math.round(x);return v?A(v>0?'up':'down')+mmss(Math.abs(v))+(v>0?' faster':' slower'):A('same')+'Same pace'}
  if(kind==='bpm'){const v=Math.round(x)-Math.round(y);return v?A(v>0?'up':'down')+Math.abs(v)+' bpm '+(v>0?'higher':'lower'):A('same')+'Same'}
  if(kind==='n'){const v=x-y;return A(v>0?'up':v<0?'down':'same')+(v?Math.abs(v)+(v>0?' more':' fewer'):'Same number')}
  const v=Math.round((x/y-1)*100);return A(v>0?'up':v<0?'down':'same')+(v?Math.abs(v)+'% '+(kind==='spd'?(v>0?'faster':'slower'):v>0?'more':'less'):'About the same')}
function buckets(ws,p,unit){const o=[];let a=unit==='week'?weekOf(p.s):D(yr(p.s),dt(p.s).getUTCMonth()+1,1);
  while(a<=p.e){const q=dt(a),b=unit==='week'?a+6:Date.UTC(q.getUTCFullYear(),q.getUTCMonth()+1,0)/864e5;
    o.push({a,b,w:ws.filter(x=>x.d>=a&&x.d<=b),part:a<p.s||b>asOf(),lab:unit==='week'?dm(a):MON[q.getUTCMonth()]+(q.getUTCMonth()===0||!o.length?' ’'+String(q.getUTCFullYear()).slice(2):''),long:unit==='week'?'Week of '+dmy(a):MON[q.getUTCMonth()]+' '+q.getUTCFullYear()});a=b+1}
  return o}
/* ---------- best times from kilometre splits ---------- */
function effort(w,n){if(n===21.1)return w.dist>=21.0975?Math.round(w.sec*21.0975/w.dist):null;
  if(w.splits.length<n)return null;let b=1e9;for(let i=0;i+n<=w.splits.length;i++)b=Math.min(b,sum(w.splits.slice(i,i+n),x=>x));return b}
function best(ws,n){let b=null;for(const w of ws){const t=effort(w,n);if(t&&(!b||t<b.t))b={t,w}}return b}
/* ---------- insights: computed from the log, never hard-coded ---------- */
const wPace=a=>sum(a,x=>x.sec)/sum(a,x=>x.dist), wHr=a=>{a=a.filter(x=>x.hr);return a.length?sum(a,x=>x.hr*x.sec)/sum(a,x=>x.sec):null};
const span=(a,b)=>dmy(a)+' to '+dmy(b);
function insights(p){const o=[];
  { const l=[asOf()-29,asOf()],e=st.per==='30'?[asOf()-59,asOf()-30]:[p.s,p.s+29],g=r=>inn('running',...r).filter(x=>x.kind==='easy'&&x.hr),a=g(e),b=g(l);
    if(a.length>=3&&b.length>=3){const pa=wPace(a),pb=wPace(b),ha=Math.round(wHr(a)),hb=Math.round(wHr(b)),same=Math.abs(pa-pb)<8;
      const ev=same?`Easy runs around ${mmss((pa+pb)/2)} /km averaged ${ha} bpm from ${span(...e)} and ${hb} bpm from ${span(...l)}.`:`Easy runs went from ${mmss(pa)} /km at ${ha} bpm (${span(...e)}) to ${mmss(pb)} /km at ${hb} bpm (${span(...l)}).`;
      const h=same?(hb<=ha-3?'You run the same pace at a lower heart rate.':hb>=ha+3?'You run the same pace at a higher heart rate.':null):pb<pa?(hb<=ha-3?'Your easy runs are faster, at a lower heart rate.':hb<=ha+2?'Your easy runs are faster at a similar heart rate.':null):null;
      if(h)o.push({sp:'running',sc:90,h,ev,to:'pace',lk:'See pace per run'})}}
  { let top=null;for(const [n,l] of [[5,'5 km'],[10,'10 km'],[1,'1 km']]){const c=best(cur('running',p),n),b=best(inn('running',T0,p.s-1),n);
      if(c&&b&&c.t<b.t&&!top)top={sp:'running',sc:80,h:`Your fastest ${l} so far falls in this period.`,ev:`${clock(c.t)} on ${dmy(c.w.d)}, ${mmss(b.t-c.t)} faster than your previous best on ${dmy(b.w.d)}.`,to:'best',lk:'See best times'}}
    if(top)o.push(top)}
  { const m=weekOf(asOf())-1,A=inn('running',m-27,m),B=inn('running',m-55,m-28),L=a=>{const x=[0,1,2,3].map(i=>Math.max(0,...a.filter(w=>Math.floor((w.d-(a===A?m-27:m-55))/7)===i).map(w=>w.dist)));return avg(x,v=>v)};
    const la=L(A),lb=L(B),va=sum(A,x=>x.dist)/4,vb=sum(B,x=>x.dist)/4,lw=inn('running',m-6,m),sh=lw.length?Math.round(Math.max(...lw.map(x=>x.dist))/sum(lw,x=>x.dist)*100):0;
    if(m-55>=T0&&la/lb-va/vb>.05&&la>lb)o.push({sp:'running',sc:70,h:'Your long run is growing faster than your weekly volume.',ev:`Over the last 4 full weeks it went from ${num(lb,1)} to ${num(la,1)} km on average, and weekly distance from ${num(vb,1)} to ${num(va,1)} km. It was ${sh}% of last week’s distance.`,to:'volume',lk:'See volume'})}
  { const w=buckets(cur('running',p),p,'week').filter(b=>!b.part).map(b=>({...b,v:sum(b.w,x=>x.dist)})),s=w.map(b=>b.v).sort((a,b)=>a-b),md=s[s.length>>1],q=w.filter(b=>b.v<md*.45);
    if(q.length){const b=q.at(-1);o.push({sp:'running',sc:50,h:q.length===1?'You had one quiet running week.':`You had ${q.length} quiet running weeks.`,ev:`${q.length>1?'The latest, the week of ':'The week of '}${dmy(b.a)}${q.length>1?',':''} had ${b.v?num(b.v,1)+' km':'no runs'}. Your middle week in this period is ${num(md,1)} km.`,to:'volume',lk:'See volume'})}}
  { const b=log.filter(x=>x.bench&&x.d>=p.s);let i=0,lo=1e9,hi=0;for(const x of b){const l=Math.min(lo,x.bench),h=Math.max(hi,x.bench);if(h-l>2)break;lo=l;hi=h;i++}
    const wks=i?Math.floor((b[0].d-b[i-1].d)/7):0;
    if(wks>=4)o.push({sp:'strength',sc:75,h:`Bench press has been flat for ${wks} weeks.`,ev:`Estimated 1RM stayed between ${lo} and ${hi} kg from ${span(b[i-1].d,b[0].d)}.`,est:1,to:'rm',lk:'See estimated 1RM'})}
  { const s=cur('skating',p).filter(x=>x.ice&&x.lap);if(s.length>=6){const n=avg(s.slice(0,3),x=>x.lap),f=avg(s.slice(-3),x=>x.lap);
      if(f-n>=.4)o.push({sp:'skating',sc:60,h:'Your best laps on ice are getting quicker.',ev:`The best lap averaged ${num(f,1)} s in your first three sessions of this period and ${num(n,1)} s in the last three.`,to:'best',lk:'See best laps'})}}
  { const A=[];for(const n of Object.keys(EX)){if(n==='Bench press')continue;const h=cur('strength',p).flatMap(w=>w.ex.filter(q=>q.name===n).map(q=>({...q,d:w.d})));if(h.length>=4)A.push({n,a:h.at(-1),b:h[0],r:h[0].rm/h.at(-1).rm-1})}
    const t=A.sort((x,y)=>y.r-x.r)[0];if(t&&t.r>.03)o.push({sp:'strength',sc:55,h:`${t.n} went up the most.`,ev:`Estimated 1RM went from ${t.a.rm} kg on ${dmy(t.a.d)} to ${t.b.rm} kg on ${dmy(t.b.d)}.`,est:1,to:'lifts',lk:'See exercises'})}
  { const w=buckets(cur('strength',p),p,'week').filter(b=>!b.part),q=w.filter(b=>b.w.length<2);if(w.length>3&&q.length&&q.length<=w.length/2)o.push({sp:'strength',sc:45,h:`You trained strength less than twice in ${pl(q.length,'week')}.`,ev:`That is ${q.length} of the ${w.length} full weeks in this period. The latest was the week of ${dmy(q.at(-1).a)}.`,to:'muscle',lk:'See sets per muscle group'})}
  { const c=cur('cycling',p),t=c.filter(x=>x.indoor);if(!st.flt.cycling||page()!=='cycling'){const l=log.find(x=>x.sport==='cycling'&&!x.indoor),n=l?log.filter(x=>x.sport==='cycling'&&x.d>l.d).length:0;
      if(n>=4&&c.length)o.push({sp:'cycling',sc:58,h:'You have only cycled indoors lately.',ev:`Your last outdoor ride was on ${dmy(l.d)}. The ${n} rides since then were indoors.`,to:'volume',lk:'See indoor and outdoor distance'})}
    if(t.length>=6){const x=t.slice(-3),y=t.slice(0,3),pa=avg(x,w=>w.power),pb=avg(y,w=>w.power),ha=avg(x,w=>w.hr),hb=avg(y,w=>w.hr);if(pb-pa>=4)o.push({sp:'cycling',sc:65,h:hb<=ha+2?'You ride with more power at a similar heart rate.':'Your indoor power went up.',ev:`Average power went from ${Math.round(pa)} W at ${Math.round(ha)} bpm in your first three indoor rides of this period to ${Math.round(pb)} W at ${Math.round(hb)} bpm in the last three.`,to:'pace',lk:'See power per ride'})}
    if(c.length>=4){const m=[...c].sort((a,b)=>b.dist-a.dist)[0],T=sum(c,x=>x.dist);if(m.dist/T>.18)o.push({sp:'cycling',sc:40,h:'One ride makes up a large part of your distance.',ev:`${m.title} on ${dmy(m.d)} was ${num(m.dist,1)} km, ${Math.round(m.dist/T*100)}% of the ${km(T)} km in this period.`,to:'rides',lk:'See all rides'})}}
  return o.sort((a,b)=>b.sc-a.sc)}
function insHTML(list,ov){if(!list.length)return`<section class="card" data-a="ins"><h2 style="margin-bottom:6px">Insights</h2><p class="mut">Nothing unusual this period.</p></section>`;
  return`<section class="card" data-a="ins"><div class="hd"><h2>Insights</h2></div><div class="ins" style="--k:${list.length}">${list.map(i=>`<div>${ov?`<span class="s">${ic(i.sp,i.sp)}${SPORT[i.sp]}</span>`:''}<h3>${i.h}</h3><p>${i.ev}${i.est?' <span class="est">Estimate</span>':''}</p><a class="lk" href="#${i.sp}" data-to="${i.to||''}">${i.lk}</a></div>`).join('')}</div></section>`}
/* ---------- charts ---------- */
const nice=(m,n)=>{const r=m/n,k=10**Math.floor(Math.log10(r)),q=r/k;return(q<=1?1:q<=2?2:q<=2.5&&k>=1?2.5:q<=5?5:10)*k};
const esc=s=>s.replace(/&/g,'&amp;').replace(/"/g,'&quot;').replace(/</g,'&lt;');
function bars(el,bs,ser,o){const W=el.clientWidth,H=o.h,L=o.l||40,T=22,B=24,iw=W-L,ih=H-T-B;if(W<60)return;
  const tot=bs.map(b=>sum(ser,s=>s.v(b))),mx=Math.max(...tot,.001),sp=nice(mx,4),top=Math.ceil(mx/sp)*sp,y=v=>T+ih-v/top*ih,sl=iw/bs.length,bw=Math.min(o.bw||36,sl*.66);
  let g='';for(let v=0;v<=top+1e-9;v+=sp)g+=`<line x1="${L}" x2="${W}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v?'--grid':'--axis'})"/><text x="${L-10}" y="${y(v)+4}" text-anchor="end">${num(v,sp%1?1:0)}</text>`;
  const every=Math.ceil((o.unit==='week'?50:46)/sl),hi=tot.indexOf(Math.max(...tot));
  bs.forEach((b,i)=>{const x=L+sl*i+(sl-bw)/2;let yy=T+ih,s='';const act=ser.filter(q=>q.v(b)>0);
    act.forEach((q,j)=>{const h=q.v(b)/top*ih,last=j===act.length-1,g2=j?2:0,hh=Math.max(1,h-g2),y0=yy-h,r=last?Math.min(4,hh,bw/2):0;
      s+=`<path class="fillr" d="M${x} ${y0+hh}V${y0+r}q0 ${-r} ${r} ${-r}H${x+bw-r}q${r} 0 ${r} ${r}V${y0+hh}z" fill="${q.f}"${b.part?` fill-opacity=".38" stroke="${q.c}" stroke-dasharray="3 3"`:''}/>`;yy=y0});
    const tip=[o.tip(tot[i],b),b.long+(b.part?' (partial)':''),...(ser.length>1?act.map(q=>`${q.n}: ${(o.f||(v=>hm(v*3600)))(q.v(b))}`):[pl(b.w.length,o.word)])].join('\n');
    g+=`<g class="bar" tabindex="0" role="img" aria-label="${esc(tip.replace(/\n/g,', '))}" data-tip="${esc(tip)}"><rect class="hit" x="${L+sl*i}" y="${T-10}" width="${sl}" height="${ih+10}" rx="4"/>${s}</g>`;
    if(i%every===0&&L+sl*i+sl/2<W-14)g+=`<text x="${L+sl*i+sl/2}" y="${H-5}" text-anchor="middle">${b.lab}</text>`;
    if(i===hi&&tot[i])g+=`<text x="${x+bw/2}" y="${y(tot[i])-6}" text-anchor="middle" style="fill:var(--ink);font-weight:500">${o.top(tot[i])}</text>`});
  el.innerHTML=`<svg height="${H}" viewBox="0 0 ${W} ${H}">${g}</svg>`}
function spark(ws,p,f,sp){const b=buckets(ws,p,p.unit),v=b.map(x=>sum(x.w,f)),m=Math.max(...v,.001),s=100/b.length;
  return`<svg viewBox="0 0 100 44" preserveAspectRatio="none" role="img" aria-label="Volume per ${p.unit}"><path d="M0 43.500H100" stroke="var(--axis)" vector-effect="non-scaling-stroke"/>${v.map((x,i)=>x?`<rect x="${(i*s+s*.18).toFixed(2)}" width="${(s*.64).toFixed(2)}" y="${(43-x/m*41).toFixed(1)}" height="${(x/m*41).toFixed(1)}" fill="var(--${sp})"${b[i].part?' opacity=".45"':''}/>`:'').join('')}</svg>`}
const SHAPE={dot:(x,y,r)=>`<circle cx="${x}" cy="${y}" r="${r}"/>`,sq:(x,y,r)=>`<rect x="${x-r*.9}" y="${y-r*.9}" width="${r*1.8}" height="${r*1.8}" rx="1"/>`,tri:(x,y,r)=>`<path d="M${x} ${y-r*1.3}L${x+r*1.15} ${y+r*.8}H${x-r*1.15}z"/>`,dia:(x,y,r)=>`<path d="M${x} ${y-r*1.4}L${x+r*1.4} ${y}L${x} ${y+r*1.4}L${x-r*1.4} ${y}z"/>`};
const KIND={easy:['Easy','dot'],long:['Long','sq'],quality:['Tempo or intervals','tri'],race:['Race','dia']};
const STEP={num:[1,2,5,10,20,50,100],pace:[5,10,15,30,60],lap:[1,2,5,10]};
const lgShape=(k,t)=>`<span><svg viewBox="0 0 14 14" fill="var(--mut)">${SHAPE[k](7,7,4.5)}</svg>${t}</span>`;
const lgDash=t=>`<span><svg viewBox="0 0 22 14" style="width:22px"><path d="M0 7h22" stroke="var(--ink)" stroke-width="2" stroke-dasharray="6 3"/></svg>${t}</span>`;
const lgX=t=>`<span><svg viewBox="0 0 14 14"><path d="M3 3l8 8m0-8l-8 8" stroke="var(--mut)" stroke-width="1.8"/></svg>${t}</span>`;
const isLong=p=>p.e-p.s>=100;
/* Trend: a straight line for short periods, monthly averages for long ones. Months with fewer than two workouts leave a gap. */
function trend(ws,get,p){if(ws.length<5)return[];if(!isLong(p)){const mx=avg(ws,w=>w.d),my=avg(ws,get),k=sum(ws,w=>(w.d-mx)*(get(w)-my))/sum(ws,w=>(w.d-mx)**2);return[ws[0].d,ws.at(-1).d].map(d=>[d,my+k*(d-mx)])}
  return buckets(ws,p,'month').map(q=>q.w.length<2?null:[avg(q.w,w=>w.d),avg(q.w,get)])}
function ticksX(p,iw){const len=p.e-p.s,o=[];if(!isLong(p)){const s=7*Math.max(1,Math.ceil(56/(iw/(len/7))));for(let d=weekOf(p.s)+7;d<=p.e;d+=s)o.push([d,dm(d)])}
  else{const s=Math.ceil(52/(iw/(len/30.4)));let i=0;for(let d=p.s;d<=p.e;d++)if(dt(d).getUTCDate()===1&&i++%s===0)o.push([d,MON[dt(d).getUTCMonth()]+(dt(d).getUTCMonth()===0?' ’'+String(yr(d)).slice(2):'')])}return o}
/* One or more panels under each other on one shared time axis, with one cursor. Never two y-axes in a panel. */
function panels(el,runs,p,PN,tipf,aria){if(!el)return;const W=el.clientWidth,L=48,iw=W-L-12;if(W<60)return;const ws=[...runs].sort((a,b)=>a.d-b.d||a.min-b.min);
  if(!ws.length){el.innerHTML='<p class="mut">Nothing recorded in this period.</p>';return}
  const x=d=>L+8+(d-p.s)/(p.e-p.s)*(iw-8),T=26,gap=46,r=ws.length>60?3.2:4.5;let top=T,g='';
  for(const q of PN){q.t0=top;const v=ws.flatMap(w=>[q.get(w),q.get2?.(w)]).filter(v=>v!=null),a=v.length?Math.min(...v):0,b=v.length?Math.max(...v):1,pad=Math.max((b-a)*.08,q.pad||0),st=STEP[q.s||'num'].find(s=>(b-a+2*pad)/s<=5)||100;
    q.lo=Math.floor((a-pad)/st)*st;q.hi=Math.ceil((b+pad)/st)*st;q.y=u=>q.inv?q.t0+(u-q.lo)/(q.hi-q.lo)*q.h:q.t0+(q.hi-u)/(q.hi-q.lo)*q.h;
    for(let u=q.lo;u<=q.hi+1e-9;u+=st)g+=`<line x1="${L}" x2="${W}" y1="${q.y(u)}" y2="${q.y(u)}" stroke="var(--grid)"/><text x="${L-10}" y="${q.y(u)+4}" text-anchor="end">${(q.f||String)(u)}</text>`;
    g+=`<text x="0" y="${top-15}" style="fill:var(--ink);font-weight:500">${q.t}</text>`;top+=q.h+gap}
  const H=top-gap+28;
  ticksX(p,iw).forEach(([d,t])=>{if(x(d)<W-16){PN.forEach(q=>g+=`<line x1="${x(d)}" x2="${x(d)}" y1="${q.t0}" y2="${q.t0+q.h}" stroke="var(--grid)"/>`);g+=`<text x="${x(d)}" y="${H-6}" text-anchor="middle">${t}</text>`}});
  for(const q of PN){let s='',pr=null;ws.forEach(w=>{const v=q.get(w);if(v==null){if(q.miss)pr=null;return}s+=(pr&&w.d-pr.d<=(q.gap||10)?'L':'M')+x(w.d).toFixed(1)+' '+q.y(v).toFixed(1);pr=w});
    g+=`<path d="${s}" fill="none" stroke="${q.c}" opacity="${q.solid?.9:.36}" stroke-width="${q.solid?2:1}"/>`;
    if(q.tr?.length){let t='',c=0;q.tr.forEach(m=>{if(!m){c=0;return}t+=(c?'L':'M')+x(m[0])+' '+q.y(m[1]);c=1});g+=`<path d="${t}" fill="none" stroke="var(--ink)" stroke-width="2" stroke-dasharray="7 4"/>`}
    ws.forEach(w=>{const v=q.get(w),X=x(w.d);if(v==null){if(q.miss)g+=`<path d="M${X-4} ${q.t0+q.h-10}l8 8m0-8l-8 8" stroke="var(--mut)" stroke-width="1.8"/>`;return}
      const u=q.get2?.(w);if(u!=null)g+=`<path d="M${X} ${q.y(v)}V${q.y(u)}" stroke="${q.c}" opacity=".6"/><circle cx="${X}" cy="${q.y(u)}" r="${r-.6}" fill="var(--card)" stroke="${q.c}" stroke-width="1.6"/>`;
      const rec=q.rec?.has(w.id);g+=`<g fill="${rec?'var(--ok)':q.c}" stroke="var(--card)" stroke-width="1.5">${SHAPE[rec?'dia':q.sh?q.sh(w):'dot'](X,q.y(v),rec?r+.8:r)}</g>`})}
  g+=`<g class="cr" visibility="hidden"><line y1="${T}" y2="${H-28}" stroke="var(--ink)" opacity=".5"/>${PN.map(()=>`<circle r="8" fill="none" stroke="var(--ink)" stroke-width="1.5"/>`).join('')}</g>`;
  el.innerHTML=`<svg height="${H}" viewBox="0 0 ${W} ${H}" tabindex="0" role="img" aria-label="${aria} Use the left and right arrow keys to step through workouts.">${g}</svg>`;
  const svg=el.firstChild,c=svg.querySelector('.cr'),l=c.children[0];let at=-1;
  const show=i=>{at=i;const w=ws[i],X=x(w.d),R=svg.getBoundingClientRect();c.setAttribute('visibility','visible');l.setAttribute('x1',X);l.setAttribute('x2',X);let ty=null;
    PN.forEach((q,j)=>{const v=q.get(w),k=c.children[j+1];k.setAttribute('cx',X);k.setAttribute('cy',v==null?-99:q.y(v));if(v!=null&&ty==null)ty=q.y(v)});tip(tipf(w),R.left+X,R.top+(ty??T))};
  const hide=()=>{c.setAttribute('visibility','hidden');tip()};
  svg.onpointermove=e=>{const X=e.clientX-svg.getBoundingClientRect().left;let b=0;ws.forEach((w,i)=>{if(Math.abs(x(w.d)-X)<Math.abs(x(ws[b].d)-X))b=i});show(b)};svg.onpointerleave=hide;svg.onblur=hide;
  svg.onkeydown=e=>{if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();show(Math.max(0,Math.min(ws.length-1,at<0?ws.length-1:at+(e.key==='ArrowRight'?1:-1))))}}}
const tipEl=$('#tip');function tip(t,x,y){if(!t){tipEl.hidden=true;return}tipEl.textContent=t;tipEl.hidden=false;const w=tipEl.offsetWidth,h=tipEl.offsetHeight;tipEl.style.left=Math.max(8,Math.min(innerWidth-w-8,x+14))+'px';tipEl.style.top=(y-h-14<8?y+18:y-h-14)+'px'}
/* ---------- live values ---------- */
const lv={hr:142,hist:[],pace:346,dist:4.21};for(let i=0;i<90;i++)lv.hist.push(140);
const day={steps:6412,kcal:486,bpm:72,ts:0,th:0};
const hhmm=s=>p2(Math.floor(s/3600)%24)+':'+p2(Math.floor(s%3600/60));
const LOST=14*3600+26*60+12, STALE=(LAST-TODAY)*86400+21*3600+40*60;
const lost=()=>st.mode==='lost', stale=()=>st.sc==='stale', off=()=>lost()||stale();
const ago=s=>s<5?'just now':s<60?s+' s ago':s<3600?Math.floor(s/60)+' min ago':s<86400?Math.floor(s/3600)+' h ago':Math.floor(s/86400)+' days ago';
const when=t=>stale()?`${wd(LAST)} ${dm(LAST)}, ${hhmm(t+86400*4)}`:lost()?'Last at '+hhmm(t):ago(nowS()-t);
const live=()=>st.mode==='run'||st.mode==='gym', busy=()=>live()||lost();
const RUN0=14*3600+7*60+44, GYM0=13*3600+58*60+20, REST=95;
const liveSport=()=>st.mode==='gym'?'strength':'running';
const elapsed=()=>(lost()?LOST:nowS())-(st.mode==='gym'?GYM0:RUN0);
const vals=a=>`<div class="vals">${a.map(([l,id,v,u])=>`<div><div class="lab">${l}</div><div class="n"><span ${id?`data-v="${id}"`:''}>${v}</span>${u?` <small>${u}</small>`:''}</div></div>`).join('')}</div>`;
function liveHTML(){
  if(st.mode==='done'){const w=FINISHED;return`<section class="card live" data-a="live"><div class="who">${ic('running','running')}<div><h2>${w.title}</h2><p class="mut">Finished 14:54, saved</p></div></div>${vals([['Time','',clock(w.sec)],['Distance','',num(w.dist,2),'km'],['Pace','',mmss(w.sec/w.dist),'/km'],['Avg heart rate','',w.hr,'bpm']])}<div class="spw"><p class="mut">Totals and insights now include this run.</p><a class="lk" href="#workout-${w.id}">Open workout</a></div></section>`}
  const sp=liveSport(),L=lost();
  return`<section class="card live${L?' gone':''}" data-a="live"><div class="who">${ic(sp,L?'mut':sp)}<div><h2>${SPORT[sp]}</h2>${L?`<div class="st low">${ic('off')}Connection lost</div>`:`<div class="st"><span class="dot on"></span>Live</div>`}</div></div>
  ${sp==='running'?vals([['Elapsed','el',''],['Heart rate','hr','','bpm'],['Distance','km','','km'],[L?'Last pace':'Pace now','pc','','/km']]):vals([['Elapsed','el',''],['Heart rate','hr','','bpm'],['Exercise','','Bench press'],['Set','','3 of 4'],['Rest','rest','']])}
  <div class="spw"><div class="lab">${L?'Heart rate until 14:26':'Heart rate, last 3 min'}</div><svg class="sp" data-v="spark" viewBox="0 0 100 64" preserveAspectRatio="none" role="img" aria-label="${L?'Heart rate until the connection was lost at 14:26':'Heart rate over the last 3 minutes'}"></svg></div>
  ${L?'<p class="mut full">These are the last values received, at 14:26. New ones appear here by themselves when the connection returns.</p>':''}</section>`}
const setV=(k,t)=>$$(`[data-v="${k}"]`).forEach(e=>{if(e.textContent!==String(t))e.textContent=t});
const pulse=k=>$$(`[data-v="${k}"]`).forEach(e=>{e.classList.remove('up');void e.offsetWidth;e.classList.add('up')});
function tick(sim){const n=nowS();
  if(live()&&sim){const tg=st.mode==='run'?143:112;lv.hr+=(tg-lv.hr)*.08+(Math.random()-.5)*2.4;lv.hist.push(lv.hr);if(lv.hist.length>90)lv.hist.shift();
    if(st.mode==='run'){lv.pace+=(345-lv.pace)*.1+(Math.random()-.5)*4;lv.dist+=1/lv.pace}
    day.bpm=Math.round(lv.hr);day.th=n;if(st.mode==='run'){day.steps+=2+(Math.random()>.3);day.kcal+=Math.random()<.19?1:0;day.ts=n}}
  else if(sim&&!off()){if(n-day.ts>=90){day.steps+=12+Math.floor(Math.random()*40);day.kcal+=2;day.ts=n;['steps','kcal'].forEach(pulse)}if(n-day.th>=300){day.bpm=68+Math.floor(Math.random()*9);day.th=n;pulse('bpm')}}
  setV('steps',num(day.steps));setV('kcal',num(day.kcal));setV('bpm',day.bpm);setV('as',when(day.ts));setV('ah',when(day.th));
  if(busy()){setV('el',clock(elapsed()));setV('hr',Math.round(lv.hr));setV('km',num(lv.dist,2));setV('pc',mmss(lv.pace));
    if(st.mode==='gym'){const r=(elapsed()-40)%(REST+45);setV('rest',r<REST?mmss(REST-r):'Lifting')}
    const h=lv.hist,a=Math.min(...h)-3,b=Math.max(...h)+3,sc=lost()?66:100;$$('[data-v=spark]').forEach(s=>s.innerHTML=`<path d="${h.map((v,i)=>(i?'L':'M')+(i/(h.length-1)*sc).toFixed(1)+' '+(62-(v-a)/(b-a)*58).toFixed(1)).join('')}" fill="none" stroke="var(${lost()?'--mut':'--hr'})" stroke-width="2" vector-effect="non-scaling-stroke" stroke-linejoin="round"/>${lost()?'<path d="M66 2V62M100 2V62" stroke="var(--mut)" stroke-dasharray="3 4" vector-effect="non-scaling-stroke"/>':''}`)}
  $('#synct').textContent=st.sc==='load'?'Connecting':off()?`iPhone not reachable · last data ${stale()?dm(LAST):hhmm(LOST)}`:live()?'Live':'Updated '+ago(n-Math.max(day.ts,day.th));
  $('#syncdot').className='dot'+(live()&&st.sc==='normal'?' on':off()?' bad':' off');
  if(!$('#pop').hidden)popHTML()}
function popHTML(){const g=s=>log.find(w=>s.includes(w.sport)&&!w.isNew),f=w=>{const t=w.min*60+w.sec+240;return`${wd(w.d)} ${dm(w.d)}, ${hhmm(t)}`};
  $('#pop').innerHTML=`<p>Last data received</p>`+[['Apple Watch',when(day.th)],['iPhone',when(Math.max(day.ts,day.th))],['Strava',f(g(['running','cycling','skating']))],['Progressa',f(g(['strength']))]].map(([a,b])=>`<div><span>${a}</span><span class="mut">${b}</span></div>`).join('')}
/* ---------- shared page parts ---------- */
const has=()=>Object.keys(SPORT).filter(s=>log.some(w=>w.sport===s));
const HEAD={plan:'Plan',cycling:'Cycling',strength:'Strength',skating:'Skating',heart:'Heart',sleep:'Sleep',recovery:'Recovery',body:'Body',workouts:'All workouts',preferences:'Settings',workout:'Workout'};
const top=(t,i,c)=>`<header class="top"><h1>${i?ic(i,SPORT[i]?i:'mut'):''}${t}</h1>${c===false?'':`<div class="ctl"><button class="sw" id="cmp" role="switch" aria-checked="${st.cmp&&st.per!=='all'}" ${st.per==='all'?'disabled':''}><i></i>${st.per==='all'?'No previous period for All time':'Compare with previous period'}</button><div class="seg" role="group" aria-label="Period">${Object.entries(PER).map(([k,v])=>`<button id="per-${k}" data-per="${k}" aria-pressed="${st.per===k}">${v}</button>`).join('')}</div></div>`}</header>`;
const cmpNote=p=>st.cmp&&st.per!=='all'?`${span(p.s,p.e)}, compared with the ${p.prev}`:span(p.s,p.e);
const sub=(p,sp)=>`<div class="week"><span>${cmpNote(p)}</span>${FLT[sp]?`<div class="seg sm" role="group" aria-label="Show">${[['','All'],...Object.entries(FLT[sp]).map(([k,v])=>[k,v[0]])].map(([k,v])=>`<button id="f-${sp}-${k||'all'}" data-flt="${sp}:${k}" aria-pressed="${(st.flt[sp]||'')===k}">${v}</button>`).join('')}</div>`:''}</div>`;
const banner=()=>stale()?`<section class="card note" data-a="note">${ic('warn')}<div><h2>No new data since Sunday 20 December, 21:40</h2><p class="mut">Workouts after that are missing here, so totals, insights and this week’s plan may be incomplete. Open Quantivita on your iPhone to send them.</p></div><button class="btn" id="src">See sources</button></section>`:'';
const sw=(f)=>`<svg viewBox="0 0 14 14"><rect width="14" height="14" rx="3" fill="${f}"/></svg>`;
const kpi=a=>`<section class="card kpi" data-a="kpi" style="--k:${a.length}">${a.map(([l,v,u,d])=>`<div><div class="lab">${l}</div><div class="n">${v}${u?` <small>${u}</small>`:''}</div><div class="dl">${d||''}</div></div>`).join('')}</section>`;
const chart=(id,to,h,lg,cls)=>`<section class="card${cls?' '+cls:''}" id="s-${to}" data-a="${to}"><div class="hd"><h2>${h}</h2><div class="lg">${lg||''}</div></div><div class="ch" id="${id}"></div></section>`;
/* Sortable table. cols: [key, label, sort value, cell, right-aligned] */
function table(key,cols,ws,o={}){const s=st.sort[key]||{k:'d',dir:-1},c=cols.find(x=>x[0]===s.k)[2],n=o.n||12;
  const rows=[...ws].sort((a,b)=>{const x=c(a),y=c(b);if(x==null)return 1;if(y==null)return-1;return(x<y?-1:x>y?1:0)*s.dir||b.d-a.d}),sh=st.all[key]?rows:rows.slice(0,n);
  return`<div class="scroll"><table><thead><tr>${cols.map(([k,l,,,r])=>`<th${r?' class="r"':''}${s.k===k?` aria-sort="${s.dir>0?'ascending':'descending'}"`:''}><button id="so-${k}" data-sort="${key}:${k}">${l}${s.k===k?(s.dir>0?' ↑':' ↓'):''}</button></th>`).join('')}</tr></thead><tbody>${sh.map(x=>`<tr ${o.row?o.row(x):''}${x.isNew?' class="new"':''}>${cols.map(([,,,f,r])=>`<td${r?' class="r"':''}>${f(x)}</td>`).join('')}</tr>`).join('')}</tbody></table></div>${rows.length>n?`<button class="btn" id="more" data-more="${key}">${st.all[key]?`Show ${n}`:`Show all ${rows.length}`}</button>`:''}`}
const newTag=w=>w.isNew?'<span class="tag">New</span>':'', none='<span class="mut">No data</span>';
const cDate=['d','Date',w=>w.d*1440+w.min,w=>`${wd(w.d)} ${dmy(w.d)}`],cHr=['hr','Avg heart rate',w=>w.hr,w=>w.hr?w.hr+' bpm':none,1],cSec=['sec','Time',w=>w.sec,w=>clock(w.sec),1],cDist=['dist','Distance',w=>w.dist,w=>num(w.dist,2)+' km',1];
const kmh=w=>w.dist/w.sec*3600,wKmh=a=>sum(a,x=>x.dist)/sum(a,x=>x.sec)*3600;
const cKmh=['v','Speed',kmh,w=>num(kmh(w),1)+' km/h',1];
const rowGo=w=>w.sport==='running'?`data-id="${w.id}"`:`data-go="${w.sport}"`;
const mixed=[['title','Workout',w=>w.title,w=>ic(w.sport,w.sport)+w.title+newTag(w)],cDate,['size','Distance or volume',w=>w.dist??w.vol/1e6,w=>w.vol?num(w.vol)+' kg':num(w.dist,2)+' km',1],cSec,['rate','Pace, speed or sets',w=>w.dist?kmh(w):w.sets/1e3,w=>w.sport==='running'?mmss(w.sec/w.dist)+' /km':w.dist?num(kmh(w),1)+' km/h':pl(w.sets,'set'),1],cHr];
function zones(w,word){const z=[0,1,2,3,4].map(i=>sum(w,x=>x.zones?x.zones[i]:0)),zt=sum(z,x=>x)||1,zm=Math.max(...z,1),no=w.filter(x=>!x.hr).length;
  return`<section class="card" id="s-zones"><div class="hd"><h2>Time in heart rate zones</h2></div>${ZONES.map(([n,r],i)=>`<div class="zn"><b class="n">${n}</b><span class="mut">${r}</span><div class="tr"><i style="width:${z[i]/zm*100}%"></i></div><span>${z[i]?hm(z[i]):'0 min'}</span><span class="mut">${Math.round(z[i]/zt*100)}%</span></div>`).join('')}<p class="mut" style="margin-top:8px">Ranges in bpm.${no?` ${pl(no,word)} without heart rate ${no>1?'are':'is'} not included.`:''}</p></section>`}
const rec=t=>`<span class="rec">${ic('rec')}${t||'Record'}</span>`;
/* ---------- this week ---------- */
const STAT={done:['Done','check','ok'],missed:['Missed','warn','warn'],live:['In progress','ring','mint'],today:['Today','ring','mint'],planned:['Planned','ring','mut'],nodata:['No data yet','dash','mut']};
function thisWeek(){return PLAN[0].days.map((s,i)=>{const d=PLAN[0].m+i,w=log.find(x=>x.d===d&&x.sport===s.sp);
  return{...s,d,w,st:w?'done':d>asOf()&&d<TODAY?'nodata':d<TODAY?'missed':d===TODAY?((st.mode==='run'||lost())?'live':'today'):'planned'}})}
const what=s=>s.t+(s.km?` ${s.km} km`:'');
const chip=k=>`<span class="stt" style="color:var(--${STAT[k][2]})">${ic(STAT[k][1])}${STAT[k][0]}</span>`;
function weekLine(W){const n=k=>W.filter(x=>x.st===k).length,left=W.filter(x=>['today','live','planned'].includes(x.st));
  return[`${n('done')} done`,n('missed')&&`${n('missed')} missed`,n('nodata')&&`${n('nodata')} without data`,`${left.length} to go, ${hm(sum(left,x=>x.s))}`].filter(Boolean).join(' · ')}
const weekGrid=(W,big)=>`<div class="days">${W.map(s=>`<div class="day ${s.st==='live'?'today':s.st}"><div class="lab">${wd(s.d)} ${dt(s.d).getUTCDate()}</div><div class="t">${ic(s.sp,s.sp)}<span>${s.w&&s.w.dist&&big?`${s.w.title} ${num(s.w.dist,1)} km`:what(s)}</span></div>${big?`<div class="mut">${s.w?`${hm(s.w.sec)}, planned ${hm(s.s)}`:hm(s.s)}</div>`:''}${chip(s.st)}</div>`).join('')}</div>`;
/* ---------- overview ---------- */
function overview(p){const all=insights(p),pick=[];for(const i of all)if(!pick.some(x=>x.sp===i.sp))pick.push(i);for(const i of all)if(pick.length<3&&!pick.includes(i))pick.push(i);
  const W=thisWeek(),sp=has(),dim=off()?' dim':'',tv=(l,k,u,a)=>`<div><span class="lab">${l}</span><span class="n"><span data-v="${k}"></span>${u?` <small>${u}</small>`:''}</span><span class="a" data-v="${a}"></span></div>`;
  const H=(l,v,u,c,lo,hi,a,b,x,est,out)=>{const q=n=>(n-a)/(b-a)*100;return`<div><div class="lab">${l}</div><div class="n">${v}${u?` <small>${u}</small>`:''}${est?' <span class="est">Estimate</span>':''}</div><div class="rng"><i style="left:${q(lo[0])}%;width:${q(hi[0])-q(lo[0])}%"></i><b style="left:${q(x)}%;background:var(--${c})"></b></div><div class="a${out?' low':''}">${out||'Normal'}: <span>${lo[1]}–${hi[1]}</span></div></div>`};
  return top('Overview','')+`<div class="body"><div class="week"><span>Thursday 24 December</span></div>${banner()}
  ${st.mode==='none'?'':liveHTML()}
  <div class="nowrow" data-a="now"><section class="card tdy${dim}"><h2>${stale()?'Last values':'Today'}</h2>${tv('Steps','steps','','as')}${tv('Energy','kcal','kcal','as')}${tv('Heart rate','bpm','bpm','ah')}</section>
  <section class="card wkc"><div class="hd"><h2>This week</h2><p>${weekLine(W)} <a class="lk" href="#plan" style="margin-left:14px">Open plan</a></p></div>${weekGrid(W)}</section></div>
  ${insHTML(pick.slice(0,3).sort((a,b)=>b.sc-a.sc),1)}
  <div class="sports" data-a="sports" style="--k:${Math.min(4,sp.length)}">${sp.map(s=>{const w=cur(s,p),g=s==='strength',f=g?x=>x.vol:x=>x.dist,v=sum(w,f);return`<a class="card sport" href="#${s}"><h2>${ic(s,s)}${SPORT[s]}${ic('go').replace('"ic"','"ic go"')}</h2><div class="n big">${g?num(v):km(v)} <small>${g?'kg':'km'}</small></div><div class="dl">${delta(a=>sum(a,f),s,p).replace(/(more|less)$/,'$1 than '+(p.prev||''))}</div><div class="two"><span>${pl(w.length,'session')}</span><span>${hm(sum(w,x=>x.sec))}</span></div>${spark(w,p,f,s)}</a>`}).join('')}</div>
  ${chart('c-hours','hours','Training hours per week',['strength','running','cycling','skating'].filter(s=>sp.includes(s)).map(s=>`<span>${sw(`url(#p-${s})`)}${SPORT[s]}</span>`).join('')+'<span>Dashed: week not complete</span>')}
  <section class="card health${dim}" data-a="health">${H('Recovery','71','%','info',[60,'60'],[84,'84%'],30,100,71,1)}${H('Sleep','6 h 04','','info',[395,'6 h 35'],[465,'7 h 45'],320,520,364,0,'Below normal')}${H('HRV','58','ms','info',[49,'49'],[66,'66 ms'],30,85,58)}${H('Resting HR','50','bpm','hr',[48,'48'],[53,'53 bpm'],42,60,50)}<p class="mut full">${stale()?'Last measured on Sunday 20 December.':'Measured last night.'} Your normal range comes from the last 60 days.</p></section>
  <section class="card" data-a="last"><div class="hd"><h2>Last five workouts</h2><a class="lk" href="#workouts">All workouts</a></div><div class="scroll"><table><thead><tr>${mixed.map(c=>`<th${c[4]?' class="r"':''}>${c[1]}</th>`).join('')}</tr></thead><tbody>${log.slice(0,5).map(w=>`<tr ${rowGo(w)}${w.isNew?' class="new"':''}>${mixed.map(c=>`<td${c[4]?' class="r"':''}>${c[3](w)}</td>`).join('')}</tr>`).join('')}</tbody></table></div></section></div>`}
/* ---------- sport pages ---------- */
const volNote=p=>`<span>km. Dashed: ${p.unit} not complete</span>`;
const pageIns=(sp,p)=>insHTML(insights(p).filter(i=>i.sp===sp).slice(0,3));
const emptyPage=(sp,p)=>`<section class="card"><h2>Nothing recorded in this period</h2><p class="mut" style="margin-top:6px">Choose a longer period${st.flt[sp]?' or show all sessions':''}.</p></section></div>`;
function running(p){const w=cur('running',p),h=wHr(w),R='running',no=w.some(x=>!x.hr);
  let o=top('Running','running')+`<div class="body">${sub(p,R)}${banner()}`;if(!w.length)return o+emptyPage(R,p);
  return o+kpi([['Distance',km(sum(w,x=>x.dist)),'km',delta(a=>sum(a,x=>x.dist),R,p)],['Sessions',w.length,'',delta(a=>a.length,R,p,'n')],['Time',hm(sum(w,x=>x.sec)),'',delta(a=>sum(a,x=>x.sec),R,p)],['Avg pace',mmss(wPace(w)),'/km',delta(wPace,R,p,'pace')],['Avg heart rate',h?Math.round(h):'No data',h?'bpm':'',delta(wHr,R,p,'bpm')]])
  +pageIns(R,p)+chart('c-vol','volume',`Distance per ${p.unit}`,volNote(p))
  +chart('c-pace','pace','Pace and heart rate per run',Object.entries(KIND).filter(([k])=>w.some(x=>x.kind===k)).map(([,[t,s]])=>lgShape(s,t)).join('')+lgDash(isLong(p)?'Easy runs, monthly average':'Trend of easy runs')+(no?lgX('No heart rate recorded'):''))
  +`<div class="two-col" data-a="zones">${zones(w,'run')}
  <section class="card" id="s-best"><div class="hd"><h2>Best times</h2></div><div class="scroll"><table><thead><tr><th style="padding-left:0">Distance</th><th class="r">Time</th><th class="r">Pace</th><th>Date</th><th></th></tr></thead><tbody>${[[1,'1 km'],[5,'5 km'],[10,'10 km'],[21.1,'Half marathon']].map(([n,l])=>{const b=best(w,n),a=best(log.filter(x=>x.sport===R),n);return`<tr><td style="padding-left:0">${l}</td>${b?`<td class="r n">${clock(b.t)}</td><td class="r mut">${mmss(b.t/(n===21.1?21.0975:n))} /km</td><td class="mut">${dmy(b.w.d)}</td><td>${a.t===b.t?rec():''}</td>`:`<td colspan="4" class="mut">No run this long in this period</td>`}</tr>`}).join('')}</tbody></table></div><p class="mut" style="margin-top:12px">Fastest consecutive full kilometres within one run.</p></section></div>
  <section class="card" id="s-runs" data-a="runs"><div class="hd"><h2>All runs</h2><p>${pl(w.length,'run')}</p></div>${table(R,[cDate,['title','Run',x=>x.title,x=>x.title+newTag(x)],cDist,cSec,['pace','Pace',x=>x.sec/x.dist,x=>mmss(x.sec/x.dist)+' /km',1],cHr,['elev','Climb',x=>x.elev,x=>x.elev+' m',1]],w,{row:x=>`data-id="${x.id}"`})}</section></div>`}
const wBy=(a,f)=>{a=a.filter(x=>f(x)!=null);return a.length?sum(a,x=>f(x)*x.sec)/sum(a,x=>x.sec):null};
const rideInfo=x=>[x.power&&`${x.power} W (norm. ${x.np})`,`${x.cad} rpm`,x.elev!=null&&`${x.elev} m climb`].filter(Boolean).join(' · ');
function cycling(p){const C='cycling',w=cur(C,p);let o=top('Cycling',C)+`<div class="body">${sub(p,C)}${banner()}`;if(!w.length)return o+emptyPage(C,p);
  const pw=w.filter(x=>x.power),ou=w.filter(x=>!x.indoor),lg=[...w].sort((a,b)=>b.dist-a.dist)[0],all=log.filter(x=>x.sport===C),top1=(f,l,fmt,s)=>{const c=s.filter(x=>f(x)!=null);if(!c.length)return'';const b=c.reduce((a,x)=>f(x)>f(a)?x:a),r=all.every(x=>f(x)==null||f(x)<=f(b));return`<tr><td style="padding-left:0">${l}</td><td class="r n">${fmt(f(b))}</td><td class="mut">${dmy(b.d)}</td><td>${r?rec():''}</td></tr>`};
  const tw=w.filter(x=>x.indoor).length>=ou.length?'indoor':'outdoor',nt=w.filter(x=>x.indoor===(tw==='indoor')).length>=5;
  const more=[pw.length&&['Average power',Math.round(wBy(pw,x=>x.power)),'W',`From ${pl(pw.length,'ride')} with a power meter`],pw.length&&['Normalized',Math.round(wBy(pw,x=>x.np)),'W','Power, same rides'],['Cadence',Math.round(wBy(w,x=>x.cad)),'rpm',''],['Longest ride',num(lg.dist,1),'km',`${lg.title}, ${dmy(lg.d)}`],ou.length&&['Climb',num(sum(ou,x=>x.elev)),'m',`From ${pl(ou.length,'outdoor ride')}`]].filter(Boolean);
  return o+kpi([['Distance',km(sum(w,x=>x.dist)),'km',delta(a=>sum(a,x=>x.dist),C,p)],['Sessions',w.length,'',delta(a=>a.length,C,p,'n')],['Time',hm(sum(w,x=>x.sec)),'',delta(a=>sum(a,x=>x.sec),C,p)],['Avg speed',num(wKmh(w),1),'km/h',delta(wKmh,C,p,'spd')],['Avg heart rate',Math.round(wHr(w)),'bpm',delta(wHr,C,p,'bpm')]])
  +pageIns(C,p)+kpi(more).replace('data-a="kpi"','data-a="kpi2"')
  +chart('c-vol','volume',`Distance per ${p.unit}`,`<span>${sw('var(--cycling)')}Outdoor</span><span>${sw('url(#p-cycling)')}Indoor</span>`+volNote(p))
  +chart('c-pace','pace',pw.length?'Speed, heart rate and power per ride':'Speed and heart rate per ride',(ou.length?lgShape('dot','Outdoor'):'')+(ou.length<w.length?lgShape('sq','Indoor'):'')+(nt?lgDash(`${isLong(p)?'Monthly average of':'Trend of'} ${tw} rides`):'')+(pw.length?`<span><svg viewBox="0 0 14 14"><circle cx="7" cy="7" r="4" fill="none" stroke="var(--mut)" stroke-width="1.6"/></svg>Normalized power</span>`:''))
  +`<div class="two-col" data-a="zones">${zones(w,'ride')}<section class="card" id="s-best"><div class="hd"><h2>Bests</h2></div><div class="scroll"><table><thead><tr><th style="padding-left:0">Best</th><th class="r">Value</th><th>Date</th><th></th></tr></thead><tbody>${top1(x=>x.dist,'Longest ride',v=>num(v,1)+' km',w)}${top1(x=>x.sec,'Longest time',hm,w)}${top1(kmh,'Fastest average',v=>num(v,1)+' km/h',w)}${top1(x=>x.elev,'Most climb',v=>v+' m',w)}${top1(x=>x.np,'Normalized power',v=>v+' W',w)}</tbody></table></div></section></div>
  <section class="card" id="s-rides" data-a="rides"><div class="hd"><h2>All rides</h2><p>${pl(w.length,'ride')}</p></div>${table(C,[cDate,['title','Ride',x=>x.title,x=>x.title],cDist,cSec,cKmh,cHr,['info','Details',x=>x.np??x.elev/1e3,rideInfo]],w)}</section></div>`}
const lifts=(n,ws)=>ws.flatMap(w=>w.ex.filter(q=>q.name===n).map(q=>({...q,id:w.id,d:w.d,min:w.min})));
function strength(p){const S='strength',w=cur(S,p);let o=top('Strength',S)+`<div class="body">${sub(p,S)}${banner()}`;if(!w.length)return o+emptyPage(S,p);
  const bs=buckets(w,p,p.unit).filter(b=>b.b>=p.s),wk=b=>Math.max(1,(Math.min(b.b,asOf(),p.e)-Math.max(b.a,p.s)+1)/7),cell=(b,m)=>{const n=sum(b.w,x=>sum(x.ex.filter(q=>q.m===m),q=>q.sets));return p.unit==='month'?n/wk(b):n},mx=Math.max(1,...bs.flatMap(b=>MUSCLES.map(m=>cell(b,m))));
  const L=Object.keys(EX).map(n=>{const h=lifts(n,w);return h.length?{n,m:EX[n][0],l:h[0],f:h.at(-1),c:h.length,d:h[0].d,min:0}:null}).filter(Boolean),ch=x=>x.c>1?x.l.rm-x.f.rm:null;
  return o+kpi([['Sessions',w.length,'',delta(a=>a.length,S,p,'n')],['Sets',num(sum(w,x=>x.sets)),'',delta(a=>sum(a,x=>x.sets),S,p)],['Volume',num(sum(w,x=>x.vol)),'kg',delta(a=>sum(a,x=>x.vol),S,p)],['Time',hm(sum(w,x=>x.sec)),'',delta(a=>sum(a,x=>x.sec),S,p)]])
  +pageIns(S,p)
  +`<section class="card" id="s-muscle" data-a="muscle"><div class="hd"><h2>Sets per muscle group per week</h2><p>${p.unit==='month'?'Weekly average per month':'Dashed: week not complete'}</p></div><div class="scroll"><table class="heat"><thead><tr><th></th>${bs.map(b=>`<th>${b.lab}</th>`).join('')}</tr></thead><tbody>${MUSCLES.map(m=>`<tr><th scope="row">${m}</th>${bs.map(b=>{const v=cell(b,m),k=v/mx;return`<td><span data-tip="${esc(`${num(v,v%1?1:0)} sets\n${m}, ${b.long}${b.part?' (partial)':''}`)}" class="${b.part?'pt':''}" style="--a:${Math.round(k*40+(v?6:0))}%">${v?num(v,p.unit==='month'&&v%1?1:0):'0'}</span></td>`}).join('')}</tr>`).join('')}</tbody></table></div></section>`
  +`<section class="card" id="s-rm" data-a="rm"><div class="hd"><h2>Estimated 1RM <span class="est">Estimate</span></h2><div class="lg">${`<span><svg viewBox="0 0 14 14" fill="var(--ok)">${SHAPE.dia(7,7,4.5)}</svg>Record at the time</span>`}<label class="sel">Exercise <select id="ex">${Object.keys(EX).map(n=>`<option${n===st.ex?' selected':''}>${n}</option>`).join('')}</select></label></div></div><div class="ch" id="c-rm"></div><p class="mut" style="margin-top:10px">Calculated from weight and reps of the working sets with the Epley formula. Not a tested maximum.</p></section>
  <section class="card" id="s-lifts" data-a="lifts"><div class="hd"><h2>Exercises</h2><p>Select a row to show it in the chart</p></div>${table('lifts',[['title','Exercise',x=>x.n,x=>x.n+(x.n===st.ex?' <span class="mut">(in chart)</span>':'')],['m','Muscle group',x=>x.m,x=>x.m],['last','Last performance',x=>x.l.kg,x=>`${x.l.sets} × ${x.l.reps}, ${num(x.l.kg,x.l.kg%1?1:0)} kg`,1],['d','Date',x=>x.d,x=>dmy(x.d),1],['rm','Est. 1RM',x=>x.l.rm,x=>num(x.l.rm,1)+' kg',1],['ch','Change in this period',ch,x=>{const v=ch(x);return v==null?'<span class="mut">Not enough data yet</span>':(v>0?'+':v<0?'−':'')+num(Math.abs(v),1)+' kg'},1]],L,{row:x=>`data-ex="${x.n}"`})}</section>
  <section class="card" id="s-sess" data-a="sess"><div class="hd"><h2>All sessions</h2><p>${pl(w.length,'session')}</p></div>${table(S,[cDate,['title','Session',x=>x.title,x=>x.title],['sets','Sets',x=>x.sets,x=>x.sets,1],['vol','Volume',x=>x.vol,x=>num(x.vol)+' kg',1],cSec,cHr],w,{n:8})}</section></div>`}
function skating(p){const S='skating',w=cur(S,p),n=log.filter(x=>x.sport===S).length,thin=n<4;let o=top('Skating',S)+`<div class="body">${sub(p,S)}${banner()}`;if(!w.length)return o+emptyPage(S,p);
  const ice=w.filter(x=>x.ice),se=ice.find(x=>x.id===st.lapId)||ice[0],bl=ice.length?ice.reduce((a,x)=>x.lap<a.lap?x:a):null;if(se)st.lapId=se.id;
  o+=kpi([['Distance',km(sum(w,x=>x.dist)),'km',delta(a=>sum(a,x=>x.dist),S,p)],['Sessions',w.length,'',delta(a=>a.length,S,p,'n')],['Time',hm(sum(w,x=>x.sec)),'',delta(a=>sum(a,x=>x.sec),S,p)],['Avg speed',num(wKmh(w),1),'km/h',delta(wKmh,S,p,'spd')],bl&&['Best lap, 400 m',num(bl.lap,1),'s',dmy(bl.d)]].filter(Boolean));
  o+=thin?`<section class="card" data-a="ins"><h2>Two sessions so far</h2><p class="mut" style="margin-top:6px;max-width:70ch">Trends, insights and comparisons start at four sessions, two more from here. Until then you see each session on its own.</p></section>`
    :pageIns(S,p)+chart('c-vol','volume',`Distance per ${p.unit}`,`<span>${sw('var(--skating)')}Ice</span><span>${sw('url(#p-skating)')}Road</span>`+volNote(p))+chart('c-pace','pace','Speed and heart rate per session',(w.some(x=>x.ice)?lgShape('dot','Ice'):'')+(w.some(x=>!x.ice)?lgShape('sq','Road'):''));
  if(se){const s=[...se.laps].sort((a,b)=>a-b);o+=`<section class="card" id="s-laps" data-a="laps"><div class="hd"><h2>Lap times in one session</h2><div class="lg"><label class="sel">Session <select id="lapsel">${ice.map(x=>`<option value="${x.id}"${x===se?' selected':''}>${wd(x.d)} ${dmy(x.d)}, ${num(x.dist,1)} km</option>`).join('')}</select></label></div></div><p class="mut" style="margin:-6px 0 12px">${se.laps.length} laps of 400 m. Best ${num(se.lap,1)} s, middle lap ${num(s[s.length>>1],1)} s.</p><div class="ch" id="c-laps"></div></section>`}
  if(!thin&&ice.length)o+=chart('c-best','best','Best lap per ice session',`<span><svg viewBox="0 0 14 14" fill="var(--ok)">${SHAPE.dia(7,7,4.5)}</svg>Record at the time</span>`);
  return o+`<section class="card" id="s-sess" data-a="sess"><div class="hd"><h2>All sessions</h2><p>${pl(w.length,'session')}${w.some(x=>!x.ice)?'. Road sessions have no laps':''}</p></div>${table(S,[cDate,['title','Session',x=>x.title,x=>x.title],cDist,cSec,cKmh,cHr,['lap','Best lap',x=>x.lap,x=>x.lap?num(x.lap,1)+' s':'<span class="mut">Road</span>',1]],w,{row:x=>x.ice?`data-lap="${x.id}"`:''})}</section></div>`}
function lapChart(el,w){if(!el||!w)return;const W=el.clientWidth,H=210,L=48,T=12,B=26,a=Math.floor((Math.min(...w.laps)-1)/5)*5,b=Math.ceil((Math.max(...w.laps)+1)/5)*5,n=w.laps.length,x=i=>L+10+i/(n-1)*(W-L-22),y=v=>T+(v-a)/(b-a)*(H-T-B);let g='';
  for(let v=a;v<=b;v+=5)g+=`<line x1="${L}" x2="${W}" y1="${y(v)}" y2="${y(v)}" stroke="var(--grid)"/><text x="${L-10}" y="${y(v)+4}" text-anchor="end">${v} s</text>`;
  for(let i=0;i<n;i+=10)g+=`<text x="${x(i)}" y="${H-5}" text-anchor="middle">Lap ${i+1}</text>`;
  g+=`<path d="${w.laps.map((v,i)=>(i?'L':'M')+x(i).toFixed(1)+' '+y(v).toFixed(1)).join('')}" fill="none" stroke="var(--skating)" opacity=".5"/>`;
  const bi=w.laps.indexOf(w.lap);w.laps.forEach((v,i)=>{const bst=i===bi;g+=`<g class="bar" tabindex="${bst?0:-1}" data-tip="${num(v,1)} s\nLap ${i+1} of ${n}${bst?'\nBest lap of this session':''}"><rect class="hit" x="${x(i)-(W-L)/n/2}" y="${T}" width="${(W-L)/n}" height="${H-T-B}"/><g class="fillr" fill="var(--${bst?'ok':'skating'})" stroke="var(--card)" stroke-width="1.5">${SHAPE[bst?'dia':'dot'](x(i),y(v),bst?5.5:4)}</g></g>`});
  g+=`<text x="${x(bi)}" y="${y(w.lap)-11}" text-anchor="middle" style="fill:var(--ink);font-weight:500">Best ${num(w.lap,1)} s</text>`;
  el.innerHTML=`<svg height="${H}" viewBox="0 0 ${W} ${H}">${g}</svg>`}
/* ---------- workout detail ---------- */
let trk=null;
function workout(id){const w=log.find(x=>x.id===id&&x.sport==='running')||log.find(x=>x.sport==='running');trk={w,s:stream(w)};const s=trk.s,pc=w.sec/w.dist;
  const sim=log.filter(x=>x.sport==='running'&&x.kind===w.kind&&x.d<w.d&&Math.abs(x.dist/w.dist-1)<=.15).slice(0,6),full=w.splits.length,rest=w.dist-full,last=w.sec-sum(w.splits,x=>x);
  const seg=[...w.splits.map((t,i)=>({n:i+1,t,p:t,a:i,b:i+1})),...(rest>.05?[{n:num(w.dist,2),t:last,p:last/rest,a:full,b:w.dist}]:[])].map(q=>{const m=s.filter(z=>z.km>=q.a&&z.km<=q.b);return{...q,hr:w.hr?avg(m,z=>z.hr):null,el:m.at(-1).el-m[0].el}}),lo=Math.min(...seg.map(q=>q.p)),hi=Math.max(...seg.map(q=>q.p));
  let cmp='<p class="mut">No earlier runs of this type within 15% of this distance.</p>';
  if(sim.length){const sp=wPace(sim),sh=wHr(sim),dp=Math.round(sp)-Math.round(pc),dh=w.hr&&sh?w.hr-Math.round(sh):null,all=[w,...sim],a=Math.min(...all.map(x=>x.sec/x.dist))-8,b=Math.max(...all.map(x=>x.sec/x.dist));
    cmp=`<p style="font-size:16px;max-width:80ch;margin-bottom:14px">${sim.length<3?'Not enough data yet for a comparison. ':`This run was ${Math.abs(dp)<3?'about as fast as':mmss(Math.abs(dp))+' /km '+(dp>0?'faster':'slower')+' than'} the average of ${sim.length} earlier ${{easy:'easy',long:'long',quality:'tempo or interval',race:'race'}[w.kind]} runs between ${num(Math.min(...sim.map(x=>x.dist)),1)} and ${num(Math.max(...sim.map(x=>x.dist)),1)} km${dh==null?'. Heart rate was not recorded.':Math.abs(dh)<2?', at about the same heart rate.':`, at a ${Math.abs(dh)} bpm ${dh<0?'lower':'higher'} heart rate.`}`}</p><div class="scroll"><table><thead><tr><th>Run</th><th>Date</th><th class="r">Distance</th><th>Pace</th><th class="r">Avg heart rate</th></tr></thead><tbody>${all.map((x,i)=>{const q=x.sec/x.dist;return`<tr ${i?`data-id="${x.id}"`:'class="this"'}><td>${i?x.title:`<b>${x.title}</b> <span class="mut">(this run)</span>`}</td><td>${wd(x.d)} ${dmy(x.d)}</td><td class="r">${num(x.dist,2)} km</td><td class="pb"><i style="width:${(b-q+8)/(b-a+8)*120}px;${i?'opacity:.5':''}"></i>${mmss(q)} /km</td><td class="r">${x.hr?x.hr+' bpm':none}</td></tr>`}).join('')}</tbody></table></div><p class="mut" style="margin-top:10px">A longer bar is a faster pace.</p>`}
  const X=s.map(q=>q.x),Y=s.map(q=>q.y),mx=Math.min(...X),my=Math.min(...Y),k=Math.min(470/(Math.max(...X)-mx),330/(Math.max(...Y)-my)),ox=(600-(Math.max(...X)-mx)*k)/2,oy=(460-(Math.max(...Y)-my)*k)/2;s.forEach(q=>{q.mx=ox+(q.x-mx)*k;q.my=oy+(q.y-my)*k});
  const path=s.map((q,i)=>(i?'L':'M')+q.mx.toFixed(1)+' '+q.my.toFixed(1)).join(''),ev=w.dist>12?5:w.dist>9?2:1,marks=[];for(let i=ev;i<w.dist-.3;i+=ev){const q=s[Math.round(i/w.dist*240)];marks.push(`<g transform="translate(${q.mx} ${q.my})"><g class="mk"><circle r="10" fill="var(--card)" stroke="var(--running)" stroke-width="1.5"/><text y="4" text-anchor="middle">${i}</text></g></g>`)}
  return`<header class="top"><h1>${ic('running','running')}${w.title}${newTag(w)}</h1><a class="lk" href="#running">${ic('back').replace('class="ic"','class="ic" style="width:16px;height:16px;vertical-align:-3px;margin-right:3px"')}Running</a></header><div class="body"><div class="week"><span>${['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][(w.d+3)%7]} ${dmy(w.d)}, ${hhmm(w.min*60)}</span></div>
  <div class="two-col det"><section class="card"><div class="sumg">${[['Distance',num(w.dist,2),'km'],['Time',clock(w.sec),''],['Avg pace',mmss(pc),'/km'],['Avg heart rate',w.hr||'No data',w.hr?'bpm':''],['Climb',w.elev,'m'],['Fastest km',mmss(Math.min(...w.splits)),'']].map(([l,v,u])=>`<div><div class="lab">${l}</div><div class="n${v==='No data'?' mut':''}">${v}${u?` <small>${u}</small>`:''}</div></div>`).join('')}</div>
   <div class="scroll"><table class="kmt"><thead><tr><th>Km</th><th>Pace</th><th class="r">Heart rate</th><th class="r">Height</th></tr></thead><tbody>${seg.map(q=>`<tr data-km="${(q.a+q.b)/2}"><td>${q.n}</td><td class="pb"><i style="width:${30+(hi-q.p)/(hi-lo||1)*70}px"></i>${mmss(q.p)}</td><td class="r">${q.hr?Math.round(q.hr)+' bpm':none}</td><td class="r">${q.el>=.5?'+':q.el<=-.5?'−':''}${Math.abs(Math.round(q.el))} m</td></tr>`).join('')}</tbody></table></div></section>
  <section class="card map"><svg viewBox="${Math.min(...s.map(q=>q.mx))-45} ${Math.min(...s.map(q=>q.my))-45} ${Math.max(...s.map(q=>q.mx))-Math.min(...s.map(q=>q.mx))+90} ${Math.max(...s.map(q=>q.my))-Math.min(...s.map(q=>q.my))+90}" preserveAspectRatio="xMidYMid meet" role="img" aria-label="Route of this run on a sample map"><rect x="-900" y="-900" width="2400" height="2300" fill="var(--up)"/><path d="M-900 360L-10 330C90 300 150 372 250 352S420 286 610 322L1500 300V1400H-900z" fill="var(--water)"/><path d="M370 40h150l34 86-70 74-128-20z" fill="var(--park)"/><g fill="none" stroke="var(--road)" stroke-width="5"><path d="M-600 149L1200 -13M-600 180L1200 284M20 -839L223 1379M328 -850L217 1370M393 -843L552 1400M-600 -322L1200 782M-600 -260L1200 -330M-600 620L1200 560"/></g><path d="${path}" fill="none" stroke="var(--road)" stroke-width="11" stroke-linejoin="round"/><path d="${path}" fill="none" stroke="var(--running)" stroke-width="4" stroke-linejoin="round"/>${marks.join('')}<g transform="translate(${s[0].mx} ${s[0].my})"><g class="mk"><circle r="8" fill="var(--ink)" stroke="var(--card)" stroke-width="2"/><rect x="13" y="-12" width="92" height="24" rx="6" fill="var(--card)"/><text x="59" y="4" text-anchor="middle">Start, finish</text></g></g><circle id="mk" r="8" cx="-20" cy="-20" fill="var(--running)" stroke="var(--ink)" stroke-width="3"/></svg><p>Sample map, not a real place</p></section></div>
  <section class="card" data-a="track"><div class="hd"><h2>Pace, heart rate and height</h2><p id="rd" class="rd"></p></div><div class="ch" id="c-track"></div></section>
  <section class="card" data-a="cmp"><div class="hd"><h2>Compared with similar runs</h2></div>${cmp}</section></div>`}
function track(el){if(!el||!trk)return;const{w,s}=trk,W=el.clientWidth,L=48,iw=W-L-10,x=k=>L+k/w.dist*iw;let g='',top=26;if(W<60)return;
  const PN=[{t:'Pace, min/km (faster is higher)',get:q=>q.pace,c:'var(--running)',h:130,inv:1,s:'pace',f:mmss},{t:'Heart rate, bpm',get:q=>q.hr,c:'var(--hr)',h:110},{t:'Height, m',get:q=>q.el,c:'var(--mut)',h:70,area:1}];
  for(const q of PN){q.t0=top;const v=s.map(q.get).filter(v=>v!=null);g+=`<text x="0" y="${top-14}" style="fill:var(--ink);font-weight:500">${q.t}</text>`;
    if(!v.length){q.h=40;q.y=()=>-99;g+=`<text x="${L}" y="${top+22}">No heart rate recorded during this run</text>`;top+=q.h+44;continue}
    const a=Math.min(...v),b=Math.max(...v),st=STEP[q.s||'num'].find(k=>(b-a)/k<=4)||100;q.lo=Math.floor(a/st)*st;q.hi=Math.ceil(b/st)*st;q.y=u=>q.inv?q.t0+(u-q.lo)/(q.hi-q.lo)*q.h:q.t0+(q.hi-u)/(q.hi-q.lo)*q.h;
    for(let u=q.lo;u<=q.hi;u+=st)g+=`<line x1="${L}" x2="${W}" y1="${q.y(u)}" y2="${q.y(u)}" stroke="var(--grid)"/><text x="${L-10}" y="${q.y(u)+4}" text-anchor="end">${q.f?q.f(u):u}</text>`;
    const d=s.map((z,i)=>(i?'L':'M')+x(z.km).toFixed(1)+' '+q.y(q.get(z)).toFixed(1)).join('');if(q.area)g+=`<path d="${d}V${q.t0+q.h}H${L}z" fill="${q.c}" opacity=".14"/>`;g+=`<path d="${d}" fill="none" stroke="${q.c}" stroke-width="2" stroke-linejoin="round"/>`;top+=q.h+44}
  const H=top-44+26,e=w.dist>12?2:1;for(let k=0;k<=w.dist;k+=e)g+=`<text x="${x(k)}" y="${H-5}" text-anchor="middle">${k}${k===0?' km':''}</text>`;
  g+=`<g class="cr"><line y1="26" y2="${H-26}" stroke="var(--ink)" opacity=".5"/>${PN.map(()=>`<circle r="5" fill="var(--ink)" stroke="var(--card)" stroke-width="2"/>`).join('')}</g>`;
  el.innerHTML=`<svg height="${H}" viewBox="0 0 ${W} ${H}" tabindex="0" role="img" aria-label="Pace, heart rate and height along the run. Use the left and right arrow keys to move the cursor.">${g}</svg>`;
  const svg=el.firstChild,c=svg.querySelector('.cr');trk.show=i=>{trk.at=i=Math.max(0,Math.min(240,i));const z=s[i],X=x(z.km);c.children[0].setAttribute('x1',X);c.children[0].setAttribute('x2',X);PN.forEach((q,j)=>{const v=q.get(z);c.children[j+1].setAttribute('cx',X);c.children[j+1].setAttribute('cy',v==null?-99:q.y(v))});
    $('#mk').setAttribute('cx',z.mx);$('#mk').setAttribute('cy',z.my);$('#rd').textContent=`${num(z.km,2)} km · ${mmss(z.pace)} /km · ${z.hr?Math.round(z.hr)+' bpm · ':''}${Math.round(z.el)} m`};
  svg.onpointermove=e=>trk.show(Math.round((e.clientX-svg.getBoundingClientRect().left-L)/iw*240));svg.onkeydown=e=>{const k={ArrowLeft:-2,ArrowRight:2}[e.key];if(k){e.preventDefault();trk.show(trk.at+k)}};trk.show(trk.at??96)}
/* ---------- plan ---------- */
function plan(){const W=thisWeek(),left=GOAL.d-TODAY,b=best(log.filter(x=>x.sport==='running'),21.1),tot=17,sp=[...new Set(W.map(x=>x.sp))],mxs=Math.max(...sp.map(s=>Math.max(sum(W.filter(x=>x.sp===s),x=>x.s),sum(W.filter(x=>x.sp===s&&x.w),x=>x.w.sec))));
  const wh=q=>sum(q.days.filter(Boolean),x=>x.s),mw=Math.max(...PLAN.map(wh)),pd=W.reduce((t,x)=>t+x.s,0),dn=sum(W.filter(x=>x.w),x=>x.w.sec);
  return top('Plan','',false)+`<div class="body">${banner()}<section class="card goal" data-a="goal"><div><h2>${GOAL.name}</h2><p class="mut">Sunday 18 April 2027</p><p style="margin-top:12px;max-width:52ch">Your best half marathon is ${clock(b.t)}, from ${dmy(b.w.d)}. The goal is ${mmss(b.t-GOAL.t)} faster.</p></div><div class="cd"><div class="n">${left}</div><div class="mut">days to go</div></div>
   <div class="full"><div class="phs">${(()=>{let i=0;return PHASES.map(([n,k])=>{const a=i;i+=k;return`<div style="flex:${k}"><div class="wks">${Array.from({length:k},(_,j)=>`<i class="${a+j===0?'now':''}"></i>`).join('')}</div><b>${n}</b> <span class="mut">${pl(k,'week')}</span></div>`}).join('')})()}</div><p class="mut" style="margin-top:8px">Week 1 of ${tot}. The filled block is this week.</p></div></section>
  <section class="card" data-a="week"><div class="hd"><h2>This week</h2><p>${weekLine(W)}</p></div>${weekGrid(W,1)}
   ${W.some(x=>x.st==='missed')?'<p class="mut" style="margin-top:14px">Wednesday’s indoor ride has not been moved. The other sessions stay as planned.</p>':''}</section>
  <section class="card" data-a="prog"><div class="hd"><h2>Planned and done per sport</h2><p>${hm(dn)} of ${hm(pd)} this week</p></div>${sp.map(s=>{const a=sum(W.filter(x=>x.sp===s),x=>x.s),d=sum(W.filter(x=>x.sp===s&&x.w),x=>x.w.sec),n=W.filter(x=>x.sp===s);return`<div class="pr"><span>${ic(s,s)}${SPORT[s]}</span><div class="ptr"><i style="width:${a/mxs*100}%"></i><b style="width:${d/mxs*100}%;background:var(--${s})"></b></div><span class="r">${d?hm(d):'0 min'} of ${hm(a)}</span><span class="r mut">${n.filter(x=>x.w).length} of ${pl(n.length,'session')}</span></div>`}).join('')}<p class="mut" style="margin-top:8px">Outline: planned. Filled: done.</p></section>
  <section class="card" data-a="next"><div class="hd"><h2>Coming weeks</h2><p>Open a week to see its sessions</p></div>${PLAN.slice(1).map((q,i)=>`<details class="wk" name="wk"><summary>${ic('go')}<span>${dm(q.m)} to ${dm(q.m+6)}</span><span>${q.ph}${i===15?', race week':''}</span><div class="ptr thin"><b style="width:${wh(q)/mw*100}%"></b></div><span class="r">${hm(wh(q))}</span></summary><ul>${q.days.map((s,j)=>`<li><span class="mut">${DAY[j]}</span>${s?`${ic(s.sp,s.sp)}<span>${what(s)}</span><span class="mut">${hm(s.s)}</span>`:'<span></span><span class="mut">Rest</span>'}</li>`).join('')}</ul></details>`).join('')}</section></div>`}
function workouts(p){const k=st.wf||'',w=cur(k||null,p);return top('All workouts','')+`<div class="body"><div class="week"><span>${span(p.s,p.e)}</span><div class="seg sm" role="group" aria-label="Sport">${[['','All'],...has().map(s=>[s,SPORT[s]])].map(([s,v])=>`<button id="wf-${s||'all'}" data-wf="${s}" aria-pressed="${k===s}">${v}</button>`).join('')}</div></div>${banner()}<section class="card" data-a="list"><div class="hd"><h2>${pl(w.length,'workout')}</h2><p>${hm(sum(w,x=>x.sec))} in total</p></div>${table('workouts',mixed,w,{n:20,row:rowGo})}</section></div>`}
const soon=k=>top(HEAD[k]||'Overview','',false)+`<div class="body"><section class="card soon"><h2>This screen has not been designed yet</h2><p>It was not in the list of screens to design. It would follow the same layout as the sport pages.</p><a class="lk" href="#overview">Back to Overview</a></section></div>`;
/* Loading: the frame, title and controls are there at once. Blocks keep the size of what follows, so nothing jumps. */
function loading(pg){const sk=(h,n=1,c='')=>`<div class="${c}" style="--k:${n}">${`<div class="card sk" style="height:${h}px"><i style="width:38%"></i><i style="width:72%"></i><i style="width:56%"></i></div>`.repeat(n)}</div>`;
  return top(SPORT[pg]||HEAD[pg]||'Overview',SPORT[pg]?pg:'',pg!=='plan')+`<div class="body" aria-busy="true"><p class="week" role="status">Loading your training</p>${pg==='overview'?`<div class="nowrow">${'<div class="card sk" style="height:196px"><i style="width:40%"></i><i style="width:80%"></i><i style="width:64%"></i></div>'.repeat(2)}</div>${sk(190)}${sk(226,4,'sports')}${sk(300)}`:`${sk(106)}${sk(190)}${sk(286)}${sk(520)}`}</div>`}
/* ---------- render ---------- */
const main=$('#main');function page(){const h=location.hash.slice(1);return/^workout(-\d+)?$/.test(h)?'workout':h==='running'||HEAD[h]?h:'overview'}
const VIEW={overview,running,cycling,strength,skating,plan,workouts};let shown=null;
const records=(ws,f,up)=>{const s=new Set();let b=null;[...ws].sort((a,c)=>a.d-c.d).forEach((w,i)=>{const v=f(w);if(b==null||(up?v>b:v<b)){if(i)s.add(w.id);b=v}});return s};
function draw(){if(st.sc==='load')return;const p=period(),pg=page(),w=SPORT[pg]?cur(pg,p):[],D1=x=>x.dist,vf=v=>num(v,1)+' km',V=(ser,word)=>{const e=$('#c-vol');if(e)bars(e,buckets(w,p,p.unit),ser,{h:220,unit:p.unit,tip:vf,f:vf,top:v=>num(v,1),word,bw:44})},wh=x=>`${wd(x.d)} ${dmy(x.d)}`;
  if(pg==='overview')bars($('#c-hours'),buckets(cur(null,p),p,'week'),['strength','running','cycling','skating'].map(s=>({n:SPORT[s],c:`var(--${s})`,f:`url(#p-${s})`,v:b=>sum(b.w,x=>x.sport===s?x.sec/3600:0)})),{h:230,unit:'week',l:34,tip:v=>hm(v*3600),top:v=>hm(v*3600),word:'session'});
  if(pg==='running'&&w.length){V([{c:'var(--running)',f:'var(--running)',v:b=>sum(b.w,D1)}],'run');const pc=x=>x.sec/x.dist,sh=x=>KIND[x.kind][1];
    panels($('#c-pace'),w,p,[{t:'Pace, min/km (faster is higher)',get:pc,c:'var(--running)',h:230,inv:1,s:'pace',f:mmss,sh,tr:trend([...w].reverse().filter(x=>x.kind==='easy'),pc,p)},{t:'Average heart rate, bpm',get:x=>x.hr,c:'var(--hr)',h:150,sh,miss:1}],x=>`${mmss(pc(x))} /km · ${x.hr?x.hr+' bpm':'No heart rate'}\n${x.title}, ${num(x.dist,2)} km\n${wh(x)}`,'Pace and heart rate per run.')}
  if(pg==='cycling'&&w.length){V([{n:'Outdoor',c:'var(--cycling)',f:'var(--cycling)',v:b=>sum(b.w.filter(x=>!x.indoor),D1)},{n:'Indoor',c:'var(--cycling)',f:'url(#p-cycling)',v:b=>sum(b.w.filter(x=>x.indoor),D1)}],'ride');
    const sh=x=>x.indoor?'sq':'dot',i=w.filter(x=>x.indoor),t=(i.length*2>=w.length?i:w.filter(x=>!x.indoor)).slice().reverse(),P=[{t:'Average speed, km/h',get:kmh,c:'var(--cycling)',h:170,sh,tr:trend(t,kmh,p),pad:.5},{t:'Average heart rate, bpm',get:x=>x.hr,c:'var(--hr)',h:120,sh}];
    if(w.some(x=>x.power))P.push({t:'Power, W (only rides with a power meter)',get:x=>x.power,get2:x=>x.np,c:'var(--cycling)',h:130,sh,gap:16});
    panels($('#c-pace'),w,p,P,x=>`${num(kmh(x),1)} km/h · ${x.hr} bpm\n${x.title}, ${num(x.dist,1)} km${x.power?`\n${x.power} W, normalized ${x.np} W`:''}\n${wh(x)}`,'Speed, heart rate and power per ride.')}
  if(pg==='strength'&&w.length){const h=lifts(st.ex,w),R=records(lifts(st.ex,log.filter(x=>x.sport==='strength')),x=>x.rm,1);panels($('#c-rm'),h,p,[{t:`${st.ex}, estimated 1RM in kg`,get:x=>x.rm,c:'var(--strength)',h:220,gap:16,solid:1,rec:R,pad:1}],x=>`${num(x.rm,1)} kg estimated${R.has(x.id)?', record':''}\n${x.sets} × ${x.reps}, ${num(x.kg,1)} kg\n${wh(x)}`,'Estimated 1RM per session.')}
  if(pg==='skating'&&w.length){V([{n:'Ice',c:'var(--skating)',f:'var(--skating)',v:b=>sum(b.w.filter(x=>x.ice),D1)},{n:'Road',c:'var(--skating)',f:'url(#p-skating)',v:b=>sum(b.w.filter(x=>!x.ice),D1)}],'session');lapChart($('#c-laps'),log.find(x=>x.id===st.lapId));
    const sh=x=>x.ice?'dot':'sq';panels($('#c-pace'),w,p,[{t:'Average speed, km/h',get:kmh,c:'var(--skating)',h:150,sh,gap:16,pad:.5},{t:'Average heart rate, bpm',get:x=>x.hr,c:'var(--hr)',h:120,sh,gap:16,miss:1}],x=>`${num(kmh(x),1)} km/h · ${x.hr} bpm\n${x.title}, ${num(x.dist,1)} km\n${wh(x)}`,'Speed and heart rate per session.');
    const i=w.filter(x=>x.ice),R=records(log.filter(x=>x.lap),x=>x.lap,0);panels($('#c-best'),i,p,[{t:'Best 400 m lap, seconds (faster is higher)',get:x=>x.lap,c:'var(--skating)',h:190,inv:1,s:'lap',gap:16,solid:1,rec:R}],x=>`${num(x.lap,1)} s best lap${R.has(x.id)?', record':''}\n${num(x.dist,1)} km, ${num(kmh(x),1)} km/h\n${wh(x)}`,'Best lap per ice session.')}
  if(pg==='workout')track($('#c-track'))}
function render(){const pg=page(),key=pg==='workout'?location.hash:pg,same=key===shown,fid=document.activeElement?.id;
  let an=null;if(same&&main.scrollTop>0){const t=main.getBoundingClientRect().top+110;const e=$$('#main [data-a]').find(e=>e.getBoundingClientRect().bottom>t);if(e)an=[e.dataset.a,e.getBoundingClientRect().top]}
  tip();main.innerHTML=st.sc==='load'?loading(pg):pg==='workout'?workout(+location.hash.split('-')[1]):(VIEW[pg]||(()=>soon(pg)))(period());draw();nav();tick(false);
  if(same){if(an){const e=$(`#main [data-a="${an[0]}"]`);if(e)main.scrollTop+=e.getBoundingClientRect().top-an[1]}if(fid)document.getElementById(fid)?.focus({preventScroll:true})}else main.scrollTop=0;
  shown=key}
function nav(){const pg=page(),a=(h,i,t)=>`<a href="#${h}" title="${t}"${pg===h||(pg==='workout'&&h==='running')?' aria-current="page"':''}>${ic(i)}<span>${t}</span></a>`;
  $('#nav').innerHTML=a('overview','overview','Overview')+a('plan','plan','Plan')+`<div class="lab">Sports</div>`+has().map(s=>a(s,s,SPORT[s])).join('')+`<div class="lab">Health</div>`+['heart','sleep','recovery','body'].map(s=>a(s,s,HEAD[s])).join('');
  $('#nav2').innerHTML=a('workouts','all','All workouts')+a('preferences','settings','Settings');
  $('#pill').innerHTML=busy()&&st.sc!=='load'?`<button class="livepill" id="lp" title="Show the workout"><span class="dot ${lost()?'bad':'on'}"></span><span><b>${SPORT[liveSport()]}${lost()?'':' live'}</b><span class="n"${lost()?'>No signal since 14:26':' data-v="el">'}</span></span></button>`:''}
let goTo=null;
function jump(){if(!goTo)return;const e=$('#s-'+goTo);goTo=null;if(!e)return;main.scrollTop+=e.getBoundingClientRect().top-main.getBoundingClientRect().top-112;e.classList.remove('fl');void e.offsetWidth;e.classList.add('fl')}
/* ---------- prototype controls ---------- */
const MODES={none:'Geen',run:'Live run',gym:'Live kracht',lost:'Verbinding weg',done:'Net afgerond'},SCEN={normal:'Normaal',two:'Skating met 2 workouts',load:'Laden',stale:'iPhone 3 dagen stil'},THEME={dark:'Donker',light:'Licht'};let wid='1440',theme='dark';
const seg=(id,o,cur,at)=>$(id).innerHTML=Object.entries(o).map(([k,v])=>`<button id="${at}-${k}" data-${at}="${k}" aria-pressed="${cur===k}">${v}</button>`).join('');
function proto(){seg('#mode',MODES,st.mode,'mode');seg('#scen',SCEN,st.sc,'sc');seg('#theme',THEME,theme,'theme');seg('#width',{1440:'1440',1100:'1100'},wid,'w')}
function setMode(m,sc){st.mode=m;st.sc=sc;
  log=m==='done'?[FINISHED,...LOG]:LOG;if(sc==='stale')log=LOG.filter(w=>w.d<=LAST);if(sc==='two'){const k=log.filter(w=>w.sport==='skating').slice(0,2);log=log.filter(w=>w.sport!=='skating'||k.includes(w))}
  baseAt=secs();base=m==='done'?14*3600+56*60:14*3600+32*60;
  Object.assign(lv,{hr:m==='gym'?112:142,pace:346,dist:m==='lost'?3.2:4.21});let h=m==='gym'?108:139;lv.hist=lv.hist.map((_,i)=>h+=((m==='gym'?112+Math.sin(i/9)*11:142)-h)*.12+(Math.random()-.5)*2.4);if(m==='lost')lv.hr=lv.hist.at(-1);
  Object.assign(day,sc==='stale'?{steps:21480,kcal:1396,bpm:61,ts:STALE,th:STALE}:m==='done'?{steps:15180,kcal:1034,bpm:96,ts:base-20,th:base-20}:m==='lost'?{steps:9312,kcal:712,bpm:Math.round(lv.hr),ts:LOST,th:LOST}:{steps:m==='run'?10190:6412,kcal:m==='run'?781:486,bpm:72,ts:base-65,th:live()?base:base-245});
  render();proto()}
const openPop=o=>{$('#pop').hidden=!o;$('#sync').setAttribute('aria-expanded',o);if(o)popHTML()};
document.addEventListener('click',e=>{const t=e.target.closest('button,a,tr[data-id],tr[data-go],tr[data-ex],tr[data-lap]');
  if(!e.target.closest('#sync,#pop,#src')&&!$('#pop').hidden)openPop(false);
  if(!t)return;const d=t.dataset;
  if(d.mode){setMode(d.mode,d.mode==='none'||st.sc==='two'?st.sc:'normal');$('#mode-'+d.mode).focus()}
  else if(d.sc){if(d.sc==='two')location.hash='skating';setMode(['load','stale'].includes(d.sc)?'none':st.mode,d.sc);$('#sc-'+d.sc).focus()}
  else if(d.theme){theme=d.theme;document.documentElement.dataset.t=theme;proto();$('#theme-'+theme).focus()}
  else if(d.w){wid=d.w;$('#win').style.maxWidth=wid+'px';proto();$('#w-'+wid).focus()}
  else if(d.per){st.per=d.per;st.all={};render()}
  else if(d.flt){const[s,k]=d.flt.split(':');st.flt[s]=k;render()}
  else if(d.wf!=null){st.wf=d.wf;render()}
  else if(t.id==='cmp'){st.cmp=!st.cmp;render()}
  else if(d.sort){const[k,c]=d.sort.split(':'),s=st.sort[k]||{k:'d',dir:-1};st.sort[k]=s.k===c?{k:c,dir:-s.dir}:{k:c,dir:['pace','title','lap','m'].includes(c)?1:-1};render()}
  else if(d.more){st.all[d.more]=!st.all[d.more];render()}
  else if(t.id==='lp'){if(page()==='overview')main.scrollTo({top:0});else location.hash='overview'}
  else if(t.id==='sync')openPop($('#pop').hidden);
  else if(t.id==='src')openPop(true);
  else if(d.id)location.hash='workout-'+d.id;
  else if(d.go)location.hash=d.go;
  else if(d.ex){st.ex=d.ex;goTo='rm';render();jump()}
  else if(d.lap){st.lapId=+d.lap;goTo='laps';render();jump()}
  else if(t.matches('a[href^="#"]')){e.preventDefault();goTo=d.to||null;const h=t.getAttribute('href');if(location.hash===h)jump();else location.hash=h}});
document.addEventListener('change',e=>{if(e.target.id==='ex'){st.ex=e.target.value;render()}if(e.target.id==='lapsel'){st.lapId=+e.target.value;render()}});
document.addEventListener('keydown',e=>{if(e.key==='Escape'){openPop(false);tip()}});
main.addEventListener('scroll',()=>{main.classList.toggle('scrolled',main.scrollTop>4);tip()},{passive:true});
const over=e=>{const b=e.target.closest?.('[data-tip]');if(b){const r=b.getBoundingClientRect();tip(b.dataset.tip,e.type==='focusin'?r.left+r.width/2:e.clientX,e.type==='focusin'?r.top+20:e.clientY)}else if(!e.target.closest?.('.ch svg[tabindex]'))tip();
  const k=e.target.closest?.('tr[data-km]');if(k&&trk?.show)trk.show(Math.round(k.dataset.km/trk.w.dist*240))};
document.addEventListener('pointermove',over);document.addEventListener('focusin',over);
addEventListener('hashchange',()=>{render();jump()});
let lastW=0;const ro=new ResizeObserver(()=>{if(main.clientWidth!==lastW){lastW=main.clientWidth;draw()}});ro.observe(main);
setMode('none','normal');setInterval(()=>tick(true),1000);
}
