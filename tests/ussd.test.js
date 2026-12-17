// Suivi de demande par USSD : menu, sécurité de la passerelle, limite de 160 caractères, confidentialité des journaux, SQL.
// node tests/ussd.test.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const nodeCrypto = require("node:crypto");
const root = path.join(__dirname, "..");
const fn = path.join(root, "supabase", "functions", "ussd");

(async () => {
  const lib = await import(pathToFileURL(path.join(fn, "lib.mjs")).href);
  const H = o => new Headers(o);
  const SECRET = "secret-passerelle-0123456789";

  // --- Menu (texte cumulé -> décision)
  assert.deepEqual(lib.route(""), { kind: "con", msg: lib.MSG.menu }, "premier appel : menu principal");
  assert.match(lib.MSG.menu, /1 Suivre ma demande/);
  assert.match(lib.MSG.menu, /2 Horaires et contact/);
  assert.deepEqual(lib.route("1"), { kind: "con", msg: lib.MSG.demandeNum }, "1 : demande du numéro");
  assert.deepEqual(lib.route("2"), { kind: "infos" }, "2 : horaires et contact");
  assert.deepEqual(lib.route("1*2026000123"), { kind: "suivi", num: "FIM-2026-000123" }, "10 chiffres du clavier");
  assert.deepEqual(lib.route("1*2026-000123"), { kind: "suivi", num: "FIM-2026-000123" }, "année-numéro");
  assert.deepEqual(lib.route("1*FIM-2026-000123"), { kind: "suivi", num: "FIM-2026-000123" }, "format complet");
  assert.deepEqual(lib.route("1*fim-2026-000123"), { kind: "suivi", num: "FIM-2026-000123" }, "casse ignorée");
  assert.equal(lib.route("1*123").kind, "con", "numéro invalide : nouvelle saisie");
  assert.equal(lib.route("1*123").msg, lib.MSG.numInvalide);
  assert.deepEqual(lib.route("1*123*2026000123"), { kind: "suivi", num: "FIM-2026-000123" }, "le dernier segment fait foi");
  assert.equal(lib.route("1*a*b*c*d").kind, "end", "trop d'essais invalides : fin de session");
  assert.equal(lib.route("1*1*1*1*1*1*1").kind, "end", "trop de segments : fin de session");
  assert.deepEqual(lib.route("9"), { kind: "end", msg: lib.MSG.choixInvalide }, "choix inconnu");
  assert.deepEqual(lib.route("2*1"), { kind: "end", msg: lib.MSG.choixInvalide }, "2 n'a pas de sous-menu");
  assert.equal(lib.route("1*' or 1=1 --").kind, "con", "injection : simple saisie invalide");
  assert.equal(lib.normalizeNum("FIM-2026-00012"), null, "5 chiffres : refusé");
  assert.equal(lib.normalizeNum("20260001234"), "FIM-2026-0001234", "11 chiffres (7 après l'année) : accepté, le compteur peut dépasser 999999");
  assert.equal(lib.normalizeNum("202600012345678901"), null, "18 chiffres : refusé");

  // --- Requête de la passerelle
  const form = new URLSearchParams({ sessionId: "ATUid_1", serviceCode: "*123#", phoneNumber: "+221 77 123 45 67", text: "1*2026000123" }).toString();
  const q = lib.parseRequest("application/x-www-form-urlencoded", form);
  assert.deepEqual(q, { msisdn: "221771234567", sessionId: "ATUid_1", text: "1*2026000123", serviceCode: "*123#" }, "formulaire (Africa's Talking)");
  const qj = lib.parseRequest("application/json", JSON.stringify({ session_id: "s1", msisdn: "771234567", input: "", shortcode: "*123#" }));
  assert.equal(qj.msisdn, "771234567");
  assert.equal(qj.text, "", "premier appel : texte vide");
  assert.equal(lib.parseRequest("application/x-www-form-urlencoded", "sessionId=a&text=1"), null, "MSISDN absent");
  assert.equal(lib.parseRequest("application/x-www-form-urlencoded", "phoneNumber=12&sessionId=a&text=1"), null, "MSISDN trop court");
  assert.equal(lib.parseRequest("application/x-www-form-urlencoded", "phoneNumber=771234567&text=1"), null, "sessionId absent");
  assert.equal(lib.parseRequest("application/json", "{pas du json"), null, "JSON invalide");
  assert.equal(lib.parseRequest("application/json", "[]"), null, "JSON non objet");
  assert.equal(lib.parseRequest("application/x-www-form-urlencoded", `phoneNumber=771234567&sessionId=a&text=${"1*".repeat(150)}`), null, "texte trop long");

  // --- Secret partagé de la passerelle (fermé par défaut)
  const url = "https://x.supabase.co/functions/v1/ussd";
  assert.equal(await lib.verifySecret({ headers: H({ "x-ussd-secret": SECRET }), url, secret: SECRET }), true, "en-tête x-ussd-secret");
  assert.equal(await lib.verifySecret({ headers: H({ authorization: "Bearer " + SECRET }), url, secret: SECRET }), true, "Bearer");
  assert.equal(await lib.verifySecret({ headers: H({}), url: url + "?secret=" + SECRET, secret: SECRET }), true, "paramètre d'URL");
  assert.equal(await lib.verifySecret({ headers: H({ "x-ussd-secret": "faux-faux-faux-faux" }), url, secret: SECRET }), false, "mauvais secret");
  assert.equal(await lib.verifySecret({ headers: H({}), url, secret: SECRET }), false, "sans secret");
  assert.equal(await lib.verifySecret({ headers: H({ "x-ussd-secret": "" }), url, secret: "" }), false, "secret serveur absent : fermé");
  assert.equal(await lib.verifySecret({ headers: H({ "x-ussd-secret": "court" }), url, secret: "court" }), false, "secret serveur trop court : fermé");

  // --- Limitation de débit : clé = HMAC du MSISDN (9 derniers chiffres), jamais le numéro
  const k1 = await lib.rateKey(SECRET, "221771234567");
  assert.match(k1, /^[0-9a-f]{64}$/);
  assert.equal(k1, nodeCrypto.createHmac("sha256", SECRET).update("ussd-rate:771234567").digest("hex"), "HMAC-SHA256 attendu");
  assert.equal(await lib.rateKey(SECRET, "0771234567"), await lib.rateKey(SECRET, "221771234567"), "même abonné, même clé");
  assert.notEqual(await lib.rateKey(SECRET, "221771234568"), k1);
  assert.equal(k1.includes("771234567"), false);

  // --- Réponses ≤ 160 caractères, ASCII
  const rows = [
    { num_suivi: "FIM-2026-000123", statut: "a_payer", montant_du: 12500, date_maj: "2026-11-27T10:00:00Z", presence_requise: true },
    { num_suivi: "FIM-2026-000123", statut: "pret_a_retirer", montant_du: null, date_maj: "2026-11-27T10:00:00Z", presence_requise: false },
    { num_suivi: "FIM-2026-000123", statut: "redirigee", date_maj: "2026-11-27T10:00:00Z", presence_requise: true },
    { num_suivi: "FIM-2026-000123", statut: "inconnu" }
  ];
  for (const r of rows) {
    const out = lib.reply("end", lib.formatSuivi(r));
    assert.ok(out.length <= 160, "suivi ≤ 160 : " + out.length);
    assert.match(out, /^END [\x20-\x7E\n]+$/, "ASCII");
    assert.ok(out.includes("FIM-2026-000123"));
  }
  assert.match(lib.formatSuivi(rows[0]), /En attente de paiement\. A payer: 12500 FCFA au guichet\. Presence requise en mairie\. Maj 27\/11\/2026\./);
  assert.match(lib.formatSuivi(rows[3]), /En cours de traitement/, "statut inconnu : repli neutre");
  const infos = lib.formatInfos({ nom: "Mairie de Fimela", tel: "+221 33 949 00 00", horaires: "Lundi au vendredi : 8h – 17h, samedi : fermé" });
  assert.match(infos, /^Mairie de Fimela\. Tel: \+221 33 949 00 00\. Horaires: Lundi au vendredi : 8h - 17h, samedi : ferme$/, "accents et tirets repliés");
  const long = lib.formatInfos({ nom: "Mairie de Fimela", tel: "33 949 00 00", horaires: "Lundi au vendredi 8h-17h. ".repeat(20) });
  assert.ok(long.length <= 156 && long.endsWith("..."), "horaires longs raccourcis");
  assert.equal(lib.formatInfos({ nom: "Mairie de Fimela" }), "Mairie de Fimela.", "ni tel ni horaires");
  for (const m of Object.values(lib.MSG)) assert.ok(lib.reply("con", m).length <= 160, "message fixe ≤ 160");
  const trop = lib.reply("end", "x".repeat(500));
  assert.equal(trop.length, 160, "troncature à 160, préfixe compris");
  assert.ok(trop.endsWith("..."));
  assert.ok(lib.reply("con", "é à ç œ").startsWith("CON e a c oe"));

  // --- Commune du code de service
  const map = JSON.stringify({ "*123#": "fimela", "*": "defaut" });
  assert.equal(lib.communeFor("*123#", map), "fimela");
  assert.equal(lib.communeFor("*999#", map), "defaut");
  assert.equal(lib.communeFor("*999#", '{"*123#":"fimela"}'), null);
  assert.equal(lib.communeFor("*123#", ""), null);
  assert.equal(lib.communeFor("*123#", "pas du json"), null);
  assert.equal(lib.communeFor("*123#", '{"*":"a b; drop"}'), null, "slug invalide refusé");

  // --- Source Edge Function : garde-fous
  const src = fs.readFileSync(path.join(fn, "index.ts"), "utf8");
  const code = src.replace(/^\s*\/\/.*$/gm, "");
  assert.match(code, /USSD_GATEWAY_SECRET/);
  assert.match(code, /secret\.length < 16/, "503 sans secret");
  assert.match(code, /verifySecret/);
  assert.ok(code.indexOf("verifySecret") < code.indexOf("req.text()"), "authentification avant lecture du corps");
  assert.ok(code.indexOf("ussd_limite") < code.indexOf('rpc("suivi_public"'), "limite de débit avant la consultation");
  assert.match(code, /echec_limite[\s\S]{0,120}indisponible/, "limite fermée en cas d'erreur");
  assert.match(code, /rpc\("suivi_public", \{ p_num: d\.num, p_tel: q\.msisdn \}, anon/, "suivi_public existante, avec le MSISDN, rôle anon");
  assert.match(code, /status: 405|405\)/, "POST uniquement");
  assert.doesNotMatch(code, /createClient|esm\.sh/, "aucune dépendance distante");
  const logs = [...code.matchAll(/\blog\(\{([^}]*)\}\)/g)].map(m => m[1]);
  assert.ok(logs.length >= 8, "journaux présents");
  // Liste blanche : hors littéraux, les journaux ne contiennent que des clés techniques et des indicateurs booléens.
  const permis = new Set(["etat", "branche", "code", "trouve", "trouvee", "d", "kind", "e", "as", "Error", "message"]);
  for (const l of logs) {
    const ids = l.replace(/"[^"]*"/g, "").match(/[A-Za-z_]\w*/g) || [];
    for (const id of ids) assert.ok(permis.has(id), "identifiant non autorisé dans un journal : " + id + " (" + l + ")");
  }
  assert.doesNotMatch(code, /console\.(log|error|warn|info)\((?!JSON\.stringify\(\{ fn: "ussd")/, "un seul chemin de journal");

  // --- Configuration et SQL
  const config = fs.readFileSync(path.join(root, "supabase", "config.toml"), "utf8");
  assert.match(config, /\[functions\.ussd\]\s+verify_jwt = false/);
  const sql = fs.readFileSync(path.join(root, "supabase", "migrations", "20261128124600_ussd_limite_debit.sql"), "utf8");
  assert.match(sql, /alter table public\.ussd_limite_debit enable row level security/);
  assert.match(sql, /revoke all on public\.ussd_limite_debit from public, anon, authenticated/);
  assert.doesNotMatch(sql, /create policy/i, "aucune politique : aucun accès client");
  assert.match(sql, /grant execute on function public\.ussd_limite\(text, integer, integer\) to service_role/);
  assert.match(sql, /grant execute on function public\.ussd_info_mairie\(text\) to service_role/);
  assert.doesNotMatch(sql, /grant execute[^;]*to[^;]*\b(anon|authenticated|public)\b/i, "RPC USSD réservées à service_role");
  assert.match(sql, /security definer set search_path = ''/g);
  assert.doesNotMatch(sql, /suivi_public/i.test(sql) ? /create (or replace )?function public\.suivi_public/i : /$^/, "suivi_public n'est pas redéfinie");
  assert.doesNotMatch(sql, /telephone|msisdn\s+text/i, "aucun numéro de téléphone stocké");
  const map2 = fs.readFileSync(path.join(root, "supabase", "PRODUCTION_VERSION_MAP.md"), "utf8");
  assert.match(map2, /20261128124600_ussd_limite_debit\.sql/);

  console.log("OK   USSD : menu, secret de passerelle, limite de débit, 160 caractères, journaux sans donnée personnelle, SQL réservé à service_role");
})().catch(e => {
  console.error(e);
  process.exit(1);
});
