// Rendu de l'onglet Assistant (js/assistant.js) avec jsdom et un faux client Supabase.
// Prérequis : npm i -D jsdom. Usage : node supabase/tests/ui/render.cjs
const { JSDOM } = require("jsdom");
const fs = require("fs");
const path = require("path");
const code = fs.readFileSync(path.join(__dirname, "../../../js/assistant.js"), "utf8");

function fakeClient({ admin }) {
  const calls = [];
  const rows = {
    assistant_configs: { commune_id: "c1", actif: true, wa_phone_number_id: "123456", wa_waba_id: "9", nom_assistant: "Assistant", message_accueil: "Bonjour", message_fallback: "?", horaires: "8h", contact_tel: "77", session_ttl_minutes: 30 },
    assistant_erreurs: [],
    assistant_menu_items: [{ id: "i1", code: "1", parent_code: null, libelle: "Suivi", action: "SUIVI_DEMANDE", reponse: null, actif: true, ordre: 1 }],
    assistant_handoffs: [{ id: "11111111-1111-1111-1111-111111111111", statut: "en_attente", derniere_entree: new Date().toISOString(), created_at: new Date().toISOString() },
                         { id: "22222222-2222-2222-2222-222222222222", statut: "pris_en_charge", derniere_entree: new Date(Date.now() - 30 * 3600e3).toISOString(), created_at: new Date().toISOString() }],
    assistant_handoff_messages: [{ handoff_id: "11111111-1111-1111-1111-111111111111", direction: "in", contenu: "<b>Bonjour</b> mon acte", created_at: new Date().toISOString() }]
  };
  const builder = table => {
    const b = new Proxy({}, {
      get: (_, k) => {
        if (k === "then") return (res, rej) => Promise.resolve({ data: rows[table], error: null, count: 2 }).then(res, rej);
        if (k === "maybeSingle" || k === "single") return () => Promise.resolve({ data: rows[table], error: null });
        return () => b;
      }
    });
    return b;
  };
  return {
    calls,
    functions: { invoke: async (_n, { body }) => { calls.push(body.action); if (body.action === "status" && !admin) return { data: null, error: { context: { json: async () => ({ error: "role_non_autorise" }) } } }; return { data: { configure: true, actif: true, phone_number_id: "123456", token_present: true, echecs_24h: 0, notifications: { actives: false, modeles: [] } }, error: null }; } },
    from: builder,
    rpc: async () => ({ data: { jours: 30, messages: 10, conversations: 4, echecs: 0, non_compris: 3, par_action: { TARIFS: 5, NON_COMPRIS: 3 }, demandes_agent: 2 }, error: null })
  };
}

async function mount(admin) {
  const dom = new JSDOM("<body><div id='r'></div></body>", { runScripts: "outside-only" });
  const errors = [];
  dom.window.addEventListener("error", e => errors.push(e.message));
  dom.window.eval(code);
  const sb = fakeClient({ admin });
  await dom.window.AssistantAdmin.mount(dom.window.document.getElementById("r"), sb);
  await new Promise(r => setTimeout(r, 20));
  return { doc: dom.window.document, text: dom.window.document.body.textContent, errors, sb, dom };
}

let fails = 0;
const ok = (c, l) => { console.log(c ? "OK   :" : "FAIL :", l); if (!c) fails++; };
(async () => {
  const a = await mount(true);
  ok(!a.errors.length, "admin : aucune erreur JavaScript");
  ok(/Demandes d'agent/.test(a.text) && /Statistiques \(30 jours\)/.test(a.text), "admin : sections agents et statistiques affichées");
  ok(/Messages non compris : 3 \(30 %\)/.test(a.text) && /Tarifs des démarches : 5/.test(a.text), "statistiques : taux et actions");
  ok(a.doc.querySelectorAll(".asst-handoff").length === 2, "deux demandes d'agent listées");
  ok(a.doc.querySelector("b") === null && /<b>Bonjour<\/b> mon acte/.test(a.text), "message du citoyen affiché en texte (pas de HTML injecté)");
  const handoffs = [...a.doc.querySelectorAll(".asst-handoff")];
  ok(!handoffs[0].querySelector("textarea").disabled && handoffs[0].textContent.includes("Prendre en charge"), "demande en attente : réponse possible, bouton Prendre en charge");
  ok(handoffs[1].querySelector("textarea").disabled && /24 h/.test(handoffs[1].textContent), "fenêtre de 24 h dépassée : saisie désactivée et explication");
  ok(handoffs[1].querySelector("button[disabled]") !== null, "bouton Envoyer désactivé hors fenêtre");
  const b = await mount(false);
  ok(!b.errors.length, "agent seul : aucune erreur JavaScript");
  ok(/Demandes d'agent/.test(b.text) && !/Statistiques/.test(b.text) && !/Connexion/.test(b.text), "agent seul : uniquement les demandes");
  a.dom.window.close(); b.dom.window.close();
  console.log(fails ? `\n${fails} ÉCHEC(S)` : "\nTous les scénarios passent"); process.exit(fails ? 1 : 0);
})();
