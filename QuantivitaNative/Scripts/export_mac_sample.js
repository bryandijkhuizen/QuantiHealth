// Exports the prototype's invented training log and the prototype's own results, so the Mac app
// shows the same sample data and its tests can compare against what the prototype computes.
// Usage: node Scripts/export_mac_sample.js   (run from QuantivitaNative/)
const fs = require('fs'), vm = require('vm'), path = require('path');
const proto = path.join(__dirname, '../../docs/design/mac-dashboard/prototype');
const data = fs.readFileSync(path.join(proto, 'data.js'), 'utf8');
const app = fs.readFileSync(path.join(proto, 'app.js'), 'utf8').split('\n');
const pick = (a, b) => app.slice(a - 1, b).join('\n');
// Pure parts of app.js: formatting (4-11), sport names (25), periods, comparison, buckets, best times, insights (35-90).
const pure = [pick(4, 11), pick(25, 25), pick(35, 90)].join('\n');
const harness = `
const st={mode:'none',sc:'normal',per:'90',cmp:true,sort:{},all:{},flt:{},ex:'Bench press'};
const P=new Proxy({},{get:(_,k)=>'['+String(k)+']'});
let log=LOG, PAGE='overview'; const asOf=()=>TODAY, page=()=>PAGE;
${pure}
const out={sample:{today:TODAY,trackingStart:T0,zones:ZONES,log:LOG,finished:FINISHED,goal:GOAL,phases:PHASES,plan:PLAN},expected:{}};
const strip=s=>s.replace(/<svg[^>]*>(.*?)<\\/svg>/g,'$1');
for(const per of ['30','90','year','all']){st.per=per;const p=period(),R='running',w=cur(R,p),e={};
  PAGE='overview';
  e.period={s:p.s,e:p.e,ps:p.ps??null,pe:p.pe??null,prev:p.prev??null,unit:p.unit};
  e.insights=insights(p).map(i=>({sp:i.sp,sc:i.sc,h:i.h,ev:i.ev,est:!!i.est,to:i.to,lk:i.lk}));
  e.sports=Object.keys(SPORT).map(s=>{const ws=cur(s,p),g=s==='strength',f=g?x=>x.vol:x=>x.dist,v=sum(ws,f);
    return{sport:s,value:g?num(v):km(v),delta:strip(delta(a=>sum(a,f),s,p)),sessions:ws.length,time:hm(sum(ws,x=>x.sec)),
      spark:buckets(ws,p,p.unit).map(b=>sum(b.w,f))}});
  e.hours=buckets(cur(null,p),p,'week').map(b=>({a:b.a,b:b.b,part:b.part,lab:b.lab,long:b.long,n:b.w.length,
    h:Object.keys(SPORT).map(s=>sum(b.w,x=>x.sport===s?x.sec/3600:0))}));
  PAGE='running';const h=wHr(w);
  e.running={kpi:w.length?[[km(sum(w,x=>x.dist)),strip(delta(a=>sum(a,x=>x.dist),R,p))],[String(w.length),strip(delta(a=>a.length,R,p,'n'))],
      [hm(sum(w,x=>x.sec)),strip(delta(a=>sum(a,x=>x.sec),R,p))],[mmss(wPace(w)),strip(delta(wPace,R,p,'pace'))],[h?String(Math.round(h)):'No data',strip(delta(wHr,R,p,'bpm'))]]:null,
    volume:buckets(w,p,p.unit).map(b=>({a:b.a,b:b.b,part:b.part,lab:b.lab,v:sum(b.w,x=>x.dist),n:b.w.length})),
    zones:[0,1,2,3,4].map(i=>sum(w,x=>x.zones?x.zones[i]:0)),
    best:[1,5,10,21.1].map(n=>{const b=best(w,n),a=best(log.filter(x=>x.sport===R),n);return b?{n,t:b.t,id:b.w.id,rec:a.t===b.t}:{n,t:null}})};
  out.expected[per]=e}
st.per='90';st.cmp=false;out.expected.noCompare=strip(delta(a=>a.length,'running',period(),'n'));
this.__out=out;`;
const ctx = { Intl, Date, Math, JSON };
vm.createContext(ctx);
vm.runInContext(data + '\n' + harness, ctx);
const o = ctx.__out;
const mac = path.join(__dirname, '..');
fs.writeFileSync(path.join(mac, 'QuantivitaMac/Resources/SampleTraining.json'), JSON.stringify(o.sample));
fs.writeFileSync(path.join(mac, 'QuantivitaMacTests/Fixtures/PrototypeExpectations.json'), JSON.stringify(o.expected, null, 1));
console.log('workouts', o.sample.log.length, 'insights 90d', o.expected['90'].insights.map(i => i.h));
