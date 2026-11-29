const C="mc-v14";
/* SW v14 — correctifs « page blanche / figée après actualisation » (audit 28/11/2026).
   Causes corrigées : (1) /mairie.html est redirigé vers /mairie (html_handling auto-trailing-slash) : une réponse redirigée mise en cache puis servie
   à une navigation est refusée par le navigateur (page blanche hors-ligne) → les réponses redirigées sont reconstruites avant stockage ;
   (2) fetch() sans délai : réseau lent = page figée → au-delà de NET_MS on sert la copie en cache si elle existe ;
   (3) cache non borné et pages stockées avec leur ?query (codes de suivi) → clé = chemin seul pour les pages, plafond d'entrées et de taille ;
   (4) skipWaiting() à l'installation : le nouveau SW prenait la main en pleine session et mélangeait les versions de scripts → plus de skipWaiting forcé,
   la page propose « Actualiser » (js/pwa-init.js) et envoie mc-skip-waiting. Incrémenter C à chaque changement de ce fichier.
   Auto-test : si fetch() du SW est bloqué (CSP) ou le réseau KO, l'installation échoue et le SW n'est jamais activé : l'app reste utilisable sans SW. */
const MAX_ENTREES=150,MAX_OCTETS=2e6,NET_MS=6000,PIN=["/","/mairie","/saas","/js/guard.js"];
const T=typeof setTimeout==="function"?setTimeout:null,TC=typeof clearTimeout==="function"?clearTimeout:function(){};
/* Une réponse redirigée ne peut pas être servie à une navigation : on la recopie sans le drapeau « redirected ». */
const propre=x=>x.redirected?x.clone().blob().then(b=>new Response(b,{status:200,headers:x.headers})):Promise.resolve(x.clone());
/* Plafond : supprime les plus anciennes entrées (hors pages/guard épinglées). */
const borne=c=>c.keys().then(async k=>{let n=k.length-MAX_ENTREES;for(const q of k){if(n<=0)break;if(PIN.includes(new URL(q.url).pathname))continue;await c.delete(q);n--}}).catch(()=>{});
const garde=(k,x)=>{if(!x||!x.ok||x.type!=="basic")return Promise.resolve();const l=x.headers&&+x.headers.get("content-length");if(l>MAX_OCTETS)return Promise.resolve();
return propre(x).then(y=>caches.open(C).then(h=>h.put(k,y).then(()=>borne(h)))).catch(()=>{})};
/* Shell mairie préchargé à l'installation (hors-ligne) : /mairie (= mairie.html) + les /js/ et /css/ qu'il référence, avec leur ?v= exact lu dans la page (jamais figé ici).
   Meilleur effort : un échec du préchargement n'empêche pas l'installation. Les appels Supabase ne sont jamais interceptés ni mis en cache (cf. fetch : même origine uniquement). */
const shell=c=>fetch("/mairie.html",{cache:"reload"}).then(r=>{if(!r.ok)return;return propre(r.clone()).then(p=>c.put("/mairie",p)).then(()=>r.text()).then(t=>{const u=[];t.replace(/(?:src|href)="(\/(?:js|css)\/[^"]+)"/g,(m,x)=>{u.push(x);return m});return Promise.all(u.map(x=>fetch(x,{cache:"reload"}).then(y=>{if(y.ok)return c.put(x,y)}).catch(()=>{})))})}).catch(()=>{});
/* Pas de skipWaiting() ici : le nouveau SW attend que l'utilisateur accepte (message mc-skip-waiting) ou que tous les onglets soient fermés. */
self.addEventListener("install",e=>e.waitUntil(caches.open(C).then(c=>fetch("/js/guard.js",{cache:"reload"}).then(r=>{if(!r.ok)throw 0;return c.put("/js/guard.js",r)}).then(()=>shell(c)))));
/* Purge de toutes les anciennes versions de cache à l'activation. */
self.addEventListener("activate",e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==C).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
self.addEventListener("message",e=>{const d=e.data||{};
if(d.type==="mc-skip-waiting")self.skipWaiting();
else if(d.type==="mc-clear-cache")e.waitUntil(caches.keys().then(k=>Promise.all(k.map(x=>caches.delete(x)))))});
/* Réseau d'abord (mises à jour immédiates), cache en secours hors-ligne ou si le réseau dépasse NET_MS. Uniquement /js/, /css/, icônes, manifestes et pages (navigations) ;
   les pages sont stockées sous leur chemin seul (sans ?query). Supabase/Turnstile jamais interceptés. */
self.addEventListener("fetch",e=>{const r=e.request,u=new URL(r.url),nav=r.mode==="navigate";
if(r.method!=="GET"||u.origin!==location.origin||u.pathname==="/sw.js"||(r.headers&&r.headers.get&&r.headers.get("range")))return;
if(!nav&&!/^\/(js|css)\//.test(u.pathname)&&!/^\/(icon-|manifest-)/.test(u.pathname))return;
const k=nav?u.origin+u.pathname:r,
net=fetch(r).then(x=>{garde(k,x);return x}),
repli=()=>caches.match(k).then(m=>m||(nav?caches.match(u.pathname.startsWith("/mairie")?"/mairie":u.pathname.startsWith("/saas")?"/saas":"/"):undefined)||Response.error());
net.catch(()=>{});
e.respondWith(caches.match(k).then(m=>{if(!m)return net.catch(repli);
const lim=T?new Promise(ok=>{const t=T(()=>ok(m),NET_MS);net.then(()=>TC(t),()=>TC(t))}):null;
return(lim?Promise.race([net,lim]):net).catch(()=>m)}))});
/* Notifications push (charge utile minimale : t=titre, b=extrait, n=id notification, d=id dossier). Aucune donnée sensible. */
self.addEventListener("push",e=>{let d={};try{d=e.data?e.data.json():{}}catch(x){}e.waitUntil(self.registration.showNotification(String(d.t||"Mairie").slice(0,80),{body:String(d.b||"").slice(0,120),icon:"/icon-defaut-192.png",badge:"/icon-defaut-192.png",tag:d.n||"mc",data:{d:d.d||""}}))});
self.addEventListener("notificationclick",e=>{e.notification.close();const d=e.notification.data||{},app=String(d.app||"/");e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>{const same=l.filter(c=>c.url&&new URL(c.url).origin===location.origin),c=same.find(x=>new URL(x.url).pathname===app.split("?")[0])||(d.app?null:same[0]);if(c&&"focus"in c){if(d.n)c.postMessage({type:"mc-notif",n:d.n});return c.focus()}return self.clients.openWindow(app.startsWith("/")&&!app.startsWith("//")?app:"/")}))});
/* Background Sync : le navigateur déclenche « sync » (tag mc-offline-queue) dès que le réseau revient, même si l'onglet a été mis en veille.
   Le SW ne rejoue PAS lui-même les requêtes : la session Supabase (JWT, renouvelé automatiquement) vit dans la page, pas dans le SW.
   Il réveille donc les fenêtres ouvertes (js/offline-queue.js) et attend leur accusé « done » (file vidée).
   Sans fenêtre ouverte, ou file non vidée : on lève une erreur pour que le navigateur retente plus tard (il abandonne seul après quelques essais ;
   dernier essai : aucune erreur, la file reste en IndexedDB et sera vidée à la prochaine ouverture de l'application). */
const mcAsk=c=>new Promise(r=>{const m=new MessageChannel(),t=setTimeout(()=>r(false),25000);m.port1.onmessage=x=>{clearTimeout(t);r(!!(x.data&&x.data.done))};try{c.postMessage({type:"mc-flush-queue"},[m.port2])}catch(x){clearTimeout(t);r(false)}});
self.addEventListener("sync",e=>{if(e.tag!=="mc-offline-queue")return;
e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>Promise.all(l.map(mcAsk))).then(a=>{if(!a.some(Boolean)&&!e.lastChance)throw new Error("mc-offline-queue: file non vidée")}))});
