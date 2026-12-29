// Rendez-vous côté citoyen : réponse à une date proposée. node tests/rdv-parcours.test.js
const vm=require('vm'),fs=require('fs'),path=require('path');let f=0;const ok=(n,c)=>{console.log(c?'OK  ':'FAIL',n);if(!c)f++};
(async()=>{
 const app={innerHTML:''},handlers={click:[],input:[]},store={mc_co:'fimela'};
 const dm=[{id:'d1',type:'État civil',titre:'Acte de naissance (copie littérale)',delai:'3 jours'},{id:'d2',type:'Travaux publics',titre:'Éclairage public en panne'}];
 const rows={commune_par_slug:[{id:'cid1',slug:'fimela',nom:'Fimela'}],infos_commune:[{nom:'Fimela'}],actualites:[],demarches_commune:dm,identite_commune:[{}],portail_commune:[{}],suivre_demandes:[]};
 const sb={auth:{getSession:async()=>({data:{session:null}}),signOut:async()=>{}},rpc:async n=>({data:rows[n]||[]})};
 const ctx={supabase:{createClient:()=>sb},document:{querySelector:s=>s=='#app'?app:s=='#tl'?{innerHTML:''}:null,getElementById:()=>null,addEventListener:(n,fn)=>(handlers[n]=handlers[n]||[]).push(fn),createElement:()=>({}),head:{appendChild(){}},documentElement:{style:{setProperty(){},removeProperty(){}}},hidden:false},
  localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>store[k]=String(v),removeItem:k=>delete store[k]},location:{search:'',pathname:'/',origin:'https://m.x',hostname:'x.workers.dev'},history:{replaceState(){}},navigator:{onLine:true},URL,Blob,URLSearchParams,setInterval(){},setTimeout(){},addEventListener(){},scrollTo(){},console,Promise,JSON,Math,Date,crypto:{},matchMedia:()=>({matches:true})};
 ctx.window=ctx;vm.createContext(ctx);vm.runInContext(fs.readFileSync(path.join(__dirname,'..','js','i18n.js'),'utf8'),ctx);vm.runInContext(fs.readFileSync(path.join(__dirname,'..','js','citoyen.js'),'utf8'),ctx);
 await new Promise(r=>setTimeout(r,60));
 const click=async d=>{const t={dataset:d,textContent:''};for(const h of handlers.click)await h({target:{closest:s=>s=='[data-a]'?t:null}})};
 const typeq=q=>handlers.input.forEach(h=>h({target:{id:'q',value:q}}));
 const H=()=>app.innerHTML,SS=()=>vm.runInContext("S",ctx),ev=c=>vm.runInContext(c,ctx);
 const row=x=>{ctx.X=x;return ev('rvRow(X)')};
 const base={numero:'RDV-A',service:'etat_civil',date_souhaitee:'2099-01-05',heure_souhaitee:'09:00',date_confirmee:'2099-01-06',heure_confirmee:'10:00'};
 const p=row({...base,statut:'proposee'});
 ok('date proposée : accepter, changer, annuler',/data-a="rvok"/.test(p)&&/data-a="rvch"/.test(p)&&/data-a="rcan"/.test(p)&&/Date proposée/.test(p));
 const c=row({...base,statut:'confirmee'});ok('confirmé : changer ou annuler, pas d’acceptation',!/data-a="rvok"/.test(c)&&/data-a="rvch"/.test(c)&&/data-a="rcan"/.test(c));
 const a=row({...base,statut:'annulee'});ok('annulé : aucune action',!/data-a="(rvok|rvch|rcan)"/.test(a));
 SS().slug='fimela';
 for(const [rep,bon] of [['ok',true],['refuse',false],['creneau',false],['date',false]]){
  sb.rpc=async n=>({data:n=='repondre_rdv'?rep:[]});SS().err='';SS().rinf='';
  await click({a:'rvok',n:'RDV-A'});
  ok('réponse « '+rep+' » : '+(bon?'succès':'erreur affichée, pas de succès'),bon?SS().rinf==='Rendez-vous confirmé.':!!SS().err&&SS().rinf!=='Rendez-vous confirmé.');
 }
 console.log(f?'ECHECS: '+f:'TOUS OK');process.exit(f?1:0)})();
