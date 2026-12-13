/* SunuTaxe (module optionnel, forfait fixe) : console terrain /sunutaxe.html et vérification publique /sunutaxe.html?v=<code>.
   Base : migration 20261213100000_module_sunutaxe.sql. Toutes les écritures passent par des RPC (aucun accès direct aux tables).
   Aucune insertion de HTML brut : les textes saisis sont toujours insérés avec textContent. Même session que l'espace mairie (storageKey « mc-cab »). */
(function () {
  var URL_ = "https://aiqegpijisspankpkwfj.supabase.co",
    KEY = "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI";
  var root = document.getElementById("st");
  var sb = supabase.createClient(URL_, KEY, {
    auth: { storageKey: "mc-cab", persistSession: true, autoRefreshToken: true, detectSessionInUrl: false }
  });
  var ROLES_ECRITURE = ["agent", "finances"],
    ROLES_GESTION = ["finances", "maire", "adjoint", "admin_mairie", "super_admin"],
    ROLES_VALID = ["comptable", "maire", "adjoint", "admin_mairie", "super_admin"],
    ROLES_COMMERCE = ["agent", "finances", "maire", "adjoint", "admin_mairie", "super_admin"];
  var ctx = { role: "", tab: "resume" };

  function h(tag, attrs, kids) {
    var e = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === "text") e.textContent = attrs[k];
      else if (k === "on")
        Object.keys(attrs.on).forEach(function (ev) {
          e.addEventListener(ev, attrs.on[ev]);
        });
      else e.setAttribute(k, attrs[k]);
    });
    (kids || []).forEach(function (c) {
      if (c) e.appendChild(typeof c === "string" ? document.createTextNode(c) : c);
    });
    return e;
  }
  function vider(n) {
    while (n.firstChild) n.removeChild(n.firstChild);
  }
  function fcfa(n) {
    return Number(n || 0).toLocaleString("fr-FR") + " FCFA";
  }
  function msg(cls, t) {
    vider(root);
    root.appendChild(h("div", { class: cls, text: t }));
  }
  function erreur(e) {
    var m = (e && e.message) || "Opération impossible.";
    return m.length > 160 ? "Opération impossible." : m;
  }
  function uuid() {
    return (crypto.randomUUID && crypto.randomUUID()) || String(Date.now()) + Math.random().toString(16).slice(2);
  }
  function champ(id, label, type, extra) {
    var i = h(
      type === "select" ? "select" : "input",
      Object.assign({ id: id }, type === "select" ? {} : { type: type || "text" }, extra || {})
    );
    return [h("label", { for: id, text: label }), i];
  }

  /* ---------- Vérification publique d'un reçu ---------- */
  function verifier(code) {
    code = String(code || "")
      .trim()
      .toLowerCase();
    if (!/^[0-9a-f]{16}$/.test(code)) return msg("ko", "Faux reçu : code absent ou invalide.");
    sb.rpc("st_verifier_recu", { p_code: code }).then(
      function (r) {
        if (r.error) return msg("ko", "Vérification impossible pour le moment. Réessayez.");
        var x = r.data || {};
        if (!x.numero) return msg("ko", "Faux reçu : aucun reçu ne correspond à ce code.");
        vider(root);
        root.appendChild(h("div", { class: x.valide ? "ok" : "ko", text: x.valide ? "Reçu authentique" : "Reçu ANNULÉ" }));
        root.appendChild(h("p", { class: "ref", text: x.numero }));
        root.appendChild(
          h("p", {
            class: "mut",
            text:
              (x.commune || "") +
              " · " +
              fcfa(x.montant) +
              " · " +
              (x.mode === "especes" ? "Espèces" : "Quittance du Trésor") +
              " · " +
              new Date(x.date).toLocaleDateString("fr-FR")
          })
        );
      },
      function () {
        msg("ko", "Vérification impossible pour le moment. Réessayez.");
      }
    );
  }

  /* ---------- Console ---------- */
  function onglets() {
    var t = [
      ["resume", "Résumé"],
      ["encaisser", "À encaisser"],
      ["commerces", "Commerces"],
      ["relances", "Relances"],
      ["carte", "Carte"],
      ["recus", "Reçus"]
    ];
    return h(
      "div",
      { class: "tabs" },
      t.map(function (o) {
        return h("button", {
          class: ctx.tab === o[0] ? "on" : "",
          text: o[1],
          on: {
            click: function () {
              ctx.tab = o[0];
              rendre();
            }
          }
        });
      })
    );
  }
  function carcasse(corps) {
    vider(root);
    root.appendChild(onglets());
    var z = h("div");
    root.appendChild(z);
    corps(z);
    return z;
  }
  function aff(z, cls, t) {
    var o = z.querySelector(".ko,.ok");
    if (o) o.remove();
    z.insertBefore(h("div", { class: cls, text: t }), z.firstChild);
  }

  function vueResume(z) {
    sb.rpc("st_resume").then(function (r) {
      if (r.error) return aff(z, "ko", erreur(r.error));
      var d = r.data || {};
      var k = [
        ["Encaissé aujourd’hui", fcfa(d.encaisse_jour)],
        ["Encaissé ce mois", fcfa(d.encaisse_mois)],
        ["Impayés", d.impayes_nb + " · " + fcfa(d.impayes_montant)],
        ["Espèces à verser", fcfa(d.especes_a_verser)],
        ["Annulations à valider", String(d.annulations_en_attente)]
      ];
      z.appendChild(
        h(
          "div",
          { class: "kpi" },
          k.map(function (c) {
            return h("div", {}, [h("span", { class: "mut", text: c[0] }), h("b", { text: c[1] })]);
          })
        )
      );
      if (ROLES_GESTION.indexOf(ctx.role) >= 0) {
        z.appendChild(h("h2", { text: "Générer les échéances" }));
        var f = champ("st_per", "Période (AAAA-MM pour les taxes mensuelles, AAAA pour les autres)", "text", {
          maxlength: "7",
          placeholder: new Date().toISOString().slice(0, 7)
        });
        f.forEach(function (n) {
          z.appendChild(n);
        });
        z.appendChild(
          h("button", {
            text: "Générer",
            on: {
              click: function () {
                sb.rpc("st_generer_echeances", { p_periode: document.getElementById("st_per").value.trim() }).then(function (g) {
                  aff(z, g.error ? "ko" : "ok", g.error ? erreur(g.error) : g.data + " échéance(s) créée(s).");
                });
              }
            }
          })
        );
      }
    });
  }

  function vueEncaisser(z) {
    var peut = ROLES_ECRITURE.indexOf(ctx.role) >= 0;
    sb.from("st_echeances")
      .select("id,periode,montant,commerce_id,st_commerces(nom,exploitant,adresse)")
      .eq("statut", "due")
      .order("created_at")
      .limit(200)
      .then(function (r) {
        if (r.error) return aff(z, "ko", erreur(r.error));
        if (!r.data.length) z.appendChild(h("p", { class: "mut", text: "Rien à encaisser." }));
        r.data.forEach(function (e) {
          var c = e.st_commerces || {};
          var cible = h("div");
          var ligne = h("div", { class: "row" }, [
            h("div", {}, [
              h("b", { text: c.nom || "Commerce" }),
              h("div", { class: "mut", text: [c.exploitant, c.adresse, e.periode].filter(Boolean).join(" · ") })
            ]),
            h("div", {}, [h("b", { text: fcfa(e.montant) })])
          ]);
          if (peut)
            ligne.appendChild(
              h("button", {
                class: "sm",
                text: "Encaisser",
                on: {
                  click: function () {
                    formEncaisser(cible, e);
                  }
                }
              })
            );
          z.appendChild(ligne);
          z.appendChild(cible);
        });
      });
  }
  function formEncaisser(cible, e) {
    vider(cible);
    var cle = uuid(),
      mode = h("select", { id: "st_mode" }, [
        h("option", { value: "quittance_tresor", text: "Quittance du Trésor (recommandé)" }),
        h("option", { value: "especes", text: "Espèces (régisseur nommé uniquement)" })
      ]);
    var q = h("input", { id: "st_q", type: "text", maxlength: "40", placeholder: "N° de quittance du Trésor" });
    cible.appendChild(
      h("div", { class: "row" }, [
        h("div", {}, [
          h("label", { for: "st_mode", text: "Mode" }),
          mode,
          h("label", { for: "st_q", text: "N° quittance (mode Trésor)" }),
          q
        ]),
        h("button", {
          text: "Valider " + fcfa(e.montant),
          on: {
            click: function (ev) {
              ev.target.disabled = true;
              sb.rpc("st_encaisser", {
                p_echeance: e.id,
                p_mode: mode.value,
                p_quittance_tresor: mode.value === "especes" ? null : q.value.trim(),
                p_cle: cle
              }).then(function (r) {
                ev.target.disabled = false;
                if (r.error) return aff(cible, "ko", erreur(r.error));
                recu(r.data);
              });
            }
          }
        })
      ])
    );
  }
  function recu(d) {
    vider(root);
    var lien = location.origin + "/sunutaxe.html?v=" + d.code_verif,
      qr = h("div", { class: "qr" });
    try {
      var s = new DOMParser().parseFromString(window.qrSvg(lien, { size: 170 }), "image/svg+xml").documentElement;
      qr.appendChild(document.importNode(s, true));
    } catch (x) {
      /* QR facultatif */
    }
    root.appendChild(h("div", { class: "ok", text: "Encaissement enregistré" }));
    root.appendChild(h("p", { class: "ref", text: d.numero }));
    root.appendChild(h("p", { text: fcfa(d.montant) + " · " + (d.mode === "especes" ? "Espèces" : "Quittance du Trésor") }));
    root.appendChild(qr);
    root.appendChild(h("p", { class: "mut", text: "Le commerçant peut vérifier ce reçu en scannant le code. Code : " + d.code_verif }));
    root.appendChild(
      h("button", {
        class: "np",
        text: "Retour",
        on: {
          click: function () {
            ctx.tab = "encaisser";
            rendre();
          }
        }
      })
    );
  }

  function vueCommerces(z) {
    if (ROLES_COMMERCE.indexOf(ctx.role) >= 0) {
      z.appendChild(h("h2", { text: "Enregistrer un commerce" }));
      [
        champ("st_nom", "Nom du commerce", "text", { maxlength: "120" }),
        champ("st_exp", "Exploitant", "text", { maxlength: "120" }),
        champ("st_tel", "Téléphone", "tel", { maxlength: "20" }),
        champ("st_act", "Activité", "text", { maxlength: "80" }),
        champ("st_adr", "Adresse / repère", "text", { maxlength: "200" })
      ].forEach(function (f) {
        f.forEach(function (n) {
          z.appendChild(n);
        });
      });
      var taxe = champ("st_tax", "Taxe applicable", "select");
      taxe.forEach(function (n) {
        z.appendChild(n);
      });
      var sel = document.getElementById("st_tax");
      sb.from("taxes_locales")
        .select("id,libelle,montant_base,periodicite")
        .order("libelle")
        .then(function (r) {
          (r.data || []).forEach(function (t) {
            sel.appendChild(h("option", { value: t.id, text: t.libelle + " — " + fcfa(t.montant_base) + " (" + t.periodicite + ")" }));
          });
        });
      var pos = { lat: null, lng: null },
        ps = h("p", { class: "mut", text: "Position non relevée" });
      z.appendChild(
        h("button", {
          class: "sec",
          text: "Relever ma position",
          on: {
            click: function () {
              if (!navigator.geolocation) return;
              navigator.geolocation.getCurrentPosition(
                function (p) {
                  pos.lat = p.coords.latitude;
                  pos.lng = p.coords.longitude;
                  ps.textContent = "Position relevée (" + pos.lat.toFixed(5) + ", " + pos.lng.toFixed(5) + ")";
                },
                function () {
                  ps.textContent = "Position indisponible.";
                },
                { enableHighAccuracy: true, timeout: 15000 }
              );
            }
          }
        })
      );
      z.appendChild(ps);
      z.appendChild(
        h("button", {
          text: "Enregistrer",
          on: {
            click: function () {
              var g = function (i) {
                return document.getElementById(i).value;
              };
              sb.rpc("st_commerce_enregistrer", {
                p_id: null,
                p_nom: g("st_nom"),
                p_exploitant: g("st_exp"),
                p_tel: g("st_tel"),
                p_activite: g("st_act"),
                p_taxe: g("st_tax") || null,
                p_adresse: g("st_adr"),
                p_lat: pos.lat,
                p_lng: pos.lng,
                p_statut: "actif"
              }).then(function (r) {
                if (r.error) return aff(z, "ko", erreur(r.error));
                ctx.tab = "commerces";
                rendre();
              });
            }
          }
        })
      );
    }
    z.appendChild(h("h2", { text: "Commerces" }));
    sb.from("st_commerces")
      .select("id,nom,exploitant,adresse,statut")
      .order("created_at", { ascending: false })
      .limit(200)
      .then(function (r) {
        if (r.error) return aff(z, "ko", erreur(r.error));
        (r.data || []).forEach(function (c) {
          z.appendChild(
            h("div", { class: "row" }, [
              h("div", {}, [
                h("b", { text: c.nom }),
                h("div", { class: "mut", text: [c.exploitant, c.adresse].filter(Boolean).join(" · ") })
              ]),
              h("span", { class: "tag", text: c.statut })
            ])
          );
        });
      });
  }

  /* Relances manuelles : liste des impayés (du plus ancien au plus récent), message prêt à copier, export CSV. Aucun envoi automatique. */
  function messageRelance(e) {
    var c = e.st_commerces || {},
      t = e.taxes_locales || {};
    return (
      "Bonjour" +
      (c.exploitant ? " " + c.exploitant : "") +
      ", la mairie de " +
      (ctx.commune || "votre commune").replace(/^Commune de /i, "") +
      " vous rappelle que la taxe « " +
      (t.libelle || "taxe locale") +
      " » de " +
      e.periode +
      " (" +
      fcfa(e.montant) +
      ") pour " +
      (c.nom || "votre commerce") +
      " reste à régler. Merci de passer à la mairie ou de contacter l’agent de collecte. Si vous avez déjà payé, ignorez ce message."
    );
  }
  function copier(texte, bouton) {
    var ok = function () {
      bouton.textContent = "Copié ✓";
    };
    var secours = function () {
      var t = h("textarea", { "aria-label": "Message à copier" });
      t.value = texte;
      bouton.parentNode.appendChild(t);
      t.select();
      try {
        document.execCommand("copy");
        ok();
      } catch (x) {
        /* sélection manuelle */
      }
    };
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(texte).then(ok, secours);
    else secours();
  }
  function csvCell(v) {
    var s = String(v == null ? "" : v);
    if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; /* neutralise l’injection de formule (tableur) */
    return '"' + s.replace(/"/g, '""') + '"';
  }
  function vueRelances(z) {
    sb.from("st_echeances")
      .select("id,periode,montant,created_at,st_commerces(nom,exploitant,telephone,adresse),taxes_locales(libelle)")
      .eq("statut", "due")
      .order("created_at")
      .limit(1000)
      .then(function (r) {
        if (r.error) return aff(z, "ko", erreur(r.error));
        var d = r.data || [],
          tot = d.reduce(function (s, e) {
            return s + Number(e.montant);
          }, 0),
          now = Date.now();
        if (!d.length) return z.appendChild(h("p", { class: "mut", text: "Aucun impayé." }));
        z.appendChild(
          h("p", {
            class: "mut",
            text: d.length + " impayé(s) · " + fcfa(tot) + ". Les messages sont à envoyer vous-même (WhatsApp, SMS, appel)."
          })
        );
        z.appendChild(
          h("button", {
            class: "sec",
            text: "Exporter en CSV",
            on: {
              click: function () {
                var lignes = [["Commerce", "Exploitant", "Téléphone", "Taxe", "Période", "Montant", "Jours de retard"]];
                d.forEach(function (e) {
                  var c = e.st_commerces || {};
                  lignes.push([
                    c.nom,
                    c.exploitant,
                    c.telephone,
                    (e.taxes_locales || {}).libelle,
                    e.periode,
                    e.montant,
                    Math.floor((now - new Date(e.created_at)) / 864e5)
                  ]);
                });
                var blob = new Blob(
                  [
                    "\ufeff" +
                      lignes
                        .map(function (l) {
                          return l.map(csvCell).join(";");
                        })
                        .join("\r\n")
                  ],
                  { type: "text/csv;charset=utf-8" }
                );
                var a = h("a", { href: URL.createObjectURL(blob), download: "impayes-sunutaxe.csv" });
                document.body.appendChild(a);
                a.click();
                a.remove();
              }
            }
          })
        );
        d.forEach(function (e) {
          var c = e.st_commerces || {},
            jours = Math.floor((now - new Date(e.created_at)) / 864e5),
            msgTxt = messageRelance(e);
          var ligne = h("div", { class: "row" }, [
            h("div", {}, [
              h("b", { text: c.nom || "Commerce" }),
              h("div", { class: "mut", text: [c.exploitant, c.telephone, e.periode, jours + " j"].filter(Boolean).join(" · ") })
            ]),
            h("b", { text: fcfa(e.montant) })
          ]);
          var b = h("button", { class: "sm", text: "Copier le message" });
          b.addEventListener("click", function () {
            copier(msgTxt, b);
          });
          ligne.appendChild(b);
          z.appendChild(ligne);
        });
      });
  }

  /* Carte des commerces géolocalisés : rouge = au moins une échéance due, vert = à jour, gris = aucune échéance. Fond satellite (CSP : server.arcgisonline.com). */
  function vueCarte(z) {
    Promise.all([
      sb
        .from("st_commerces")
        .select("id,nom,exploitant,adresse,latitude,longitude")
        .eq("statut", "actif")
        .not("latitude", "is", null)
        .limit(1000),
      sb.from("st_echeances").select("commerce_id,statut,montant").limit(5000)
    ]).then(function (a) {
      if (a[0].error) return aff(z, "ko", erreur(a[0].error));
      var pts = a[0].data || [],
        du = {},
        tous = {};
      ((a[1] && a[1].data) || []).forEach(function (e) {
        tous[e.commerce_id] = true;
        if (e.statut === "due") du[e.commerce_id] = (du[e.commerce_id] || 0) + Number(e.montant);
      });
      if (!pts.length || !window.L)
        return z.appendChild(
          h("p", {
            class: "mut",
            text: pts.length ? "Carte indisponible." : "Aucun commerce géolocalisé : relevez la position à l’enregistrement."
          })
        );
      z.appendChild(
        h("p", { class: "mut", text: "Rouge : impayé · Vert : à jour · Gris : aucune échéance. " + pts.length + " commerce(s)." })
      );
      var box = h("div", { class: "carte", role: "img", "aria-label": "Carte des commerces" });
      z.appendChild(box);
      var map = window.L.map(box),
        lg = [];
      window.L.tileLayer("https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}", {
        maxZoom: 19,
        attribution: "Esri"
      }).addTo(map);
      pts.forEach(function (c) {
        var col = du[c.id] ? "#B91C1C" : tous[c.id] ? "#166534" : "#6B7280";
        var pop = h("div", {}, [
          h("b", { text: c.nom }),
          h("div", { text: [c.exploitant, c.adresse].filter(Boolean).join(" · ") }),
          h("div", { text: du[c.id] ? "Impayé : " + fcfa(du[c.id]) : "À jour" })
        ]);
        window.L.circleMarker([c.latitude, c.longitude], { radius: 9, color: "#fff", weight: 2, fillColor: col, fillOpacity: 0.95 })
          .bindPopup(pop)
          .addTo(map);
        lg.push([c.latitude, c.longitude]);
      });
      map.fitBounds(lg, { padding: [30, 30], maxZoom: 17 });
    });
  }

  function vueRecus(z) {
    sb.from("st_recus")
      .select("id,numero,montant,mode,statut,verse_le,agent_id,created_at,annul_motif")
      .order("created_at", { ascending: false })
      .limit(100)
      .then(function (r) {
        if (r.error) return aff(z, "ko", erreur(r.error));
        var choix = {};
        if (ROLES_VALID.indexOf(ctx.role) >= 0) {
          var ref = h("input", { id: "st_vref", type: "text", maxlength: "80", placeholder: "Référence du versement" });
          z.appendChild(
            h("div", { class: "row" }, [
              h("div", {}, [h("label", { for: "st_vref", text: "Verser les espèces cochées" }), ref]),
              h("button", {
                text: "Confirmer le versement",
                on: {
                  click: function () {
                    var ids = Object.keys(choix).filter(function (k) {
                      return choix[k];
                    });
                    sb.rpc("st_verser", { p_recus: ids, p_reference: ref.value.trim() }).then(function (v) {
                      if (v.error) return aff(z, "ko", erreur(v.error));
                      aff(z, "ok", v.data + " reçu(s) versé(s).");
                    });
                  }
                }
              })
            ])
          );
        }
        (r.data || []).forEach(function (x) {
          var ligne = h("div", { class: "row" }, [
            h("div", {}, [
              h("b", { text: x.numero }),
              h("div", {
                class: "mut",
                text:
                  fcfa(x.montant) +
                  " · " +
                  (x.mode === "especes" ? "Espèces" : "Trésor") +
                  " · " +
                  new Date(x.created_at).toLocaleDateString("fr-FR")
              })
            ]),
            h("span", {
              class: "tag",
              text: x.statut === "annulation_demandee" ? "annulation demandée" : x.statut + (x.verse_le ? " · versé" : "")
            })
          ]);
          if (ROLES_VALID.indexOf(ctx.role) >= 0 && x.mode === "especes" && x.statut === "valide" && !x.verse_le)
            ligne.appendChild(
              h("input", {
                type: "checkbox",
                "aria-label": "Verser " + x.numero,
                on: {
                  change: function (e) {
                    choix[x.id] = e.target.checked;
                  }
                }
              })
            );
          if (ROLES_ECRITURE.indexOf(ctx.role) >= 0 && x.statut === "valide" && !x.verse_le)
            ligne.appendChild(
              h("button", {
                class: "sec sm",
                text: "Demander l’annulation",
                on: {
                  click: function () {
                    var m = prompt_("Motif de l’annulation (5 caractères minimum)", ligne, function (motif) {
                      sb.rpc("st_demander_annulation", { p_recu: x.id, p_motif: motif }).then(function (a) {
                        if (a.error) return aff(z, "ko", erreur(a.error));
                        ctx.tab = "recus";
                        rendre();
                      });
                    });
                    return m;
                  }
                }
              })
            );
          if (ROLES_VALID.indexOf(ctx.role) >= 0 && x.statut === "annulation_demandee") {
            ligne.appendChild(h("div", { class: "mut", text: "Motif : " + (x.annul_motif || "") }));
            [
              ["Accepter", true],
              ["Refuser", false]
            ].forEach(function (o) {
              ligne.appendChild(
                h("button", {
                  class: "sm" + (o[1] ? "" : " sec"),
                  text: o[0],
                  on: {
                    click: function () {
                      sb.rpc("st_valider_annulation", { p_recu: x.id, p_accepter: o[1] }).then(function (a) {
                        if (a.error) return aff(z, "ko", erreur(a.error));
                        ctx.tab = "recus";
                        rendre();
                      });
                    }
                  }
                })
              );
            });
          }
          z.appendChild(ligne);
        });
      });
  }
  /* saisie du motif sans boîte de dialogue du navigateur */
  function prompt_(titre, ligne, ok) {
    var i = h("input", { type: "text", maxlength: "300", "aria-label": titre, placeholder: titre });
    ligne.appendChild(i);
    ligne.appendChild(
      h("button", {
        class: "sm",
        text: "Envoyer",
        on: {
          click: function () {
            ok(i.value.trim());
          }
        }
      })
    );
  }

  function rendre() {
    var vues = {
      resume: vueResume,
      encaisser: vueEncaisser,
      commerces: vueCommerces,
      relances: vueRelances,
      carte: vueCarte,
      recus: vueRecus
    };
    carcasse(vues[ctx.tab]);
  }

  function demarrer() {
    var v = new URLSearchParams(location.search).get("v");
    if (v) return verifier(v);
    sb.auth.getSession().then(function (s) {
      var u = s.data && s.data.session && s.data.session.user;
      if (!u) return msg("ko", "Connectez-vous d’abord à l’espace mairie (mairie.html), puis revenez ici.");
      Promise.all([
        sb.rpc("module_actif", { p_code: "sunutaxe" }),
        sb.from("profiles").select("role,commune_id").eq("id", u.id).maybeSingle()
      ]).then(
        function (a) {
          if (!a[0].data) return msg("ko", "Le module SunuTaxe n’est pas activé pour votre commune. Contactez l’équipe Mairie Connectée.");
          ctx.role = (a[1].data && a[1].data.role) || "";
          var cid = a[1].data && a[1].data.commune_id;
          (cid ? sb.from("communes").select("nom").eq("id", cid).maybeSingle() : Promise.resolve({})).then(
            function (c) {
              ctx.commune = (c && c.data && c.data.nom) || "la mairie";
              rendre();
            },
            function () {
              ctx.commune = "la mairie";
              rendre();
            }
          );
        },
        function () {
          msg("ko", "Chargement impossible. Réessayez.");
        }
      );
    });
  }
  demarrer();
})();
