// Faits : sources officielles de la commune (démarches, tarifs, indicateurs) puis fiches kb_* publiées.
// Aucune valeur n'est reformulée : « valeur » est le texte exact de la source.
import { fold } from "../nlu/normalize.mjs";

// Phase C (conservé tel quel : testé par mairie-ai-nlu).
export function chercherFaits() {
  return { faits: [], source: "aucune" };
}

const txt = (v) => (v === null || v === undefined || String(v).trim() === "" ? null : String(v).trim());
const cle = (s) => fold(s).replace(/ /g, "-");

// Transforme les lignes de base en faits. Une valeur vide n'est jamais un fait.
export function construireFaits({ demarches = [], tarifs = [], indicateurs = null, kb = [] } = {}) {
  const faits = [];
  for (const d of demarches) {
    const sujet = txt(d.titre);
    if (!sujet) continue;
    faits.push({ id: `demarche:${cle(sujet)}`, type: "demarche", sujet, valeur: sujet, source: { origine: "demarches", libelle: "Démarches de la commune" } });
    for (const [type, champ, libelle] of [["tarif", "frais", "Démarches : frais"], ["delai", "delai", "Démarches : délai"], ["pieces", "pieces", "Démarches : pièces"]]) {
      const valeur = txt(d[champ]);
      if (valeur) faits.push({ id: `demarche:${cle(sujet)}:${type}`, type, sujet, valeur, source: { origine: "demarches", libelle } });
    }
    const cond = txt(d.conditions);
    if (cond) faits.push({ id: `demarche:${cle(sujet)}:conditions`, type: "conditions", sujet, valeur: cond, source: { origine: "demarches", libelle: "Démarches : conditions" } });
  }
  for (const t of tarifs) {
    const sujet = txt(t.type_service);
    const montant = t.montant === null || t.montant === undefined ? null : Number(t.montant);
    if (!sujet || montant === null || !Number.isFinite(montant)) continue;
    faits.push({ id: `tarif:${cle(sujet)}`, type: "tarif", sujet, valeur: `${montant} FCFA`, source: { origine: "tarifs_demarches", libelle: "Tarifs communaux" } });
  }
  if (indicateurs) {
    const h = txt(indicateurs.horaires);
    if (h) faits.push({ id: "indicateurs:horaires", type: "horaires", sujet: "mairie", valeur: h, source: { origine: "indicateurs", libelle: "Informations de la mairie" } });
    for (const [champ, col, etiquette] of [["tel", "contact_tel", "téléphone"], ["adresse", "contact_adresse", "adresse"], ["courriel", "contact_email", "courriel"]]) {
      const v = txt(indicateurs[col]);
      if (v) faits.push({ id: `indicateurs:contact:${champ}`, type: "contact", champ, sujet: "mairie", valeur: `${etiquette} ${v}`, source: { origine: "indicateurs", libelle: "Informations de la mairie" } });
    }
  }
  for (const k of kb) {
    if (!txt(k.title) || !txt(k.body)) continue;
    faits.push({
      id: `kb:${k.article_id}`, type: "kb", sujet: k.title, valeur: k.body, score: k.score,
      valide_du: k.valid_from ?? null, valide_au: k.valid_to ?? null,
      source: { origine: "kb", libelle: k.source_label ?? "Base de connaissances de la commune" },
    });
  }
  return faits;
}

// Lecture en base (client service_role fourni par l'appelant). Une source en panne n'empêche pas les autres.
export async function rechercherFaits(admin, { communeId, query, language = "fr" }) {
  const lire = async (p) => {
    try {
      const r = await p;
      return r?.error ? null : r?.data ?? null;
    } catch {
      return null;
    }
  };
  const [demarches, tarifs, indicateurs, kb] = await Promise.all([
    lire(admin.from("demarches").select("titre,frais,delai,pieces,conditions").eq("commune_id", communeId).eq("actif", true).limit(80)),
    lire(admin.from("tarifs_demarches").select("type_service,montant").eq("commune_id", communeId).limit(80)),
    lire(admin.from("indicateurs").select("horaires,contact_tel,contact_adresse,contact_email").eq("commune_id", communeId).maybeSingle()),
    lire(admin.rpc("kb_search", { p_commune_id: communeId, p_query: String(query ?? "").slice(0, 300), p_language: language, p_limit: 5 })),
  ]);
  const sources_en_echec = [demarches, tarifs, indicateurs, kb].filter((x) => x === null).length;
  return { faits: construireFaits({ demarches: demarches ?? [], tarifs: tarifs ?? [], indicateurs, kb: kb ?? [] }), sources_en_echec };
}
