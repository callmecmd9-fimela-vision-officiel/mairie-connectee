// RPC publique sante() + page /status.html : contrat SQL, page sans script ni style en ligne, affichage ok / ko. node tests/sante-status.test.js
const fs = require("fs"),
  path = require("path");
let JSDOM;
try {
  ({ JSDOM } = require("jsdom"));
} catch (e) {
  console.log("SKIP: jsdom absent");
  process.exit(0);
}
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
const R = path.join(__dirname, ".."),
  sql = fs.readFileSync(path.join(R, "supabase/migrations/20261211000700_sante_publique.sql"), "utf8"),
  html = fs.readFileSync(path.join(R, "status.html"), "utf8"),
  src = fs.readFileSync(path.join(R, "js/status.js"), "utf8"),
  code = sql
    .split("\n")
    .filter(l => !l.trim().startsWith("--"))
    .join("\n");
ok(
  "sante() : SECURITY DEFINER, search_path vide, lecture seule (stable)",
  /security definer/i.test(code) && /set search_path to ''/i.test(code) && /\bstable\b/i.test(code)
);
ok(
  "EXECUTE : retiré à public, accordé à anon et authenticated",
  /revoke all on function public\.sante\(\) from public/i.test(code) &&
    /grant execute on function public\.sante\(\) to anon, authenticated/i.test(code)
);
ok(
  "réutilise les gardes de 20261118161657 (_garde, sa_creer_sauvegarde, sa_restaurer, sauvegardes)",
  ["_garde(text)", "sa_creer_sauvegarde(text,text,text)", "sa_restaurer(text,uuid)", "public.sauvegardes"].every(x => code.includes(x))
);
ok(
  "aucune table métier lue, aucune écriture, aucun journal",
  !/\b(insert|update|delete)\b/i.test(code) &&
    !/from public\.(profiles|demandes|citoyens|paiements)/i.test(code) &&
    !/raise (notice|log|warning)/i.test(code)
);
ok(
  "retour limité à {ok, version}",
  /jsonb_build_object\('ok', g, 'version', v\)/.test(code) && /jsonb_build_object\('ok', false, 'version', null\)/.test(code)
);
ok("migration idempotente (create or replace)", /create or replace function public\.sante/i.test(code));
ok(
  "page sans script ni style en ligne ; status.js sans innerHTML / eval",
  !/<script(?![^>]*src=)/.test(html) &&
    !/\sstyle=/.test(html) &&
    !/<style/.test(html) &&
    !/innerHTML|insertAdjacentHTML|document\.write|eval\(/.test(src)
);
ok(
  "aucune donnée personnelle dans l’URL ni les journaux (pas de location.search, pas de console)",
  !/location\.search|console\./.test(src)
);
async function run(fetchImpl) {
  const dom = new JSDOM(html, { runScripts: "outside-only", url: "https://x.sn/status.html" }),
    w = dom.window,
    calls = [];
  w.fetch = (u, o) => {
    calls.push([u, o]);
    return fetchImpl();
  };
  w.eval(src);
  await new Promise(r => setTimeout(r, 30));
  const b = w.document.getElementById("st");
  return {
    calls,
    txt: b.textContent,
    etat: (b.querySelector("[data-etat]") || { getAttribute: () => null }).getAttribute("data-etat"),
    box: b
  };
}
const res = (ok, j) => Promise.resolve({ ok, json: () => Promise.resolve(j) });
(async () => {
  let r = await run(() => res(true, { ok: true, version: "20261211000100" }));
  ok(
    "RPC sante appelée en POST, corps vide",
    r.calls.length == 1 && /\/rest\/v1\/rpc\/sante$/.test(r.calls[0][0]) && r.calls[0][1].method === "POST" && r.calls[0][1].body === "{}"
  );
  ok("ok : affiche « ok » et la version", r.etat === "ok" && /^ok/.test(r.txt) && /20261211000100/.test(r.txt));
  r = await run(() => res(true, { ok: false, version: null }));
  ok("ok=false : affiche « ko »", r.etat === "ko" && /^ko/.test(r.txt));
  r = await run(() => res(false, null));
  ok("HTTP en erreur : « ko »", r.etat === "ko");
  r = await run(() => Promise.reject(new Error("net")));
  ok("erreur réseau : « ko »", r.etat === "ko");
  r = await run(() => res(true, {}));
  ok("réponse sans ok : « ko »", r.etat === "ko");
  r = await run(() => res(true, { ok: true, version: "<img src=x onerror=alert(1)>" }));
  ok("anti-XSS : version affichée comme texte", r.box.querySelectorAll("img").length == 0);
  console.log(f ? "ECHECS: " + f : "TOUS OK");
  process.exit(f ? 1 : 0);
})();
