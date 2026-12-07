// Textes de l'assistant en français (référence) et en wolof (VALIDÉ par Cheikhou Diop le 2026-12-06 ; relecture par un second locuteur toujours recommandée).
// Le wolof n'est servi que si la commune l'a activé (assistant_configs.wolof_actif, faux par défaut). Une clé absente en wolof retombe sur le français.
// Les textes juridiques (consentement, STOP) sont toujours envoyés AUSSI en français : la version française fait foi.
export type Lang = "fr" | "wo";
type Dict = Record<string, string>;

export const FR: Dict = {
  ref_invalide: "Référence invalide. Format attendu : FIM-AAAA-NNNNNN",
  ref_inconnue: "Aucune demande correspondante. Vérifiez la référence et le numéro utilisé.",
  stop: "C'est noté : vous ne recevrez plus d'alertes et votre numéro a été supprimé de notre liste d'alertes. Écrivez « menu » pour continuer à utiliser l'assistant.",
  consent:
    "🔔 Alertes de suivi\nLa mairie peut vous écrire sur WhatsApp quand le statut de votre demande change. " +
    "Pour cela, votre numéro est conservé (chiffré) jusqu'à la fin du suivi ou jusqu'à votre désabonnement. " +
    "Envoyez STOP à tout moment pour arrêter. Acceptez-vous ?",
  optin_ok: "Merci, c'est enregistré. Vous serez prévenu(e) des changements de statut. Envoyez STOP à tout moment pour arrêter.",
  optin_non: "D'accord, vous ne recevrez pas d'alertes. Écrivez « menu » pour continuer.",
  alertes_indispo: "Les alertes de suivi ne sont pas disponibles pour le moment.",
  alertes_deja: "Vous recevez déjà les alertes de suivi. Envoyez STOP pour les arrêter.",
  alertes_limite: "Impossible d'ajouter cette demande aux alertes (limite atteinte).",
  humain_non_texte: "Seuls les messages texte sont transmis à l'agent. Écrivez « menu » pour revenir au menu.",
  erreur: "Désolé, un incident technique empêche de traiter votre message. Merci de réessayer dans quelques minutes.",
  suivi_sans_numero:
    "Pour protéger vos données, le suivi d'une demande n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone avec la mairie." +
    " Contactez la mairie ou choisissez « Parler à un agent ».",
  suivi_ok: "C'est fait : vous serez prévenu(e) des changements de cette demande. Envoyez STOP pour arrêter.",
  suivi_trop: "Trop de tentatives. Réessayez plus tard ou contactez la mairie.",
  suivi_ref_q: "Envoyez votre numéro de référence (ex. FIM-2026-000123).",
  suivi_alerte_q: "Souhaitez-vous être prévenu(e) quand le statut de cette demande change ?",
  rdv_sans_numero:
    "Pour réserver un rendez-vous, la mairie doit pouvoir vous joindre : cette fonction n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone." +
    " Contactez la mairie ou choisissez « Parler à un agent ».",
  rdv_indispo: "La prise de rendez-vous en ligne n'est pas disponible pour le moment. Contactez la mairie.",
  rdv_aucun_creneau: "Aucun créneau n'est libre dans les trois prochaines semaines pour ce service. Contactez la mairie.",
  rdv_trop: "Trop de tentatives de rendez-vous. Réessayez plus tard ou contactez la mairie.",
  rdv_quel_service: "Rendez-vous en mairie : pour quel service ?",
  rdv_quel_jour: "Rendez-vous {service} : quel jour ?",
  rdv_quelle_heure: "{date} : quelle heure ?",
  rdv_aucun_a_venir: "Vous n'avez aucun rendez-vous à venir.",
  rdv_liste_titre: "Vos rendez-vous à venir. Choisissez-en un pour l'annuler.",
  rdv_desc: "{service} · {statut} · annuler",
  rdv_statut_confirme: "confirmé",
  rdv_statut_attente: "en attente",
  rdv_annule_ok: "C'est fait : votre rendez-vous est annulé. La mairie en est informée.",
  rdv_annule_ko: "Ce rendez-vous est introuvable ou déjà annulé.",
  rdv_choisir_heure: "Choisissez une heure dans la liste, ou écrivez « menu ».",
  rdv_nom_q: "Quel est votre nom complet ?",
  rdv_nom_err: "Écrivez votre nom complet (2 à 120 caractères).",
  rdv_motif_q: "En quelques mots, quel est l'objet de votre visite ?",
  rdv_motif_err: "Décrivez l'objet de votre visite en quelques mots (5 à 300 caractères).",
  rdv_confirm:
    "Confirmez-vous cette demande ?\n{service} · {date} à {heure}\nNom : {nom}\nObjet : {motif}\n" +
    "Ces informations et votre numéro sont transmis à la mairie pour ce seul rendez-vous. La mairie confirmera ensuite le créneau.",
  rdv_non_envoye: "D'accord, aucune demande n'a été envoyée. Écrivez « menu » pour continuer.",
  rdv_appuyez: "Appuyez sur « Confirmer » ou « Annuler », ou écrivez « menu ».",
  rdv_enregistre:
    "Votre demande de rendez-vous est enregistrée : {service}, {date} à {heure}.\nRéférence : {numero}\n" +
    "Elle est en attente : la mairie la confirmera. Vous pouvez la retrouver ou l'annuler depuis « Rendez-vous » > « Mes rendez-vous ».",
  rdv_pris: "Ce créneau vient d'être pris. Choisissez-en un autre.",
  rdv_limite: "Vous avez déjà trois demandes de rendez-vous en attente. Attendez la réponse de la mairie ou annulez-en une.",
  dem_sans_numero:
    "Pour démarrer une demande, la mairie doit pouvoir vous joindre et vérifier que la demande est bien la vôtre : cette fonction n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone." +
    " Contactez la mairie ou choisissez « Parler à un agent ».",
  dem_indispo: "Le démarrage de demande en ligne n'est pas disponible pour le moment. Contactez la mairie.",
  dem_quelle: "Quelle démarche souhaitez-vous démarrer ?",
  dem_pieces: "Pièces à fournir : {v}",
  dem_delai: "Délai : {v}",
  dem_frais: "Frais : {v}",
  dem_nom_q: "Pour démarrer « {titre} », quel est votre nom complet ?",
  dem_msg_q: "Décrivez votre demande en quelques mots (5 à 500 caractères).",
  dem_msg_err: "Décrivez votre demande en quelques mots (5 à 500 caractères).",
  dem_confirm:
    "Confirmez-vous cette demande ?\n{titre}\nNom : {nom}\nMessage : {message}\n" +
    "Ces informations et votre numéro sont transmis à la mairie pour traiter cette demande.",
  dem_non_envoye: "D'accord, aucune demande n'a été envoyée. Écrivez « menu » pour continuer.",
  dem_enregistree:
    "Votre demande est enregistrée.\nNuméro de suivi : {numero}\nConservez-le : il vous permet de suivre la demande ici (« Suivi de demande »). " +
    "Les pièces à fournir sont à apporter à la mairie.",
  dem_trop: "Trop de tentatives de demande. Réessayez plus tard ou contactez la mairie.",
  dem_limite: "Vous avez déjà envoyé cinq demandes cette heure-ci. Réessayez plus tard ou contactez la mairie.",
  btn_suite: "Suite ▶",
  tax_sans_numero:
    "Pour protéger vos données, la consultation de vos taxes n'est possible que depuis un compte WhatsApp qui partage son numéro de téléphone avec la mairie." +
    " Contactez la mairie ou choisissez « Parler à un agent ».",
  tax_aucune:
    "Aucune taxe à payer n'est enregistrée pour ce numéro. Le numéro doit être celui déclaré à la mairie ; en cas d'erreur, contactez la mairie.",
  tax_titre: "Taxes à payer pour ce numéro :",
  tax_ligne: "• {libelle} {annee} : {montant} {devise} ({statut})",
  tax_statut_emise: "à payer",
  tax_statut_attente: "paiement en cours",
  tax_total: "Total : {total} {devise}",
  tax_pied: "Information à titre indicatif. Pour payer, présentez-vous à la mairie.",
  tax_trop: "Trop de consultations. Réessayez dans une heure ou passez à la mairie.",
  tax_indispo: "La consultation des taxes n'est pas disponible pour le moment. Contactez la mairie.",
  svc_secretariat: "Secrétariat",
  svc_etat_civil: "État civil",
  svc_maire: "Maire",
  svc_technique: "Services techniques",
  svc_finances: "Finances",
  btn_oui: "Oui, j'accepte",
  btn_non: "Non merci",
  btn_choisir: "Choisir",
  btn_retour: "↩ Retour",
  btn_menu_principal: "↩ Menu principal",
  btn_menu: "Menu principal",
  btn_confirmer: "Confirmer",
  btn_annuler: "Annuler",
  btn_prevenir: "🔔 Me prévenir",
  btn_mes_rdv: "Mes rendez-vous",
  btn_fr: "Français",
  btn_wo: "Wolof",
  menu_vide: "Cette rubrique est vide pour le moment.",
  horaires_non: "Horaires non renseignés.",
  tarifs_non: "Tarifs non renseignés.",
  humain_intro:
    "Un agent de la mairie vous répondra ici, selon sa disponibilité. Écrivez votre message maintenant : il sera lu par la mairie et conservé 30 jours après la fin de l'échange. " +
    "Écrivez « menu » pour revenir au menu, STOP pour tout effacer.{urgent}",
  humain_urgent: " Urgent : {tel}.",
  lang_choix: "Choisissez votre langue / Tànnal sa làkk",
  lang_fr: "C'est noté : l'assistant vous répond en français.",
  lang_wo: "C'est noté : l'assistant vous répond en wolof."
};

// Wolof validé le 2026-12-06 (propriétaire). Toute nouvelle phrase ajoutée ici doit être validée avant publication. Les libellés repris du glossaire déjà validé de js/i18n.js sont : « Dellu » (retour), « Menu bu mag bi ».
export const WO: Dict = {
  ref_invalide: "Nimero bi baaxul. Ni mu war : FIM-AAAA-NNNNNN",
  ref_inconnue: "Gisunu laaj bu ko jëm. Seetaat nimero bi ak telefon bi nga jëfandikoo.",
  stop: "Baax na : doo jot yëgle yi te ñu far sa nimero ci limu yëgle yi. Bindal « menu » ngir kontine.",
  consent:
    "🔔 Yëgle yu topp laaj. Mairie bi mën na la bind ci WhatsApp bu statut bu sa laaj soppeekoo. " +
    "Sa nimero dees ko denc (ñu sutura ko) ba topp bi jeex walla ba nga bàyyi. Yónnee STOP saa su ne ngir taxawal. Nangu nga ?",
  optin_ok: "Jërejëf, ñu denc na ko. Dinga jot yëgle bu statut bi soppeekoo. Bindal STOP ngir taxawal.",
  optin_non: "Waaw, doo jot yëgle. Bindal « menu » ngir kontine.",
  alertes_indispo: "Yëgle yi duñu jariñ léegi.",
  alertes_deja: "Yëgle yi yaa ngi leen di jot ba noppi. Bindal STOP ngir taxawal.",
  alertes_limite: "Mënuma yokk laaj bi ci yëgle yi (limit bi egg na).",
  humain_non_texte: "Bataaxal rekk lañu jëlal agent bi. Bindal « menu » ngir dellu ci menu bi.",
  erreur: "Baal ma, am na jafe-jafe ci sistem bi. Jéemaatal ci ay simili yu néew.",
  suivi_sans_numero: "Ngir aar sa xibaar, toppu laaj mënees ko def rekk ci WhatsApp bu joxe mairie bi sa nimero telefon. Woo mairie bi walla tànn « Wax ak agent ».",
  suivi_ok: "Baax na : dinga jot yëgle ci laaj bii. Bindal STOP ngir taxawal.",
  suivi_trop: "Jéem nga ñaar-ñaar. Jéemaatal ci tey walla woo mairie bi.",
  suivi_ref_q: "Yónnee ma nimero toppandoo bi (misaal FIM-2026-000123).",
  suivi_alerte_q: "Ndax bëgg nga ñu yëgal la bu laaj bii soppeekoo ?",
  rdv_sans_numero: "Ngir sàkku rendez-vous, mairie bi war na la jokkoo : mooy tax mënees ko def rekk ci WhatsApp bu joxe sa nimero telefon. Woo mairie bi walla tànn « Wax ak agent ».",
  rdv_indispo: "Sàkku rendez-vous ci internet jariñul léegi. Woo mairie bi.",
  rdv_aucun_creneau: "Amul waxtu bu ne ci ñetti ayubés yu ñëw ngir sarwiis bii. Woo mairie bi.",
  rdv_trop: "Jéem nga lool ngir rendez-vous. Jéemaatal ci tey walla woo mairie bi.",
  rdv_quel_service: "Rendez-vous ci mairie : ci ban sarwiis ?",
  rdv_quel_jour: "Rendez-vous {service} : ban bés ?",
  rdv_quelle_heure: "{date} : ban waxtu ?",
  rdv_aucun_a_venir: "Amoo rendez-vous bu ñëw.",
  rdv_liste_titre: "Say rendez-vous yu ñëw. Tànnal benn ngir neenal ko.",
  rdv_desc: "{service} · {statut} · neenal",
  rdv_statut_confirme: "wóor na",
  rdv_statut_attente: "mi ngi xaar",
  rdv_annule_ok: "Baax na : sa rendez-vous neenal nañu ko. Mairie bi xam na ko.",
  rdv_annule_ko: "Rendez-vous bii gisuñu ko walla neenal nañu ko ba noppi.",
  rdv_choisir_heure: "Tànnal ab waxtu ci limu bi, walla bindal « menu ».",
  rdv_nom_q: "Naka la sa tur bu mat?",
  rdv_nom_err: "Bindal sa tur bu mat (2 ba 120 araf).",
  rdv_motif_q: "Ci ay baat, lu tax nga di ñëw ?",
  rdv_motif_err: "Wax ci ay baat lu tax nga di ñëw (5 ba 300 araf).",
  rdv_confirm:
    "Ndax wóor na la ?\n{service} · {date} ci {heure}\nTur : {nom}\nLi tax : {motif}\n" +
    "Xibaar yooyu ak sa nimero dinañu leen yónnee mairie bi ngir rendez-vous bii rekk. Mairie bi dina wóorlu waxtu bi.",
  rdv_non_envoye: "Waaw, amul laaj bu ñu yónnee. Bindal « menu » ngir kontine.",
  rdv_appuyez: "Bësal « Wóor na » walla « Bàyyi », walla bindal « menu ».",
  rdv_enregistre:
    "Ñu denc na sa laaj ngir rendez-vous : {service}, {date} ci {heure}.\nNimero : {numero}\n" +
    "Mi ngi xaar : mairie bi dina ko wóorlu. Mën nga ko gis walla neenal ko ci « Rendez-vous » > « Samay rendez-vous ».",
  rdv_pris: "Waxtu boobu ñu jël na ko. Tànnal beneen.",
  rdv_limite: "Am nga ñetti laaj ngir rendez-vous yu di xaar. Xaar tontu mairie bi walla neenal benn.",
  dem_sans_numero: "Ngir tambali laaj, mairie bi war na la jokkoo te seet ne yaa ko moom : mooy tax mënees ko def rekk ci WhatsApp bu joxe sa nimero telefon. Woo mairie bi walla tànn « Wax ak agent ».",
  dem_indispo: "Tambali laaj ci internet jariñul léegi. Woo mairie bi.",
  dem_quelle: "Ban yoon nga bëgg a tambali ?",
  dem_pieces: "Dokimaa yi ñuy laaj : {v}",
  dem_delai: "Waxtu bi : {v}",
  dem_frais: "Njëg : {v}",
  dem_nom_q: "Ngir tambali « {titre} », naka la sa tur bu mat ?",
  dem_msg_q: "Wax ci ay baat sa laaj (5 ba 500 araf).",
  dem_msg_err: "Wax ci ay baat sa laaj (5 ba 500 araf).",
  dem_confirm:
    "Ndax wóor na la laaj bii ?\n{titre}\nTur : {nom}\nBataaxal : {message}\n" +
    "Xibaar yooyu ak sa nimero dinañu leen yónnee mairie bi ngir toppatoo laaj bii.",
  dem_non_envoye: "Waaw, amul laaj bu ñu yónnee. Bindal « menu » ngir kontine.",
  dem_enregistree:
    "Ñu denc na sa laaj.\nNimero toppandoo : {numero}\nTax ko denc : mooy tax nga ko mën a topp fii (« Topp laaj »). " +
    "Dokimaa yi ñuy laaj, indil leen ci mairie bi.",
  dem_trop: "Jéem nga lool ngir laaj. Jéemaatal ci tey walla woo mairie bi.",
  dem_limite: "Yónnee nga juróom laaj ci waxtu wii. Jéemaatal ci tey walla woo mairie bi.",
  btn_suite: "Ginnaaw ▶",
  btn_oui: "Waaw, nangu naa",
  btn_non: "Déedéet, jërejëf",
  btn_choisir: "Tànn",
  btn_retour: "← Dellu",
  btn_menu_principal: "← Menu bu mag bi",
  btn_menu: "Menu bu mag bi",
  btn_confirmer: "Wóor na",
  btn_annuler: "Bàyyi",
  btn_prevenir: "🔔 Xamal ma",
  btn_mes_rdv: "Samay rendez-vous",
  menu_vide: "Menu bii amul dara léegi.",
  horaires_non: "Waxtu yi duñu bind.",
  tarifs_non: "Njëg yi duñu bind.",
  humain_intro:
    "Agent bu mairie bi dina la tontu fii, bu amee jàmm. Bindal sa bataaxal léegi : mairie bi dina ko jàng te dina ko denc 30 fan ginnaaw bu waxtaan wi jeexee. " +
    "Bindal « menu » ngir dellu ci menu bi, STOP ngir far lépp.{urgent}",
  humain_urgent: " Ña ngi yàgg : {tel}.",
  lang_fr: "Baax na : dinaa tontu ci tubaab (français).",
  lang_wo: "Baax na : dinaa tontu ci wolof."
};

export function tr(lang: Lang, key: string, vars?: Record<string, string>): string {
  let s = (lang === "wo" ? WO[key] : undefined) ?? FR[key] ?? key;
  if (vars) for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(v);
  return s;
}

// Texte juridique : en wolof, la version française est ajoutée (elle fait foi)
export function trJuridique(lang: Lang, key: string): string {
  return lang === "wo" && WO[key] ? `${WO[key]}\n\n${FR[key]}` : FR[key];
}
