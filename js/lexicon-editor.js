/* MAIRIE LEXICON — atelier éditorial. PostgreSQL/RLS reste l'autorité. */
const LXE = {
  loaded: false,
  busy: false,
  error: "",
  roles: [],
  entries: [],
  contributions: [],
  languages: [],
  categories: [],
  tab: "entries",
  query: "",
  selected: null
};
const LXE_LOCALITIES = [
  "Fimela",
  "Baboucar Toumbou",
  "Djilor",
  "Kobongoye",
  "Kobongoye 2",
  "Mar Fafaco",
  "Mar Lothie",
  "Mar Soulou",
  "Mbissel",
  "Ndangane village",
  "Ndangane campement",
  "Ndiédieng",
  "Samba Dia",
  "Samba Diallo",
  "Simal",
  "Yayème"
];
const lxeEsc = s => esc(s == null ? "" : s);
const lxeHas = role => LXE.roles.some(r => r.role === role && !r.revoked_at && (!r.expires_at || new Date(r.expires_at) > new Date()));
const lxeCanRead = () => ["lex_reader", "lex_contributor", "lex_validator", "lex_arbitrator", "lex_manager", "lex_admin"].some(lxeHas);
const lxeCanEdit = () => ["lex_contributor", "lex_validator", "lex_arbitrator", "lex_manager", "lex_admin"].some(lxeHas);
const lxeCanValidate = () => ["lex_validator", "lex_arbitrator", "lex_manager", "lex_admin"].some(lxeHas);
async function lxeLoad() {
  if (LXE.busy || !S.uid || !S.cid) return;
  LXE.busy = true;
  LXE.error = "";
  try {
    const [roles, entries, contrib, languages, categories] = await Promise.all([
      sb.from("lex_user_roles").select("role,revoked_at,expires_at").eq("commune_id", S.cid).eq("user_id", S.uid),
      sb
        .from("lex_entries")
        .select(
          "id,language_code,lemma,part_of_speech,register,status,visibility,pronunciation_ipa,pronunciation_guide,created_at,updated_at"
        )
        .eq("commune_id", S.cid)
        .order("updated_at", { ascending: false })
        .limit(100),
      sb
        .from("lex_contributions")
        .select("id,contribution_type,target_entry_id,payload,submitter_id,status,ai_generated,created_at,submitted_at,resolution_note")
        .eq("commune_id", S.cid)
        .order("created_at", { ascending: false })
        .limit(100),
      sb.from("lex_languages").select("code,name,native_name,is_active").eq("is_active", true).order("name"),
      sb.from("lex_categories").select("id,name").eq("commune_id", S.cid).eq("is_active", true).order("sort_order")
    ]);
    for (const x of [roles, entries, contrib, languages, categories]) if (x.error) throw x.error;
    LXE.roles = roles.data || [];
    LXE.entries = entries.data || [];
    LXE.contributions = contrib.data || [];
    LXE.languages = languages.data || [];
    LXE.categories = categories.data || [];
  } catch (e) {
    LXE.error = e.message || "Chargement du lexique impossible.";
  } finally {
    LXE.busy = false;
    LXE.loaded = true;
    render();
  }
}
const lxeRefresh = () => {
  LXE.loaded = false;
  lxeLoad();
};
const lxeOptions = (rows, value, label) =>
  rows.map(x => '<option value="' + lxeEsc(x[value]) + '">' + lxeEsc(x[label]) + "</option>").join("");
const lxeEntryRows = () => {
  const q = LXE.query.trim().toLocaleLowerCase("fr");
  const rows = LXE.entries.filter(x =>
    [x.lemma, x.language_code, x.part_of_speech, x.status].join(" ").toLocaleLowerCase("fr").includes(q)
  );
  if (!rows.length)
    return '<p class="mut">Aucune entrée trouvée. Les nouvelles propositions peuvent être créées dans « Contributions ».</p>';
  return (
    '<div class="lx-table-wrap"><table class="lx-table"><thead><tr><th>Terme</th><th>Langue</th><th>Classe</th><th>État</th><th>Prononciation</th></tr></thead><tbody>' +
    rows
      .map(
        x =>
          "<tr><td><b>" +
          lxeEsc(x.lemma) +
          "</b><small>" +
          lxeEsc(x.register || "Registre non précisé") +
          "</small></td><td>" +
          lxeEsc(x.language_code) +
          "</td><td>" +
          lxeEsc(x.part_of_speech || "—") +
          "</td><td>" +
          lxeEsc(x.status) +
          "</td><td>" +
          lxeEsc(x.pronunciation_ipa || x.pronunciation_guide || "—") +
          "</td></tr>"
      )
      .join("") +
    "</tbody></table></div>"
  );
};
const lxeContributionRows = () => {
  const rows = LXE.contributions;
  if (!rows.length) return '<p class="mut">Aucune contribution enregistrée.</p>';
  return (
    '<div class="lx-table-wrap"><table class="lx-table"><thead><tr><th>Type</th><th>Proposition</th><th>Origine</th><th>État</th><th>Action</th></tr></thead><tbody>' +
    rows
      .map(x => {
        const p = x.payload || {},
          term = p.lemma || p.term || p.variant || p.target_text || "Proposition";
        const own = x.submitter_id === S.uid,
          can = lxeCanValidate() && !own && ["submitted", "in_review"].includes(x.status);
        const action =
          x.status === "arbitration"
            ? "Arbitrage requis"
            : can
              ? '<button class="lx-action" data-lxe="review" data-id="' + lxeEsc(x.id) + '">Examiner</button>'
              : "—";
        return (
          "<tr><td>" +
          lxeEsc(x.contribution_type) +
          "</td><td><b>" +
          lxeEsc(term) +
          "</b><small>" +
          (x.ai_generated ? "Suggestion IA" : "Contribution humaine") +
          "</small></td><td>" +
          (own ? "Vous" : "Autre contributeur") +
          "</td><td>" +
          lxeEsc(x.status) +
          "</td><td>" +
          action +
          "</td></tr>"
        );
      })
      .join("") +
    "</tbody></table></div>"
  );
};
const lxeForm = () =>
  '<section class="lx-panel"><div class="lx-panel-title"><div><h2>Nouvelle proposition lexicale</h2><p>Une proposition reste soumise à validation humaine indépendante avant publication.</p></div></div><form id="lxe-new" class="lx-form-grid"><label>Terme wolof<input name="lemma" required maxlength="180"></label><label>Langue<select name="language_code" required>' +
  lxeOptions(LXE.languages, "code", "name") +
  '</select></label><label>Classe grammaticale<input name="part_of_speech" maxlength="60" placeholder="nom, verbe, adjectif…"></label><label>Registre<select name="register"><option value="neutral">Neutre</option><option value="formal">Formel</option><option value="informal">Informel</option><option value="colloquial">Familier</option><option value="technical">Technique</option><option value="religious">Religieux</option><option value="archaic">Ancien</option><option value="unknown">À déterminer</option></select></label><label>Prononciation IPA<input name="pronunciation_ipa" maxlength="180"></label><label>Guide de prononciation<input name="pronunciation_guide" maxlength="300"></label><label class="lx-full">Définition en français<textarea name="definition" rows="3" required maxlength="3000"></textarea></label><label>Traduction française<input name="target_text" maxlength="1000"></label><label>Localité d’usage<select name="locality_name"><option value="">Non précisée</option>' +
  LXE_LOCALITIES.map(x => "<option>" + lxeEsc(x) + "</option>").join("") +
  '</select></label><label class="lx-full">Exemple d’emploi<input name="example" maxlength="1500"></label><label class="lx-full">Source / référence<input name="source_note" maxlength="1500" placeholder="Locuteur, entretien, ouvrage, document…"></label><div class="lx-full"><button class="bt" type="submit">Soumettre pour validation</button></div></form></section>';
const lxePage = () => {
  if (!S.cid) return page("MAIRIE LEXICON", '<div class="al">Aucune commune sélectionnée.</div>');
  if (!LXE.loaded && !LXE.busy) lxeLoad();
  if (LXE.busy) return page("MAIRIE LEXICON", '<div class="lx-loading">Chargement de l’atelier éditorial…</div>');
  if (LXE.error)
    return page(
      "MAIRIE LEXICON",
      '<div class="al" role="alert">' + lxeEsc(LXE.error) + '</div><button class="bo" data-lxe="refresh">Réessayer</button>'
    );
  if (!lxeCanRead()) return page("MAIRIE LEXICON", '<div class="al">Aucun rôle éditorial actif n’est attribué à ce compte.</div>');
  const tabs =
    '<div class="lx-tabs"><button data-lxe="tab" data-tab="entries" class="' +
    (LXE.tab === "entries" ? "on" : "") +
    '">Dictionnaire</button><button data-lxe="tab" data-tab="contributions" class="' +
    (LXE.tab === "contributions" ? "on" : "") +
    '">Contributions</button><button data-lxe="tab" data-tab="new" class="' +
    (LXE.tab === "new" ? "on" : "") +
    '">Nouvelle proposition</button></div>';
  let content =
    LXE.tab === "new"
      ? lxeCanEdit()
        ? lxeForm()
        : '<div class="al">Droit de contribution requis.</div>'
      : LXE.tab === "contributions"
        ? '<section class="lx-panel"><div class="lx-panel-title"><div><h2>Flux éditorial</h2><p>Contributions, provenance et état du processus de validation.</p></div><button class="bo" data-lxe="refresh">Actualiser</button></div>' +
          lxeContributionRows() +
          "</section>"
        : '<section class="lx-panel"><div class="lx-panel-title"><div><h2>Entrées du dictionnaire</h2><p>Consultation des entrées de la commune, sans publication automatique.</p></div><button class="bo" data-lxe="refresh">Actualiser</button></div><label class="lx-search">Rechercher<input id="lxe-q" value="' +
          lxeEsc(LXE.query) +
          '" placeholder="Terme, langue, classe grammaticale…"></label>' +
          lxeEntryRows() +
          "</section>";
  return page(
    "MAIRIE LEXICON",
    '<div class="lx-hero"><div><span class="lx-eyebrow">MAIRIE LEXICON · ATELIER ÉDITORIAL</span><h2>Dictionnaire municipal</h2><p>' +
      lxeEsc(S.co) +
      ' · Wolof – français · corpus traçable et validé humainement</p></div><div class="lx-counter"><b>' +
      LXE.entries.length +
      "</b><span>entrée(s) consultable(s)</span></div></div>" +
      tabs +
      content
  );
};
Object.assign(V, { lex_editor: lxePage });
if (typeof SANAV !== "undefined" && !SANAV.some(x => x[0] === "lex_editor")) SANAV.push(["lex_editor", "Atelier éditorial", "lexicon"]);
document.addEventListener("click", async e => {
  const b = e.target.closest("[data-lxe]");
  if (!b || S.view !== "lex_editor") return;
  try {
    if (b.dataset.lxe === "tab") {
      LXE.tab = b.dataset.tab;
      lxePage();
      render();
      return;
    }
    if (b.dataset.lxe === "refresh") {
      lxeRefresh();
      return;
    }
    if (b.dataset.lxe === "review") {
      const c = LXE.contributions.find(x => x.id === b.dataset.id);
      if (!c) return;
      const choice = window.prompt(
        "Décision indépendante : saisir approve ou reject. Pour arbitrage, utilisez le rôle arbitre et le processus dédié."
      );
      if (!["approve", "reject"].includes((choice || "").trim().toLowerCase())) return;
      const comments = window.prompt("Commentaire obligatoire pour tracer la décision :") || "";
      if (!comments.trim()) throw new Error("Un commentaire de validation est obligatoire.");
      const ins = await sb
        .from("lex_validations")
        .insert({
          contribution_id: c.id,
          commune_id: S.cid,
          validator_id: S.uid,
          decision: choice.trim().toLowerCase(),
          comments,
          validation_round: 1
        });
      if (ins.error) throw ins.error;
      lxeRefresh();
      return;
    }
  } catch (err) {
    LXE.error = err.message || "Action impossible.";
    LXE.busy = false;
    LXE.loaded = true;
    render();
  }
});
document.addEventListener("submit", async e => {
  if (e.target.id !== "lxe-new" || S.view !== "lex_editor") return;
  e.preventDefault();
  if (!lxeCanEdit()) return;
  const f = new FormData(e.target),
    get = k => String(f.get(k) || "").trim();
  const lemma = get("lemma"),
    definition = get("definition");
  if (!lemma || !definition) return;
  const payload = {
    lemma,
    language_code: get("language_code"),
    part_of_speech: get("part_of_speech") || null,
    register: get("register") || "neutral",
    pronunciation_ipa: get("pronunciation_ipa") || null,
    pronunciation_guide: get("pronunciation_guide") || null,
    definition,
    target_text: get("target_text") || null,
    locality_name: get("locality_name") || null,
    example: get("example") || null,
    source_note: get("source_note") || null,
    origin: "human_editorial_workbench",
    schema_version: 1
  };
  try {
    const r = await sb
      .from("lex_contributions")
      .insert({
        commune_id: S.cid,
        contribution_type: "new_entry",
        payload,
        submitter_id: S.uid,
        status: "submitted",
        ai_generated: false
      });
    if (r.error) throw r.error;
    LXE.tab = "contributions";
    lxeRefresh();
  } catch (err) {
    LXE.error = err.message || "Soumission impossible.";
    LXE.loaded = true;
    render();
  }
});
document.addEventListener("input", e => {
  if (e.target.id === "lxe-q" && S.view === "lex_editor") {
    LXE.query = e.target.value || "";
    const pos = e.target.selectionStart;
    render();
    const q = document.querySelector("#lxe-q");
    if (q) {
      q.focus();
      if (pos != null) q.setSelectionRange(pos, pos);
    }
  }
});
