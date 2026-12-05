/* « Document prêt à retirer » : message prérempli, confirmation, fermeture du formulaire ; le citoyen voit le message. */
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const R = p => fs.readFileSync(path.join(__dirname, "..", p), "utf8");
const core = R("js/core.js");
const m = core.match(/const msgPret = r => \{[\s\S]*?\n\};/);
assert.ok(m, "msgPret introuvable dans js/core.js");
const msgPret = eval("(" + m[0].replace("const msgPret = ", "").replace(/;\s*$/, "") + ")");
assert.strictEqual(
  msgPret({ o: "Extrait d’acte de naissance", t: "État civil" }),
  "Bonjour,\nVotre extrait d’acte de naissance est prêt à être retiré.\nHoraire : Du lundi au vendredi entre 08h - 17h"
);
assert.ok(msgPret({ t: "État civil" }).includes("Votre état civil est prêt"), "repli sur le type de la demande");
assert.ok(msgPret({}).includes("Votre document est prêt"), "repli sur « document »");
const act = R("js/actions.js");
assert.ok(/t\.dataset\.s == "pret_a_retirer" && !t\.dataset\.cf/.test(act), "1er clic : message prérempli, pas d'envoi");
assert.ok(/data-cf="1"/.test(core), "bouton Confirmer présent");
assert.ok(/class="dcf-ov"/.test(core) && /position:fixed/.test(R("css/mairie.css")), "confirmation en fenêtre fixe, visible sans défiler");
assert.ok(/g\(t\.dataset\.cf \? "dcm" : "drp"\)/.test(act), "le message confirmé est celui de la fenêtre");
assert.ok(/if \(!ur\.error\) \{[\s\S]{0,120}S\.dd = null;/.test(act), "le formulaire se referme après un succès");
const sql = R("supabase/migrations/20261205090000_suivi_public_message_mairie.sql");
assert.ok(/as reponse/.test(sql) && /pret_a_retirer/.test(sql), "la vue de suivi expose le message");
const suivi = R("js/suivi.js");
assert.ok(/Message de la mairie/.test(suivi) && /x\.reponse/.test(suivi), "la page de suivi affiche le message");
console.log("OK document prêt : message, confirmation, fermeture, suivi citoyen");
