// Renvoi e-senegal.sn : bouton EN PLUS de la demande à la mairie, lien https e-senegal.sn uniquement. node tests/demarches-esenegal.test.js
const vm = require("vm"),
  fs = require("fs"),
  path = require("path");
let f = 0;
const ok = (n, c) => {
  console.log(c ? "OK  " : "FAIL", n);
  if (!c) f++;
};
(async () => {
  const app = { innerHTML: "" },
    dlg = { innerHTML: "", hidden: true },
    els = { "#dlg": dlg },
    h = { click: [], input: [] },
    store = { mc_co: "fimela" },
    rp = [];
  const dm = [
    {
      id: "n",
      type: "Commerce",
      famille: "F",
      titre: "NINEA",
      modele: "libre",
      statut: "actif",
      relevee_etat: true,
      lien_externe: "https://e-senegal.sn/ninea"
    },
    { id: "m", type: "Commerce", famille: "F", titre: "Marché", modele: "libre", statut: "actif", relevee_etat: false, lien_externe: null },
    {
      id: "x",
      type: "Commerce",
      famille: "F",
      titre: "Piégée",
      modele: "libre",
      statut: "actif",
      relevee_etat: true,
      lien_externe: "https://e-senegal.sn.evil.com/x"
    },
    {
      id: "h",
      type: "Commerce",
      famille: "F",
      titre: "Http",
      modele: "libre",
      statut: "actif",
      relevee_etat: true,
      lien_externe: "http://e-senegal.sn/x"
    },
    {
      id: "j",
      type: "Commerce",
      famille: "F",
      titre: "Js",
      modele: "libre",
      statut: "actif",
      relevee_etat: true,
      lien_externe: "javascript:alert(1)"
    }
  ];
  const sb = {
    auth: { getSession: async () => ({ data: { session: null } }), signOut: async () => {} },
    rpc: async (n, a) => {
      rp.push([n, a]);
      const r = {
        commune_par_slug: [{ id: "c1", slug: "fimela", nom: "Fimela" }],
        infos_commune: [{ nom: "Fimela" }],
        demarches_commune: dm
      };
      return { data: r[n] || [] };
    }
  };
  const ctx = {
    supabase: { createClient: () => sb },
    document: {
      querySelector: s => (s == "#app" ? app : els[s] || null),
      getElementById: () => null,
      addEventListener: (n, fn) => (h[n] = h[n] || []).push(fn),
      createElement: () => ({}),
      head: { appendChild() {} },
      body: { style: {} },
      documentElement: { style: { setProperty() {}, removeProperty() {} } },
      hidden: false
    },
    localStorage: { getItem: k => store[k] ?? null, setItem() {}, removeItem() {} },
    location: { search: "", pathname: "/", origin: "https://m.x", hostname: "x.workers.dev" },
    history: { replaceState() {} },
    navigator: { onLine: true },
    URL,
    Blob,
    URLSearchParams,
    setInterval() {},
    setTimeout() {},
    addEventListener() {},
    scrollTo() {},
    console,
    Promise,
    JSON,
    Math,
    Date,
    crypto: {},
    matchMedia: () => ({ matches: true })
  };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(fs.readFileSync(path.join(__dirname, "..", "js", "citoyen.js"), "utf8"), ctx);
  await new Promise(r => setTimeout(r, 60));
  const click = async d => {
    const t = { dataset: d, textContent: "" };
    for (const x of h.click) await x({ target: { id: "", closest: s => (s == "[data-a]" ? t : null) } });
  };
  const H = () => app.innerHTML,
    S = () => vm.runInContext("S", ctx),
    typ = v => {
      els["#dlr"] = { innerHTML: "" };
      h.input.forEach(x => x({ target: { id: "dq", value: v } }));
      return els["#dlr"].innerHTML;
    };
  const open = async id => {
    await click({ a: "dlgp", d: id });
    return H();
  };
  const BTN = "Faire sur e-senegal.sn";
  let h1 = await open("n");
  ok(
    "NINEA activé : bouton e-senegal.sn présent, https, nouvel onglet sans opener",
    h1.includes(BTN) && /href="https:\/\/e-senegal\.sn\/ninea"/.test(h1) && /rel="noopener noreferrer"/.test(h1)
  );
  ok("NINEA : le bouton de demande à la mairie reste (envoi + formulaire)", /data-a="send"/.test(h1) && /id="fm"/.test(h1));
  for (const id of ["m", "x", "h", "j"]) {
    const h = await open(id);
    ok(id + " : pas de renvoi, demande à la mairie possible", !h.includes(BTN) && !/javascript:/.test(h) && /data-a="send"/.test(h));
  }
  console.log(f ? "ECHECS: " + f : "TOUS OK");
  process.exit(f ? 1 : 0);
})();
