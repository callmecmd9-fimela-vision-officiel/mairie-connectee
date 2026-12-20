// @ts-self-types="./agent.d.mts"
// Assistant de chat « agent » : outils appelés par l'IA (suivre, saisir, modifier une demande ; rendez-vous).
// Fonctions pures, sans Deno ni réseau : le client Supabase (`admin`) et l'appel au modèle sont INJECTÉS, donc testables avec Node.
// Sécurité (voir aussi la migration proposée supabase/proposed/20261220_assistant_chat_outils.sql) :
//  - tout passe par des fonctions SQL existantes ou proposées, réservées à service_role, qui vérifient elles-mêmes la commune ;
//  - suivre / modifier une demande exige le numéro de suivi ET le téléphone (même preuve que /suivi.html) ;
//  - une écriture n'est acceptée que si l'IA a déjà récapitulé (au moins un tour d'assistant) ET passe confirme = true ;
//  - au plus 2 écritures et 6 tours d'outils par message ; les résultats d'outils ne renvoient jamais téléphone, nom ni texte d'un dossier.
import { nettoyer } from "./lib.mjs";

export const MAX_TOURS = 6;
export const MAX_ECRITURES = 2;
const SERVICES = ["secretariat", "maire", "etat_civil", "technique", "finances"];
const LIBELLE_SERVICE = { secretariat: "Secrétariat", maire: "Maire (audience)", etat_civil: "État civil", technique: "Service technique", finances: "Finances" };

// Libellés citoyens des statuts de demande (le citoyen ne voit jamais les codes internes).
export const STATUTS = {
  nouvelle: "Reçue, en attente de prise en charge",
  orientee: "Orientée vers le bon service",
  en_cours: "En cours de traitement",
  a_valider: "En cours de validation",
  traitee: "Traitée",
  redirigee: "Redirigée vers un autre service",
  en_attente_pieces: "En attente de pièces complémentaires de votre part",
  rejetee: "Refusée (la mairie peut vous expliquer pourquoi)",
  cloturee: "Clôturée",
  acceptee: "Acceptée",
  pret_a_retirer: "Prête : vous pouvez venir la retirer"
};

const str = (d, t) => ({ type: "string", description: d, ...(t || {}) });
const CONFIRME = { type: "boolean", description: "true SEULEMENT après que le citoyen a explicitement répondu oui à ton récapitulatif." };

export const OUTILS = [
  {
    name: "suivre_demande",
    description:
      "Donne l'état d'une demande déposée. Exige le numéro de suivi (ex. FIM-2026-000123) ET le téléphone du dépôt. Lecture seule.",
    input_schema: {
      type: "object",
      properties: { numero_suivi: str("Numéro de suivi, format FIM-AAAA-NNNNNN"), telephone: str("Téléphone indiqué sur la demande") },
      required: ["numero_suivi", "telephone"]
    }
  },
  {
    name: "creer_demande",
    description:
      "Dépose une nouvelle demande pour une démarche de la liste officielle. À n'appeler qu'après récapitulatif et accord explicite du citoyen. Renvoie le numéro de suivi à lui donner.",
    input_schema: {
      type: "object",
      properties: {
        demarche: str("Titre EXACT de la démarche, tel qu'il figure dans la liste officielle"),
        nom: str("Nom complet du demandeur"),
        telephone: str("Téléphone du demandeur (9 chiffres au moins)"),
        message: str("Objet et précisions de la demande, 5 à 500 caractères, rédigés clairement à partir des mots du citoyen"),
        confirme: CONFIRME
      },
      required: ["demarche", "nom", "telephone", "message", "confirme"]
    }
  },
  {
    name: "modifier_demande",
    description:
      "Remplace le texte d'une demande déjà déposée, tant qu'elle n'est pas prise en charge (statut « Reçue »). Exige numéro de suivi ET téléphone. À n'appeler qu'après récapitulatif et accord explicite.",
    input_schema: {
      type: "object",
      properties: {
        numero_suivi: str("Numéro de suivi"),
        telephone: str("Téléphone du dépôt"),
        nouveau_message: str("Nouveau texte complet de la demande, 5 à 500 caractères"),
        confirme: CONFIRME
      },
      required: ["numero_suivi", "telephone", "nouveau_message", "confirme"]
    }
  },
  {
    name: "rdv_creneaux",
    description:
      "Liste les jours (sans date) ou les heures (avec date AAAA-MM-JJ) encore libres pour un rendez-vous avec un service. Lecture seule.",
    input_schema: {
      type: "object",
      properties: { service: { type: "string", enum: SERVICES }, date: str("Jour souhaité AAAA-MM-JJ (facultatif)") },
      required: ["service"]
    }
  },
  {
    name: "prendre_rdv",
    description: "Demande un rendez-vous (créneau libre uniquement). Après récapitulatif et accord explicite. La mairie confirme ensuite.",
    input_schema: {
      type: "object",
      properties: {
        service: { type: "string", enum: SERVICES },
        nom: str("Nom complet"),
        telephone: str("Téléphone"),
        motif: str("Motif, 5 à 500 caractères"),
        date: str("Jour AAAA-MM-JJ, pris dans rdv_creneaux"),
        heure: str("Heure HH:MM, prise dans rdv_creneaux"),
        confirme: CONFIRME
      },
      required: ["service", "nom", "telephone", "motif", "date", "heure", "confirme"]
    }
  },
  {
    name: "mes_rdv",
    description: "Liste les rendez-vous à venir (3 au plus) associés à un téléphone. Lecture seule.",
    input_schema: { type: "object", properties: { telephone: str("Téléphone utilisé pour la prise de rendez-vous") }, required: ["telephone"] }
  },
  {
    name: "annuler_rdv",
    description: "Annule un rendez-vous à venir. Exige le numéro de rendez-vous (RDV-…) ET le téléphone. Après accord explicite.",
    input_schema: {
      type: "object",
      properties: { numero: str("Numéro du rendez-vous, commence par RDV-"), telephone: str("Téléphone"), confirme: CONFIRME },
      required: ["numero", "telephone", "confirme"]
    }
  }
];
const ECRITURES = new Set(["creer_demande", "modifier_demande", "prendre_rdv", "annuler_rdv"]);

const chiffres = v => String(v ?? "").replace(/\D/g, "");
const telOk = v => chiffres(v).length >= 9 && chiffres(v).length <= 15 && /^[+()0-9 .-]{9,25}$/.test(String(v ?? "").trim());
const norm = v =>
  String(v ?? "")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
const dateOk = v => /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v + "T00:00:00Z"));
const heureOk = v => /^([01]\d|2[0-3]):[0-5]\d$/.test(v);
const NUM_SUIVI = /^FIM-\d{4}-\d{6}$/;

// Messages d'erreur donnés à l'IA (jamais l'erreur SQL brute). L'IA les reformule au citoyen.
const ERR = {
  contact: "Le téléphone est invalide (9 chiffres au moins).",
  nom: "Le nom est invalide ou manquant.",
  message: "Le texte doit faire entre 5 et 500 caractères.",
  motif: "Le motif doit faire entre 5 et 500 caractères.",
  demarche: "Cette démarche n'est pas disponible sur le portail.",
  limite: "Trop de demandes récentes avec ce numéro. Il faut patienter ou appeler la mairie.",
  commune: "Commune indisponible.",
  date: "Cette date n'est pas possible (il faut un jour futur, dans les 90 jours).",
  creneau: "Ce créneau n'est plus libre. Propose-en un autre avec rdv_creneaux.",
  planning: "Les rendez-vous ne sont pas ouverts dans cette commune. Oriente vers le téléphone de la mairie.",
  service: "Service inconnu."
};
const erreurSql = e => {
  const m = String((e && e.message) || "");
  for (const k of Object.keys(ERR)) if (m.includes(k)) return ERR[k];
  return "Action impossible pour le moment. Oriente le citoyen vers la mairie.";
};

/**
 * Exécute un outil. Retourne toujours un objet JSON-sérialisable ; jamais d'exception.
 * ctx = { admin, communeId, demarches:[{id,titre}], nbMessages, ecritures:{n}, compte }
 */
export async function executerOutil(nom, entree, ctx) {
  const a = entree && typeof entree === "object" ? entree : {};
  try {
    if (ECRITURES.has(nom)) {
      if (a.confirme !== true) return { ok: false, erreur: "Pas de confirmation explicite : récapitule puis demande « Confirmez-vous ? » avant d'appeler cet outil." };
      if (ctx.nbMessages < 3) return { ok: false, erreur: "Récapitule d'abord au citoyen et attends sa réponse avant toute écriture." };
      if (ctx.ecritures.n >= MAX_ECRITURES) return { ok: false, erreur: "Limite d'actions atteinte pour ce message." };
    }
    switch (nom) {
      case "suivre_demande": {
        const num = String(a.numero_suivi ?? "").trim().toUpperCase();
        if (!NUM_SUIVI.test(num) || !telOk(a.telephone)) return { ok: false, erreur: "Numéro de suivi (FIM-AAAA-NNNNNN) ou téléphone invalide : demande-les au citoyen." };
        const r = await ctx.admin.rpc("suivi_public", { p_num: num, p_tel: String(a.telephone) });
        if (r.error) return { ok: false, erreur: "Suivi momentanément indisponible. Oriente vers « Suivre ma demande »." };
        const d = (r.data || [])[0];
        if (!d) return { ok: true, trouve: false, info: "Aucun dossier ne correspond à ce couple numéro / téléphone. Ne dis pas lequel des deux est faux." };
        const o = { ok: true, trouve: true, numero_suivi: d.num_suivi, statut: STATUTS[d.statut] || "En traitement", modifiable: d.statut === "nouvelle" };
        if (d.date_maj) o.derniere_mise_a_jour = String(d.date_maj).slice(0, 10);
        if (d.lieu_retrait) o.lieu_retrait = nettoyer(d.lieu_retrait, 200);
        if (d.montant_du != null && Number(d.montant_du) > 0) o.montant_du_fcfa = Number(d.montant_du);
        return o;
      }
      case "creer_demande": {
        if (!telOk(a.telephone)) return { ok: false, erreur: ERR.contact };
        const cible = norm(a.demarche);
        const exact = ctx.demarches.filter(d => norm(d.titre) === cible);
        const partiel = exact.length ? exact : ctx.demarches.filter(d => cible.length >= 4 && (norm(d.titre).includes(cible) || cible.includes(norm(d.titre))));
        if (partiel.length !== 1)
          return { ok: false, erreur: partiel.length ? "Plusieurs démarches correspondent : demande au citoyen laquelle il veut." : ERR.demarche };
        ctx.ecritures.n++;
        const r = await ctx.admin.rpc("assistant_demande_creer", {
          p_commune: ctx.communeId, p_demarche: partiel[0].id, p_nom: nettoyer(a.nom, 120), p_contact: String(a.telephone), p_message: nettoyer(a.message, 500)
        });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        ctx.compte.creations++;
        return { ok: true, numero_suivi: r.data, demarche: nettoyer(partiel[0].titre, 120), info: "Demande déposée. Donne le numéro de suivi, rappelle de le noter avec le téléphone, et dis que la mairie la traitera." };
      }
      case "modifier_demande": {
        const num = String(a.numero_suivi ?? "").trim().toUpperCase();
        if (!NUM_SUIVI.test(num) || !telOk(a.telephone)) return { ok: false, erreur: "Numéro de suivi ou téléphone invalide." };
        ctx.ecritures.n++;
        const r = await ctx.admin.rpc("assistant_demande_modifier", {
          p_commune: ctx.communeId, p_num: num, p_tel: String(a.telephone), p_message: nettoyer(a.nouveau_message, 500)
        });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        if (r.data !== true)
          return { ok: true, modifie: false, info: "Modification impossible : soit le couple numéro / téléphone ne correspond à aucun dossier, soit la demande est déjà prise en charge. Dans ce cas, oriente vers la mairie." };
        ctx.compte.modifications++;
        return { ok: true, modifie: true, info: "Demande mise à jour ; la mairie en est informée." };
      }
      case "rdv_creneaux": {
        if (!SERVICES.includes(a.service)) return { ok: false, erreur: ERR.service };
        if (a.date) {
          if (!dateOk(a.date)) return { ok: false, erreur: ERR.date };
          const r = await ctx.admin.rpc("assistant_rdv_heures", { p_commune: ctx.communeId, p_service: a.service, p_date: a.date });
          if (r.error) return { ok: false, erreur: erreurSql(r.error) };
          return { ok: true, service: LIBELLE_SERVICE[a.service], date: a.date, heures_libres: (r.data || []).map(x => String(x.heure).slice(0, 5)) };
        }
        const r = await ctx.admin.rpc("assistant_rdv_dates", { p_commune: ctx.communeId, p_service: a.service });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        return { ok: true, service: LIBELLE_SERVICE[a.service], jours_libres: (r.data || []).map(x => String(x.jour).slice(0, 10)) };
      }
      case "prendre_rdv": {
        if (!SERVICES.includes(a.service) || !dateOk(a.date) || !heureOk(a.heure) || !telOk(a.telephone)) return { ok: false, erreur: "Service, date (AAAA-MM-JJ), heure (HH:MM) ou téléphone invalide." };
        ctx.ecritures.n++;
        const r = await ctx.admin.rpc("assistant_rdv_creer", {
          p_commune: ctx.communeId, p_service: a.service, p_nom: nettoyer(a.nom, 120), p_contact: String(a.telephone), p_motif: nettoyer(a.motif, 500), p_date: a.date, p_heure: a.heure
        });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        ctx.compte.rdv++;
        return { ok: true, numero_rdv: r.data, info: "Demande de rendez-vous enregistrée : la mairie doit la CONFIRMER. Ne dis pas que le rendez-vous est confirmé." };
      }
      case "mes_rdv": {
        if (!telOk(a.telephone)) return { ok: false, erreur: ERR.contact };
        const r = await ctx.admin.rpc("assistant_rdv_liste", { p_commune: ctx.communeId, p_contact: String(a.telephone) });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        return {
          ok: true,
          rendez_vous: (r.data || []).map(x => ({ numero: x.numero, service: LIBELLE_SERVICE[x.service] || x.service, jour: String(x.jour).slice(0, 10), heure: String(x.heure).slice(0, 5), statut: x.statut === "confirmee" ? "confirmé" : "en attente de confirmation" }))
        };
      }
      case "annuler_rdv": {
        if (!/^RDV-[0-9A-Fa-f]{32}$/.test(String(a.numero ?? "").trim()) || !telOk(a.telephone)) return { ok: false, erreur: "Numéro de rendez-vous (RDV-…) ou téléphone invalide." };
        ctx.ecritures.n++;
        const r = await ctx.admin.rpc("assistant_rdv_annuler", { p_commune: ctx.communeId, p_numero: String(a.numero).trim(), p_contact: String(a.telephone) });
        if (r.error) return { ok: false, erreur: erreurSql(r.error) };
        if (r.data === true) ctx.compte.annulations++;
        return r.data === true ? { ok: true, annule: true } : { ok: true, annule: false, info: "Aucun rendez-vous à venir ne correspond à ce numéro et ce téléphone." };
      }
      default:
        return { ok: false, erreur: "Outil inconnu." };
    }
  } catch (_e) {
    return { ok: false, erreur: "Action impossible pour le moment. Oriente le citoyen vers la mairie." };
  }
}

/**
 * Boucle d'agent. `appeler(messages)` appelle le modèle (avec OUTILS) et renvoie { stop_reason, content:[blocs] }.
 * Retourne { reponse, tours, compte }.
 */
export async function boucleAgent({ messages, appeler, ctx }) {
  const hist = messages.map(m => ({ role: m.role, content: m.content }));
  for (let tour = 0; tour < MAX_TOURS; tour++) {
    const rep = await appeler(hist);
    const blocs = Array.isArray(rep && rep.content) ? rep.content : [];
    const appels = blocs.filter(b => b && b.type === "tool_use");
    if (rep.stop_reason !== "tool_use" || !appels.length) {
      const texte = blocs.map(b => (b && b.type === "text" ? b.text || "" : "")).join("").trim();
      return { reponse: texte.slice(0, 2000), tours: tour + 1, compte: ctx.compte };
    }
    hist.push({ role: "assistant", content: blocs });
    const resultats = [];
    for (const c of appels) {
      const res = await executerOutil(c.name, c.input, ctx);
      resultats.push({ type: "tool_result", tool_use_id: c.id, content: JSON.stringify(res), ...(res.ok === false ? { is_error: true } : {}) });
    }
    hist.push({ role: "user", content: resultats });
  }
  return { reponse: "", tours: MAX_TOURS, compte: ctx.compte };
}

export const nouveauContexte = ({ admin, communeId, demarches, nbMessages }) => ({
  admin, communeId, demarches: demarches || [], nbMessages, ecritures: { n: 0 },
  compte: { creations: 0, modifications: 0, rdv: 0, annulations: 0 }
});
