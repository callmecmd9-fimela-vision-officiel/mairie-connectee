"use strict";
// Assistant de chat « agent » : outils, preuve d'identité, confirmation avant écriture, boucle bornée, aucune fuite de données.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const root = path.join(__dirname, "..");
const read = f => fs.readFileSync(path.join(root, f), "utf8");
let n = 0;
const ok = (nom, fn) => Promise.resolve().then(fn).then(() => { n++; console.log("PASS: " + nom); });

(async () => {
  const ag = await import("../supabase/functions/assistant-chat/agent.mjs");
  const lib = await import("../supabase/functions/assistant-chat/lib.mjs");
  const faux = (reponses = {}) => {
    const appels = [];
    return { appels, rpc: async (nom, args) => { appels.push([nom, args]); const r = reponses[nom]; return typeof r === "function" ? r(args) : r || { data: null, error: null }; } };
  };
  const ctx = (admin, extra = {}) => ag.nouveauContexte({ admin, communeId: "c1", demarches: [{ id: "d1", titre: "Certificat de résidence" }, { id: "d2", titre: "Extrait de naissance" }], nbMessages: 5, ...extra });

  await ok("suivi : numéro ET téléphone exigés, format contrôlé avant tout appel base", async () => {
    const a = faux();
    assert.equal((await ag.executerOutil("suivre_demande", { numero_suivi: "123", telephone: "771234567" }, ctx(a))).ok, false);
    assert.equal((await ag.executerOutil("suivre_demande", { numero_suivi: "FIM-2026-000123", telephone: "12" }, ctx(a))).ok, false);
    assert.equal(a.appels.length, 0);
  });
  await ok("suivi : statut en mots simples, aucune donnée personnelle renvoyée, dossier inconnu sans indice", async () => {
    const a = faux({ suivi_public: { data: [{ num_suivi: "FIM-2026-000123", statut: "pret_a_retirer", date_maj: "2026-12-19T10:00:00Z", lieu_retrait: "Guichet", montant_du: 0 }], error: null } });
    const r = await ag.executerOutil("suivre_demande", { numero_suivi: "fim-2026-000123", telephone: "77 123 45 67" }, ctx(a));
    assert.equal(r.statut, "Prête : vous pouvez venir la retirer");
    assert.equal(r.modifiable, false);
    assert.ok(!/771234567|77 123/.test(JSON.stringify(r)));
    assert.deepEqual(a.appels[0], ["suivi_public", { p_num: "FIM-2026-000123", p_tel: "77 123 45 67" }]);
    const vide = await ag.executerOutil("suivre_demande", { numero_suivi: "FIM-2026-000999", telephone: "771234567" }, ctx(faux({ suivi_public: { data: [], error: null } })));
    assert.equal(vide.trouve, false);
    assert.match(vide.info, /lequel des deux/);
  });
  await ok("écriture : refusée sans confirme = true, et sans récapitulatif préalable (moins de 3 messages)", async () => {
    const a = faux();
    const arg = { demarche: "Certificat de résidence", nom: "Awa Ndiaye", telephone: "771234567", message: "Certificat de résidence pour dossier" };
    assert.equal((await ag.executerOutil("creer_demande", { ...arg }, ctx(a))).ok, false);
    assert.equal((await ag.executerOutil("creer_demande", { ...arg, confirme: "true" }, ctx(a))).ok, false);
    assert.equal((await ag.executerOutil("creer_demande", { ...arg, confirme: true }, ctx(a, { nbMessages: 1 }))).ok, false);
    assert.equal(a.appels.length, 0);
  });
  await ok("création : démarche résolue dans la liste officielle (accents/casse), numéro de suivi renvoyé", async () => {
    const a = faux({ assistant_demande_creer: { data: "FIM-2026-000200", error: null } });
    const c = ctx(a);
    const r = await ag.executerOutil("creer_demande", { demarche: "certificat de residence", nom: "Awa Ndiaye", telephone: "771234567", message: "Pour mon dossier de bourse", confirme: true }, c);
    assert.equal(r.ok, true);
    assert.equal(r.numero_suivi, "FIM-2026-000200");
    assert.equal(a.appels[0][1].p_demarche, "d1");
    assert.equal(a.appels[0][1].p_commune, "c1");
    assert.equal(c.compte.creations, 1);
    const inconnue = await ag.executerOutil("creer_demande", { demarche: "Permis de conduire", nom: "A B", telephone: "771234567", message: "hello world", confirme: true }, ctx(faux()));
    assert.equal(inconnue.ok, false);
  });
  await ok("création : erreur SQL traduite (jamais le message brut), plafond de 2 écritures par message", async () => {
    const a = faux({ assistant_demande_creer: { data: null, error: { message: "limite" } } });
    const r = await ag.executerOutil("creer_demande", { demarche: "Extrait de naissance", nom: "A B", telephone: "771234567", message: "Pour un dossier", confirme: true }, ctx(a));
    assert.equal(r.ok, false);
    assert.match(r.erreur, /Trop de demandes/);
    const c = ctx(faux({ assistant_rdv_annuler: { data: true, error: null } }));
    const arg = { numero: "RDV-" + "A".repeat(32), telephone: "771234567", confirme: true };
    assert.equal((await ag.executerOutil("annuler_rdv", arg, c)).ok, true);
    assert.equal((await ag.executerOutil("annuler_rdv", arg, c)).ok, true);
    assert.equal((await ag.executerOutil("annuler_rdv", arg, c)).ok, false, "3e écriture refusée");
  });
  await ok("modification : appelle la fonction dédiée ; refus propre si non modifiable", async () => {
    const a = faux({ assistant_demande_modifier: { data: false, error: null } });
    const r = await ag.executerOutil("modifier_demande", { numero_suivi: "FIM-2026-000123", telephone: "771234567", nouveau_message: "Nouveau texte précis", confirme: true }, ctx(a));
    assert.equal(r.ok, true);
    assert.equal(r.modifie, false);
    assert.equal(a.appels[0][0], "assistant_demande_modifier");
    const b = await ag.executerOutil("modifier_demande", { numero_suivi: "FIM-2026-000123", telephone: "771234567", nouveau_message: "Nouveau texte précis", confirme: true }, ctx(faux({ assistant_demande_modifier: { data: true, error: null } })));
    assert.equal(b.modifie, true);
  });
  await ok("rendez-vous : créneaux, prise (à confirmer par la mairie), liste, validations de format", async () => {
    const a = faux({
      assistant_rdv_dates: { data: [{ jour: "2026-12-22" }], error: null },
      assistant_rdv_heures: { data: [{ heure: "09:00:00" }], error: null },
      assistant_rdv_creer: { data: "RDV-X", error: null },
      assistant_rdv_liste: { data: [{ numero: "RDV-X", service: "maire", jour: "2026-12-22", heure: "09:00:00", statut: "demandee" }], error: null }
    });
    assert.deepEqual((await ag.executerOutil("rdv_creneaux", { service: "maire" }, ctx(a))).jours_libres, ["2026-12-22"]);
    assert.deepEqual((await ag.executerOutil("rdv_creneaux", { service: "maire", date: "2026-12-22" }, ctx(a))).heures_libres, ["09:00"]);
    assert.equal((await ag.executerOutil("rdv_creneaux", { service: "piscine" }, ctx(a))).ok, false);
    assert.equal((await ag.executerOutil("prendre_rdv", { service: "maire", nom: "A B", telephone: "771234567", motif: "Audience", date: "demain", heure: "9h", confirme: true }, ctx(a))).ok, false);
    const p = await ag.executerOutil("prendre_rdv", { service: "maire", nom: "A B", telephone: "771234567", motif: "Audience sur un terrain", date: "2026-12-22", heure: "09:00", confirme: true }, ctx(a));
    assert.equal(p.numero_rdv, "RDV-X");
    assert.match(p.info, /CONFIRMER/);
    assert.equal((await ag.executerOutil("mes_rdv", { telephone: "771234567" }, ctx(a))).rendez_vous[0].statut, "en attente de confirmation");
  });
  await ok("outil inconnu ou exception de la base : jamais de levée d'erreur", async () => {
    assert.equal((await ag.executerOutil("supprimer_tout", {}, ctx(faux()))).ok, false);
    const boom = { rpc: async () => { throw new Error("secret interne"); } };
    const r = await ag.executerOutil("suivre_demande", { numero_suivi: "FIM-2026-000123", telephone: "771234567" }, ctx(boom));
    assert.equal(r.ok, false);
    assert.ok(!/secret interne/.test(JSON.stringify(r)));
  });
  await ok("boucle : enchaîne outil puis réponse, résultats renvoyés au modèle ; bornée à MAX_TOURS", async () => {
    const a = faux({ suivi_public: { data: [{ num_suivi: "FIM-2026-000123", statut: "en_cours" }], error: null } });
    let tour = 0, vu;
    const appeler = async hist => {
      tour++;
      if (tour === 1) return { stop_reason: "tool_use", content: [{ type: "tool_use", id: "t1", name: "suivre_demande", input: { numero_suivi: "FIM-2026-000123", telephone: "771234567" } }] };
      vu = hist[hist.length - 1];
      return { stop_reason: "end_turn", content: [{ type: "text", text: "Votre demande est en cours." }] };
    };
    const r = await ag.boucleAgent({ messages: [{ role: "user", content: "où en est ma demande ?" }], appeler, ctx: ctx(a) });
    assert.equal(r.reponse, "Votre demande est en cours.");
    assert.equal(vu.role, "user");
    assert.equal(vu.content[0].type, "tool_result");
    assert.equal(vu.content[0].tool_use_id, "t1");
    let k = 0;
    const sans_fin = async () => { k++; return { stop_reason: "tool_use", content: [{ type: "tool_use", id: "t" + k, name: "mes_rdv", input: { telephone: "771234567" } }] }; };
    const b = await ag.boucleAgent({ messages: [{ role: "user", content: "x" }], appeler: sans_fin, ctx: ctx(faux()) });
    assert.equal(k, ag.MAX_TOURS);
    assert.equal(b.reponse, "");
  });
  await ok("instructions : mode agent = compréhension large, hors domaine, confirmation, preuve d'identité ; mode simple inchangé", () => {
    const dem = [{ titre: "Certificat de résidence" }];
    const s = lib.construireSysteme({ commune: { nom: "Fimela" }, demarches: dem, outils: true });
    for (const re of [/wolof/, /pas de mon domaine/, /Confirmez-vous/, /numéro de suivi .*ET le téléphone/, /confirme = true/, /N'invente jamais/, /DEMANDE que la mairie doit confirmer/]) assert.match(s, re);
    const simple = lib.construireSysteme({ commune: { nom: "Fimela" }, demarches: dem });
    assert.match(simple, /Tu ne peux pas créer, modifier ni annuler/);
    assert.ok(!/pas de mon domaine/.test(simple), "mode simple strictement inchangé");
    assert.equal(simple, lib.construireSysteme({ commune: { nom: "Fimela" }, demarches: dem, outils: false }));
    assert.ok(!/creer_demande/.test(simple));
  });
  await ok("câblage : agent réservé à Claude, désactivable, clé et texte jamais journalisés, aucune écriture directe dans index.ts", () => {
    const src = read("supabase/functions/assistant-chat/index.ts");
    assert.match(src, /modeAgent = fournisseur === "anthropic" && Deno\.env\.get\("ASSISTANT_OUTILS"\) !== "off"/);
    assert.match(src, /tools: OUTILS/);
    assert.ok(!/\.insert\(|\.upsert\(|\.update\(|\.delete\(/.test(src));
    assert.ok(!/console\.(log|error)\([^)]*(messages|reponse|corps|ANTHROPIC_API_KEY)/.test(src));
    const agent = read("supabase/functions/assistant-chat/agent.mjs");
    assert.ok(!/from\("/.test(agent), "l'agent n'accède à aucune table : uniquement des fonctions SQL");
  });
  await ok("migration proposée : service_role seulement, étroite (message, statut nouvelle), preuve téléphone, copie appliquée dans migrations/", () => {
    const m = read("supabase/proposed/20261220_assistant_chat_outils.sql");
    assert.match(m, /revoke all on function public\.assistant_demande_modifier[^;]*from public, anon, authenticated/);
    assert.match(m, /grant execute on function public\.assistant_demande_modifier[^;]*to service_role/);
    assert.match(m, /x\.statut = 'nouvelle'/);
    assert.match(m, /update public\.demandes set message = msg where id = d\.id/);
    const applique = read("supabase/migrations/20261220061111_assistant_chat_outils.sql").trim();
    assert.ok(m.replace(/\r\n/g, "\n").includes(applique.replace(/\r\n/g, "\n")), "la copie appliquée doit rester identique à la proposition");
  });
  console.log(`\n${n} contrôles assistant-agent OK`);
})().catch(e => { console.error("FAIL:", e.message); process.exit(1); });
