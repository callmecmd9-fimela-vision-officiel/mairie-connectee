// Animation de l'écran de connexion : additive, décorative, sans toucher à l'authentification.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const root = path.join(__dirname, "..");
const read = f => fs.readFileSync(path.join(root, f), "utf8");
let n = 0;
const file = [];
const ok = (nom, fn) => file.push([nom, fn]);
const src = read("js/login-anim.js");
const css = read("css/login-anim.css");

ok("fichiers présents, sans style en ligne, innerHTML, eval ni accès réseau", () => {
  assert.ok(!/\.innerHTML|eval\(|new Function|fetch\(|XMLHttpRequest|setAttribute\(["']style/.test(src));
  assert.ok(!/@import|url\(/.test(css));
});
ok("CSS : toute règle animée est sous prefers-reduced-motion: no-preference", () => {
  const avant = css.replace(/\/\*[\s\S]*?\*\//g, "").split("@keyframes")[0];
  assert.ok(/@media \(prefers-reduced-motion: no-preference\)/.test(avant));
  const horsMedia = avant.replace(/@media[^{]*\{[\s\S]*\}\s*$/, "");
  assert.ok(!/animation/.test(horsMedia));
});
ok("sélecteurs alignés sur le balisage des deux écrans (.lg > main.lc)", () => {
  assert.ok(read("js/saas.js").includes('<div class="lg"><main class="lc">'));
  assert.ok(read("js/secretariat.js").includes('<div class="lg"><main class="lc">'));
});
ok("les deux pages chargent la feuille et le script versionnés", () => {
  for (const p of ["mairie.html", "saas.html"]) {
    const h = read(p);
    assert.match(h, /href="\/css\/login-anim\.css\?v=[0-9a-f]{10}"/);
    assert.match(h, /src="\/js\/login-anim\.js\?v=[0-9a-f]{10}" defer/);
  }
});

let JSDOM;
try {
  ({ JSDOM } = require("jsdom"));
} catch (e) {}
if (!JSDOM) console.log("SKIP login-anim jsdom : jsdom absent");
else {
  const mod = () => {
    const dom = new JSDOM('<div id="app"></div>', { url: "https://x.test/", pretendToBeVisual: true });
    const w = dom.window;
    w.matchMedia = () => ({ matches: false });
    return { w, d: w.document, app: w.document.getElementById("app") };
  };
  const charger = w => {
    delete require.cache[require.resolve("../js/login-anim.js")];
    return require("../js/login-anim.js");
  };
  const ecran = '<div class="lg"><main class="lc"><div class="lh"></div><div class="lb"><button data-a="login">Se connecter</button></div></main></div>';

  ok("topHelico : jamais au-dessus de 6 px", () => {
    const { topHelico } = charger();
    assert.equal(topHelico(300, 84), 212);
    assert.equal(topHelico(10, 84), 6);
  });
  ok("joue sur le premier écran, survit au re-rendu, puis se retire seule", async () => {
    const { w, d, app } = mod();
    const m = charger();
    const h = m.init({ win: w, duree: 60 });
    assert.ok(h);
    app.innerHTML = ecran;
    await new Promise(r => setTimeout(r, 5));
    assert.ok(d.querySelector(".lg.lg-anim"));
    assert.equal(d.querySelectorAll(".lga-heli").length, 1);
    assert.equal(d.querySelector(".lga-heli").getAttribute("aria-hidden"), "true");
    app.innerHTML = ecran; // re-rendu complet
    await new Promise(r => setTimeout(r, 5));
    assert.equal(d.querySelectorAll(".lga-heli").length, 1);
    assert.match(d.querySelector(".lg").style.getPropertyValue("--lga-t"), /ms$/);
    await new Promise(r => setTimeout(r, 90));
    assert.equal(d.querySelectorAll(".lga-heli").length, 0);
    assert.ok(!d.querySelector(".lg-anim"));
    assert.ok(d.querySelector('[data-a="login"]'), "le bouton de connexion reste intact");
    app.innerHTML = ecran;
    await new Promise(r => setTimeout(r, 5));
    assert.ok(!d.querySelector(".lg-anim"), "ne rejoue pas");
  });
  ok("un clic achève l'animation", async () => {
    const { w, d, app } = mod();
    charger().init({ win: w, duree: 5000 });
    app.innerHTML = ecran;
    await new Promise(r => setTimeout(r, 5));
    assert.ok(d.querySelector(".lga-heli"));
    d.body.dispatchEvent(new w.Event("click", { bubbles: true }));
    assert.ok(!d.querySelector(".lga-heli") && !d.querySelector(".lg-anim"));
  });
  ok("mouvement réduit ou déjà vu : aucune animation", () => {
    let c = mod();
    c.w.matchMedia = () => ({ matches: true });
    assert.equal(charger().init({ win: c.w }), null);
    c = mod();
    c.w.sessionStorage.setItem("lg-anim-vu", "1");
    assert.equal(charger().init({ win: c.w }), null);
  });
}
(async () => {
  for (const [nom, fn] of file) {
    try {
      await fn();
      n++;
    } catch (e) {
      console.error("ÉCHEC : " + nom + "\n" + e.message);
      process.exit(1);
    }
  }
  console.log(`login-anim : ${n} contrôles OK`);
})();
