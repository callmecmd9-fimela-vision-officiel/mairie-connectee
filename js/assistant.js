// Onglet « Assistant » de l'interface mairie (JS vanilla, sans build, sans librairie)
// Usage : window.AssistantAdmin.mount(containerElement, supabaseClient)
// L'accès à l'onglet doit être contrôlé par can() dans js/core.js ; le RLS protège les données côté base.
(function () {
  "use strict";

  const CFG_COLUMNS =
    "commune_id,actif,wa_phone_number_id,wa_waba_id,nom_assistant,message_accueil,message_fallback,horaires,contact_tel,session_ttl_minutes,wolof_actif,message_accueil_wo,horaires_wo";

  const ACTIONS = {
    MENU: "Sous-menu",
    REPONSE: "Réponse fixe",
    SUIVI_DEMANDE: "Suivi de demande",
    HORAIRES: "Horaires",
    CONTACT: "Contact",
    TARIFS: "Tarifs des démarches",
    HUMAIN: "Parler à un agent",
    RDV: "Prise de rendez-vous",
    DEMANDE: "Démarrer une demande",
    TAXES: "Mes taxes à payer (consultation)",
    NOTIFICATIONS: "Alertes de suivi (consentement)"
  };

  // Libellés des statuts de modèle Meta
  const STATUTS_MODELE = {
    APPROVED: "Approuvé",
    PENDING: "En attente de validation Meta",
    REJECTED: "Refusé",
    PAUSED: "En pause",
    DISABLED: "Désactivé",
    IN_APPEAL: "En appel"
  };
  const ERREURS_NOTIF = {
    modele_non_approuve: "Le modèle principal n'est pas encore approuvé par Meta : actualisez les statuts.",
    chiffrement_non_configure: "Le chiffrement des numéros n'est pas configuré côté serveur.",
    waba_manquant: "Renseignez l'identifiant du compte WhatsApp Business dans la connexion.",
    token_manquant: "Enregistrez d'abord la connexion."
  };

  // Limites WhatsApp pour une liste interactive : 10 lignes ; dans un sous-menu, 1 ligne est réservée au bouton « Retour » (code 0)
  const MAX_RACINE = 10;
  const MAX_SOUS_MENU = 9;
  const CODE_RETOUR = "0";

  // Construit un élément DOM sans innerHTML (aucun risque d'injection)
  function el(tag, attrs, children) {
    const node = document.createElement(tag);
    Object.entries(attrs || {}).forEach(([k, v]) => {
      if (k === "class") node.className = v;
      else if (k === "text") node.textContent = v;
      else if (k.startsWith("on")) node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, v);
    });
    (children || []).forEach(c => c && node.appendChild(c));
    return node;
  }

  function field(label, input) {
    return el("label", { class: "asst-field" }, [el("span", { text: label }), input]);
  }

  async function mount(root, sb) {
    root.textContent = "";
    const msg = el("p", { class: "asst-msg", role: "status" });
    const show = (text, ok) => {
      msg.textContent = text;
      msg.className = "asst-msg " + (ok ? "asst-ok" : "asst-err");
    };
    const call = async body => {
      const { data, error } = await sb.functions.invoke("assistant-admin", { body });
      if (error) {
        let code = "erreur";
        try {
          code = (await error.context.json()).error || code;
        } catch (_) {
          /* corps non JSON */
        }
        throw new Error(code);
      }
      return data;
    };

    const ERREURS_AGENT = {
      fenetre_24h_expiree:
        "Plus de 24 h depuis le dernier message du citoyen : WhatsApp n'autorise plus de réponse libre. Contactez-le par un autre moyen.",
      deja_pris_en_charge: "Cette demande est déjà prise en charge par un autre agent.",
      token_manquant: "La connexion WhatsApp de la commune n'est pas configurée.",
      token_invalide: "Le token WhatsApp est refusé par Meta : prévenez l'administrateur.",
      envoi_echoue: "L'envoi a échoué, réessayez.",
      demande_introuvable_ou_close: "Cette demande est déjà clôturée."
    };
    const STATUTS_AGENT = { en_attente: "En attente", pris_en_charge: "Prise en charge" };

    let agentsTimer = null;

    // --- Demandes d'agent : visibles par les rôles agents (RLS), actions via assistant-admin ---
    async function agentsSection() {
      const sec = el("section", {}, [el("h3", { text: "Demandes d'agent" })]);
      const { data: list, error } = await sb
        .from("assistant_handoffs")
        .select("id,statut,derniere_entree,created_at")
        .neq("statut", "clos")
        .order("created_at", { ascending: true });
      if (error) {
        sec.appendChild(el("p", { class: "asst-hint", text: "Demandes d'agent indisponibles." }));
        return sec;
      }
      sec.appendChild(el("button", { type: "button", text: "Actualiser", onclick: () => render() }));
      // Vérification légère toutes les 30 s : on prévient sans recharger (pour ne pas effacer une réponse en cours de saisie)
      const signature = async () => {
        const [a, b] = await Promise.all([
          sb.from("assistant_handoffs").select("id", { count: "exact", head: true }).neq("statut", "clos"),
          sb.from("assistant_handoff_messages").select("id", { count: "exact", head: true })
        ]);
        return `${a.count}:${b.count}`;
      };
      const base = await signature();
      const alerte = el("p", {
        class: "asst-err",
        role: "alert",
        text: "Nouveaux messages ou nouvelles demandes : cliquez sur « Actualiser »."
      });
      alerte.hidden = true;
      sec.appendChild(alerte);
      if (agentsTimer) clearInterval(agentsTimer);
      agentsTimer = setInterval(async () => {
        if (!root.isConnected) return clearInterval(agentsTimer);
        try {
          if ((await signature()) !== base) alerte.hidden = false;
        } catch (_) {
          /* réseau : on réessaiera */
        }
      }, 30000);
      if (!list.length) {
        sec.appendChild(el("p", { class: "asst-hint", text: "Aucune demande en cours." }));
        return sec;
      }
      const { data: msgs } = await sb
        .from("assistant_handoff_messages")
        .select("handoff_id,direction,contenu,created_at")
        .in(
          "handoff_id",
          list.map(h => h.id)
        )
        .order("created_at", { ascending: true });
      const act = async (body, ok) => {
        try {
          await call(body);
          show(ok, true);
          await render();
        } catch (e) {
          show(ERREURS_AGENT[e.message] || "Échec : " + e.message, false);
        }
      };
      list.forEach(h => {
        const fenetreOk = Date.now() - new Date(h.derniere_entree).getTime() < 23 * 3600e3;
        const fil = el("ul", { class: "asst-fil" });
        (msgs || [])
          .filter(m => m.handoff_id === h.id)
          .forEach(m => fil.appendChild(el("li", { text: (m.direction === "in" ? "Citoyen : " : "Agent : ") + m.contenu })));
        if (!fil.childNodes.length) fil.appendChild(el("li", { class: "asst-hint", text: "(aucun message pour le moment)" }));
        const texte = el("textarea", {
          rows: "2",
          maxlength: "1000",
          placeholder: "Votre réponse",
          ...(fenetreOk ? {} : { disabled: "disabled" })
        });
        const requestId = crypto.randomUUID(); // un identifiant par réponse composée : un double appui n'envoie qu'un message
        sec.appendChild(
          el("div", { class: "asst-handoff" }, [
            el("strong", { text: `${STATUTS_AGENT[h.statut] || h.statut} - ${new Date(h.created_at).toLocaleString("fr-FR")}` }),
            fil,
            fenetreOk ? null : el("p", { class: "asst-err", text: ERREURS_AGENT.fenetre_24h_expiree }),
            texte,
            h.statut === "en_attente"
              ? el("button", {
                  type: "button",
                  text: "Prendre en charge",
                  onclick: () => act({ action: "handoff_take", handoff_id: h.id }, "Demande prise en charge.")
                })
              : null,
            el("button", {
              type: "button",
              text: "Envoyer",
              ...(fenetreOk ? {} : { disabled: "disabled" }),
              onclick: () => {
                if (!texte.value.trim()) return show("Écrivez une réponse.", false);
                act({ action: "handoff_reply", handoff_id: h.id, texte: texte.value, request_id: requestId }, "Réponse envoyée.");
              }
            }),
            el("button", {
              type: "button",
              text: "Clore",
              onclick: () => act({ action: "handoff_close", handoff_id: h.id }, "Demande clôturée.")
            })
          ])
        );
      });
      return sec;
    }

    // --- Statistiques sur 30 jours (agrégats, aucune donnée personnelle) ---
    async function statsSection() {
      const sec = el("section", {}, [el("h3", { text: "Statistiques (30 jours)" })]);
      const { data: st, error } = await sb.rpc("assistant_stats", { p_jours: 30 });
      if (error || !st) {
        sec.appendChild(el("p", { class: "asst-hint", text: "Statistiques indisponibles." }));
        return sec;
      }
      const pct = st.messages ? Math.round((100 * st.non_compris) / st.messages) : 0;
      const ul = el("ul", {}, [
        el("li", { text: `Messages reçus : ${st.messages}` }),
        el("li", { text: `Conversations : ${st.conversations}` }),
        el("li", { text: `Messages non compris : ${st.non_compris} (${pct} %)` }),
        el("li", { text: `Messages en échec : ${st.echecs}` }),
        el("li", { text: `Demandes d'agent : ${st.demandes_agent}` })
      ]);
      sec.appendChild(ul);
      const top = Object.entries(st.par_action || {})
        .sort((a, b) => b[1] - a[1])
        .slice(0, 5);
      if (top.length) {
        sec.appendChild(el("p", { class: "asst-hint", text: "Actions les plus utilisées" }));
        sec.appendChild(
          el(
            "ul",
            {},
            top.map(([k, v]) => el("li", { text: `${ACTIONS[k] || k} : ${v}` }))
          )
        );
      }
      if (pct >= 20)
        sec.appendChild(
          el("p", {
            class: "asst-hint",
            text: "Plus d'un message sur cinq n'est pas compris : ajoutez des rubriques ou des réponses fixes au menu."
          })
        );
      return sec;
    }

    async function render() {
      let status = null;
      try {
        status = await call({ action: "status" });
      } catch (e) {
        // Rôle « agent » sans droit de configuration : seule la section des demandes est affichée
        if (e.message !== "role_non_autorise") throw e;
      }
      root.textContent = "";
      root.appendChild(el("h2", { text: "Assistant virtuel WhatsApp" }));
      root.appendChild(msg);
      if (!status) return root.appendChild(await agentsSection());
      const cfgRes = await sb.from("assistant_configs").select(CFG_COLUMNS).maybeSingle();
      const cfg = cfgRes.data;

      // --- Bandeau : citoyens restés sans réponse (messages en échec sur 24 h) ---
      if (status.echecs_24h > 0) {
        root.appendChild(
          el("p", {
            class: "asst-err",
            role: "alert",
            text: `${status.echecs_24h} message(s) de citoyens n'ont pas reçu de réponse ces dernières 24 h. Vérifiez la connexion (token) et les alertes ci-dessous.`
          })
        );
      }

      // --- Alertes récentes (codes techniques, sans données personnelles) ---
      const { data: alertes } = await sb
        .from("assistant_erreurs")
        .select("code,created_at")
        .order("created_at", { ascending: false })
        .limit(5);
      if (alertes && alertes.length) {
        const ul = el("ul", { class: "asst-alertes" });
        alertes.forEach(a => ul.appendChild(el("li", { text: `${new Date(a.created_at).toLocaleString("fr-FR")} - ${a.code}` })));
        root.appendChild(el("section", {}, [el("h3", { text: "Alertes récentes" }), ul]));
      }

      // --- Connexion WhatsApp ---
      const phone = el("input", { type: "text", inputmode: "numeric", value: status.phone_number_id || "", autocomplete: "off" });
      const waba = el("input", { type: "text", value: (cfg && cfg.wa_waba_id) || "", autocomplete: "off" });
      const token = el("input", {
        type: "password",
        autocomplete: "new-password",
        placeholder: status.token_present ? "Token enregistré (laisser vide pour conserver)" : ""
      });
      const saveConn = el("button", {
        type: "button",
        text: "Enregistrer et vérifier",
        onclick: async () => {
          if (!token.value) return show("Saisissez le token pour enregistrer la connexion.", false);
          try {
            await call({ action: "set_token", token: token.value, wa_phone_number_id: phone.value, wa_waba_id: waba.value || null });
            token.value = "";
            show("Connexion vérifiée et enregistrée.", true);
            await render();
          } catch (e) {
            show(
              e.message === "non_autorise_par_editeur"
                ? "Le service n'est pas encore ouvert pour votre commune : contactez l'éditeur de la plateforme."
                : "Échec : " + e.message,
              false
            );
          }
        }
      });
      root.appendChild(
        el("section", {}, [
          el("h3", { text: "Connexion" }),
          field("Identifiant du numéro (phone_number_id)", phone),
          field("Identifiant du compte WhatsApp Business", waba),
          field("Token d'accès permanent", token),
          saveConn
        ])
      );

      // --- Activation ---
      const toggle = el("input", { type: "checkbox" });
      toggle.checked = !!status.actif;
      toggle.addEventListener("change", async () => {
        try {
          await call({ action: "set_actif", actif: toggle.checked });
          show(toggle.checked ? "Assistant activé." : "Assistant désactivé.", true);
        } catch (e) {
          toggle.checked = !toggle.checked;
          show(e.message === "token_manquant" ? "Enregistrez d'abord la connexion." : "Échec : " + e.message, false);
        }
      });
      root.appendChild(el("section", {}, [el("label", {}, [toggle, el("span", { text: " Assistant actif" })])]));

      root.appendChild(await agentsSection());
      root.appendChild(await statsSection());

      if (!cfg) return root.appendChild(el("p", { text: "Enregistrez la connexion pour configurer les messages et le menu." }));

      // --- Alertes de suivi (notifications) ---
      const nt = status.notifications || { modeles: [] };
      const modeles = nt.modeles || [];
      const principal = modeles.find(m => m.usage === "STATUT_DEMANDE");
      const lignes = el("ul", { class: "asst-modeles" });
      modeles.forEach(m => {
        const libelle = `${m.usage === "STATUT_DEMANDE" ? "Changement de statut" : "Document disponible"} : ${STATUTS_MODELE[m.statut] || m.statut}`;
        const li = el("li", { text: libelle + (m.motif_rejet ? ` (${m.motif_rejet})` : "") });
        lignes.appendChild(li);
        if (m.categorie && m.categorie !== "UTILITY") {
          lignes.appendChild(
            el("li", {
              class: "asst-err",
              text:
                "Meta a classé ce modèle en « " +
                m.categorie +
                " » : règles de consentement et de tarification différentes, à vérifier avant activation."
            })
          );
        }
      });
      const notifToggle = el("input", { type: "checkbox" });
      notifToggle.checked = !!nt.actives;
      notifToggle.disabled = !nt.actives && !(principal && principal.statut === "APPROVED");
      notifToggle.addEventListener("change", async () => {
        try {
          await call({ action: "set_notifications", actives: notifToggle.checked });
          show(notifToggle.checked ? "Alertes de suivi activées." : "Alertes de suivi désactivées.", true);
          await render();
        } catch (e) {
          notifToggle.checked = !notifToggle.checked;
          show(ERREURS_NOTIF[e.message] || "Échec : " + e.message, false);
        }
      });
      const modeleAction = (texte, action) =>
        el("button", {
          type: "button",
          text: texte,
          onclick: async () => {
            try {
              const r = await call({ action });
              const ko = (r.resultats || []).filter(x => !x.ok);
              show(
                ko.length ? "Terminé avec des erreurs (code " + ko.map(x => x.code).join(", ") + ")." : "Opération terminée.",
                !ko.length
              );
              await render();
            } catch (e) {
              show(ERREURS_NOTIF[e.message] || "Échec : " + e.message, false);
            }
          }
        });
      root.appendChild(
        el("section", {}, [
          el("h3", { text: "Alertes de suivi (WhatsApp)" }),
          el("p", {
            class: "asst-hint",
            text: "Le citoyen doit accepter explicitement (consentement) et peut écrire STOP à tout moment. Les messages envoyés hors conversation utilisent des modèles validés par Meta."
          }),
          modeles.length ? lignes : el("p", { text: "Aucun modèle créé pour le moment." }),
          el("div", {}, [modeleAction("Créer les modèles", "create_modeles"), modeleAction("Actualiser les statuts", "sync_modeles")]),
          el("label", {}, [notifToggle, el("span", { text: " Alertes de suivi actives" })]),
          nt.chiffrement_ok === false
            ? el("p", { class: "asst-err", text: "Chiffrement des numéros non configuré côté serveur : activation impossible." })
            : null,
          el("p", {
            text: `${nt.abonnes || 0} abonné(s) · ${nt.en_attente || 0} alerte(s) en attente · ${nt.echecs_24h || 0} échec(s) sur 24 h`
          })
        ])
      );

      // --- Messages ---
      const nom = el("input", { type: "text", maxlength: "60", value: cfg.nom_assistant });
      const accueil = el("textarea", { rows: "3", maxlength: "500", text: cfg.message_accueil });
      const horaires = el("textarea", { rows: "3", maxlength: "500", text: cfg.horaires || "" });
      const tel = el("input", { type: "tel", maxlength: "30", value: cfg.contact_tel || "" });
      // Wolof : désactivé par défaut. À n'activer qu'après relecture des textes par un locuteur natif.
      const wolofOn = el("input", { type: "checkbox" });
      wolofOn.checked = !!cfg.wolof_actif;
      const accueilWo = el("textarea", { rows: "3", maxlength: "500", text: cfg.message_accueil_wo || "" });
      const horairesWo = el("textarea", { rows: "3", maxlength: "500", text: cfg.horaires_wo || "" });
      root.appendChild(
        el("section", {}, [
          el("h3", { text: "Messages" }),
          field("Nom de l'assistant", nom),
          field("Message d'accueil", accueil),
          field("Horaires", horaires),
          field("Téléphone de contact", tel),
          el("h4", { text: "Wolof" }),
          el("p", {
            class: "asst-hint",
            text: "Les citoyens choisissent leur langue dans WhatsApp. N'activez le wolof qu'une fois les textes relus par un locuteur natif. Sans traduction d'un texte, le français est utilisé."
          }),
          el("label", {}, [wolofOn, el("span", { text: " Activer le wolof pour cette commune" })]),
          field("Message d'accueil (wolof)", accueilWo),
          field("Horaires (wolof)", horairesWo),
          el("button", {
            type: "button",
            text: "Enregistrer les messages",
            onclick: async () => {
              const { error } = await sb
                .from("assistant_configs")
                .update({
                  nom_assistant: nom.value,
                  message_accueil: accueil.value,
                  horaires: horaires.value || null,
                  contact_tel: tel.value || null,
                  wolof_actif: wolofOn.checked,
                  message_accueil_wo: accueilWo.value.trim() || null,
                  horaires_wo: horairesWo.value.trim() || null
                })
                .eq("commune_id", cfg.commune_id);
              show(error ? "Échec de l'enregistrement." : "Messages enregistrés.", !error);
            }
          })
        ])
      );

      // --- Menu ---
      const { data: items } = await sb.from("assistant_menu_items").select("*").eq("commune_id", cfg.commune_id).order("ordre");
      const all = items || [];
      const racines = all.filter(i => !i.parent_code);
      const enfantsDe = code => all.filter(i => i.parent_code === code);
      // Ordre d'affichage : chaque entrée suivie de ses sous-entrées ; les orphelines (parent supprimé) restent visibles à la fin
      const ordonnes = [];
      racines.forEach(r => {
        ordonnes.push({ it: r, niveau: 0 });
        enfantsDe(r.code).forEach(c => ordonnes.push({ it: c, niveau: 1 }));
      });
      all.filter(i => i.parent_code && !racines.some(r => r.code === i.parent_code)).forEach(o => ordonnes.push({ it: o, niveau: 1 }));

      const list = el("ul", { class: "asst-menu" });
      ordonnes.forEach(({ it, niveau }) => {
        const nbEnfants = enfantsDe(it.code).length;
        list.appendChild(
          el("li", niveau ? { style: "margin-left:1.5rem" } : {}, [
            el("span", { text: `${it.code} - ${it.libelle} (${ACTIONS[it.action] || it.action})${it.actif ? "" : " [inactif]"}` }),
            el("button", {
              type: "button",
              text: it.libelle_wo ? "Wolof ✓" : "Wolof",
              onclick: async () => {
                const l = window.prompt("Libellé en wolof (24 caractères max, vide = français)", it.libelle_wo || "");
                if (l === null) return;
                let r = it.reponse_wo || "";
                if (it.action === "REPONSE") {
                  r = window.prompt("Réponse en wolof (vide = français)", r);
                  if (r === null) return;
                }
                const { error } = await sb
                  .from("assistant_menu_items")
                  .update({ libelle_wo: l.trim().slice(0, 24) || null, reponse_wo: r.trim() || null })
                  .eq("id", it.id)
                  .eq("commune_id", cfg.commune_id);
                show(error ? "Échec de l'enregistrement." : "Traduction enregistrée.", !error);
                if (!error) await render();
              }
            }),
            el("button", {
              type: "button",
              text: it.actif ? "Désactiver" : "Activer",
              onclick: async () => {
                await sb.from("assistant_menu_items").update({ actif: !it.actif }).eq("id", it.id).eq("commune_id", cfg.commune_id);
                await render();
              }
            }),
            el("button", {
              type: "button",
              text: "Supprimer",
              onclick: async () => {
                if (nbEnfants) return show("Supprimez d'abord les sous-entrées de « " + it.libelle + " ».", false);
                await sb.from("assistant_menu_items").delete().eq("id", it.id).eq("commune_id", cfg.commune_id);
                await render();
              }
            })
          ])
        );
      });

      const code = el("input", { type: "text", maxlength: "10", placeholder: "5" });
      const libelle = el("input", { type: "text", maxlength: "24", placeholder: "24 caractères max" });
      const action = el(
        "select",
        {},
        Object.entries(ACTIONS).map(([k, v]) => el("option", { value: k, text: v }))
      );
      const reponse = el("textarea", { rows: "2", maxlength: "900", placeholder: "Texte de la réponse (action « Réponse fixe »)" });
      const parent = el("select", {}, [
        el("option", { value: "", text: "Menu principal" }),
        ...racines.filter(r => r.action === "MENU").map(r => el("option", { value: r.code, text: `Sous-menu de ${r.code} - ${r.libelle}` }))
      ]);
      root.appendChild(
        el("section", {}, [
          el("h3", { text: "Menu" }),
          list,
          el("p", {
            class: "asst-hint",
            text:
              "Le code « 0 » est réservé au bouton Retour. Maximum " +
              MAX_RACINE +
              " entrées dans le menu principal et " +
              MAX_SOUS_MENU +
              " par sous-menu."
          }),
          field("Code", code),
          field("Libellé", libelle),
          field("Emplacement", parent),
          field("Action", action),
          field("Réponse", reponse),
          el("button", {
            type: "button",
            text: "Ajouter l'entrée",
            onclick: async () => {
              const c = code.value.trim();
              if (!c || !libelle.value.trim()) return show("Code et libellé obligatoires.", false);
              if (c === CODE_RETOUR) return show("Le code 0 est réservé au bouton Retour.", false);
              const freres = all.filter(i => (i.parent_code || "") === parent.value && i.actif);
              const max = parent.value ? MAX_SOUS_MENU : MAX_RACINE;
              if (freres.length >= max)
                return show("Limite WhatsApp atteinte : " + max + " entrées actives maximum à cet emplacement.", false);
              const { error } = await sb.from("assistant_menu_items").insert({
                commune_id: cfg.commune_id,
                parent_code: parent.value || null,
                code: c,
                libelle: libelle.value.trim(),
                action: action.value,
                reponse: reponse.value || null,
                ordre: all.filter(i => (i.parent_code || "") === parent.value).length + 1
              });
              if (error) return show(error.code === "23505" ? "Ce code existe déjà." : "Échec de l'ajout.", false);
              await render();
            }
          })
        ])
      );
    }

    try {
      await render();
    } catch (e) {
      root.textContent = "";
      root.appendChild(el("p", { class: "asst-err", text: "Impossible de charger l'assistant (" + e.message + ")." }));
    }
  }

  window.AssistantAdmin = { mount };
})();
