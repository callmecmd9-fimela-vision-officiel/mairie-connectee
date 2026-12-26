// MFA obligatoire pour admin_mairie et lex_admin (front) ; garde serveur proposée exigeant aal2.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const read = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const core = read("js/core.js");
assert.match(core, /\["super_admin", "admin_mairie", "maire", "finances", "comptable"\]\.includes\(p\.role\) \|\| hasLexAdmin\) && !\(await exigerMfaSuperAdmin\(\)\)/);
const prop = read("supabase/migrations/20261225121906_admin_mairie_mfa_serveur.sql");
assert.match(prop, /auth\.jwt\(\)->>'aal'\),''\)='aal2'/);
assert.match(prop, /APPLIQUÉE en production/);
console.log("OK   MFA admin municipal (front obligatoire, garde serveur aal2 proposée)");
