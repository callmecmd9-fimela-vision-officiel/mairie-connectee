# SYNCHRO — fusion de 16 patchs dans la BASE (MAJJ)

- Fusionnés : 17 sources (16 zips + HEBERGEMENT.md) ; 54 fichiers nouveaux, 18 copiés (1 patch), 15 fusionnés (≥2 patchs).
- Fusion 3 voies (`git merge-file`) : js/core.js propre. Conflits résolus à la main (les deux côtés gardés) :
  mairie.html (balises script : union ordonnée), js/citoyen.js (clés i18n wolof + acteur de la transparence),
  index.html, css/citoyen.css, CHANGELOG.md, tests/interop-lecture-seule.test.js (version interop, plus complète).
- Listes en ajout seul (union + dédoublonnage) : workflow postgres-concurrency.yml, PRODUCTION_VERSION_MAP.md,
  pendingFiles, tests/rls.test.js ; js/smoke.js recomposé depuis la BASE (liste de modules unique).
- Renommages (horodatage dupliqué) : comptable→…211000300, conformite→…211000400, arretes→…211000500,
  foncier→…211000600, sante→…211000700, transmissions_legalite→…212000200 ; références mises à jour.
- suivre_demande : 20261210000300 contient 20261210000200 (signature identique). Migrations idempotentes.
- Test modifié : parcours-demande-bout-en-bout coche #fcons (consentement rendu obligatoire par conformite) — validé par vous.
- Vérifié : node --check, smoke.js, migration-history-integrity, 68 tests verts, 0 collision JS, 0 clé dupliquée. sw.js inchangé : précache dynamique depuis mairie.html (nouveaux modules couverts).
- Non vérifiables : 7 tests SKIP (jsdom absent, réseau coupé) donc `npm test` sort en erreur ; lignes >140 car. (Prettier
  absent ; la BASE en a ~700, surtout des gabarits) ; scripts tests/postgres (pas de Postgres).
- À noter : « arretes » apparaît 2 fois dans SP.administration.subs (déjà le cas dans le patch arretes seul).
