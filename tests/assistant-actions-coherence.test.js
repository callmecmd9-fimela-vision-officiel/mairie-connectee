/* Les actions de menu de l'assistant doivent être les mêmes dans la base (dernière contrainte), l'interface (js/assistant.js) et le webhook. */
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const root = path.join(__dirname, "..");
const migDir = path.join(root, "supabase", "migrations");
let derniere = null;
for (const f of fs.readdirSync(migDir).sort()) {
  const sql = fs.readFileSync(path.join(migDir, f), "utf8");
  for (const m of sql.matchAll(/action\s+in\s*\(([^)]*)\)/gi))
    if (/HORAIRES/.test(m[1])) derniere = m[1].match(/'([A-Z_]+)'/g).map(x => x.replace(/'/g, ""));
}
assert.ok(derniere && derniere.length >= 9, "contrainte des actions introuvable dans les migrations");
const ui = fs.readFileSync(path.join(root, "js", "assistant.js"), "utf8");
const bloc = ui.match(/const ACTIONS = \{([\s\S]*?)\};/)[1];
const actionsUi = [...bloc.matchAll(/^\s*([A-Z_]+):/gm)].map(m => m[1]);
const hook = fs.readFileSync(path.join(root, "supabase", "functions", "whatsapp-assistant", "index.ts"), "utf8");
const casesHook = [...hook.matchAll(/case "([A-Z_]+)":/g)].map(m => m[1]);
const tri = a => [...new Set(a)].sort().join(",");
assert.strictEqual(tri(actionsUi), tri(derniere), "interface et base proposent des actions différentes");
for (const a of derniere)
  if (a !== "MENU" || !casesHook.includes("MENU"))
    assert.ok(casesHook.includes(a) || a === "MENU", "le webhook ne traite pas l'action " + a);
console.log("OK actions de menu cohérentes :", tri(derniere));
