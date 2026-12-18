// Erreur de fournisseur : ne contient jamais la réponse du fournisseur, ni un secret, ni le texte du citoyen.
export class ErreurFournisseur extends Error {
  constructor(fournisseur, code) {
    super(`fournisseur ${fournisseur} : ${code}`);
    this.name = "ErreurFournisseur";
    this.fournisseur = fournisseur;
    this.code = code; // « http_502 », « timeout », « reponse_vide », « non_disponible »…
  }
}

// Remplace toute valeur secrète par *** (journaux, messages d'erreur).
export function masquer(texte, secrets = []) {
  let t = String(texte ?? "");
  for (const s of secrets) if (s && String(s).length >= 6) t = t.split(String(s)).join("***");
  return t;
}
