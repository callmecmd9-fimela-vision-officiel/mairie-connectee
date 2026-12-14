(() => {
  const sb = supabase.createClient(
      "https://aiqegpijisspankpkwfj.supabase.co",
      "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI",
      {
        auth: { persistSession: false },
      },
    ),
    $ = (id) => document.getElementById(id),
    champs = [
      "type",
      "date_fait",
      "lieu",
      "personne",
      "sexe",
      "contact_nom",
      "contact_tel",
    ],
    uuid = () =>
      "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (c) =>
        (
          c ^
          (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (c / 4)))
        ).toString(16),
      );
  let id = uuid();
  $("date_fait").max = new Date().toISOString().slice(0, 10);
  $("f").addEventListener("submit", async (e) => {
    e.preventDefault();
    const b = $("f").querySelector("button");
    b.disabled = true;
    $("msg").textContent = "Envoi…";
    try {
      const p = Object.fromEntries(champs.map((k) => [k, $(k).value]));
      const r = await sb.rpc("sigec_signaler", {
        p_tel: $("tel").value,
        p_code: $("code").value,
        p: { id, ...p },
      });
      if (r.error) throw r.error;
      $("msg").textContent = r.data.ok
        ? "✅ Signalement envoyé. Rappelez à la famille d’aller déclarer."
        : r.data.message;
      if (r.data.ok) {
        champs.slice(1).forEach((k) => ($(k).value = ""));
        id = uuid();
      }
    } catch (x) {
      $("msg").textContent =
        "Pas de réseau ou service indisponible. Gardez cette page ouverte et réessayez.";
    }
    b.disabled = false;
  });
})();
