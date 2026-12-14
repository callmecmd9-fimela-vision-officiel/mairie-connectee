(() => {
  const sb = supabase.createClient("https://aiqegpijisspankpkwfj.supabase.co", "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI", {
      auth: { persistSession: false }
    }),
    $ = id => document.getElementById(id),
    champs = ["type", "date_fait", "lieu", "personne", "sexe", "contact_nom", "contact_tel"],
    CLE = "mc-sigec-attente",
    uuid = () =>
      "10000000-1000-4000-8000-100000000000".replace(/[018]/g, c =>
        (c ^ (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (c / 4)))).toString(16)
      );
  let id = uuid(),
    envoi = false;
  $("date_fait").max = new Date().toISOString().slice(0, 10);

  /* File d'attente locale : seuls les signalements non transmis y sont gardés (jamais le code ni le téléphone du relais).
     Chaque entrée porte son identifiant : un renvoi ne crée jamais de doublon côté serveur. Entrées de plus de 7 jours abandonnées. */
  const lire = () => {
      try {
        const a = JSON.parse(localStorage.getItem(CLE) || "[]");
        return (Array.isArray(a) ? a : []).filter(x => x && x.p && x.p.id && Date.now() - x.t < 7 * 864e5).slice(-20);
      } catch (e) {
        return [];
      }
    },
    ecrire = a => {
      try {
        if (a.length) localStorage.setItem(CLE, JSON.stringify(a));
        else localStorage.removeItem(CLE);
      } catch (e) {}
    },
    resume = () => {
      const n = lire().length;
      $("att").textContent = n
        ? n + " signalement(s) en attente d'envoi sur ce téléphone. Saisissez votre téléphone et votre code, puis touchez « Envoyer »."
        : "";
    },
    appel = p => sb.rpc("sigec_signaler", { p_tel: $("tel").value, p_code: $("code").value, p });

  /* Retourne "ok" (tout est parti ou rien en attente), "refus" (code refusé ou limite atteinte : message affiché) ou "reseau". */
  async function vider() {
    let a = lire();
    while (a.length) {
      let r;
      try {
        r = await appel(a[0].p);
      } catch (x) {
        return "reseau";
      }
      if (r.error) return "reseau";
      if (!r.data.ok && /accès refusé|limite/i.test(r.data.message || "")) {
        $("msg").textContent = r.data.message;
        return "refus";
      }
      a = a.slice(1); /* envoyé, ou rejeté définitivement (données invalides) : on ne le renvoie pas indéfiniment */
      ecrire(a);
    }
    return "ok";
  }

  async function transmettre() {
    if (envoi || !$("tel").value || !$("code").value || !lire().length) return;
    envoi = true;
    if ((await vider()) == "ok") $("msg").textContent = "✅ Signalements en attente envoyés.";
    envoi = false;
    resume();
  }

  $("f").addEventListener("submit", async e => {
    e.preventDefault();
    if (envoi) return;
    envoi = true;
    const b = $("f").querySelector("button");
    b.disabled = true;
    $("msg").textContent = "Envoi…";
    const p = { id, ...Object.fromEntries(champs.map(k => [k, $(k).value])) };
    try {
      const v = await vider();
      if (v == "refus") throw new Error("refus");
      if (v == "reseau") throw new Error("reseau");
      const r = await appel(p);
      if (r.error) throw new Error("reseau");
      $("msg").textContent = r.data.ok ? "✅ Signalement envoyé. Rappelez à la famille d’aller déclarer." : r.data.message;
      if (r.data.ok) {
        champs.slice(1).forEach(k => ($(k).value = ""));
        id = uuid();
      }
    } catch (x) {
      if (x.message == "reseau") {
        const a = lire().filter(y => y.p.id !== p.id);
        a.push({ t: Date.now(), p });
        ecrire(a);
        champs.slice(1).forEach(k => ($(k).value = ""));
        id = uuid();
        $("msg").textContent =
          "Pas de réseau. Votre signalement est gardé sur ce téléphone : il partira dès que le réseau revient (gardez cette page ouverte).";
      }
    }
    envoi = false;
    b.disabled = false;
    resume();
  });
  window.addEventListener("online", transmettre);
  setInterval(transmettre, 60000);
  resume();
})();
