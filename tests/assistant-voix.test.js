"use strict";
// Assistant vocal : analyse de la voix (chiffres, oui/non, intentions, démarches), dialogues guidés (jsdom) et garde-fous de la fonction serveur.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const root = path.join(__dirname, "..");
const read = f => fs.readFileSync(path.join(root, f), "utf8");
const V = require("../js/assistant-voix.js");
let n = 0;
const ok = async (nom, fn) => { await fn(); n++; console.log("PASS: " + nom); };

(async () => {
  await ok("chiffres : dictée numérique, mots français (soixante-dix-sept, quatre-vingt-onze, vingt et un) et bruit ignoré", () => {
    assert.equal(V.chiffres("FIM 2026 0 0 0 1 2 3"), "2026000123");
    assert.equal(V.chiffres("soixante dix sept"), "77");
    assert.equal(V.chiffres("quatre vingt onze"), "91");
    assert.equal(V.chiffres("quatre vingt dix sept"), "97");
    assert.equal(V.chiffres("vingt et un"), "21");
    assert.equal(V.chiffres("soixante et onze"), "71");
    assert.equal(V.chiffres("sept sept un deux trois quatre cinq six sept"), "771234567");
    assert.equal(V.chiffres("mon numéro 77 123 45 67 merci"), "771234567");
  });
  await ok("numéro de suivi : format strict FIM-AAAA-NNNNNN(NNN), sinon refusé", () => {
    assert.equal(V.numeroDepuis("FIM 2026 000123"), "FIM-2026-000123");
    assert.equal(V.numeroDepuis("2026000123456"), "FIM-2026-000123456");
    assert.equal(V.numeroDepuis("2026 123"), null);
    assert.equal(V.numeroDepuis("bonjour"), null);
    assert.equal(V.numeroDepuis("20260001234567"), null);
  });
  await ok("téléphone : 9 à 15 chiffres", () => {
    assert.equal(V.telDepuis("77 123 45 67"), "771234567");
    assert.equal(V.telDepuis("221 77 123 45 67"), "221771234567");
    assert.equal(V.telDepuis("77 123"), null);
  });
  await ok("épellation pour la synthèse", () => assert.equal(V.epeler("FIM-2026-000123"), "F I M, 2 0 2 6, 0 0 0 1 2 3"));
  await ok("oui / non (français, wolof, pulaar) ; l'ambiguïté renvoie null", () => {
    assert.equal(V.ouiNon("oui c'est ça"), true);
    assert.equal(V.ouiNon("waaw"), true);
    assert.equal(V.ouiNon("non pas du tout"), false);
    assert.equal(V.ouiNon("deedeet"), false);
    assert.equal(V.ouiNon("peut-être"), null);
  });
  await ok("intentions : suivi, nouvelle demande ; une simple question de tarif reste au chat", () => {
    assert.equal(V.intention("Où en est ma demande ?"), "suivi");
    assert.equal(V.intention("je voudrais suivre mon dossier"), "suivi");
    assert.equal(V.intention("je veux faire une demande"), "demande");
    assert.equal(V.intention("démarrer une nouvelle demande"), "demande");
    assert.equal(V.intention("Combien coûte un certificat de résidence ?"), null);
    assert.equal(V.intention("Quels sont les horaires ?"), null);
    assert.equal(V.intention("je veux faire le suivi de ma demande"), "suivi");
  });
  await ok("arrêt vocal", () => { assert.equal(V.veutArreter("stop"), true); assert.equal(V.veutArreter("laisse tomber"), true); assert.equal(V.veutArreter("oui"), false); });
  await ok("choix de démarche : unique, ambigu ou inconnu", () => {
    const l = [{ id: "1", titre: "Certificat de résidence" }, { id: "2", titre: "Certificat de décès" }, { id: "3", titre: "Extrait de naissance" }];
    assert.equal(V.choisirDemarche("extrait de naissance", l).item.id, "3");
    assert.equal(V.choisirDemarche("certificat de résidence", l).item.id, "1");
    assert.equal(V.choisirDemarche("un certificat", l).ambigus.length, 2);
    assert.equal(V.choisirDemarche("permis de construire", l), null);
    assert.equal(V.choisirDemarche("", l), null);
  });
  await ok("découpage de la lecture : morceaux ≤ 180 caractères", () => {
    const t = V.decouper("Phrase un. " + "mot ".repeat(120) + "fin. Dernière phrase !");
    assert.ok(t.length >= 3 && t.every(x => x.length <= 180));
  });
  await ok("résultat du suivi : statut, montant dû, retrait ; numéro épelé seulement à l'oral", () => {
    const x = { num_suivi: "FIM-2026-000123", statut: "a_payer", montant_du: 1500 };
    assert.match(V.phraseSuivi(x, false), /FIM-2026-000123 est : En attente de paiement\. Montant dû : 1500 francs CFA/);
    assert.match(V.phraseSuivi(x, true), /F I M, 2 0 2 6/);
    assert.match(V.phraseSuivi({ num_suivi: "X", statut: "pret_a_retirer" }, false), /pièce d'identité/);
  });

  // --- Dialogues complets dans un faux widget (jsdom) ---
  let JSDOM;
  try { ({ JSDOM } = require("jsdom")); } catch (e) { console.log("SKIP: jsdom absent"); return; }
  const code = read("js/assistant-voix.js");
  const tick = () => new Promise(r => setTimeout(r, 25));
  async function monde({ voixWolof = false, fetchImpl, actif = true } = {}) {
    const dom = new JSDOM(
      '<body><section class="ac-box"><div class="ac-fil"></div><form class="ac-fm"><textarea class="ac-q"></textarea><button class="ac-go" type="submit">➤</button></form></section></body>',
      { url: "https://x.test/?c=fimela", runScripts: "outside-only", pretendToBeVisual: true }
    );
    const w = dom.window, recs = [], dits = [], appels = [];
    w.SpeechRecognition = function () { recs.push(this); this.start = () => {}; this.abort = () => {}; };
    w.SpeechSynthesisUtterance = function (t) { this.text = t; };
    w.speechSynthesis = {
      cancel() {}, getVoices: () => (voixWolof ? [{ lang: "wo-SN" }, { lang: "fr-FR" }] : [{ lang: "fr-FR" }]),
      speak(u) { dits.push(u.text); (dits.rates = dits.rates || []).push(u.rate); setTimeout(() => u.onend && u.onend(), 0); }
    };
    w.fetch = async (url, opt) => { if (/\/rpc\/assistant_voix_active$/.test(url)) { if (actif instanceof Error) throw actif; return rep(200, actif); } appels.push({ url, opt, body: JSON.parse(opt.body) }); return fetchImpl(url, JSON.parse(opt.body)); };
    w.eval(code);
    await tick();
    const submits = [];
    w.document.querySelector(".ac-fm").addEventListener("submit", e => { e.preventDefault(); submits.push(w.document.querySelector(".ac-q").value); });
    const dire = async t => {
      await tick();
      const r = recs[recs.length - 1];
      r.onresult({ resultIndex: 0, results: [Object.assign([{ transcript: t }], { isFinal: true })] });
      r.onend();
      await tick();
    };
    const bots = () => [...w.document.querySelectorAll(".ac-m.bot")].map(x => x.textContent);
    return { w, dire, recs, dits, appels, submits, bots, mic: () => w.document.querySelector(".av-mic") };
  }
  const rep = (status, data) => ({ status, json: async () => data });

  await ok("widget : bouton Parler, langues, voix et note de confidentialité ajoutés sans toucher au chat", async () => {
    const m = await monde({ fetchImpl: async () => rep(200, {}) });
    assert.ok(m.mic() && m.w.document.querySelector(".av-lang") && m.w.document.querySelector(".av-son") && m.w.document.querySelector(".av-note"));
    assert.deepEqual([...m.w.document.querySelectorAll(".av-lang option")].map(o => o.value), ["fr", "wo", "ff", "srr"]);
  });
  await ok("dynamique : état animé, sous-titres en direct, raccourcis, vitesse mémorisée, cache des démarches", async () => {
    const liste = { demarches: [{ id: "11111111-1111-4111-8111-111111111111", titre: "Certificat de résidence" }] };
    const m = await monde({ fetchImpl: async () => rep(200, liste) });
    const d = m.w.document, bar = d.querySelector(".av-bar"), live = d.querySelector(".av-live"), chips = d.querySelector(".av-chips");
    assert.equal(bar.dataset.etat, "repos");
    assert.equal(d.querySelectorAll(".av-chip").length, 3);
    m.mic().click();
    await tick();
    assert.equal(bar.dataset.etat, "ecoute");
    assert.equal(chips.hidden, true);
    const r = m.recs[m.recs.length - 1];
    assert.equal(r.interimResults, true);
    r.onresult({ resultIndex: 0, results: [Object.assign([{ transcript: "quels sont les ho" }], { isFinal: false })] });
    assert.equal(live.textContent, "quels sont les ho");
    r.onend();
    await tick();
    assert.equal(live.textContent, "");
    d.querySelector(".av-vit").click();
    assert.equal(m.w.localStorage.getItem("av_vit"), "2");
    // raccourci « Suivre ma demande » : lance le dialogue guidé, lu à voix haute à la vitesse choisie
    [...d.querySelectorAll(".av-chip")].find(b => /Suivre/.test(b.textContent)).click();
    await tick();
    assert.ok(m.bots().some(t => /Pour suivre votre demande/.test(t)));
    assert.equal(chips.hidden, true);
    assert.equal(m.dits.rates.pop(), 1.1);
    // la liste des démarches est gardée dans l'onglet : le second dialogue ne refait pas l'appel réseau
    const n = await monde({ fetchImpl: async () => rep(200, liste) });
    n.mic().click();
    await n.dire("je veux faire une demande");
    await n.dire("oui");
    assert.equal(n.appels.length, 1);
    assert.ok(n.w.sessionStorage.getItem("av_dem:fimela"));
    await n.dire("stop");
    n.mic().click();
    await n.dire("je veux faire une demande");
    await n.dire("oui");
    assert.equal(n.appels.length, 1, "liste servie par le cache");
  });
  await ok("clés de limitation : préfixe imposé par la fonction SQL assistant_chat_limiter (sinon erreur 22023 → 503)", () => {
    const cles = [...read("supabase/functions/assistant-voix-demande/index.ts").matchAll(/\[\s*"([a-z-]+:[a-z-]+:[a-z]*:?)"/g)].map(m => m[1]);
    assert.ok(cles.length >= 4);
    assert.ok(cles.every(c => c.startsWith("assistant-chat:")), cles.join(" "));
  });
  await ok("compréhension : « je voudrais un certificat de résidence » démarre la demande avec la démarche déjà choisie", async () => {
    const liste = { demarches: [{ id: "11111111-1111-4111-8111-111111111111", titre: "Certificat de résidence" }, { id: "22222222-2222-4222-8222-222222222222", titre: "Extrait de naissance" }] };
    assert.equal(V.intention("j'ai besoin d'un extrait de naissance"), "demande");
    assert.equal(V.intention("je voudrais savoir combien coûte un extrait de naissance"), null);
    const m = await monde({ fetchImpl: async () => rep(200, liste) });
    m.mic().click();
    await m.dire("je voudrais un certificat de résidence");
    await m.dire("oui");
    assert.match(m.bots().pop(), /Vous voulez : Certificat de résidence\. C'est bien cela \?/);
  });
  await ok("panne claire : code affiché mais jamais lu ; commune sans démarche ; limite atteinte", async () => {
    const m = await monde({ fetchImpl: async () => rep(503, { error: "Service indisponible" }) });
    m.mic().click();
    await m.dire("je veux faire une demande");
    await m.dire("oui");
    assert.match(m.bots().pop(), /Le service ne répond pas.*\(code 503\)/);
    assert.ok(!m.dits.some(t => /code 503/.test(t)));
    const v = await monde({ fetchImpl: async () => rep(200, { demarches: [] }) });
    v.mic().click();
    await v.dire("je veux faire une demande");
    await v.dire("oui");
    assert.match(v.bots().pop(), /n'a pas encore de démarches/);
  });
  await ok("question libre : transcrite dans le chat existant (le dialogue guidé n'intervient pas)", async () => {
    const m = await monde({ fetchImpl: async () => rep(200, {}) });
    m.mic().click();
    await m.dire("Quels sont les horaires ?");
    assert.deepEqual(m.submits, ["Quels sont les horaires ?"]);
    assert.equal(m.appels.length, 0);
  });
  await ok("suivi par la voix : consentement, numéro et téléphone confirmés, RPC suivi_public, résultat lu", async () => {
    const m = await monde({ fetchImpl: async () => rep(200, [{ num_suivi: "FIM-2026-000123", statut: "a_payer", montant_du: 1500 }]) });
    m.mic().click();
    await m.dire("où en est ma demande");
    await m.dire("oui");
    await m.dire("FIM 2026 0 0 0 1 2 3");
    await m.dire("oui");
    await m.dire("77 123 45 67");
    assert.equal(m.appels.length, 0, "rien n'est envoyé avant la confirmation du téléphone");
    await m.dire("oui");
    assert.equal(m.appels.length, 1);
    assert.match(m.appels[0].url, /\/rest\/v1\/rpc\/suivi_public$/);
    assert.deepEqual(m.appels[0].body, { p_num: "FIM-2026-000123", p_tel: "771234567" });
    assert.ok(m.appels[0].opt.headers.apikey.startsWith("sb_publishable_"));
    const dernier = m.bots().pop();
    assert.match(dernier, /En attente de paiement/);
    assert.match(dernier, /1500 francs CFA/);
    assert.ok(m.dits.some(t => /F I M, 2 0 2 6/.test(t)), "le numéro est épelé à voix haute");
    assert.equal(m.submits.length, 0);
  });
  await ok("suivi : numéro illisible 3 fois → abandon poli, aucun appel réseau", async () => {
    const m = await monde({ fetchImpl: async () => rep(200, []) });
    m.mic().click();
    await m.dire("où en est ma demande");
    await m.dire("oui");
    await m.dire("blablabla");
    await m.dire("blablabla");
    await m.dire("blablabla");
    assert.match(m.bots().pop(), /n'arrive pas à vous comprendre/);
    assert.equal(m.appels.length, 0);
  });
  await ok("demande par la voix : liste, choix, nom, téléphone, message, récapitulatif confirmé, puis création", async () => {
    const U1 = "11111111-1111-4111-8111-111111111111", U2 = "22222222-2222-4222-8222-222222222222";
    const m = await monde({
      fetchImpl: async (url, b) =>
        b.action === "liste"
          ? rep(200, { demarches: [{ id: U1, titre: "Certificat de résidence" }, { id: U2, titre: "Extrait de naissance" }] })
          : rep(200, { num_suivi: "FIM-2026-000200" })
    });
    m.mic().click();
    await m.dire("je veux faire une demande");
    await m.dire("oui");
    assert.equal(m.appels[0].body.action, "liste");
    await m.dire("certificat de résidence");
    await m.dire("oui");
    await m.dire("Awa Ndiaye");
    await m.dire("77 123 45 67");
    await m.dire("oui");
    await m.dire("J'ai besoin d'un certificat pour l'école de mon fils");
    assert.equal(m.appels.length, 1, "aucune création avant la confirmation finale");
    await m.dire("oui");
    assert.equal(m.appels.length, 2);
    assert.deepEqual(m.appels[1].body, {
      action: "creer", commune: "fimela", demarche: U1, nom: "Awa Ndiaye", contact: "771234567", message: "J'ai besoin d'un certificat pour l'école de mon fils"
    });
    assert.match(m.bots().pop(), /FIM-2026-000200/);
    assert.ok(m.dits.some(t => /F I M, 2 0 2 6, 0 0 0 2 0 0/.test(t)));
  });
  await ok("demande : « non » au récapitulatif → aucune création, correction possible", async () => {
    const U1 = "11111111-1111-4111-8111-111111111111";
    const m = await monde({ fetchImpl: async () => rep(200, { demarches: [{ id: U1, titre: "Certificat de résidence" }] }) });
    m.mic().click();
    await m.dire("faire une nouvelle demande");
    await m.dire("oui");
    await m.dire("certificat");
    await m.dire("oui");
    await m.dire("Awa Ndiaye");
    await m.dire("771234567");
    await m.dire("oui");
    await m.dire("Un certificat de résidence svp");
    await m.dire("non");
    assert.match(m.bots().pop(), /Que voulez-vous changer/);
    assert.equal(m.appels.filter(a => a.body.action === "creer").length, 0);
  });
  await ok("« stop » ou refus du consentement : dialogue arrêté, rien n'est envoyé", async () => {
    const m = await monde({ fetchImpl: async () => rep(200, {}) });
    m.mic().click();
    await m.dire("je veux faire une demande");
    await m.dire("non");
    assert.match(m.bots().pop(), /je ne continue pas/);
    await m.dire("où en est ma demande");
    await m.dire("stop");
    assert.match(m.bots().pop(), /j'arrête/);
    assert.equal(m.appels.length, 0);
  });
  await ok("langue locale sans voix sur l'appareil : repli annoncé vers le français ; avec voix : conservée", async () => {
    const a = await monde({ fetchImpl: async () => rep(200, {}) });
    a.w.document.querySelector(".av-lang").value = "wo";
    a.w.document.querySelector(".av-lang").dispatchEvent(new a.w.Event("change"));
    assert.equal(a.w.document.querySelector(".av-lang").value, "fr");
    assert.match(a.bots().pop(), /n'est pas disponible sur ce téléphone\. Je continue en français/);
    const b = await monde({ voixWolof: true, fetchImpl: async () => rep(200, {}) });
    b.w.document.querySelector(".av-lang").value = "wo";
    b.w.document.querySelector(".av-lang").dispatchEvent(new b.w.Event("change"));
    assert.equal(b.w.document.querySelector(".av-lang").value, "wo");
    b.mic().click();
    assert.equal(b.recs[b.recs.length - 1].lang, "wo-SN");
  });

  await ok("interrupteur suspendu, réponse inattendue ou réseau en panne : aucun bouton Parler", async () => {
    for (const actif of [false, { message: "erreur" }, new Error("hors ligne")]) {
      const m = await monde({ actif, fetchImpl: async () => rep(200, {}) });
      assert.equal(m.mic(), null);
      assert.equal(m.w.document.querySelector(".av-bar"), null);
    }
  });

  // --- Garde-fous statiques ---
  await ok("fonction serveur : verify_jwt false, origine, limitation fail-closed, seules deux fonctions SQL, aucune écriture directe, rien de personnel journalisé", () => {
    const src = read("supabase/functions/assistant-voix-demande/index.ts");
    assert.match(read("supabase/config.toml"), /\[functions\.assistant-voix-demande\]\s+verify_jwt = false/);
    assert.match(src, /Origine refusée/);
    assert.match(src, /assistant_chat_limiter/);
    assert.match(src, /return j\(\{ error: "Service indisponible" \}, 503\)/);
    assert.deepEqual([...new Set([...src.matchAll(/\.rpc\("([a-z_]+)"/g)].map(x => x[1]))].sort(), ["assistant_chat_limiter", "assistant_demande_creer", "assistant_demarches_liste"]);
    assert.ok(!/\.insert\(|\.upsert\(|\.update\(|\.delete\(/.test(src));
    assert.ok(!/console\.(log|error|warn)\([^)]*(nom|contact|message|tel)\b/.test(src.replace(/"[^"]*"/g, '""')));
    assert.match(src, /communesAutorisees/);
  });
  await ok("page : micro autorisé pour le site seulement, script versionné, aucun HTML ni style injecté par le module", () => {
    const h = read("_headers");
    assert.match(h, /microphone=\(self\)/);
    assert.ok(!/microphone=\(\)/.test(h) && !/microphone=\*/.test(h));
    assert.match(read("index.html"), /<script src="\/js\/assistant-voix\.js\?v=[0-9a-f]{10}" defer><\/script>/);
    const js = read("js/assistant-voix.js");
    assert.ok(!/innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|\.style\.|setAttribute\("style"/.test(js.replace(/\/\*[\s\S]*?\*\//g, "")));
  });
  console.log(n + " vérifications réussies");
})().catch(e => { console.error(e); process.exit(1); });
