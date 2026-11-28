/* Paie municipale Sénégal : moteur de calcul pur (sans DOM, sans réseau), export/import Excel (.xlsx) et CSV.
   Barèmes 2026 issus de « Calcul de la paie municipale au Sénégal » (CGI art. 168/173/174, IPRES, CSS, CFCE, TRIMF).
   Les paramètres sont surchargeables par commune (table paie_parametres, date d'effet). Tests : node tests/paie-calc.test.js */
(function (root) {
  "use strict";
  const BAREME = [[630000, 0], [1500000, 0.2], [4000000, 0.3], [8000000, 0.35], [13500000, 0.37], [50000000, 0.4], [null, 0.43]];
  const REDUCTION = { 1: [0, 0, 0], 1.5: [0.1, 100000, 300000], 2: [0.15, 200000, 650000], 2.5: [0.2, 300000, 1100000], 3: [0.25, 400000, 1650000], 3.5: [0.3, 500000, 2030000], 4: [0.35, 600000, 2490000], 4.5: [0.4, 700000, 2755000], 5: [0.45, 800000, 3180000] };
  const TRIMF = [[600000, 900], [1000000, 3600], [2000000, 4800], [7000000, 12000], [12000000, 18000], [null, 36000]];
  const DEFAUT = {
    date_effet: "2026-01-01",
    valeur_point: 56.43, taux_residence: 0.14, taux_complement: 0.2, indemnite_sujetion: 15000,
    indemnite_non_fonctionnaire: 70000,
    ipres: { taux_sal: 0.056, taux_emp: 0.084, plafond: 432000 },
    ipres_cadre: { taux_sal: 0.024, taux_emp: 0.036, plafond: 1296000 },
    css: { taux_famille: 0.07, taux_at: 0.01, plafond: 63000 },
    cfce: 0.03,
    ipm: { taux_sal: 0, taux_emp: 0, plancher: 60000, plafond: 250000 },
    pension: { taux_sal: 0, taux_emp: 0 },
    ir: { deduction_taux: 0.3, deduction_plafond: 900000, arrondi: 1000, bareme: BAREME, reduction: REDUCTION },
    trimf: TRIMF
  };
  const isO = x => x && typeof x === "object" && !Array.isArray(x);
  const fusion = (b, o) => {
    const r = Array.isArray(b) ? b.slice() : Object.assign({}, b);
    if (!isO(o)) return r;
    for (const k of Object.keys(o)) r[k] = isO(o[k]) && isO(b[k]) ? fusion(b[k], o[k]) : o[k];
    return r;
  };
  /* Paramètres applicables à un mois : dernière ligne dont date_effet <= mois, fusionnée sur le défaut. */
  const parametres = (lignes, mois) => {
    const m = String(mois || "9999-12-31").slice(0, 10);
    const L = (lignes || []).filter(x => x && x.date_effet && String(x.date_effet).slice(0, 10) <= m).sort((a, b) => String(a.date_effet).localeCompare(String(b.date_effet)));
    return L.reduce((p, x) => fusion(p, typeof x.valeurs === "string" ? JSON.parse(x.valeurs) : x.valeurs), DEFAUT);
  };
  const N = v => (isFinite(+v) ? +v : 0);
  const R = v => Math.round(N(v));
  const impotBareme = (base, P) => {
    let reste = Math.max(0, N(base)), bas = 0, t = 0;
    for (const [haut, taux] of P.ir.bareme) {
      const h = haut == null ? Infinity : haut;
      if (reste <= 0) break;
      const part = Math.min(reste, h - bas);
      t += part * taux; reste -= part; bas = h;
    }
    return R(t);
  };
  const partsValides = p => Math.min(5, Math.max(1, Math.round(N(p || 1) * 2) / 2));
  const reduction = (impot, parts, P) => {
    const r = P.ir.reduction[partsValides(parts)] || [0, 0, 0];
    return r[2] ? Math.min(r[2], Math.max(r[1], R(impot * r[0]))) : 0;
  };
  const trimfAnnuel = (brutAn, P) => { for (const [h, m] of P.trimf) if (h == null || brutAn < h) return m; return 0; };
  /* a : { statut:'fonctionnaire'|'non_fonctionnaire', cadre, salaire_base, indice, indemnites, indemnite_exoneree|null, parts_fiscales, parts_trimf, autres_retenues } */
  const calculer = (a, P) => {
    P = P || DEFAUT; a = a || {};
    const fonct = a.statut === "fonctionnaire", al = [];
    const base = fonct ? R(N(a.indice) * N(P.valeur_point)) : R(a.salaire_base);
    if (fonct && !N(a.indice)) al.push("Indice non renseigné");
    if (fonct && !N(P.pension.taux_sal)) al.push("Taux de retenue pension fonctionnaire non paramétré");
    const indImp = R(N(a.indemnites) + (fonct ? base * (N(P.taux_residence) + N(P.taux_complement)) + N(P.indemnite_sujetion) : 0));
    const exo = a.indemnite_exoneree == null || a.indemnite_exoneree === "" ? (fonct ? 0 : R(P.indemnite_non_fonctionnaire)) : R(a.indemnite_exoneree);
    const soumis = base + indImp, brut = soumis + exo;
    const c = Math.min(soumis, P.ipres.plafond);
    const ipres = fonct ? 0 : R(c * P.ipres.taux_sal);
    const ipresCadre = !fonct && a.cadre ? R(Math.min(soumis, P.ipres_cadre.plafond) * P.ipres_cadre.taux_sal) : 0;
    const pension = fonct ? R(base * P.pension.taux_sal) : 0;
    const bIpm = Math.min(Math.max(soumis, P.ipm.plancher), P.ipm.plafond);
    const ipm = R(bIpm * P.ipm.taux_sal);
    const annuel = soumis * 12;
    const deduction = Math.min(R(annuel * P.ir.deduction_taux), P.ir.deduction_plafond);
    const ar = P.ir.arrondi || 1;
    const baseImp = Math.max(0, Math.floor((annuel - deduction) / ar) * ar);
    const irBrut = impotBareme(baseImp, P), red = reduction(irBrut, a.parts_fiscales, P);
    const ir = R(Math.max(0, irBrut - red) / 12);
    const trimf = R((trimfAnnuel(annuel, P) * partsValides(a.parts_trimf)) / 12);
    const autres = R(a.autres_retenues);
    const retenues = ipres + ipresCadre + pension + ipm + ir + trimf + autres;
    const pl = Math.min(soumis, P.css.plafond);
    const ch = {
      ipres: fonct ? 0 : R(c * P.ipres.taux_emp),
      ipres_cadre: !fonct && a.cadre ? R(Math.min(soumis, P.ipres_cadre.plafond) * P.ipres_cadre.taux_emp) : 0,
      css_famille: fonct ? 0 : R(pl * P.css.taux_famille),
      css_at: fonct ? 0 : R(pl * P.css.taux_at),
      cfce: fonct ? 0 : R(soumis * P.cfce),
      ipm: R(bIpm * P.ipm.taux_emp),
      pension: fonct ? R(base * P.pension.taux_emp) : 0
    };
    ch.total = Object.values(ch).reduce((s, x) => s + x, 0);
    if (retenues > brut) al.push("Retenues supérieures au brut : plafonnées au brut");
    const ret = Math.min(retenues, brut);
    return { base, indemnites_imposables: indImp, indemnite_exoneree: exo, brut_soumis: soumis, brut, ipres, ipres_cadre: ipresCadre, pension, ipm, deduction, base_imposable: baseImp, ir_avant_reduction: irBrut, reduction: red, ir, trimf, autres_retenues: autres, retenues: ret, net: brut - ret, charges: ch, cout_employeur: brut + ch.total, alertes: al };
  };
  const agentDepuis = r => ({
    statut: (r && r.statut_agent) || "non_fonctionnaire", cadre: !!(r && r.cadre), salaire_base: r && r.salaire_base, indice: r && r.indice,
    indemnites: r && r.indemnites, indemnite_exoneree: r ? r.indemnite_exoneree : null, parts_fiscales: (r && r.parts_fiscales) || 1,
    parts_trimf: (r && r.parts_trimf) || 1, autres_retenues: r && r.autres_retenues
  });

  /* ---------- CSV (import Excel enregistré en CSV) ---------- */
  const csvParse = t => {
    t = String(t || "").replace(/^\ufeff/, "");
    const sep = (t.split("\n")[0].match(/;/g) || []).length >= (t.split("\n")[0].match(/,/g) || []).length ? ";" : ",";
    const rows = []; let row = [], f = "", q = false;
    for (let i = 0; i < t.length; i++) {
      const ch = t[i];
      if (q) { if (ch === '"') { if (t[i + 1] === '"') { f += '"'; i++; } else q = false; } else f += ch; }
      else if (ch === '"') q = true;
      else if (ch === sep) { row.push(f); f = ""; }
      else if (ch === "\n" || ch === "\r") { if (ch === "\r" && t[i + 1] === "\n") i++; row.push(f); rows.push(row); row = []; f = ""; }
      else f += ch;
    }
    if (f !== "" || row.length) { row.push(f); rows.push(row); }
    return rows.filter(r => r.some(x => String(x).trim() !== ""));
  };

  /* ---------- XLSX minimal (zip « stored », sans dépendance) ---------- */
  const enc = new TextEncoder(), dec = new TextDecoder();
  const CRC = (() => { const t = []; for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
  const crc32 = b => { let c = 0xffffffff; for (let i = 0; i < b.length; i++) c = CRC[(c ^ b[i]) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
  const xe = s => String(s == null ? "" : s).replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  const col = i => { let s = ""; for (i++; i > 0; i = Math.floor((i - 1) / 26)) s = String.fromCharCode(65 + ((i - 1) % 26)) + s; return s; };
  const nomFeuille = (n, i) => String(n || "Feuille" + (i + 1)).replace(/[\[\]:*?\/\\]/g, " ").slice(0, 31);
  const feuilleXml = rows => {
    const larg = [];
    rows.forEach(r => r.forEach((v, j) => { larg[j] = Math.min(60, Math.max(larg[j] || 8, String(v == null ? "" : v).length + 2)); }));
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols>' +
      larg.map((w, j) => `<col min="${j + 1}" max="${j + 1}" width="${w}" customWidth="1"/>`).join("") + "</cols><sheetData>" +
      rows.map((r, i) => `<row r="${i + 1}">` + r.map((v, j) => {
        const ref = col(j) + (i + 1), s = i === 0 ? ' s="1"' : "";
        if (typeof v === "number" && isFinite(v)) return `<c r="${ref}"${s}><v>${v}</v></c>`;
        if (v == null || v === "") return "";
        return `<c r="${ref}"${s} t="inlineStr"><is><t xml:space="preserve">${xe(v)}</t></is></c>`;
      }).join("") + "</row>").join("") + "</sheetData></worksheet>";
  };
  const zipStore = files => {
    const parts = [], cen = []; let off = 0;
    const u16 = n => [n & 255, (n >>> 8) & 255], u32 = n => [n & 255, (n >>> 8) & 255, (n >>> 16) & 255, (n >>> 24) & 255];
    for (const [nom, data] of files) {
      const nb = enc.encode(nom), d = typeof data === "string" ? enc.encode(data) : data, c = crc32(d);
      const h = Uint8Array.from([0x50, 0x4b, 3, 4, 20, 0, 0, 8, 0, 0, 0, 0, 0x21, 0, ...u32(c), ...u32(d.length), ...u32(d.length), ...u16(nb.length), 0, 0]);
      parts.push(h, nb, d);
      cen.push(Uint8Array.from([0x50, 0x4b, 1, 2, 20, 0, 20, 0, 0, 8, 0, 0, 0, 0, 0x21, 0, ...u32(c), ...u32(d.length), ...u32(d.length), ...u16(nb.length), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, ...u32(off)]), nb);
      off += h.length + nb.length + d.length;
    }
    const cl = cen.reduce((s, x) => s + x.length, 0);
    const fin = Uint8Array.from([0x50, 0x4b, 5, 6, 0, 0, 0, 0, ...u16(files.length), ...u16(files.length), ...u32(cl), ...u32(off), 0, 0]);
    const all = parts.concat(cen, [fin]), out = new Uint8Array(all.reduce((s, x) => s + x.length, 0));
    let p = 0; for (const x of all) { out.set(x, p); p += x.length; }
    return out;
  };
  /* feuilles : [{ nom, lignes:[[en-têtes],[...]] }] -> Uint8Array (.xlsx) */
  const xlsxBuild = feuilles => {
    const F = feuilles.map((f, i) => ({ nom: nomFeuille(f.nom, i), lignes: f.lignes }));
    const ns = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"', hd = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
    return zipStore([
      ["[Content_Types].xml", hd + '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' + F.map((f, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join("") + "</Types>"],
      ["_rels/.rels", hd + '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'],
      ["xl/workbook.xml", hd + `<workbook ${ns} xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>` + F.map((f, i) => `<sheet name="${xe(f.nom)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join("") + "</sheets></workbook>"],
      ["xl/_rels/workbook.xml.rels", hd + '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' + F.map((f, i) => `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join("") + `<Relationship Id="rId${F.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`],
      ["xl/styles.xml", hd + `<styleSheet ${ns}><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs></styleSheet>`],
      ...F.map((f, i) => [`xl/worksheets/sheet${i + 1}.xml`, feuilleXml(f.lignes)])
    ]);
  };
  const dv = b => new DataView(b.buffer, b.byteOffset, b.byteLength);
  const inflate = async d => {
    const s = new Blob([d]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
    return new Uint8Array(await new Response(s).arrayBuffer());
  };
  const unent = s => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (m, n) => String.fromCharCode(+n)).replace(/&amp;/g, "&");
  /* ArrayBuffer/Uint8Array (.xlsx) -> lignes de la première feuille (tableau de tableaux) */
  const xlsxRead = async buf => {
    const b = buf instanceof Uint8Array ? buf : new Uint8Array(buf), v = dv(b);
    let e = b.length - 22; while (e >= 0 && v.getUint32(e, true) !== 0x06054b50) e--;
    if (e < 0) throw new Error("Fichier Excel (.xlsx) invalide.");
    const n = v.getUint16(e + 10, true); let p = v.getUint32(e + 16, true); const ent = {};
    for (let i = 0; i < n; i++) {
      const nl = v.getUint16(p + 28, true), xl = v.getUint16(p + 30, true), cl = v.getUint16(p + 32, true);
      ent[dec.decode(b.subarray(p + 46, p + 46 + nl))] = { m: v.getUint16(p + 10, true), cs: v.getUint32(p + 20, true), o: v.getUint32(p + 42, true) };
      p += 46 + nl + xl + cl;
    }
    const lire = async nom => {
      const x = ent[nom]; if (!x) return null;
      const nl = v.getUint16(x.o + 26, true), xl = v.getUint16(x.o + 28, true), d = b.subarray(x.o + 30 + nl + xl, x.o + 30 + nl + xl + x.cs);
      return dec.decode(x.m === 0 ? d : await inflate(d));
    };
    const nomF = Object.keys(ent).filter(k => /^xl\/worksheets\/sheet\d+\.xml$/.test(k)).sort((a, c) => parseInt(a.replace(/\D/g, "")) - parseInt(c.replace(/\D/g, "")))[0];
    const sh = nomF && (await lire(nomF));
    if (!sh) throw new Error("Aucune feuille trouvée dans le fichier Excel.");
    const ss = (await lire("xl/sharedStrings.xml")) || "", S = [];
    for (const m of ss.matchAll(/<si>([\s\S]*?)<\/si>/g)) S.push(unent([...m[1].matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map(x => x[1]).join("")));
    const rows = [];
    for (const m of sh.matchAll(/<c ([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const ref = /r="([A-Z]+)(\d+)"/.exec(m[1]); if (!ref) continue;
      const t = /t="(\w+)"/.exec(m[1]), body = m[2] || "", vv = /<v>([\s\S]*?)<\/v>/.exec(body), is = /<is>[\s\S]*?<\/is>/.exec(body);
      let val = "";
      if (t && t[1] === "s" && vv) val = S[+vv[1]] || "";
      else if (is) val = unent([...is[0].matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map(x => x[1]).join(""));
      else if (vv) val = t && t[1] === "str" ? unent(vv[1]) : isFinite(+vv[1]) && vv[1] !== "" ? +vv[1] : vv[1];
      const r = +ref[2] - 1; let c = 0; for (const ch of ref[1]) c = c * 26 + ch.charCodeAt(0) - 64;
      (rows[r] = rows[r] || [])[c - 1] = val;
    }
    return rows.filter(Boolean).map(r => Array.from(r, x => (x === undefined ? "" : x))).filter(r => r.some(x => String(x).trim() !== ""));
  };
  /* Import (Excel/CSV) : colonnes Matricule | Agent | Brut | Retenues -> mises à jour de lignes de paie */
  const num = x => { const n = typeof x === "number" ? x : parseFloat(String(x).replace(/[\s\u00a0\u202f]/g, "").replace(",", ".")); return isFinite(n) ? n : NaN; };
  const norm = s => String(s == null ? "" : s).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim();
  const importer = (rows, lignes) => {
    const maj = [], erreurs = [];
    if (!rows || rows.length < 2) return { maj, erreurs: ["Fichier vide."] };
    const h = rows[0].map(norm), iM = h.findIndex(x => x.startsWith("matricule")), iA = h.findIndex(x => x.startsWith("agent") || x === "nom"),
      iB = h.findIndex(x => x.startsWith("brut")), iR = h.findIndex(x => x.startsWith("retenue"));
    if (iB < 0 || iR < 0 || (iM < 0 && iA < 0)) return { maj, erreurs: ["En-têtes attendus : Matricule, Agent, Brut, Retenues."] };
    const vus = new Set();
    rows.slice(1).forEach((r, i) => {
      const mat = iM >= 0 ? String(r[iM] == null ? "" : r[iM]).trim() : "", ag = iA >= 0 ? norm(r[iA]) : "";
      const l = lignes.find(x => (mat && String(x.matricule || "").trim() === mat) || (!mat && ag && norm(x.nom) === ag));
      const b = num(r[iB]), re = num(r[iR]);
      if (!l) return erreurs.push(`Ligne ${i + 2} : agent introuvable (${mat || r[iA] || "?"}).`);
      if (vus.has(l.id)) return erreurs.push(`Ligne ${i + 2} : agent en double (${mat || r[iA]}).`);
      if (!(b >= 0) || !(re >= 0) || re > b) return erreurs.push(`Ligne ${i + 2} : montants invalides (brut ${r[iB]}, retenues ${r[iR]}).`);
      vus.add(l.id); maj.push({ ligne: l.id, brut: Math.round(b), retenues: Math.round(re) });
    });
    return { maj, erreurs };
  };
  const API = { DEFAUT, parametres, fusion, calculer, agentDepuis, impotBareme, reduction, trimfAnnuel, csvParse, xlsxBuild, xlsxRead, importer, crc32 };
  if (typeof module !== "undefined" && module.exports) module.exports = API;
  root.PaieCalc = API;
})(typeof globalThis !== "undefined" ? globalThis : this);
