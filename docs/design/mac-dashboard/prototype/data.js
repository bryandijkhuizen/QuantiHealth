/* Sample data: one coherent, invented training log. Everything on screen is computed from this list.
   Days are whole numbers (UTC days since 1970), so time zones and DST play no part. */
const D=(y,m,d)=>Date.UTC(y,m-1,d)/864e5;
const TODAY=D(2026,12,24), T0=D(2025,9,8);           // Thursday; tracking started on a Monday
const weekOf=d=>d-((d+3)%7);                          // Monday of that week
const ZONES=[['Z1','under 125'],['Z2','125–143'],['Z3','144–158'],['Z4','159–172'],['Z5','over 172']];
const LOG=(()=>{
  let s=20261; const R=()=>(s=(s*16807)%2147483647)/2147483647, r=(a,b)=>a+(b-a)*R();
  const out=[]; let id=0;
  const add=o=>out.push({id:++id,...o});
  function run(d,min,title,kind,km,pace,hr){
    const dist=Math.round((km+r(-.12,.18))*100)/100, sec=Math.round(dist*(pace+r(-4,4))), full=Math.floor(dist);
    const f=[];for(let i=0;i<full;i++){let k=1+r(-.018,.018);
      if(title==='Tempo run')k*=(i<1||i>=full-1)?1.1:.965;
      if(title==='Intervals')k*=(i<1||i>=full-1)?1.12:.955; f.push(k)}
    const rest=dist-full, tot=f.reduce((a,b)=>a+b,0)+rest, per=sec/tot;
    const splits=f.map(k=>Math.round(k*per)); const last=sec-splits.reduce((a,b)=>a+b,0);
    let avg=null,zones=null;
    if(hr){zones=[0,0,0,0,0];let sum=0;
      [...splits,last].forEach((t,i)=>{let h=hr-5+9*(i/full); if(kind==='quality')h+=(i<1||i>=full-1)?-16:4; sum+=h*t;
        [-10,-6,-3,0,3,6,10].forEach(x=>{const v=h+x;zones[v<125?0:v<144?1:v<159?2:v<173?3:4]+=t/7})});
      avg=Math.round(sum/sec); zones=zones.map(Math.round); zones[1]+=sec-zones.reduce((a,b)=>a+b,0)}
    add({sport:'running',d,min,title,kind,dist,sec,hr:avg,zones,splits,elev:Math.round(dist*r(1.2,3.6))});
  }
  const longLate={56:8,57:10,58:11,59:12,60:12.5,62:13,63:14,64:15,65:12,66:16};
  for(let w=0;w<=67;w++){
    const m=T0+w*7, sick=w===18||w===19, quiet=w===61||w===46, now=w===67;
    if(sick)continue;
    const pace=Math.max(345,376-31*(w/54)), hr=w<56?151-3*(w/56):148-7.6*((w-56)/11);
    const month=new Date(m*864e5).getUTCMonth();
    // Running
    if(quiet||R()>.08||w>54) run(m+1,18*60+r(0,40)|0,'Easy run','easy',quiet?6:6+2*(w%3)/2,pace+r(-3,3),hr+r(-1.4,1.4));
    if(!quiet&&!now&&(R()>.14||w>54)){
      const q=w%4; if(q===1)run(m+3,18*60+r(0,40)|0,'Tempo run','quality',8,pace-22,hr+13);
      else if(q===3)run(m+3,18*60+r(0,40)|0,'Intervals','quality',8,pace-20,hr+13);
      else run(m+3,18*60+r(0,40)|0,'Easy run','easy',7,pace+r(-3,3),hr+r(-1.4,1.4));
    }
    if(!quiet&&!now){
      if(w===55)run(m+6,10*60,'Half marathon','race',21.14,325,167);
      else{const L=longLate[w]??Math.min(18,9+(w%4===3?-1.5:w%4)+w/9);
        if(R()>.1||w>54)run(w===64?m+5:m+6,9*60+r(0,60)|0,'Long run','long',L,pace+12,w===64?null:hr+3)}
    }
    // Strength (two sessions a week; Monday holds the bench press)
    const late={62:82.5,63:83.5,64:82,65:84,66:83,67:83.5};
    const st=(d,t,b)=>{const sets=16+Math.floor(r(0,6));add({sport:'strength',d,min:17*60+30+r(0,50)|0,title:t,sets,vol:Math.round(sets*r(360,430)*(1+w/260)/10)*10,sec:Math.round(sets*r(178,205)),hr:Math.round(r(104,118)),bench:b})};
    if(R()>.08||w>55)st(m,'Upper body',late[w]??Math.round((68+13*(w/61)+r(-.8,.8))*2)/2);
    if(!quiet&&!now&&(R()>.16||w>60))st(m+4,'Lower body',null);
    // Cycling (Wednesday indoors in the cold months; Wednesday 23 Dec was planned and missed)
    const cold=month<3||month>8;
    if(!quiet&&!now&&R()>.12){const mins=cold?r(48,66):r(62,88),v=cold?r(29,32):r(26,29),sec=Math.round(mins*60),p=Math.round(r(138,158)+w/5);
      add({sport:'cycling',d:m+2,min:19*60+r(0,30)|0,title:cold?'Indoor ride':'Evening ride',indoor:cold,dist:Math.round(v*sec/36)/100,sec,hr:Math.round(r(128,139)),elev:cold?null:Math.round(r(30,110)),power:cold?p:null,np:cold?p+Math.round(r(4,12)):null})}
    if(!quiet&&month>2&&month<10&&w<59&&R()>.3){const sec=Math.round(r(95,165)*60);
      add({sport:'cycling',d:m+5,min:10*60+r(0,60)|0,title:'Long ride',indoor:false,dist:Math.round(r(26,28.5)*sec/36)/100,sec,hr:Math.round(r(130,141)),elev:Math.round(r(60,240)),power:null,np:null})}
    // Skating (ice from late October to early March, two road sessions in summer)
    const ice=(w>=7&&w<=25)||w>=59;
    if(!quiet&&!now&&((ice&&(R()>.3||w>59))||w===43||w===49)){const sec=Math.round(r(52,72)*60),v=ice?r(22.5,25):r(19,21);
      add({sport:'skating',d:w===64?m+6:m+5,min:13*60+r(0,40)|0,title:ice?'Ice skating':'Road skating',ice,dist:Math.round(v*sec/36)/100,sec,hr:Math.round(r(134,144)),lap:ice?Math.round((49.6-w*.082+r(-.5,.5))*10)/10:null})}
  }
  return out.filter(x=>x.d<TODAY).sort((a,b)=>b.d-a.d||b.min-a.min);
})();
/* The run that is live in the prototype, as it looks once finished. */
const FINISHED=(()=>{const splits=[352,347,346,344,346,343,345,342],sec=2773;
  return{id:9999,sport:'running',d:TODAY,min:14*60+7,title:'Easy run',kind:'easy',dist:8.02,sec,hr:141,splits,zones:[96,1642,1035,0,0],elev:14,isNew:true}})();
/* ---------- extra detail per workout, derived with a generator of its own so the log above stays as it was ---------- */
const rnd=seed=>()=>{seed=(seed+0x6D2B79F5)|0;let t=Math.imul(seed^seed>>>15,1|seed);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296};
const e1=(kg,reps)=>kg*(1+reps/30);                     // Epley formula: an estimate
const EX={'Bench press':['Chest'],'Seated row':['Back',62,79],'Overhead press':['Shoulders',42,53],'Lat pulldown':['Back',64,81],'Biceps curl':['Arms',28,35],'Triceps pushdown':['Arms',34,45],
  'Leg press':['Legs',150,206],'Hip thrust':['Glutes',100,143],'Leg curl':['Legs',48,60],'Calf raise':['Legs',90,121],'Cable crunch':['Core',40,52]};
const UPPER=Object.keys(EX).slice(0,6),LOWER=Object.keys(EX).slice(6),MUSCLES=['Chest','Back','Shoulders','Arms','Legs','Glutes','Core'];
for(const x of LOG){const r=rnd(x.id*7919),R=(a,b)=>a+(b-a)*r();
  if(x.sport==='strength'){const names=x.title==='Upper body'?UPPER:LOWER,n=names.length,k=Math.min(1,(x.d-T0)/(TODAY-T0));
    x.ex=names.map((name,i)=>{const sets=Math.floor(x.sets/n)+(i<x.sets%n?1:0),[,a,b]=EX[name];
      const goal=name==='Bench press'?x.bench:a+(b-a)*(k**.8)+R(-1,1)*a*.012;let best=null;
      for(let reps=6;reps<=10;reps++)for(let kg=2.5*Math.floor(goal/1.45/2.5);kg<goal;kg+=2.5){const e=Math.abs(e1(kg,reps)-goal);if(!best||e<best.e)best={e,kg,reps}}
      return{name,m:EX[name][0],sets,reps:best.reps,kg:best.kg,rm:Math.round(e1(best.kg,best.reps)*2)/2}});
    x.vol=x.ex.reduce((t,q)=>t+q.sets*q.reps*q.kg,0);if(x.bench)x.bench=x.ex[0].rm}
  if(x.sport==='cycling'){x.cad=Math.round(x.indoor?R(84,92):R(77,85));const z=[0,0,0,0,0];
    [-20,-15,-11,-8,-5,-2,1,4,7,10,14,19].forEach(o=>{const v=x.hr+o;z[v<125?0:v<144?1:v<159?2:v<173?3:4]+=x.sec/12});x.zones=z.map(Math.round);x.zones[1]+=x.sec-x.zones.reduce((a,b)=>a+b,0)}
  if(x.lap){const n=Math.floor(x.dist/.4),fast=i=>i%12>4&&i%12<9,hit=5+12*Math.floor(r()*Math.floor(n/12)),L=[];
    for(let i=0;i<n;i++)L[i]=i===hit?x.lap:fast(i)?x.lap*R(1.015,1.08):0;
    const left=x.sec*.97-L.reduce((a,b)=>a+b,0),m=L.filter(v=>!v).length;
    x.laps=L.map(v=>Math.round((v||left/m*R(.965,1.035))*10)/10)}
}
/* Per-second detail of one run, sampled at 241 points along the distance. Kilometre times match the splits. */
function stream(w){const r=rnd(w.id*31+5),N=240,full=w.splits.length,rest=w.dist-full,last=w.sec-w.splits.reduce((a,b)=>a+b,0),pt=[];
  const ph=[0,1,2,3].map(()=>r()*6.28);let nz=0;
  for(let i=0;i<=N;i++){const km=w.dist*i/N,k=Math.min(full,Math.floor(km)),base=k<full?w.splits[k]:rest>.05?last/rest:w.splits[full-1];
    nz=nz*.7+(r()-.5)*.035;pt.push({km,pace:base*(1+nz),hr:null,el:Math.sin(i/N*6.28*2+ph[0])+.6*Math.sin(i/N*6.28*5+ph[1])+.3*Math.sin(i/N*6.28*9+ph[2])})}
  let up=0;for(let i=1;i<=N;i++)up+=Math.max(0,pt[i].el-pt[i-1].el);const lo=Math.min(...pt.map(p=>p.el));pt.forEach(p=>p.el=2+(p.el-lo)*w.elev/up);
  if(w.hr){const mp=w.sec/w.dist;let h=0;pt.forEach((p,i)=>{const want=6*(i/N)+(mp-p.pace)*.22-16*Math.exp(-p.km*2.2);h=i?h+(want-h)*.25:want;p.hr=h});const m=pt.reduce((t,p)=>t+p.hr,0)/(N+1);pt.forEach(p=>p.hr+=w.hr-m)}
  // Route: a closed loop, resampled so equal steps are equal distances
  const raw=[];for(let i=0;i<=900;i++){const a=i/900*6.2832,q=1+.24*Math.sin(2*a+ph[1])+.13*Math.sin(3*a+ph[2])+.05*Math.sin(7*a+ph[3]);raw.push([Math.cos(a+ph[0])*q*1.35,Math.sin(a+ph[0])*q])}
  const cum=[0];for(let i=1;i<raw.length;i++)cum[i]=cum[i-1]+Math.hypot(raw[i][0]-raw[i-1][0],raw[i][1]-raw[i-1][1]);let j=0;
  pt.forEach((p,i)=>{const t=cum.at(-1)*i/N;while(j<raw.length-2&&cum[j+1]<t)j++;const f=(t-cum[j])/(cum[j+1]-cum[j]||1);p.x=raw[j][0]+(raw[j+1][0]-raw[j][0])*f;p.y=raw[j][1]+(raw[j+1][1]-raw[j][1])*f});
  return pt}
/* ---------- plan: half marathon on 18 April 2027, 17 weeks from Monday 21 December ---------- */
const GOAL={name:'Half marathon under 1:50',d:D(2027,4,18),t:6600,start:D(2026,12,21)};
const PHASES=[['Base',4],['Build',6],['Peak',4],['Taper',3]];
const PLAN=(()=>{const L=[14,16,17,13,17,18,19,14,19,20,20,16,21,18,14,11,0],Q=[['Easy run',8],['Tempo run',8],['Intervals',8],['Easy run',7]];
  return L.map((l,i)=>{let n=i,ph='';for(const[p,k]of PHASES){if(n<k){ph=p;break}n-=k}
    const m=GOAL.start+7*i,race=i===16,easy=race?5:7,[qt,qk]=race?['Easy run',4]:i?Q[i%4]:Q[0],S=(sp,t,s,km)=>({sp,t,s,km});
    return{m,ph,days:[S('strength','Upper body',i>13?2400:3600),S('running','Easy run',easy*345,easy),race?null:S('cycling','Indoor ride',i>13?2700:3600),S('running',qt,qk*(qt==='Easy run'?346:328),qk),race?null:S('strength','Lower body',i>13?2400:3600),race?null:m<D(2027,3,1)?S('skating','Ice skating',3600):S('cycling','Outdoor ride',i>13?2700:5400),race?S('running','Half marathon',GOAL.t,21.1):S('running','Long run',l*357,l)]}})})();
