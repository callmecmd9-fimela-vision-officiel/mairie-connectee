/* Page publique /status.html : appelle la RPC sante() (aucune connexion requise, aucune donnée personnelle envoyée ni affichée). */
(function () {
  var URL_SB = "https://aiqegpijisspankpkwfj.supabase.co",
    KEY = "sb_publishable__Zc0adl_eD_PyMkaR5ACzA_-_yjwmbI",
    box = document.getElementById("st");
  function show(ok, version) {
    var d = document.createElement("div");
    d.className = ok ? "ok" : "ko";
    d.setAttribute("data-etat", ok ? "ok" : "ko");
    d.textContent = ok ? "ok · service opérationnel" : "ko · service indisponible";
    box.textContent = "";
    box.appendChild(d);
    if (ok && version) {
      var p = document.createElement("p");
      p.className = "mut";
      p.textContent = "Version : " + version;
      box.appendChild(p);
    }
  }
  var ctl = typeof AbortController === "function" ? new AbortController() : null,
    timer = setTimeout(function () {
      if (ctl) ctl.abort();
    }, 8000);
  fetch(URL_SB + "/rest/v1/rpc/sante", {
    method: "POST",
    headers: { apikey: KEY, Authorization: "Bearer " + KEY, "Content-Type": "application/json" },
    body: "{}",
    cache: "no-store",
    signal: ctl ? ctl.signal : undefined
  })
    .then(function (r) {
      return r.ok ? r.json() : null;
    })
    .then(function (j) {
      show(!!(j && j.ok === true), j && typeof j.version === "string" ? j.version.slice(0, 40) : "");
    })
    .catch(function () {
      show(false, "");
    })
    .then(function () {
      clearTimeout(timer);
    });
})();
