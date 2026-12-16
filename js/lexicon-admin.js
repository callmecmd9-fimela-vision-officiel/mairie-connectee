/* MAIRIE LEXICON — administration des rôles et permissions.
   Accès conditionné au rôle lex_admin ; autorisation métier vérifiée par lex_user_roles + RLS.
   Le client n'accorde aucun privilège : PostgreSQL reste l'autorité. */
Object.assign(IC, {
  lexicon: '<path d="M4 5.5A2.5 2.5 0 016.5 3H20v16H6.5A2.5 2.5 0 014 16.5z"/><path d="M4 16.5A2.5 2.5 0 016.5 14H20M8 7h8M8 10h6"/>'
});

const LX_ROLE_META = {
  lex_reader: {
    label: "Lecteur",
    description: "Consulter les entrées du lexique accessibles à la commune.",
    level: "Consultation"
  },
  lex_contributor: {
    label: "Contributeur",
    description: "Proposer des entrées, traductions, variantes et exemples.",
    level: "Production éditoriale"
  },
  lex_validator: {
    label: "Validateur",
    description: "Examiner et valider les contributions, sans valider ses propres propositions.",
    level: "Validation"
  },
  lex_arbitrator: {
    label: "Arbitre",
    description: "Traiter les désaccords et arbitrages éditoriaux.",
    level: "Arbitrage"
  },
  lex_manager: {
    label: "Gestionnaire",
    description: "Piloter le lexique et gérer les rôles non privilégiés.",
    level: "Administration éditoriale"
  },
  lex_admin: {
    label: "Administrateur",
    description: "Attribuer, révoquer et superviser tous les rôles Lexicon de sa commune.",
    level: "Administration complète"
  }
};
const LX_ROLE_ORDER = ["lex_reader", "lex_contributor", "lex_validator", "lex_arbitrator", "lex_manager", "lex_admin"];
const LX_REVIEWERS = ["lex_validator", "lex_arbitrator"];
const LXADM = {
  uid: null,
  cid: null,
  loaded: false,
  busy: false,
  denied: false,
  error: "",
  roles: [],
  profiles: [],
  languages: [],
  tab: "assign",
  filter: ""
};
const lxDate = value => {
  if (!value) return "Sans expiration";
  const d = new Date(value);
  return Number.isNaN(d.getTime()) ? "—" : d.toLocaleDateString("fr-FR");
};
const lxActive = row => !row.revoked_at && (!row.expires_at || new Date(row.expires_at).getTime() > Date.now());
const lxStatus = row =>
  row.revoked_at
    ? '<span class="lx-status lx-revoked">Révoqué</span>'
    : lxActive(row)
      ? '<span class="lx-status lx-active">Actif</span>'
      : '<span class="lx-status lx-expired">Expiré</span>';
const lxProfile = id => LXADM.profiles.find(p => p.id === id);
const lxRoleLabel = role => (LX_ROLE_META[role] || {}).label || role;
const lxReset = () => {
  Object.assign(LXADM, {
    uid: S.uid,
    cid: S.cid,
    loaded: false,
    busy: false,
    denied: false,
    error: "",
    roles: [],
    profiles: [],
    languages: [],
    tab: "assign",
    filter: ""
  });
};
async function lxLoad() {
  if (LXADM.busy || !S.uid || !S.cid) return;
  LXADM.busy = true;
  LXADM.error = "";
  try {
    const [rr, pr, lg] = await Promise.all([
      sb.from("lex_user_roles").select("*").eq("commune_id", S.cid).order("granted_at", { ascending: false }),
      sb.rpc("lex_list_commune_profiles", { p_commune_id: S.cid }),
      sb.from("lex_languages").select("code,name").eq("is_active", true).order("name")
    ]);
    if (rr.error) throw rr.error;
    if (pr.error) throw pr.error;
    if (lg.error) throw lg.error;
    LXADM.languages = lg.data || [];
    LXADM.roles = rr.data || [];
    LXADM.profiles = pr.data || [];
    LXADM.denied = !LXADM.roles.some(r => r.user_id === S.uid && r.role === "lex_admin" && lxActive(r));
  } catch (error) {
    LXADM.error = error.message || "Impossible de charger les autorisations Lexicon.";
  } finally {
    LXADM.loaded = true;
    LXADM.busy = false;
    render();
  }
}
const lxEnsure = () => {
  if (LXADM.uid !== S.uid || LXADM.cid !== S.cid) lxReset();
  if (!LXADM.loaded && !LXADM.busy) lxLoad();
  return LXADM.loaded;
};
const lxRoleCounts = role => LXADM.roles.filter(r => r.role === role && lxActive(r)).length;
const lxRoleCards = () =>
  LX_ROLE_ORDER.map(role => {
    const meta = LX_ROLE_META[role];
    return `<article class="lx-role-card">
      <div class="lx-role-head"><b>${esc(meta.label)}</b><span>${lxRoleCounts(role)} actif(s)</span></div>
      <p>${esc(meta.description)}</p>
      <small>${esc(meta.level)}</small>
    </article>`;
  }).join("");
const lxAssignmentRows = () => {
  const q = LXADM.filter.trim().toLocaleLowerCase("fr");
  const rows = LXADM.roles.filter(r => {
    const p = lxProfile(r.user_id) || {};
    const haystack = [p.nom, p.service, p.role, lxRoleLabel(r.role), r.reason].join(" ").toLocaleLowerCase("fr");
    return !q || haystack.includes(q);
  });
  if (!rows.length) return '<p class="mut">Aucune affectation ne correspond à cette recherche.</p>';
  return `<div class="lx-table-wrap"><table class="lx-table">
    <thead><tr><th>Utilisateur</th><th>Rôle Lexicon</th><th>Attribué le</th><th>Expiration</th><th>État</th><th>Action</th></tr></thead>
    <tbody>${rows
      .map(r => {
        const p = lxProfile(r.user_id) || {};
        const canRevoke = lxActive(r) && !(r.user_id === S.uid && r.role === "lex_admin");
        return `<tr>
        <td>
          <b>${esc(p.nom || "Profil sans nom")}</b>
          <small>${esc([p.service, p.role].filter(Boolean).join(" · ") || "Profil communal")}</small>
        </td>
        <td>${esc(lxRoleLabel(r.role))}${LX_REVIEWERS.includes(r.role) ? `<small>Langues : ${esc((r.competence_languages || []).join(", ") || "aucune")}</small>` : ""}</td>
        <td>${esc(lxDate(r.granted_at))}</td>
        <td>${esc(lxDate(r.expires_at))}</td>
        <td>${lxStatus(r)}</td>
        <td>
          ${
            canRevoke
              ? `<button class="lx-action" data-lx="revoke" data-id="${esc(r.id)}">Révoquer</button>`
              : r.user_id === S.uid && r.role === "lex_admin" && lxActive(r)
                ? '<span class="mut">Compte courant</span>'
                : "—"
          }
        </td>
      </tr>`;
      })
      .join("")}</tbody>
  </table></div>`;
};
const lxAssignmentView = () => {
  const options = LXADM.profiles
    .filter(p => p.actif)
    .map(p => {
      const label = [p.nom || "Profil sans nom", p.service].filter(Boolean).join(" — ");
      return `<option value="${esc(p.id)}">${esc(label)} (${esc(p.role || "profil")})</option>`;
    })
    .join("");
  const roles = LX_ROLE_ORDER.map(r => `<option value="${r}">${esc(lxRoleLabel(r))}</option>`).join("");
  return `
    <section class="lx-panel">
      <div class="lx-panel-title">
        <div>
          <h2>Attribuer un rôle</h2>
          <p>Seuls les profils actifs rattachés à cette commune sont proposés.</p>
        </div>
      </div>
      <div class="lx-form-grid">
        <label>Utilisateur<select id="lx-user"><option value="">Choisir un profil communal</option>${options}</select></label>
        <label>Rôle<select id="lx-role">${roles}</select></label>
        <fieldset class="lx-full">
          <legend>Langues de compétence (obligatoire pour un validateur ou un arbitre)</legend>
          ${LXADM.languages.map(l => `<label><input type="checkbox" class="lx-lang" value="${esc(l.code)}"> ${esc(l.name)}</label>`).join(" ")}
        </fieldset>
        <label class="lx-full">
          Motif de l'attribution
          <input id="lx-reason" maxlength="500" placeholder="Ex. Désignation par la mairie / compétence linguistique">
        </label>
        <div class="lx-full"><button class="bt" data-lx="grant" ${options ? "" : "disabled"}>Attribuer le rôle</button></div>
      </div>
      <p class="lx-note">Une affectation révoquée ou expirée peut être réactivée. Pour changer les langues d'un validateur actif, attribuez-lui à nouveau le même rôle. Toute attribution est journalisée. Les rôles administrateur et gestionnaire sont réservés aux comptes du personnel municipal.</p>
    </section>
    <section class="lx-panel">
      <div class="lx-panel-title">
        <div>
          <h2>Affectations existantes</h2>
          <p>Les révocations sont conservées dans l'historique.</p>
        </div>
        <button class="bo" data-lx="refresh">Actualiser</button>
      </div>
      <label class="lx-search">
        Rechercher une affectation
        <input id="lx-filter" value="${esc(LXADM.filter)}" placeholder="Nom, service ou rôle">
      </label>
      ${lxAssignmentRows()}
    </section>`;
};
const lxRolesView = () => `
  <section class="lx-panel">
    <div class="lx-panel-title">
      <div>
        <h2>Catalogue des rôles</h2>
        <p>Les capacités sont contrôlées côté PostgreSQL par RLS et fonctions d'autorisation.</p>
      </div>
    </div>
    <div class="lx-role-grid">${lxRoleCards()}</div>
  </section>
  <section class="lx-panel">
    <div class="lx-panel-title"><div><h2>Règles de gouvernance</h2><p>Garde-fous appliqués au niveau de la base de données.</p></div></div>
    <ul class="lx-rules">
      <li>Un contributeur ne peut pas valider sa propre contribution.</li>
      <li>Deux validations humaines indépendantes sont requises pour l'approbation.</li>
      <li>Un désaccord déclenche un état d'arbitrage ; les décisions de validation restent traçables.</li>
      <li>Un gestionnaire ne peut ni attribuer ni révoquer les rôles gestionnaire et administrateur.</li>
      <li>Un utilisateur ne peut recevoir un rôle que dans sa commune de rattachement.</li>
      <li>Le dernier administrateur actif d'une commune ne peut pas être révoqué.</li>
    </ul>
  </section>`;
const lxPage = () => {
  if (!S.lexAdmin) return page("MAIRIE LEXICON", '<div class="al">Accès réservé aux administrateurs MAIRIE LEXICON.</div>');
  if (!S.cid) return page("MAIRIE LEXICON", '<div class="al">Aucune commune sélectionnée.</div>');
  if (!lxEnsure() || LXADM.busy) {
    return page("MAIRIE LEXICON", '<div class="lx-loading">Chargement des autorisations et des profils…</div>');
  }
  if (LXADM.error) {
    return page(
      "MAIRIE LEXICON",
      `<div class="al" role="alert">${esc(LXADM.error)}</div><button class="bo" data-lx="refresh">Réessayer</button>`
    );
  }
  if (LXADM.denied) {
    return page(
      "MAIRIE LEXICON",
      '<div class="al" role="alert">Ce compte ne possède pas de rôle lex_admin actif pour la commune sélectionnée.</div>'
    );
  }
  const active = LXADM.roles.filter(lxActive).length;
  const tabs = `<div class="lx-tabs">
    <button class="${LXADM.tab === "assign" ? "on" : ""}" data-lx="tab" data-tab="assign">Affectations</button>
    <button class="${LXADM.tab === "roles" ? "on" : ""}" data-lx="tab" data-tab="roles">Rôles et permissions</button>
  </div>`;
  const content = LXADM.tab === "roles" ? lxRolesView() : lxAssignmentView();
  return page(
    "MAIRIE LEXICON",
    `
    <div class="lx-hero">
      <div>
        <span class="lx-eyebrow">GOUVERNANCE LINGUISTIQUE</span>
        <h2>Administration du lexique</h2>
        <p>${esc(S.co)} · Gestion des habilitations et des responsabilités éditoriales.</p>
      </div>
      <div class="lx-counter"><b>${active}</b><span>affectation(s) active(s)</span></div>
    </div>
    ${tabs}${content}`
  );
};
Object.assign(V, { sa_lex: lxPage });
if (typeof SANAV !== "undefined" && !SANAV.some(x => x[0] === "sa_lex")) {
  SANAV.push(["sa_lex", "MAIRIE LEXICON", "lexicon"]);
}

document.addEventListener("click", async event => {
  const target = event.target.closest("[data-lx]");
  if (!target || S.view !== "sa_lex") return;
  const action = target.dataset.lx;
  try {
    if (action === "tab") {
      LXADM.tab = target.dataset.tab === "roles" ? "roles" : "assign";
      render();
      return;
    }
    if (action === "refresh") {
      LXADM.loaded = false;
      LXADM.error = "";
      lxLoad();
      return;
    }
    if (action === "grant") {
      const userId = ($("#lx-user") || {}).value;
      const role = ($("#lx-role") || {}).value;
      const reason = (($("#lx-reason") || {}).value || "").trim();
      if (!userId || !LX_ROLE_ORDER.includes(role) || !reason) {
        throw new Error("Choisissez un utilisateur, un rôle et renseignez le motif.");
      }
      const profile = lxProfile(userId);
      if (!profile || !profile.actif) throw new Error("Le profil sélectionné n'est pas actif dans cette commune.");
      if (
        role === "lex_admin" &&
        !window.confirm("Ce rôle donne le contrôle complet des habilitations MAIRIE LEXICON de la commune. Continuer ?")
      ) {
        return;
      }
      const reviewer = LX_REVIEWERS.includes(role);
      const languages = [...document.querySelectorAll(".lx-lang:checked")].map(x => x.value);
      if (reviewer && !languages.length) throw new Error("Cochez au moins une langue de compétence.");
      const competence = reviewer ? { competence_languages: languages } : {};
      const existing = LXADM.roles.find(r => r.user_id === userId && r.role === role);
      target.disabled = true;
      if (existing) {
        if (lxActive(existing) && !reviewer) throw new Error("Ce profil possède déjà ce rôle actif.");
        const update = await sb
          .from("lex_user_roles")
          .update(lxActive(existing) ? { ...competence, reason } : { ...competence, revoked_at: null, expires_at: null, reason })
          .eq("id", existing.id)
          .eq("commune_id", S.cid);
        if (update.error) throw update.error;
      } else {
        const insert = await sb.from("lex_user_roles").insert({
          commune_id: S.cid,
          user_id: userId,
          role,
          granted_by: S.uid,
          reason,
          ...competence
        });
        if (insert.error) throw insert.error;
      }
      LXADM.loaded = false;
      await lxLoad();
      return;
    }
    if (action === "revoke") {
      const row = LXADM.roles.find(r => r.id === target.dataset.id);
      if (!row || !lxActive(row)) return;
      if (row.user_id === S.uid && row.role === "lex_admin") {
        throw new Error("Le compte courant ne peut pas révoquer sa propre habilitation d'administrateur depuis cet écran.");
      }
      if (!window.confirm("Révoquer ce rôle ? L'affectation restera visible dans l'historique.")) return;
      target.disabled = true;
      const update = await sb
        .from("lex_user_roles")
        .update({ revoked_at: new Date().toISOString() })
        .eq("id", row.id)
        .eq("commune_id", S.cid);
      if (update.error) throw update.error;
      LXADM.loaded = false;
      await lxLoad();
      return;
    }
  } catch (error) {
    LXADM.error = error.message || "Opération impossible.";
    LXADM.loaded = false;
    render();
  }
});
document.addEventListener("input", event => {
  if (event.target && event.target.id === "lx-filter" && S.view === "sa_lex") {
    LXADM.filter = event.target.value || "";
    const active = document.activeElement;
    const start = active && active.selectionStart;
    render();
    const input = $("#lx-filter");
    if (input) {
      input.focus();
      if (start != null) input.setSelectionRange(start, start);
    }
  }
});
