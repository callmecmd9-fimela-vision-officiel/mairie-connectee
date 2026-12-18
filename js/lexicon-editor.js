/* MAIRIE LEXICON — atelier éditorial. PostgreSQL/RLS reste l'autorité : aucune écriture de statut ici. */
const LXE = {
  loaded: false,
  busy: false,
  sending: false,
  error: "",
  roles: [],
  entries: [],
  contributions: [],
  languages: [],
  sources: [],
  tab: "entries",
  query: ""
};
const LXE_SOURCE_TYPES = {
  book: "Ouvrage",
  article: "Article",
  dictionary: "Dictionnaire",
  interview: "Entretien",
  audio: "Audio",
  archive: "Archive",
  official_document: "Document officiel",
  expert: "Expert",
  other: "Autre"
};
const LXE_KINDS = {
  word: "Mot",
  locution: "Locution",
  expression: "Expression",
  idiom: "Idiotisme",
  proverb: "Proverbe",
  formula: "Formule"
};
const LXE_REGISTERS = {
  neutral: "Neutre",
  formal: "Formel",
  informal: "Informel",
  colloquial: "Familier",
  technical: "Technique",
  religious: "Religieux",
  archaic: "Ancien",
  unknown: "À déterminer"
};
const LXE_STATUS = {
  draft: "Brouillon",
  submitted: "Soumise",
  in_review: "En relecture",
  approved: "Approuvée",
  arbitration: "En arbitrage",
  rejected: "Rejetée",
  published: "Publiée"
};
const lxeEsc = s => esc(s == null ? "" : s);
const lxeHas = (...names) =>
  LXE.roles.some(r => names.includes(r.role) && !r.revoked_at && (!r.expires_at || new Date(r.expires_at) > new Date()));
const lxeCanRead = () => lxeHas("lex_reader", "lex_contributor", "lex_validator", "lex_arbitrator", "lex_manager", "lex_admin");
const lxeCanEdit = () => lxeHas("lex_contributor", "lex_validator", "lex_arbitrator", "lex_manager", "lex_admin");
const lxeData = r => {
  if (r.error) throw r.error;
  return r.data;
};
async function lxeLoad() {
  if (LXE.busy || !S.uid || !S.cid) return;
  LXE.busy = true;
  LXE.error = "";
  try {
    const [roles, entries, contributions, languages, sources] = (
      await Promise.all([
        sb.from("lex_user_roles").select("role,revoked_at,expires_at").eq("commune_id", S.cid).eq("user_id", S.uid),
        sb
          .from("lex_entries")
          .select("id,language_code,lemma,part_of_speech,status")
          .eq("commune_id", S.cid)
          .order("updated_at", { ascending: false })
          .limit(1000),
        sb
          .from("lex_contributions")
          .select("id,contribution_type,payload,submitter_id,status,created_at")
          .eq("commune_id", S.cid)
          .order("created_at", { ascending: false })
          .limit(1000),
        sb.from("lex_languages").select("code,name").eq("is_active", true).order("name"),
        sb
          .from("lex_sources")
          .select("id,title,source_type")
          .or("commune_id.is.null,commune_id.eq." + S.cid)
          .order("title")
      ])
    ).map(lxeData);
    Object.assign(LXE, {
      roles: roles || [],
      entries: entries || [],
      contributions: contributions || [],
      languages: languages || [],
      sources: sources || []
    });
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
const lxeOptions = pairs => pairs.map(([v, l]) => `<option value="${lxeEsc(v)}">${lxeEsc(l)}</option>`).join("");
const lxeTable = (head, rows) =>
  `<div class="lx-table-wrap"><table class="lx-table"><thead><tr>${head.map(h => `<th>${h}</th>`).join("")}</tr></thead><tbody>${rows.join("")}</tbody></table></div>`;
const lxeButton = (action, id, label, extra = "") =>
  `<button class="lx-action" data-lxe="${action}" data-id="${lxeEsc(id)}" ${extra}>${label}</button>`;
const lxeEntryRows = () => {
  const q = LXE.query.trim().toLocaleLowerCase("fr");
  const rows = LXE.entries.filter(x => [x.lemma, x.language_code, x.part_of_speech].join(" ").toLocaleLowerCase("fr").includes(q));
  if (!rows.length) return '<p class="mut">Aucune entrée trouvée.</p>';
  return lxeTable(
    ["Terme", "Langue", "Classe", "État"],
    rows.map(
      x =>
        `<tr><td><b>${lxeEsc(x.lemma)}</b></td><td>${lxeEsc(x.language_code)}</td><td>${lxeEsc(x.part_of_speech || "—")}</td><td>${lxeEsc(LXE_STATUS[x.status] || x.status)}</td></tr>`
    )
  );
};
const lxeActions = x => {
  const own = x.submitter_id === S.uid;
  if (x.status === "draft" && own) return lxeButton("submit", x.id, "Soumettre");
  if (x.status === "approved" && lxeHas("lex_manager", "lex_admin")) return lxeButton("publish", x.id, "Publier");
  const review = lxeHas("lex_validator") && !own && ["submitted", "in_review"].includes(x.status);
  if (review)
    return [
      ["approve", "Approuver"],
      ["request_changes", "À revoir"],
      ["reject", "Rejeter"]
    ]
      .map(([d, l]) => lxeButton("review", x.id, l, `data-decision="${d}"`))
      .join(" ");
  return x.status === "arbitration" ? "Arbitrage requis" : "—";
};
const lxeContributionRows = () => {
  if (!LXE.contributions.length) return '<p class="mut">Aucune contribution enregistrée.</p>';
  return lxeTable(
    ["Type", "Proposition", "Auteur", "État", "Action"],
    LXE.contributions.map(x => {
      const p = x.payload || {};
      const term = p.entry?.lemma || p.title || p.lemma || "Proposition";
      const src = p.sources?.[0];
      const detail = (
        x.contribution_type === "source"
          ? [LXE_SOURCE_TYPES[p.source_type], p.author_name, p.language_code, p.access_level]
          : [
              p.senses?.[0]?.definition,
              LXE_KINDS[p.entry?.entry_kind],
              p.entry?.language_code,
              p.entry?.part_of_speech,
              LXE_REGISTERS[p.entry?.register],
              p.entry?.visibility && "visibilité : " + p.entry.visibility,
              p.entry?.pronunciation_ipa,
              p.entry?.pronunciation_guide,
              src && "source : " + (LXE.sources.find(s => s.id === src.source_id)?.title || "inconnue"),
              src?.evidence_note
            ]
      )
        .filter(Boolean)
        .join(" · ");
      return `<tr><td>${x.contribution_type === "source" ? "Source" : "Mot"}</td><td><b>${lxeEsc(term)}</b><small>${lxeEsc(detail)}</small></td><td>${x.submitter_id === S.uid ? "Vous" : "Autre contributeur"}</td><td>${lxeEsc(LXE_STATUS[x.status] || x.status)}</td><td>${lxeActions(x)}</td></tr>`;
    })
  );
};
const lxePanel = (title, text, body) =>
  `<section class="lx-panel"><div class="lx-panel-title"><div><h2>${title}</h2><p>${text}</p></div><button class="bo" data-lxe="refresh">Actualiser</button></div>${body}</section>`;
const lxeLanguageField = () =>
  `<label>Langue<select name="language_code" required>${lxeOptions(LXE.languages.map(x => [x.code, x.name]))}</select></label>`;
const lxeWordForm = () => {
  if (!LXE.sources.length)
    return lxePanel(
      "Nouveau mot",
      "Un mot doit citer une source publiée.",
      '<div class="al">Aucune source publiée. Proposez d’abord une source dans l’onglet « Nouvelle source ».</div>'
    );
  return lxePanel(
    "Nouveau mot",
    "Deux validations indépendantes sont requises avant publication. La traduction et les exemples s’ajouteront après publication.",
    `<form id="lxe-new" class="lx-form-grid"><label>Terme<input name="lemma" required maxlength="180"></label>${lxeLanguageField()}<label>Type<select name="entry_kind">${lxeOptions(Object.entries(LXE_KINDS))}</select></label><label>Visibilité<select name="visibility">${lxeOptions(
      [
        ["commune", "Commune"],
        ["public", "Publique"],
        ["private", "Privée"]
      ]
    )}</select></label><label>Classe grammaticale<input name="part_of_speech" maxlength="60"></label><label>Registre<select name="register">${lxeOptions(Object.entries(LXE_REGISTERS))}</select></label><label>Prononciation IPA<input name="pronunciation_ipa" maxlength="180"></label><label>Guide de prononciation<input name="pronunciation_guide" maxlength="300"></label><label class="lx-full">Définition en français<textarea name="definition" rows="3" required maxlength="3000"></textarea></label><label>Source<select name="source_id" required><option value="">Choisir…</option>${lxeOptions(LXE.sources.map(x => [x.id, x.title]))}</select></label><label>Précision sur la source<input name="evidence_note" maxlength="1500" placeholder="Page, date de l’entretien…"></label><div class="lx-full"><button class="bt" type="submit">Soumettre pour validation</button></div></form>`
  );
};
const lxeSourceForm = () =>
  lxePanel(
    "Nouvelle source",
    "Une source devient sélectionnable après deux validations et sa publication.",
    `<form id="lxe-source" class="lx-form-grid"><label>Titre<input name="title" required maxlength="300"></label><label>Type<select name="source_type">${lxeOptions(Object.entries(LXE_SOURCE_TYPES))}</select></label>${lxeLanguageField()}<label>Accès<select name="access_level">${lxeOptions(
      [
        ["internal", "Interne"],
        ["public", "Public"],
        ["restricted", "Restreint"]
      ]
    )}</select></label><label class="lx-full">Auteur ou locuteur (obligatoire pour un entretien ou un expert)<input name="author_name" maxlength="300"></label><div class="lx-full"><button class="bt" type="submit">Soumettre pour validation</button></div></form>`
  );
const lxePage = () => {
  if (!S.cid) return page("MAIRIE LEXICON", '<div class="al">Aucune commune sélectionnée.</div>');
  if (!LXE.loaded && !LXE.busy) lxeLoad();
  if (LXE.busy) return page("MAIRIE LEXICON", '<div class="lx-loading">Chargement de l’atelier éditorial…</div>');
  if (LXE.error)
    return page(
      "MAIRIE LEXICON",
      `<div class="al" role="alert">${lxeEsc(LXE.error)}</div><button class="bo" data-lxe="refresh">Réessayer</button>`
    );
  if (!lxeCanRead()) return page("MAIRIE LEXICON", '<div class="al">Aucun rôle éditorial actif n’est attribué à ce compte.</div>');
  const tabs = [
    ["entries", "Dictionnaire"],
    ["contributions", "Contributions"],
    ...(lxeCanEdit()
      ? [
          ["new", "Nouveau mot"],
          ["source", "Nouvelle source"]
        ]
      : [])
  ];
  const nav = `<div class="lx-tabs">${tabs.map(([t, l]) => `<button data-lxe="tab" data-tab="${t}" class="${LXE.tab === t ? "on" : ""}">${l}</button>`).join("")}</div>`;
  let content;
  if (LXE.tab === "new" && lxeCanEdit()) content = lxeWordForm();
  else if (LXE.tab === "source" && lxeCanEdit()) content = lxeSourceForm();
  else if (LXE.tab === "contributions")
    content = lxePanel(
      "Flux éditorial",
      "Contributions et état de la validation.",
      (LXE.contributions.some(x => x.status === "draft" && x.submitter_id === S.uid)
        ? lxeButton("submit-all", "", "Soumettre tous mes brouillons")
        : "") + lxeContributionRows()
    );
  else
    content = lxePanel(
      "Entrées du dictionnaire",
      "Entrées de la commune.",
      `<label class="lx-search">Rechercher<input id="lxe-q" value="${lxeEsc(LXE.query)}"></label>${lxeEntryRows()}`
    );
  return page(
    "MAIRIE LEXICON",
    `<div class="lx-hero"><div><span class="lx-eyebrow">MAIRIE LEXICON · ATELIER ÉDITORIAL</span><h2>Dictionnaire municipal</h2><p>${lxeEsc(S.co)}</p></div><div class="lx-counter"><b>${LXE.entries.length}</b><span>entrée(s)</span></div></div>${nav}${content}`
  );
};
const lxeSubmit = async id => lxeData(await sb.rpc("lex_submit", { p_contribution_id: id }));
/* Soumet les brouillons de l'auteur connecté, un par un : le serveur contrôle chacun. Aucune approbation en lot. */
async function lxeSubmitAll() {
  const ids = LXE.contributions.filter(x => x.status === "draft" && x.submitter_id === S.uid).map(x => x.id);
  if (!ids.length || !window.confirm(`Soumettre vos ${ids.length} brouillon(s) à la relecture ?`)) return;
  for (const id of ids) await lxeSubmit(id);
}
/* Crée le brouillon puis le soumet ; si la soumission échoue, le brouillon reste dans « Contributions ». */
async function lxePropose(type, payload) {
  const row = lxeData(
    await sb
      .from("lex_contributions")
      .insert({ commune_id: S.cid, contribution_type: type, payload, submitter_id: S.uid })
      .select("id")
      .single()
  );
  try {
    await lxeSubmit(row.id);
  } catch (e) {
    window.alert("Brouillon enregistré, mais non soumis : " + e.message);
  }
}
Object.assign(V, { lex_editor: lxePage });
if (typeof SANAV !== "undefined" && !SANAV.some(x => x[0] === "lex_editor")) SANAV.push(["lex_editor", "Atelier éditorial", "lexicon"]);
document.addEventListener("click", async e => {
  const b = e.target.closest("[data-lxe]");
  if (!b || S.view !== "lex_editor" || LXE.sending) return;
  const { lxe: action, id, tab, decision } = b.dataset;
  if (action === "tab") {
    LXE.tab = tab;
    return render();
  }
  if (action === "refresh") return lxeRefresh();
  LXE.sending = true;
  try {
    if (action === "submit") await lxeSubmit(id);
    if (action === "submit-all") await lxeSubmitAll();
    if (action === "select-clean") {
      LXE2.sel = new Set(LXE2.contributions.filter(x => lxe2Relisable(x) && !lxe2Alerte(x)).map(x => x.id));
      return render();
    }
    if (action === "select-none") {
      LXE2.sel.clear();
      return render();
    }
    if (action === "approve-selected") await lxeApproveSelected();
    if (action === "publish-all") await lxePublishAll();
    if (action === "publish") lxeData(await sb.rpc("lex_publish", { p_contribution_id: id }));
    if (action === "review") {
      let comment = null;
      if (decision !== "approve") {
        comment = (window.prompt("Commentaire obligatoire pour cette décision :") || "").trim();
        if (!comment) return;
      }
      lxeData(await sb.rpc("lex_review", { p_contribution_id: id, p_decision: decision, p_comment: comment }));
    }
    lxeRefresh();
  } catch (err) {
    window.alert(err.message || "Action impossible.");
  } finally {
    LXE.sending = false;
  }
});
document.addEventListener("submit", async e => {
  const form = e.target.id;
  if (!["lxe-new", "lxe-source"].includes(form) || S.view !== "lex_editor") return;
  e.preventDefault();
  if (!lxeCanEdit() || LXE.sending) return;
  const f = new FormData(e.target),
    get = k => String(f.get(k) || "").trim(),
    opt = k => get(k) || null;
  const payload =
    form === "lxe-source"
      ? {
          title: get("title"),
          source_type: get("source_type"),
          access_level: get("access_level"),
          language_code: get("language_code"),
          author_name: opt("author_name")
        }
      : {
          entry: {
            language_code: get("language_code"),
            lemma: get("lemma"),
            entry_kind: get("entry_kind"),
            visibility: get("visibility"),
            part_of_speech: opt("part_of_speech"),
            register: opt("register"),
            pronunciation_ipa: opt("pronunciation_ipa"),
            pronunciation_guide: opt("pronunciation_guide")
          },
          senses: [{ definition: get("definition") }],
          sources: [{ source_id: get("source_id"), evidence_note: opt("evidence_note") }]
        };
  if (form === "lxe-source" && ["interview", "expert"].includes(payload.source_type) && !payload.author_name)
    return window.alert("L’auteur ou le locuteur est obligatoire pour un entretien ou un expert.");
  LXE.sending = true;
  try {
    await lxePropose(form === "lxe-source" ? "source" : "new_entry", payload);
    LXE.tab = "contributions";
    lxeRefresh();
  } catch (err) {
    window.alert(err.message || "Soumission impossible.");
  } finally {
    LXE.sending = false;
  }
});
document.addEventListener("input", e => {
  if (e.target.id !== "lxe-q" || S.view !== "lex_editor") return;
  LXE.query = e.target.value || "";
  const pos = e.target.selectionStart;
  render();
  const q = document.querySelector("#lxe-q");
  if (q) {
    q.focus();
    if (pos != null) q.setSelectionRange(pos, pos);
  }
});
