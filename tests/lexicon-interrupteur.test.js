"use strict";
// Le lexique n'est affiché que si le Super Admin a activé l'interrupteur « lexicon ».
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const read = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8").replace(/\r\n/g, "\n");
const core = read("js/core.js");
assert.match(core, /rpc\("fonctionnalite_active", \{ p_code: "lexicon" \}\)/);
assert.match(core, /S\.lexOn = !sw\.error && sw\.data === true;/);
assert.match(core, /S\.lexAdmin = S\.lexOn && hasLexAdmin;/);
assert.match(core, /S\.lexEditor = S\.lexOn && !le\.error/);
assert.match(core, /v === "lex_editor" && S\.lexOn &&/);
const sql = read("supabase/migrations/20261225030433_lexicon_interrupteur.sql");
assert.match(sql, /'lexicon', '[^']+', true,/);
assert.match(sql, /on conflict \(code\) do nothing/);
console.log("PASS: lexique masqué tant que l'interrupteur n'est pas activé");
