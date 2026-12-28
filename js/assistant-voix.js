/* Assistant vocal du portail citoyen : parler à l'assistant et l'écouter répondre, pour les personnes qui ne lisent pas ou peu.
   Additif : s'ajoute au widget de assistant-chat.js (bouton « Parler », lecture des réponses, choix de la langue) sans le modifier.
   Moteur : reconnaissance (SpeechRecognition) et synthèse (speechSynthesis) du NAVIGATEUR. Rien n'est enregistré par la mairie ; selon le
   navigateur, la voix peut transiter par son fournisseur (indiqué à l'écran). Wolof, pulaar, sérère : utilisés seulement si l'appareil les
   gère vraiment, sinon repli annoncé à voix haute vers le français. CSP : aucun style en ligne, texte inséré par nœuds texte uniquement.
   Deux dialogues guidés, confirmés à voix haute avant tout envoi : suivre une demande (RPC suivi_public) et démarrer une demande
   (Edge Function assistant-voix-demande). Les autres questions passent par le chat existant. */
(function (root) {
  "use strict";
  var SB = "https://aiqegpijisspankpkwfj.supabase.co";
  var CLE = "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI";
  var URL_DEMANDE = SB + "/functions/v1/assistant-voix-demande";
  var LANGUES = {
    fr: { nom: "Français", stt: "fr-FR", tts: "fr" },
    wo: { nom: "Wolof", stt: "wo-SN", tts: "wo" },
    ff: { nom: "Pulaar", stt: "ff-SN", tts: "ff" },
    srr: { nom: "Sérère", stt: "srr-SN", tts: "srr" }
  };
  var STATUTS = {
    nouvelle: "Reçue",
    depose: "Déposée",
    orientee: "Orientée vers le service compétent",
    en_cours: "En cours de traitement",
    a_valider: "En attente de validation",
    en_attente_pieces: "Pièces complémentaires à fournir",
    a_payer: "En attente de paiement",
    paye: "Payée",
    en_production: "En cours de préparation",
    traitee: "Traitée",
    acceptee: "Acceptée",
    pret_a_retirer: "Prête à retirer",
    retire: "Retirée",
    redirigee: "Redirigée vers un autre organisme",
    rejetee: "Rejetée",
    cloturee: "Clôturée"
  };

  /* ---------- Fonctions pures (testées sous Node) ---------- */
  function norm(t) {
    return String(t == null ? "" : t)
      .toLowerCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .replace(/[^a-z0-9\s]/g, " ")
      .replace(/\s+/g, " ")
      .trim();
  }
  var UNITES = {
    zero: 0,
    un: 1,
    une: 1,
    deux: 2,
    trois: 3,
    quatre: 4,
    cinq: 5,
    six: 6,
    sept: 7,
    huit: 8,
    neuf: 9,
    dix: 10,
    onze: 11,
    douze: 12,
    treize: 13,
    quatorze: 14,
    quinze: 15,
    seize: 16
  };
  var DIZAINES = { vingt: 20, vingts: 20, trente: 30, quarante: 40, cinquante: 50, soixante: 60 };
  /* Nombre (0-99) à partir de mots français, à la position i. Renvoie {v, n} (valeur, mots consommés) ou null. */
  function nombreMots(m, i) {
    var w = m[i],
      a = m[i + 1],
      b = m[i + 2],
      c = m[i + 3];
    var u = function (x) {
      return x in UNITES && UNITES[x] >= 1 && UNITES[x] <= 9 ? UNITES[x] : 0;
    };
    var teen = function (x, y) {
      // dix + sept|huit|neuf, ou onze..seize : 10..19
      if (x === "dix") return y === "sept" || y === "huit" || y === "neuf" ? { v: 10 + UNITES[y], n: 2 } : { v: 10, n: 1 };
      return x in UNITES && UNITES[x] >= 11 ? { v: UNITES[x], n: 1 } : null;
    };
    if (w === "quatre" && (a === "vingt" || a === "vingts")) {
      if (u(b)) return { v: 80 + u(b), n: 3 };
      var t = teen(b, c);
      if (t && t.v >= 10) return { v: 80 + t.v, n: 2 + t.n };
      return { v: 80, n: 2 };
    }
    if (w === "soixante") {
      var k = a === "et" ? 1 : 0,
        x = m[i + 1 + k],
        y = m[i + 2 + k],
        t2 = teen(x, y);
      if (t2) return { v: 60 + t2.v, n: 2 + k + (t2.n - 1) };
      if (u(x)) return { v: 60 + u(x), n: 2 + k };
      return { v: 60, n: 1 };
    }
    if (w in DIZAINES) {
      var k2 = a === "et" ? 1 : 0,
        z = m[i + 1 + k2];
      return u(z) ? { v: DIZAINES[w] + u(z), n: 2 + k2 } : { v: DIZAINES[w], n: 1 };
    }
    var t3 = teen(w, a);
    if (t3) return t3;
    if (w in UNITES) return { v: UNITES[w], n: 1 };
    return null;
  }
  /* Chiffres prononcés ou dictés → chaîne de chiffres. Si le navigateur a déjà écrit au moins 6 chiffres, les mots sont ignorés. */
  function chiffres(t) {
    var m = norm(t).split(" ").filter(Boolean);
    var num = m
      .filter(function (w) {
        return /^\d+$/.test(w);
      })
      .join("");
    if (num.length >= 6) return num;
    var out = "",
      i = 0;
    while (i < m.length) {
      if (/^\d+$/.test(m[i])) {
        out += m[i];
        i++;
        continue;
      }
      var r = nombreMots(m, i);
      if (r) {
        out += String(r.v);
        i += r.n;
      } else i++;
    }
    return out;
  }
  function numeroDepuis(t) {
    var d = chiffres(t);
    return /^\d{4}\d{6,9}$/.test(d) ? "FIM-" + d.slice(0, 4) + "-" + d.slice(4) : null;
  }
  function telDepuis(t) {
    var d = chiffres(t);
    return d.length >= 9 && d.length <= 15 ? d : null;
  }
  /* Épeler pour la synthèse : « FIM-2026-000123 » → « F I M, 2 0 2 6, 0 0 0 1 2 3 » */
  function epeler(s) {
    return String(s)
      .split("-")
      .map(function (p) {
        return p.split("").join(" ");
      })
      .join(", ");
  }
  function ouiNon(t) {
    var n = norm(t);
    if (/\b(non|pas|faux|incorrect|recommence|deedeet|dedet|alaa)\b/.test(n)) return false;
    if (/\b(oui|ouais|d accord|ok|exact|correct|c est bon|c est ca|valide|confirme|waaw|eey)\b/.test(n)) return true;
    return null;
  }
  function veutArreter(t) {
    return /\b(stop|arrete|arreter|laisse tomber|quitter|annuler tout)\b/.test(norm(t));
  }
  function intention(t) {
    var n = norm(t);
    var objet = /\b(demande|demandes|dossier)\b/.test(n);
    if (objet && /\b(ou en est|ou est|avancement|suivi|suivre|statut|etat de|nouvelles? de)\b/.test(n)) return "suivi";
    if (objet && /\b(faire|deposer|demarrer|commencer|ouvrir|lancer|creer|enregistrer)\b/.test(n)) return "demande";
    var doc = /\b(certificat|extrait|acte|attestation|legalisation|autorisation|permis|licence|duplicata|copie)\b/.test(n);
    var envie = /\b(je veux|je voudrais|je souhaite|j ai besoin|il me faut|aidez moi a obtenir)\b/.test(n);
    if (doc && envie && !/\b(combien|prix|tarif|coute|savoir|quel|quelle|quels|comment|pourquoi|horaires?|quand)\b/.test(n))
      return "demande";
    if (/\bnouvelle demande\b/.test(n) || /\bje (veux|voudrais) (faire|deposer|demander)\b/.test(n)) return "demande";
    return null;
  }
  var MOTS_VIDES =
    /^(de|du|des|la|le|les|une|un|en|et|au|aux|pour|je|veux|voudrais|souhaite|besoin|faut|il|me|ai|obtenir|avoir|faire|demande|demander|mon|ma|mes|sur|dans|avec|que|qui)$/;
  function mots(t) {
    return norm(t)
      .split(" ")
      .filter(function (w) {
        return w.length >= 3 && !MOTS_VIDES.test(w);
      });
  }
  /* Choisit une démarche dans la liste. {item} si un seul meilleur choix, {ambigus} si égalité, null si rien ne correspond. */
  function choisirDemarche(t, liste) {
    var q = mots(t),
      res = [];
    if (!q.length || !Array.isArray(liste)) return null;
    liste.forEach(function (it) {
      var tt = mots(it && it.titre),
        s = 0;
      q.forEach(function (w) {
        if (
          tt.some(function (x) {
            return x === w || (w.length >= 4 && x.length >= 4 && (x.indexOf(w) === 0 || w.indexOf(x) === 0));
          })
        )
          s++;
      });
      if (s > 0) res.push({ it: it, s: s });
    });
    if (!res.length) return null;
    res.sort(function (a, b) {
      return b.s - a.s;
    });
    var top = res.filter(function (r) {
      return r.s === res[0].s;
    });
    return top.length === 1
      ? { item: top[0].it }
      : {
          ambigus: top.slice(0, 4).map(function (r) {
            return r.it;
          })
        };
  }
  function decouper(txt) {
    var out = [];
    String(txt).replace(/[^.!?;\n]+[.!?;\n]*/g, function (s) {
      s = s.trim();
      while (s.length > 180) {
        var cut = s.lastIndexOf(" ", 180);
        if (cut < 60) cut = 180;
        out.push(s.slice(0, cut).trim());
        s = s.slice(cut).trim();
      }
      if (s) out.push(s);
      return s;
    });
    return out;
  }
  function phraseSuivi(x, epelle) {
    var st = String(x.statut || ""),
      du = +x.montant_du || 0,
      num = String(x.num_suivi || "");
    var p = ["Votre demande " + (epelle ? epeler(num) : num) + " est : " + (STATUTS[st] || "En cours de traitement") + "."];
    if (st === "a_payer" && du > 0) p.push("Montant dû : " + du + " francs CFA. Présentez-vous au guichet de la mairie.");
    if (x.presence_requise)
      p.push(
        "Votre présence est requise en mairie. À apporter : " +
          (x.presence_pieces ? String(x.presence_pieces) : "selon les indications de la mairie") +
          "."
      );
    if (st === "pret_a_retirer") p.push("Munissez-vous de votre pièce d'identité pour retirer le document.");
    if (x.reponse) p.push("Message de la mairie : " + String(x.reponse).slice(0, 300));
    return p.join(" ");
  }
  var PURES = {
    norm: norm,
    chiffres: chiffres,
    numeroDepuis: numeroDepuis,
    telDepuis: telDepuis,
    epeler: epeler,
    ouiNon: ouiNon,
    veutArreter: veutArreter,
    intention: intention,
    choisirDemarche: choisirDemarche,
    decouper: decouper,
    phraseSuivi: phraseSuivi
  };
  if (typeof module === "object" && module && module.exports) module.exports = PURES;
  if (!root || !root.document) return;

  /* ---------- Navigateur ---------- */
  var doc = root.document;
  var SR = root.SpeechRecognition || root.webkitSpeechRecognition;
  var etat = {
    langue: "fr",
    son: false,
    parle: false,
    ecoute: false,
    rec: null,
    F: null,
    ui: null,
    essaisMic: 0,
    demarches: null,
    gen: 0,
    mode: "repos",
    vitesse: 0.9
  };
  var VITESSES = [
    [0.75, "🐢 Lent"],
    [0.9, "🚶 Normal"],
    [1.1, "🐇 Rapide"]
  ];
  var LIBELLES = { repos: "🎤 Parler", ecoute: "🎤 Je vous écoute…", parle: "🔊 Je parle…", pense: "⏳ Je réfléchis…" };
  var RACCOURCIS = [
    ["📝 Faire une demande", "je veux faire une demande"],
    ["🔎 Suivre ma demande", "où en est ma demande"],
    ["🕘 Horaires", "quels sont les horaires de la mairie"]
  ];
  var deja =
    typeof WeakSet === "function"
      ? new WeakSet()
      : {
          add: function () {},
          has: function () {
            return false;
          }
        };

  function el(tag, cls, txt) {
    var e = doc.createElement(tag);
    if (cls) e.className = cls;
    if (txt != null) e.textContent = txt;
    return e;
  }
  function slug() {
    try {
      var c = new URLSearchParams(root.location.search).get("c") || "";
      return /^[a-z0-9-]{2,60}$/.test(c) ? c : "";
    } catch (e) {
      return "";
    }
  }
  function bulle(role, txt) {
    var u = etat.ui,
      d = el("div", "ac-m " + role, txt);
    d.setAttribute("data-av", "1");
    deja.add(d);
    u.fil.appendChild(d);
    u.fil.scrollTop = u.fil.scrollHeight;
    return d;
  }
  function statut(t) {
    if (etat.ui) etat.ui.st.textContent = t || "";
  }
  /* Préférences gardées sur l'appareil seulement (langue, vitesse) ; jamais envoyées. */
  function lire(k) {
    try {
      return root.localStorage.getItem("av_" + k);
    } catch (e) {
      return null;
    }
  }
  function ecrire(k, v) {
    try {
      root.localStorage.setItem("av_" + k, v);
    } catch (e) {}
  }
  function vibre(m) {
    try {
      if (root.navigator && root.navigator.vibrate) root.navigator.vibrate(m);
    } catch (e) {}
  }
  /* Un seul état visible (repos, écoute, parole, réflexion) : pilote le bouton, l'onde animée et les raccourcis. */
  function mode(m) {
    etat.mode = m;
    var u = etat.ui;
    if (!u) return;
    u.bar.setAttribute("data-etat", m);
    u.mic.textContent = LIBELLES[m];
    u.mic.setAttribute("aria-label", m === "ecoute" ? "Arrêter d'écouter" : "Parler à l'assistant");
    u.chips.hidden = !!etat.F || m !== "repos";
    if (m !== "ecoute") u.live.textContent = "";
  }

  /* --- Voix de sortie --- */
  var cacheVoix = {};
  function voixPour(code) {
    if (cacheVoix[code]) return cacheVoix[code];
    var ss = root.speechSynthesis,
      vs = ss && ss.getVoices ? ss.getVoices() : [];
    for (var i = 0; i < vs.length; i++) if (String(vs[i].lang).toLowerCase().indexOf(code) === 0) return (cacheVoix[code] = vs[i]);
    return null;
  }
  function stopParole() {
    if (etat.mode === "parle") mode("repos");
    etat.gen++;
    try {
      if (root.speechSynthesis) root.speechSynthesis.cancel();
    } catch (e) {}
  }
  function parler(txt, fin) {
    var ss = root.speechSynthesis,
      g = ++etat.gen;
    var fini = function () {
      if (g === etat.gen && fin) fin();
    };
    if (!ss || !etat.son || typeof root.SpeechSynthesisUtterance !== "function") return fini();
    try {
      ss.cancel();
    } catch (e) {}
    g = ++etat.gen;
    var parts = decouper(txt),
      i = 0,
      v = voixPour(LANGUES[etat.langue].tts) || voixPour("fr");
    var suite = function () {
      if (g !== etat.gen) return;
      if (i >= parts.length) {
        mode(etat.ecoute ? "ecoute" : "repos");
        return fin && fin();
      }
      var u = new root.SpeechSynthesisUtterance(parts[i++]);
      u.lang = v ? v.lang : "fr-FR";
      if (v) u.voice = v;
      u.rate = etat.vitesse;
      u.onend = suite;
      u.onerror = suite;
      try {
        ss.speak(u);
      } catch (e) {
        suite();
      }
    };
    mode("parle");
    suite();
  }
  /* Le bot dit quelque chose : affiché, lu, puis (dans un dialogue) le micro se rouvre tout seul. */
  function dit(affiche, parle, ecouteApres) {
    bulle("bot", affiche);
    var apres = function () {
      if (ecouteApres && etat.F) ecouter();
    };
    if (etat.son) parler(parle || affiche, apres);
    else if (ecouteApres && etat.F) apres();
  }

  /* --- Voix d'entrée --- */
  function majMic() {
    var u = etat.ui;
    if (!u) return;
    u.mic.classList.toggle("av-on", etat.ecoute);
    u.mic.setAttribute("aria-pressed", String(etat.ecoute));
    mode(etat.ecoute ? "ecoute" : etat.mode === "ecoute" ? "repos" : etat.mode);
    statut(etat.ecoute ? "Je vous écoute…" : "");
  }
  function arreterEcoute() {
    var r = etat.rec;
    etat.rec = null;
    etat.ecoute = false;
    if (r) {
      try {
        r.abort();
      } catch (e) {}
    }
    majMic();
  }
  function ecouter() {
    if (!SR) {
      etat.son = true;
      return dit(
        "Ce navigateur ne comprend pas la voix. Écrivez votre message.",
        "Ce navigateur ne comprend pas la voix. Écrivez votre message."
      );
    }
    arreterEcoute();
    stopParole();
    etat.parle = true;
    var rec = new SR(),
      recu = false,
      err = "";
    etat.rec = rec;
    rec.lang = LANGUES[etat.langue].stt;
    rec.interimResults = true;
    rec.continuous = false;
    rec.maxAlternatives = 1;
    rec.onresult = function (e) {
      var t = "",
        prov = "";
      for (var i = e.resultIndex; i < e.results.length; i++) {
        if (e.results[i].isFinal) t += e.results[i][0].transcript + " ";
        else prov += e.results[i][0].transcript + " ";
      }
      t = t.trim();
      if (etat.ui) etat.ui.live.textContent = t ? "" : prov.trim().slice(0, 160);
      if (t) {
        recu = true;
        etat.essaisMic = 0;
        vibre([15, 40, 15]);
        traiter(t);
      }
    };
    rec.onerror = function (e) {
      err = e && e.error ? e.error : "erreur";
    };
    rec.onend = function () {
      if (etat.rec !== rec) return;
      etat.rec = null;
      etat.ecoute = false;
      majMic();
      if (!recu) silence(err);
    };
    try {
      rec.start();
      etat.ecoute = true;
      vibre(20);
      majMic();
    } catch (e) {
      etat.rec = null;
    }
  }
  function silence(err) {
    var dansDialogue = !!etat.F;
    if (err === "not-allowed" || err === "service-not-allowed") {
      etat.son = true;
      return dit(
        "Le micro est bloqué. Autorisez le micro pour ce site dans les réglages du navigateur.",
        "Le micro est bloqué. Autorisez le micro pour ce site dans les réglages du navigateur."
      );
    }
    if (err === "language-not-supported" || err === "bad-grammar") {
      if (etat.langue !== "fr") {
        choisirLangue("fr", true);
        return ecouter();
      }
    }
    if (err === "network")
      return dit(
        "La reconnaissance de la voix demande une connexion internet.",
        "La reconnaissance de la voix demande une connexion internet."
      );
    if (err === "aborted") return;
    if (++etat.essaisMic <= 2 && dansDialogue)
      return dit("Je n'ai rien entendu. Répétez, s'il vous plaît.", "Je n'ai rien entendu. Répétez, s'il vous plaît.", true);
    etat.essaisMic = 0;
    if (dansDialogue)
      dit(
        "Je n'ai rien entendu. Appuyez sur le bouton Parler quand vous voulez continuer.",
        "Je n'ai rien entendu. Appuyez sur le bouton Parler quand vous voulez continuer."
      );
  }
  function choisirLangue(code, silencieux) {
    if (!LANGUES[code]) code = "fr";
    var ok = code === "fr" || !!voixPour(LANGUES[code].tts);
    if (!ok) {
      etat.langue = "fr";
      if (etat.ui) etat.ui.lang.value = "fr";
      if (etat.ui && !silencieux) {
        etat.son = true;
        majSon();
      }
      return dit(
        "La voix en " + LANGUES[code].nom + " n'est pas disponible sur ce téléphone. Je continue en français.",
        "La voix en " + LANGUES[code].nom + " n'est pas disponible sur ce téléphone. Je continue en français."
      );
    }
    etat.langue = code;
    if (etat.ui) etat.ui.lang.value = code;
  }
  function majSon() {
    var u = etat.ui;
    if (!u) return;
    u.son.setAttribute("aria-pressed", String(etat.son));
    u.son.textContent = etat.son ? "🔊 Voix" : "🔇 Voix";
    if (!etat.son) stopParole();
  }

  /* --- Questions libres : envoyées au chat existant, la réponse est lue à voix haute --- */
  function versChat(txt) {
    var u = etat.ui;
    if (u.go.disabled) return dit("Une réponse est en cours. Patientez un instant.", "Une réponse est en cours. Patientez un instant.");
    u.q.value = String(txt).slice(0, 600);
    if (u.fm.requestSubmit) u.fm.requestSubmit();
    else u.go.click();
    mode("pense");
  }

  /* --- Dialogues guidés --- */
  function fin(msg, parle) {
    etat.F = null;
    arreterEcoute();
    if (msg) dit(msg, parle || msg);
  }
  function question(etape, affiche, parle) {
    etat.F.etape = etape;
    etat.F.essais = 0;
    dit(affiche, parle || affiche, true);
  }
  function reessayer(affiche, parle) {
    var F = etat.F;
    if (++F.essais > 2) return fin("Je n'arrive pas à vous comprendre. Vous pouvez venir à la mairie ou réessayer plus tard.");
    dit(affiche, parle || affiche, true);
  }
  function commencer(nom, souhait) {
    if (!slug()) return;
    etat.F = { nom: nom, etape: "consent", d: { souhait: souhait || null }, essais: 0 };
    mode(etat.mode);
    var t =
      nom === "suivi"
        ? "Pour suivre votre demande, j'ai besoin de votre numéro de suivi et de votre téléphone. Ils sont envoyés à la mairie pour retrouver votre dossier. Voulez-vous continuer ?"
        : "Pour faire votre demande, j'ai besoin de votre nom et de votre téléphone. Ils sont envoyés à la mairie. Voulez-vous continuer ?";
    dit(t, t, true);
  }
  function traiter(txt) {
    txt = String(txt || "").trim();
    if (!txt || !etat.ui) return;
    if (veutArreter(txt)) {
      bulle("me", txt.slice(0, 300));
      return fin("D'accord, j'arrête. Appuyez sur Parler quand vous voulez.");
    }
    if (etat.F) {
      bulle("me", txt.slice(0, 300));
      return suite(txt);
    }
    var it = intention(txt);
    if (it && slug()) {
      bulle("me", txt.slice(0, 300));
      return commencer(it, txt);
    }
    versChat(txt);
  }
  function suite(txt) {
    var F = etat.F,
      yn = ouiNon(txt),
      d = F.d;
    switch (F.etape) {
      case "consent":
        if (yn === false) return fin("D'accord, je ne continue pas.");
        if (yn !== true) return reessayer("Répondez par oui ou par non, s'il vous plaît.");
        if (F.nom === "suivi")
          return question(
            "s_num",
            "Dites votre numéro de suivi, chiffre par chiffre. Il commence par F, I, M.",
            "Dites votre numéro de suivi, chiffre par chiffre. Il commence par F I M."
          );
        return chargerDemarches();
      /* --- suivre --- */
      case "s_num": {
        var n = numeroDepuis(txt);
        if (!n) return reessayer("Je n'ai pas bien compris le numéro. Redites-le chiffre par chiffre.");
        d.num = n;
        return question("s_num_ok", "J'ai compris : " + n + ". C'est bien cela ?", "J'ai compris : " + epeler(n) + ". C'est bien cela ?");
      }
      case "s_num_ok":
        if (yn === true) return question("s_tel", "Dites maintenant votre numéro de téléphone.");
        if (yn === false) return question("s_num", "Redites votre numéro de suivi, chiffre par chiffre.");
        return reessayer("Répondez par oui ou par non.");
      case "s_tel": {
        var tel = telDepuis(txt);
        if (!tel) return reessayer("Je n'ai pas bien compris le téléphone. Redites-le chiffre par chiffre.");
        d.tel = tel;
        return question(
          "s_tel_ok",
          "J'ai compris : " + tel + ". C'est bien cela ?",
          "J'ai compris : " + tel.split("").join(" ") + ". C'est bien cela ?"
        );
      }
      case "s_tel_ok":
        if (yn === true) return chercherSuivi();
        if (yn === false) return question("s_tel", "Redites votre numéro de téléphone.");
        return reessayer("Répondez par oui ou par non.");
      /* --- démarrer une demande --- */
      case "d_choix": {
        if (/\b(liste|autres|suivant)\b/.test(norm(txt))) return listerDemarches(true);
        var r = choisirDemarche(txt, etat.demarches);
        if (!r) return reessayer("Je n'ai pas trouvé cette démarche. Dites son nom, ou dites : liste.");
        if (r.ambigus) {
          var noms = r.ambigus
            .map(function (x) {
              return x.titre;
            })
            .join(", ou ");
          return reessayer("Plusieurs démarches correspondent : " + noms + ". Laquelle ?");
        }
        d.dem = r.item;
        return question("d_ok", "Vous voulez : " + r.item.titre + ". C'est bien cela ?");
      }
      case "d_ok":
        if (yn === true) return question("d_nom", "Dites votre prénom et votre nom.");
        if (yn === false) return listerDemarches(false);
        return reessayer("Répondez par oui ou par non.");
      case "d_nom": {
        var nom = txt.replace(/\s+/g, " ").trim();
        if (nom.length < 2 || nom.length > 120) return reessayer("Je n'ai pas compris votre nom. Redites votre prénom et votre nom.");
        d.nom = nom;
        return question("d_tel", "Merci. Dites votre numéro de téléphone.");
      }
      case "d_tel": {
        var t2 = telDepuis(txt);
        if (!t2) return reessayer("Je n'ai pas bien compris le téléphone. Redites-le chiffre par chiffre.");
        d.tel = t2;
        return question(
          "d_tel_ok",
          "J'ai compris : " + t2 + ". C'est bien cela ?",
          "J'ai compris : " + t2.split("").join(" ") + ". C'est bien cela ?"
        );
      }
      case "d_tel_ok":
        if (yn === true) return question("d_msg", "Expliquez en une phrase ce que vous demandez.");
        if (yn === false) return question("d_tel", "Redites votre numéro de téléphone.");
        return reessayer("Répondez par oui ou par non.");
      case "d_msg": {
        var m = txt.replace(/\s+/g, " ").trim();
        if (m.length < 5) return reessayer("C'est un peu court. Expliquez votre demande avec quelques mots de plus.");
        d.msg = m.slice(0, 500);
        var rec =
          "Je vais envoyer : " +
          d.dem.titre +
          ". Nom : " +
          d.nom +
          ". Téléphone : " +
          d.tel +
          ". Message : " +
          d.msg +
          ". Dois-je envoyer ?";
        return question("d_final", rec, rec.replace(d.tel, d.tel.split("").join(" ")));
      }
      case "d_final":
        if (yn === true) return envoyerDemande();
        if (yn === false) return question("d_corr", "Que voulez-vous changer : la démarche, le nom, le téléphone ou le message ?");
        return reessayer("Répondez par oui ou par non.");
      case "d_corr": {
        var n2 = norm(txt);
        if (/demarche/.test(n2)) return listerDemarches(false);
        if (/\bnom\b/.test(n2)) return question("d_nom", "Redites votre prénom et votre nom.");
        if (/telephone|numero/.test(n2)) return question("d_tel", "Redites votre numéro de téléphone.");
        if (/message|demande/.test(n2)) return question("d_msg", "Redites votre demande en une phrase.");
        return reessayer("Dites : la démarche, le nom, le téléphone ou le message.");
      }
    }
    fin();
  }
  function api(corps) {
    mode("pense");
    var libere = function () {
      if (etat.mode === "pense") mode(etat.ecoute ? "ecoute" : "repos");
    };
    return root
      .fetch(URL_DEMANDE, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(corps),
        signal: root.AbortSignal && root.AbortSignal.timeout ? root.AbortSignal.timeout(30000) : undefined
      })
      .then(function (r) {
        return r.json().then(
          function (x) {
            return { status: r.status, data: x || {} };
          },
          function () {
            return { status: r.status, data: {} };
          }
        );
      })
      .then(
        function (r) {
          libere();
          return r;
        },
        function (e) {
          libere();
          throw e;
        }
      );
  }
  /* Liste des démarches gardée 10 minutes dans l'onglet : évite un aller-retour réseau et ménage la limite de débit. */
  function cacheDemarches(l) {
    try {
      var k = "av_dem:" + slug();
      if (l) return root.sessionStorage.setItem(k, JSON.stringify({ t: Date.now(), l: l }));
      var x = JSON.parse(root.sessionStorage.getItem(k) || "null");
      var ok =
        x && Date.now() - x.t < 600000 && Array.isArray(x.l)
          ? x.l.filter(function (d) {
              return d && typeof d.id === "string" && typeof d.titre === "string";
            })
          : [];
      return ok.length ? ok : null;
    } catch (e) {
      return null;
    }
  }
  /* Message de panne : code affiché (aide au dépannage), jamais lu à voix haute. */
  function panne(r) {
    if (r.status === 429) return ["Trop de demandes pour le moment. Réessayez plus tard ou passez à la mairie."];
    if (r.status === 403)
      return ["La voix n'est pas encore activée pour cette commune. Utilisez le bouton Démarrer une demande ou passez à la mairie."];
    var t = "Le service ne répond pas pour le moment. Utilisez le bouton Démarrer une demande ou passez à la mairie.";
    return [t + " (code " + r.status + ")", t];
  }
  /* Si le citoyen a déjà nommé la démarche (« je voudrais un certificat de résidence »), on passe directement à la confirmation. */
  function apresListe() {
    var F = etat.F,
      s = F.d.souhait,
      r = s ? choisirDemarche(s, etat.demarches) : null;
    F.d.souhait = null;
    F.d.page = 0;
    if (r && r.item) {
      F.d.dem = r.item;
      return question("d_ok", "Vous voulez : " + r.item.titre + ". C'est bien cela ?");
    }
    listerDemarches(false);
  }
  function chargerDemarches() {
    var F = etat.F,
      memo = cacheDemarches();
    if (memo) {
      etat.demarches = memo;
      return apresListe();
    }
    statut("Je cherche les démarches…");
    api({ action: "liste", commune: slug() }).then(
      function (r) {
        statut("");
        if (etat.F !== F) return;
        if (r.status !== 200) {
          var pn = panne(r);
          return fin(pn[0], pn[1]);
        }
        var l = Array.isArray(r.data.demarches) ? r.data.demarches : [];
        if (!l.length) return fin("Cette mairie n'a pas encore de démarches disponibles en ligne. Passez à la mairie.");
        etat.demarches = l;
        cacheDemarches(l);
        apresListe();
      },
      function () {
        statut("");
        if (etat.F === F) fin("Connexion impossible. Vérifiez votre réseau puis réessayez.");
      }
    );
  }
  function listerDemarches(suivante) {
    var F = etat.F,
      l = etat.demarches || [],
      p = suivante ? (F.d.page || 0) + 1 : 0;
    if (p * 5 >= l.length) p = 0;
    F.d.page = p;
    var noms = l.slice(p * 5, p * 5 + 5).map(function (x) {
      return x.titre;
    });
    var t =
      "Quelle démarche voulez-vous faire ? Par exemple : " +
      noms.join(", ") +
      (l.length > 5 ? ". Pour entendre d'autres démarches, dites : liste." : ".");
    question("d_choix", t);
  }
  function chercherSuivi() {
    var F = etat.F,
      d = F.d;
    statut("Je cherche votre dossier…");
    root
      .fetch(SB + "/rest/v1/rpc/suivi_public", {
        method: "POST",
        headers: { "Content-Type": "application/json", apikey: CLE },
        body: JSON.stringify({ p_num: d.num, p_tel: d.tel }),
        signal: root.AbortSignal && root.AbortSignal.timeout ? root.AbortSignal.timeout(20000) : undefined
      })
      .then(function (r) {
        return r.json().then(
          function (x) {
            return { status: r.status, data: x };
          },
          function () {
            return { status: r.status, data: null };
          }
        );
      })
      .then(
        function (r) {
          statut("");
          if (etat.F !== F) return;
          if (r.data && r.data.code === "54000") return fin("Trop d'essais. Réessayez dans une heure ou passez à la mairie.");
          var x = Array.isArray(r.data) ? r.data[0] : r.data;
          if (r.status !== 200 || !x || !x.num_suivi)
            return fin("Je n'ai trouvé aucune demande. Vérifiez le numéro et le téléphone, puis réessayez.");
          fin();
          dit(phraseSuivi(x, false), phraseSuivi(x, true));
        },
        function () {
          statut("");
          if (etat.F === F) fin("Connexion impossible. Vérifiez votre réseau puis réessayez.");
        }
      );
  }
  function envoyerDemande() {
    var F = etat.F,
      d = F.d;
    statut("J'envoie votre demande…");
    api({ action: "creer", commune: slug(), demarche: d.dem.id, nom: d.nom, contact: d.tel, message: d.msg }).then(
      function (r) {
        statut("");
        if (etat.F !== F) return;
        if (r.status === 200 && r.data.num_suivi) {
          var n = String(r.data.num_suivi);
          fin();
          return dit(
            "Votre demande est enregistrée. Numéro de suivi : " + n + ". Gardez-le bien.",
            "Votre demande est enregistrée. Votre numéro de suivi est : " +
              epeler(n) +
              ". Je le répète : " +
              epeler(n) +
              ". Notez-le ou demandez à quelqu'un de le noter. La mairie vous contactera."
          );
        }
        var msg =
          typeof r.data.error === "string" && r.data.error ? r.data.error : "L'envoi a échoué. Réessayez plus tard ou passez à la mairie.";
        if (r.status === 422)
          return question("d_corr", msg + " Que voulez-vous changer : la démarche, le nom, le téléphone ou le message ?");
        if (r.status !== 200 && r.status !== 429 && !(typeof r.data.error === "string" && r.data.error)) {
          var pe = panne(r);
          return fin(pe[0], pe[1]);
        }
        fin(msg);
      },
      function () {
        statut("");
        if (etat.F === F) fin("Connexion impossible. Votre demande n'a pas été envoyée. Réessayez.");
      }
    );
  }

  /* --- Intégration au widget existant --- */
  function marquerExistants() {
    var l = etat.ui.fil.querySelectorAll(".ac-m");
    for (var i = 0; i < l.length; i++) deja.add(l[i]);
  }
  function lireBot(n) {
    if (!etat.son || !etat.parle || deja.has(n) || n.getAttribute("data-av")) return;
    var t = (n.textContent || "").trim();
    if (!t || t === "…") return;
    deja.add(n);
    parler(t);
  }
  function brancher() {
    var box = doc.querySelector(".ac-box"),
      fil = box && box.querySelector(".ac-fil"),
      fm = box && box.querySelector(".ac-fm");
    if (!box || !fil || !fm || etat.ui) return !!etat.ui;
    var q = fm.querySelector(".ac-q"),
      go = fm.querySelector(".ac-go");
    if (!q || !go) return false;
    var bar = el("div", "av-bar");
    bar.setAttribute("data-etat", "repos");
    var mic = el("button", "av-mic", LIBELLES.repos);
    mic.type = "button";
    mic.setAttribute("aria-pressed", "false");
    mic.setAttribute("aria-label", "Parler à l'assistant");
    var onde = el("div", "av-onde");
    onde.setAttribute("aria-hidden", "true");
    for (var b = 0; b < 5; b++) onde.appendChild(el("i"));
    var live = el("div", "av-live");
    live.setAttribute("aria-hidden", "true");
    var chips = el("div", "av-chips");
    chips.setAttribute("role", "group");
    chips.setAttribute("aria-label", "Raccourcis");
    RACCOURCIS.forEach(function (c) {
      var bt = el("button", "av-chip", c[0]);
      bt.type = "button";
      bt.addEventListener("click", function () {
        marquerExistants();
        etat.son = true;
        majSon();
        traiter(c[1]);
      });
      chips.appendChild(bt);
    });
    var ligne = el("div", "av-ln");
    var lang = el("select", "av-lang");
    lang.setAttribute("aria-label", "Langue");
    Object.keys(LANGUES).forEach(function (k) {
      var o = el("option", "", LANGUES[k].nom);
      o.value = k;
      lang.appendChild(o);
    });
    var son = el("button", "av-son", "🔇 Voix");
    son.type = "button";
    son.setAttribute("aria-pressed", "false");
    var vi = Math.max(0, Math.min(VITESSES.length - 1, parseInt(lire("vit"), 10) || 1));
    etat.vitesse = VITESSES[vi][0];
    var vit = el("button", "av-vit", VITESSES[vi][1]);
    vit.type = "button";
    vit.setAttribute("aria-label", "Vitesse de la voix");
    var stop = el("button", "av-stop", "⏹ Arrêter");
    stop.type = "button";
    ligne.appendChild(lang);
    ligne.appendChild(son);
    ligne.appendChild(vit);
    ligne.appendChild(stop);
    var st = el("div", "av-st");
    st.setAttribute("role", "status");
    st.setAttribute("aria-live", "polite");
    var note = el(
      "div",
      "av-note",
      "La voix est traitée par votre navigateur (elle peut passer par Google ou Apple). La mairie n'enregistre rien."
    );
    bar.appendChild(mic);
    bar.appendChild(onde);
    bar.appendChild(live);
    bar.appendChild(chips);
    bar.appendChild(ligne);
    bar.appendChild(st);
    bar.appendChild(note);
    box.insertBefore(bar, fm);
    etat.ui = {
      box: box,
      bar: bar,
      fil: fil,
      fm: fm,
      q: q,
      go: go,
      mic: mic,
      lang: lang,
      son: son,
      stop: stop,
      st: st,
      live: live,
      chips: chips,
      vit: vit
    };
    var l0 = lire("lang");
    if (l0 && LANGUES[l0] && (l0 === "fr" || voixPour(LANGUES[l0].tts))) {
      etat.langue = l0;
      lang.value = l0;
    }
    mode("repos");
    vit.addEventListener("click", function () {
      vi = (vi + 1) % VITESSES.length;
      etat.vitesse = VITESSES[vi][0];
      vit.textContent = VITESSES[vi][1];
      ecrire("vit", String(vi));
    });
    mic.addEventListener("click", function () {
      if (etat.ecoute) return arreterEcoute();
      marquerExistants();
      etat.son = true;
      majSon();
      ecouter();
    });
    son.addEventListener("click", function () {
      if (!etat.son) marquerExistants();
      etat.son = !etat.son;
      etat.parle = etat.parle || etat.son;
      majSon();
    });
    stop.addEventListener("click", function () {
      stopParole();
      fin();
    });
    lang.addEventListener("change", function () {
      choisirLangue(lang.value, false);
      ecrire("lang", etat.langue);
    });
    /* Pendant un dialogue guidé, le texte tapé est aussi une réponse (et ne part pas vers le chat). */
    box.addEventListener(
      "submit",
      function (e) {
        if (!etat.F) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        var t = q.value;
        q.value = "";
        traiter(t);
      },
      true
    );
    var minuteur = 0;
    new root.MutationObserver(function () {
      if (minuteur) root.clearTimeout(minuteur);
      minuteur = root.setTimeout(function () {
        minuteur = 0;
        var bots = fil.querySelectorAll(".ac-m.bot"),
          t = bots.length ? (bots[bots.length - 1].textContent || "").trim() : "";
        if (bots.length) lireBot(bots[bots.length - 1]);
        if (etat.mode === "pense" && t && t !== "…") mode(etat.ecoute ? "ecoute" : "repos");
      }, 350);
    }).observe(fil, { childList: true, subtree: true, characterData: true });
    box.addEventListener("keydown", function (e) {
      if (e.key === "Escape") {
        stopParole();
        arreterEcoute();
      }
    });
    if (root.speechSynthesis)
      root.speechSynthesis.onvoiceschanged = function () {
        cacheVoix = {};
      };
    return true;
  }
  function installer() {
    if (!brancher()) {
      var obs = new root.MutationObserver(function () {
        if (brancher()) obs.disconnect();
      });
      obs.observe(doc.body, { childList: true, subtree: true });
    }
  }
  /* Interrupteur Super Admin « assistant_voix » : sans un « true » explicite du serveur, rien n'est ajouté à la page. */
  try {
    root
      .fetch(SB + "/rest/v1/rpc/assistant_voix_active", {
        method: "POST",
        headers: { apikey: CLE, "Content-Type": "application/json" },
        body: "{}"
      })
      .then(function (r) {
        return r.json();
      })
      .then(function (actif) {
        if (actif === true) installer();
      })
      .catch(function () {});
  } catch (e) {}
})(typeof window !== "undefined" ? window : null);
