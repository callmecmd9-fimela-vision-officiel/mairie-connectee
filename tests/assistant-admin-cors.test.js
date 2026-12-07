/* La fonction assistant-admin est appelée par supabase-js (functions.invoke), qui envoie authorization, apikey, content-type et x-client-info :
   tous doivent être autorisés par la réponse CORS, sinon le navigateur bloque la requête. */
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const src = fs.readFileSync(path.join(__dirname, "..", "supabase", "functions", "assistant-admin", "index.ts"), "utf8");
const m = src.match(/"Access-Control-Allow-Headers":\s*"([^"]+)"/);
assert.ok(m, "en-tête Access-Control-Allow-Headers introuvable");
const permis = m[1].split(",").map(x => x.trim().toLowerCase());
for (const h of ["authorization", "apikey", "content-type", "x-client-info"]) assert.ok(permis.includes(h), "en-tête non autorisé : " + h);
console.log("OK CORS assistant-admin :", permis.join(", "));
