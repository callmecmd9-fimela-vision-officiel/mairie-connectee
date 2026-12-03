const fs = require("fs");
const path = require("path");
let fails = 0;
function ok(nom, cond) {
  if (!cond) {
    fails++;
    console.error("ECHEC : " + nom);
  } else console.log("ok : " + nom);
}
// Le comportement réel est vérifié par tests/postgres/budget-integrite-integration.sh (PostgreSQL).
const sql = fs.readFileSync(
  path.join(__dirname, "..", "supabase", "migrations", "20261203140000_budget_integrite_et_droits_truncate.sql"),
  "utf8"
);
ok(
  "retire TRUNCATE, REFERENCES, TRIGGER à anon et authenticated",
  /revoke truncate, references, trigger on all tables in schema public from anon, authenticated/.test(sql)
);
ok("les futures tables ne les reçoivent pas", /alter default privileges in schema public revoke truncate, references, trigger/.test(sql));
ok("gel des lignes après le vote", /budget_lignes_garde/.test(sql) && /'vote', 'approuve', 'cloture'/.test(sql));
ok("gel de l'engagement hors statut engagé", /old\.statut <> 'engage'/.test(sql));
ok("contrôle de crédit avec verrou de la ligne", /for update/.test(sql) && /Crédit insuffisant/.test(sql));
ok("le gel s'exécute avant le circuit et le crédit", /trg_engagements_a_gel/.test(sql));
ok("les 5 contraintes sont validées", (sql.match(/validate constraint/g) || []).length === 5);
ok("aucune suppression de données", !/\b(delete from|drop table|truncate table)\b/i.test(sql));
ok(
  "script PostgreSQL branché dans le workflow",
  /budget-integrite-integration\.sh/.test(
    fs.readFileSync(path.join(__dirname, "..", ".github", "workflows", "postgres-concurrency.yml"), "utf8")
  )
);
process.exit(fails ? 1 : 0);
