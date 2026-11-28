# SYNCHRO 2026-11-28 : 16 patchs fusionnés sur la BASE

- Décision confirmée : consentement obligatoire au dépôt ; `parcours-demande-bout-en-bout` coche désormais `#fcons` (seule retouche d'intention d'un test).
- Partie suivi.html de ce test non exécutée (jsdom absent).
- Fusions : core.js, citoyen.js, mairie.html, index.html, secretariat.js, smoke.js, rls et historique des migrations, MAP, CI, CHANGELOG, CSS.
- Conflits : citoyen.js (i18n wolof + acteur) ; listes réunies sans doublon ; `?v=` de citoyen.js passé à 20261215.1.
- mairie.html : balise `</script>` perdue à la fusion et rétablie. Test interop : version la plus complète retenue.
- Migrations 20261211000100 : conformité garde ; cimetières→…0300, foncier→…0400, arrêtés→…0500, comptable→…0600, santé→…0700.
- Déchets 20261212000100→20261212000200 ; références et messages « migration non appliquée » mis à jour.
- Vérifié : node --check, smoke.js, intégrité des migrations, aucun doublon global ; sw.js inchangé (précache lu dans mairie.html).
- Tests : 68 réussis, 0 échec, 7 ignorés (jsdom absent, pas de réseau) ; `npm test` sort donc encore en erreur.
- Lignes > 140 hors commentaires : NON conforme, 750 (668 dans la BASE) ; ajouts venus des patchs, non réécrits ; Prettier absent.
- Non vérifié : SQL et scripts tests/postgres (pas de PostgreSQL), rendu navigateur, Edge Functions ; HEBERGEMENT.md (hors zip) non intégré.
