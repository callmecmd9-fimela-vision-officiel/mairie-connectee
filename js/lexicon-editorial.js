/* MAIRIE LEXICON — espace éditorial en 8 onglets (Cahier §8.2). Étend l'atelier lexicon-editor.js (chargé avant).
   Lecture via RLS, actions par RPC uniquement. Le serveur reste l'autorité : aucun statut n'est écrit ici. */
const LXE2 = {
  busy: false,
  sending: false,
  sel: new Set(),
  error: "",
  contributions: [],
  validations: [],
  arbitrations: [],
  sources: [],
  rules: [],
  localities: [],
  providers: [],
  intents: [],
  metrics: [],
  aiDenied: false
};
const LXE2_TABS = [
  ["entries", "Entrées"],
  ["contributions", "Contributions"],
  ["validations", "Validations"],
  ["arbitrations", "Arbitrages"],
  ["sources", "Sources"],
  ["rules", "Règles orthographiques"],
  ["localities", "Localités"],
  ["ai", "Configuration AI et métriques"]
];
const LXE2_OUTCOMES = {
  answered: "Réponse donnée",
  fallback: "Repli",
  handoff: "Orientation vers un agent",
  error: "Erreur",
  rate_limited: "Limite atteinte"
};
const LXE2_DECISIONS = { approve: "Approuvé", reject: "Rejeté", request_changes: "Modification demandée", abstain: "Abstention" };
const LXE2_ARB = { reject: "Rejeté", return_to_draft: "Renvoyé en brouillon" };
/* Les approbations dépassent 1000 lignes : lecture par pages, sinon les plus anciennes s'affichent à 0 / 2. */
const lxe2AllValidations = async () => {
  const out = [];
  for (let from = 0; from < 50000; from += 1000) {
    const r = await sb
      .from("lex_validations")
      .select("id,contribution_id,decision,validation_round,validator_id,comments,created_at")
      .eq("commune_id", S.cid)
      .order("created_at", { ascending: false })
      .order("id")
      .range(from, from + 999);
    if (r.error) return r;
    out.push(...r.data);
    if (r.data.length < 1000) break;
  }
  return { data: out };
};
const lxe2Term = x => {
  const p = x.payload || {};
  return p.entry?.lemma || p.title || p.lemma || "Proposition";
};
const lxe2Approvals = x =>
  new Set(
    LXE2.validations
      .filter(v => v.contribution_id === x.id && v.decision === "approve" && v.validation_round === x.current_round)
      .map(v => v.validator_id)
  ).size;
const lxe2Origin = x => (x.ai_requested_by ? "IA, relue par des humains" : "Humaine");
const lxe2Date = d => (d ? String(d).slice(0, 10) : "—");
async function lxe2Load() {
  if (LXE2.busy || !S.cid) return;
  LXE2.busy = true;
  try {
    const since = new Date(Date.now() - 7 * 864e5).toISOString();
    const own = "commune_id.is.null,commune_id.eq." + S.cid;
    const res = await Promise.all([
      sb
        .from("lex_contributions")
        .select("id,contribution_type,payload,submitter_id,status,current_round,ai_requested_by,created_at")
        .eq("commune_id", S.cid)
        .order("created_at", { ascending: false })
        .limit(1000),
      lxe2AllValidations(),
      sb
        .from("lex_arbitrations")
        .select("id,contribution_id,validation_round,outcome,reason,created_at")
        .eq("commune_id", S.cid)
        .order("created_at", { ascending: false })
        .limit(100),
      sb.from("lex_sources").select("id,title,source_type,language_code,author_name,access_level").or(own).order("title").limit(200),
      sb.from("lex_orthographic_rules").select("id,language_code,pattern,replacement,priority,status").or(own).order("priority").limit(200),
      sb.from("lex_localities").select("id,name,aliases,is_active").eq("commune_id", S.cid).order("name"),
      sb.from("ai_provider_configs").select("kind,provider,secret_ref,enabled").eq("commune_id", S.cid),
      sb.from("ai_intents").select("code,label_fr,scope,enabled").or(own).order("code").limit(200),
      sb
        .from("ai_turn_metrics")
        .select("outcome,latency_ms,language,created_at")
        .eq("commune_id", S.cid)
        .gte("created_at", since)
        .limit(1000)
    ]);
    const [c, v, a, so, ru, lo] = res.slice(0, 6).map(lxeData);
    Object.assign(LXE2, {
      contributions: c || [],
      validations: v || [],
      arbitrations: a || [],
      sources: so || [],
      rules: ru || [],
      localities: lo || [],
      error: ""
    });
    /* Configuration et métriques : réservées aux administrateurs de la commune (RLS). Un refus n'est pas une erreur. */
    const ai = res.slice(6);
    LXE2.aiDenied = ai.some(r => r.error);
    LXE2.providers = LXE2.aiDenied ? [] : ai[0].data || [];
    LXE2.intents = LXE2.aiDenied ? [] : ai[1].data || [];
    LXE2.metrics = LXE2.aiDenied ? [] : ai[2].data || [];
  } catch (e) {
    LXE2.error = e.message || "Chargement de l’espace éditorial impossible.";
  } finally {
    LXE2.busy = false;
  }
}
/* Le rechargement de l'atelier recharge aussi les onglets supplémentaires. */
const lxeLoadBase = lxeLoad;
lxeLoad = async function () {
  await lxeLoadBase();
  await lxe2Load();
  render();
};
const lxe2Empty = t => `<p class="mut">${t}</p>`;
const lxe2NewButton = (tab, label) =>
  lxeCanEdit() ? `<p>${lxeButton("tab", tab, label).replace(`data-id="${tab}"`, `data-tab="${tab}"`)}</p>` : "";
const lxe2Entries = () =>
  lxePanel(
    "Entrées du dictionnaire",
    "Entrées de la commune.",
    `${lxe2NewButton("new", "Nouveau mot")}<label class="lx-search">Rechercher<input id="lxe-q" value="${lxeEsc(LXE.query)}"></label>${lxeEntryRows()}`
  );
/* Soumet les brouillons de l'auteur connecté, un par un : le serveur contrôle chacun. Aucune approbation en lot. */
const lxe2MyDrafts = () => LXE2.contributions.filter(x => x.status === "draft" && x.submitter_id === S.uid);
async function lxeSubmitAll() {
  const ids = lxe2MyDrafts().map(x => x.id);
  if (!ids.length || !window.confirm(`Soumettre vos ${ids.length} brouillon(s) à la relecture ?`)) return;
  const bouton = document.querySelector('[data-lxe="submit-all"]');
  try {
    for (const [i, id] of ids.entries()) {
      await lxeSubmit(id);
      if (bouton) bouton.textContent = `Envoi ${i + 1}/${ids.length}…`;
    }
  } catch (err) {
    lxeRefresh();
    throw err;
  }
}
const lxe2Contributions = () =>
  lxePanel(
    "Contributions",
    "Provenance, tour et état de chaque proposition.",
    (lxe2MyDrafts().length ? `<p>${lxeButton("submit-all", "", `Soumettre mes ${lxe2MyDrafts().length} brouillons`)}</p>` : "") +
      (LXE2.contributions.length
        ? lxeTable(
            ["Proposition", "Origine", "Tour", "État", "Date"],
            LXE2.contributions.map(
              x =>
                `<tr><td><b>${lxeEsc(lxe2Term(x))}</b></td><td>${lxeEsc(lxe2Origin(x))}</td><td>${lxeEsc(x.current_round)}</td><td>${lxeEsc(LXE_STATUS[x.status] || x.status)}</td><td>${lxeEsc(lxe2Date(x.created_at))}</td></tr>`
            )
          )
        : lxe2Empty("Aucune contribution enregistrée."))
  );
const lxe2Action = x => {
  const n = lxe2Approvals(x);
  /* Publication : seulement avec deux approbations de validateurs différents (comptées dans la base). */
  if (x.status === "approved")
    return lxeHas("lex_manager", "lex_admin") && n >= 2
      ? lxeButton("publish", x.id, "Publier")
      : "Publication impossible : approbations incomplètes";
  return lxeActions(x);
};
/* Propositions à relire avec soin : définition incomplète ou sens douteux signalé par la relecture (LEX-V7-0471, 0500, 0505, 0510, 0519, 0524). */
const LXE2_A_VERIFIER = /LEX-V7-(0471|0500|0505|0510|0519|0524)\b/;
const lxe2Alerte = x =>
  (x.payload?.senses || []).some(s => /à compléter/i.test(s.definition || "")) ||
  (x.payload?.sources || []).some(s => LXE2_A_VERIFIER.test(s.evidence_note || ""));
const lxe2Relisable = x =>
  lxeHas("lex_validator") &&
  x.submitter_id !== S.uid &&
  ["submitted", "in_review"].includes(x.status) &&
  !LXE2.validations.some(v => v.contribution_id === x.id && v.validator_id === S.uid && v.validation_round === x.current_round);
const lxe2Publiables = () =>
  lxeHas("lex_manager", "lex_admin") ? LXE2.contributions.filter(x => x.status === "approved" && lxe2Approvals(x) >= 2) : [];
const lxe2LabelSel = () => `Approuver la sélection (${LXE2.sel.size})`;
const lxe2Validations = () => {
  const rows = LXE2.contributions.filter(x => ["submitted", "in_review", "approved"].includes(x.status));
  const propres = rows.filter(x => lxe2Relisable(x) && !lxe2Alerte(x));
  const publiables = lxe2Publiables();
  const barre =
    rows.some(lxe2Relisable) || publiables.length
      ? `<p>${
          rows.some(lxe2Relisable)
            ? `${lxeButton("select-clean", "", `Sélectionner les ${propres.length} sans alerte`)} ${lxeButton("select-none", "", "Tout désélectionner")} ${lxeButton("approve-selected", "", lxe2LabelSel())}`
            : ""
        } ${publiables.length ? lxeButton("publish-all", "", `Publier les ${publiables.length} approuvées`) : ""}</p>`
      : "";
  return lxePanel(
    "Validations",
    "Deux approbations de validateurs différents, dans leur langue de compétence, sont requises avant publication.",
    barre +
      (rows.length
        ? lxeTable(
            ["", "Proposition", "Origine", "Tour", "Approbations", "État", "Action"],
            rows.map(
              x =>
                `<tr><td>${lxe2Relisable(x) ? `<input type="checkbox" data-lxe2-sel="${lxeEsc(x.id)}" aria-label="Sélectionner ${lxeEsc(lxe2Term(x))}"${LXE2.sel.has(x.id) ? " checked" : ""}>` : ""}</td><td><b>${lxeEsc(lxe2Term(x))}</b>${lxe2Alerte(x) ? " ⚠ à vérifier" : ""}</td><td>${lxeEsc(lxe2Origin(x))}</td><td>${lxeEsc(x.current_round)}</td><td>${lxe2Approvals(x)} / 2</td><td>${lxeEsc(LXE_STATUS[x.status] || x.status)}</td><td>${lxe2Action(x)}</td></tr>`
            )
          )
        : lxe2Empty("Aucune proposition à valider."))
  );
};
document.addEventListener("change", e => {
  const c = e.target.closest("[data-lxe2-sel]");
  if (!c || S.view !== "lex_editor") return;
  LXE2.sel = new Set([...LXE2.sel].filter(id => id !== c.dataset.lxe2Sel || c.checked));
  if (c.checked) LXE2.sel.add(c.dataset.lxe2Sel);
  const b = document.querySelector('[data-lxe="approve-selected"]');
  if (b) b.textContent = lxe2LabelSel();
});
/* Publication groupée : seulement les propositions à 2 approbations ; le serveur contrôle chaque lex_publish. */
async function lxePublishAll() {
  const liste = lxe2Publiables();
  if (
    !liste.length ||
    !window.confirm(`Publier ${liste.length} propositions approuvées par deux validateurs ? Elles entreront dans le dictionnaire.`)
  )
    return;
  const bouton = document.querySelector('[data-lxe="publish-all"]');
  const echecs = [];
  for (const [i, x] of liste.entries()) {
    try {
      lxeData(await sb.rpc("lex_publish", { p_contribution_id: x.id }));
    } catch (err) {
      echecs.push(`${lxe2Term(x)} : ${err.message || "refusée"}`);
    }
    if (bouton) bouton.textContent = `Publication ${i + 1}/${liste.length}…`;
  }
  lxeRefresh();
  if (echecs.length) window.alert(`${echecs.length} non publiée(s) :\n${echecs.slice(0, 10).join("\n")}`);
}
/* Approbation par sélection : chaque approbation passe par lex_review, avec les contrôles du serveur. */
async function lxeApproveSelected() {
  const ids = LXE2.contributions.filter(x => LXE2.sel.has(x.id) && lxe2Relisable(x));
  if (!ids.length) return window.alert("Aucune proposition sélectionnée.");
  const alertes = ids.filter(lxe2Alerte).length;
  const msg =
    `Vous confirmez avoir relu ces ${ids.length} propositions et les approuver en votre nom ?` +
    (alertes ? `\n${alertes} d'entre elles portent une alerte.` : "");
  if (!window.confirm(msg)) return;
  const bouton = document.querySelector('[data-lxe="approve-selected"]');
  try {
    for (const [i, x] of ids.entries()) {
      lxeData(await sb.rpc("lex_review", { p_contribution_id: x.id, p_decision: "approve", p_comment: null }));
      LXE2.sel = new Set([...LXE2.sel].filter(id => id !== x.id));
      if (bouton) bouton.textContent = `Approbation ${i + 1}/${ids.length}…`;
    }
  } catch (err) {
    lxeRefresh();
    throw err;
  }
}
const lxe2ArbButtons = id =>
  Object.entries(LXE2_ARB)
    .map(([o, l]) => `<button class="lx-action" data-lxe2="arbitrate" data-id="${lxeEsc(id)}" data-outcome="${o}">${l}</button>`)
    .join(" ");
const lxe2Arbitrations = () => {
  const open = LXE2.contributions.filter(x => x.status === "arbitration");
  const canArb = lxeHas("lex_arbitrator");
  const opened = open.length
    ? lxeTable(
        ["Proposition", "Tour", "Action"],
        open.map(
          x =>
            `<tr><td><b>${lxeEsc(lxe2Term(x))}</b></td><td>${lxeEsc(x.current_round)}</td><td>${canArb ? lxe2ArbButtons(x.id) : "Réservé aux arbitres"}</td></tr>`
        )
      )
    : lxe2Empty("Aucun arbitrage ouvert.");
  const done = LXE2.arbitrations.length
    ? lxeTable(
        ["Proposition", "Tour", "Décision", "Motif", "Date"],
        LXE2.arbitrations.map(a => {
          const c = LXE2.contributions.find(x => x.id === a.contribution_id);
          return `<tr><td>${lxeEsc(c ? lxe2Term(c) : "—")}</td><td>${lxeEsc(a.validation_round)}</td><td>${lxeEsc(LXE2_ARB[a.outcome] || a.outcome)}</td><td>${lxeEsc(a.reason)}</td><td>${lxeEsc(lxe2Date(a.created_at))}</td></tr>`;
        })
      )
    : lxe2Empty("Aucune décision d’arbitrage.");
  return lxePanel(
    "Arbitrages",
    "Un arbitre indépendant tranche après un rejet. Il ne remplace jamais une approbation.",
    `${opened}<h3>Historique</h3>${done}`
  );
};
const lxe2Sources = () =>
  lxePanel(
    "Sources",
    "Fonds global et sources de la commune.",
    `${lxe2NewButton("source", "Nouvelle source")}${
      LXE2.sources.length
        ? lxeTable(
            ["Titre", "Type", "Langue", "Auteur ou locuteur", "Accès"],
            LXE2.sources.map(
              s =>
                `<tr><td><b>${lxeEsc(s.title)}</b></td><td>${lxeEsc(LXE_SOURCE_TYPES[s.source_type] || s.source_type)}</td><td>${lxeEsc(s.language_code || "—")}</td><td>${lxeEsc(s.author_name || "—")}</td><td>${lxeEsc(s.access_level)}</td></tr>`
            )
          )
        : lxe2Empty("Aucune source publiée.")
    }`
  );
const lxe2RuleStatus = { draft: "Brouillon", proposed: "Proposée", validated: "Validée", rejected: "Rejetée", archived: "Archivée" };
const lxe2Rules = () =>
  lxePanel(
    "Règles orthographiques",
    "Appliquées seulement une fois validées, par priorité.",
    LXE2.rules.length
      ? lxeTable(
          ["Langue", "Motif", "Remplacement", "Priorité", "État"],
          LXE2.rules.map(
            r =>
              `<tr><td>${lxeEsc(r.language_code)}</td><td>${lxeEsc(r.pattern)}</td><td>${lxeEsc(r.replacement)}</td><td>${lxeEsc(r.priority)}</td><td>${lxeEsc(lxe2RuleStatus[r.status] || r.status)}</td></tr>`
          )
        )
      : lxe2Empty("Aucune règle orthographique.")
  );
const lxe2Localities = () =>
  lxePanel(
    "Localités",
    "Référentiel de la commune ; les variantes y sont rattachées par identifiant.",
    LXE2.localities.length
      ? lxeTable(
          ["Localité", "Alias", "État"],
          LXE2.localities.map(
            l =>
              `<tr><td><b>${lxeEsc(l.name)}</b></td><td>${lxeEsc((l.aliases || []).join(", ") || "—")}</td><td>${l.is_active ? "Active" : "Inactive"}</td></tr>`
          )
        )
      : lxe2Empty("Aucune localité.")
  );
const lxe2Metrics = () => {
  const m = LXE2.metrics;
  if (!m.length) return lxe2Empty("Aucun échange mesuré sur les 7 derniers jours.");
  const by = {};
  m.forEach(x => {
    const o = (by[x.outcome] = by[x.outcome] || { n: 0, ms: 0, k: 0 });
    o.n++;
    if (x.latency_ms != null) ((o.ms += x.latency_ms), o.k++);
  });
  return lxeTable(
    ["Résultat", "Échanges", "Latence moyenne"],
    Object.entries(by).map(
      ([o, v]) => `<tr><td>${lxeEsc(LXE2_OUTCOMES[o] || o)}</td><td>${v.n}</td><td>${v.k ? Math.round(v.ms / v.k) + " ms" : "—"}</td></tr>`
    )
  );
};
const lxe2Ai = () => {
  if (LXE2.aiDenied)
    return lxePanel(
      "Configuration AI et métriques",
      "Réservé aux administrateurs de la commune.",
      lxe2Empty("Votre rôle ne donne pas accès à cette section.")
    );
  const prov = LXE2.providers.length
    ? lxeTable(
        ["Fonction", "Fournisseur", "Secret (nom seulement)", "Actif"],
        LXE2.providers.map(
          p =>
            `<tr><td>${lxeEsc(p.kind)}</td><td>${lxeEsc(p.provider)}</td><td>${lxeEsc(p.secret_ref || "—")}</td><td>${p.enabled ? "Oui" : "Non"}</td></tr>`
        )
      )
    : lxe2Empty("Aucun fournisseur configuré : l’assistant actuel reste en service.");
  const ints = LXE2.intents.length
    ? lxeTable(
        ["Intention", "Libellé", "Portée", "Active"],
        LXE2.intents.map(
          i =>
            `<tr><td>${lxeEsc(i.code)}</td><td>${lxeEsc(i.label_fr)}</td><td>${lxeEsc(i.scope)}</td><td>${i.enabled ? "Oui" : "Non"}</td></tr>`
        )
      )
    : lxe2Empty("Aucune intention définie.");
  return lxePanel(
    "Configuration AI et métriques",
    "Lecture seule. Aucune valeur secrète n’est stockée ni affichée.",
    `<h3>Fournisseurs</h3>${prov}<h3>Intentions</h3>${ints}<h3>Métriques (7 jours)</h3>${lxe2Metrics()}`
  );
};
const lxe2Panels = {
  entries: lxe2Entries,
  contributions: lxe2Contributions,
  validations: lxe2Validations,
  arbitrations: lxe2Arbitrations,
  sources: lxe2Sources,
  rules: lxe2Rules,
  localities: lxe2Localities,
  ai: lxe2Ai
};
const lxe2Page = () => {
  if (!S.cid) return page("MAIRIE LEXICON", '<div class="al">Aucune commune sélectionnée.</div>');
  if (!LXE.loaded && !LXE.busy) lxeLoad();
  if (LXE.busy || LXE2.busy) return page("MAIRIE LEXICON", '<div class="lx-loading">Chargement de l’espace éditorial…</div>');
  const err = LXE.error || LXE2.error;
  if (err)
    return page(
      "MAIRIE LEXICON",
      `<div class="al" role="alert">${lxeEsc(err)}</div><button class="bo" data-lxe="refresh">Réessayer</button>`
    );
  if (!lxeCanRead()) return page("MAIRIE LEXICON", '<div class="al">Aucun rôle éditorial actif n’est attribué à ce compte.</div>');
  const parent = { new: "entries", source: "sources" }[LXE.tab] || LXE.tab;
  const nav = `<div class="lx-tabs">${LXE2_TABS.map(([t, l]) => `<button data-lxe="tab" data-tab="${t}" class="${parent === t ? "on" : ""}">${l}</button>`).join("")}</div>`;
  let content;
  if (LXE.tab === "new" && lxeCanEdit()) content = lxeWordForm();
  else if (LXE.tab === "source" && lxeCanEdit()) content = lxeSourceForm();
  else content = (lxe2Panels[parent] || lxe2Entries)();
  return page(
    "MAIRIE LEXICON",
    `<div class="lx-hero"><div><span class="lx-eyebrow">MAIRIE LEXICON · ESPACE ÉDITORIAL</span><h2>Dictionnaire municipal</h2><p>${lxeEsc(S.co)}</p></div><div class="lx-counter"><b>${LXE.entries.length}</b><span>entrée(s)</span></div></div>${nav}${content}`
  );
};
Object.assign(V, { lex_editor: lxe2Page });
document.addEventListener("click", async e => {
  const b = e.target.closest("[data-lxe2]");
  if (!b || S.view !== "lex_editor" || LXE2.sending) return;
  const { lxe2: action, id, outcome } = b.dataset;
  if (action !== "arbitrate" || !["reject", "return_to_draft"].includes(outcome)) return;
  const reason = (window.prompt("Motif obligatoire de l’arbitrage :") || "").trim();
  if (!reason) return;
  LXE2.sending = true;
  try {
    lxeData(await sb.rpc("lex_arbitrate", { p_contribution_id: id, p_outcome: outcome, p_reason: reason }));
    lxeRefresh();
  } catch (err) {
    window.alert(err.message || "Arbitrage impossible.");
  } finally {
    LXE2.sending = false;
  }
});
