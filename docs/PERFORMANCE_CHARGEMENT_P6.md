# Performance de chargement — P6 (29/11/2026)

Mesures : `node scripts/mesurer-chargement.js [--dir <racine>]` (statique : fichiers + règles de `_headers`). Aucune mesure en navigateur réel : les temps en secondes restent à relever (Lighthouse / onglet Réseau) après déploiement.

## Avant / après — mairie.html

| Mesure | Avant | Après |
|---|---|---|
| Requêtes JS + CSS locales | 57 | 57 |
| Octets locaux bruts (1re visite) | 1 005,5 Ko | 1 005,5 Ko |
| Octets locaux gzip / brotli (1re visite) | 312,7 / 279,2 Ko | 312,7 / 279,3 Ko |
| Scripts bloquant le parseur | 51 | 4 (pwa-init, theme, dstyle, guard) |
| Scripts différés | 1 | 48 |
| **Requêtes réseau, 2e visite et suivantes** | **57** (revalidation `no-cache`) | **0** |
| Cache-Control `/js/*`, `/css/*` | no-cache | public, max-age=31536000, immutable |

Gain principal : visites répétées sans aucun aller-retour réseau pour les scripts et styles (important sur réseau mobile lent), et rendu non bloqué par 47 scripts. La 1re visite ne transfère pas moins d'octets : minification et chargement à la demande non faits (voir « Non fait »).

## Ce qui change

| Fichier | Changement |
|---|---|
| `mairie.html` | `defer` sur 47 scripts locaux (ordre d'exécution conservé) ; 4 scripts restent synchrones par conception |
| `_headers` | `/js/*` et `/css/*` : cache immuable 1 an. `sw.js`, `*.html`, `/`, manifestes : inchangés (no-cache) |
| `scripts/versionner-assets.js` | `?v=` = empreinte SHA-256 (10 hex) du contenu, pour les 8 pages et les chargements dynamiques (`pwa-init.js` → enhance.js, a11y.js ; `demarches.js` → qr.js) |
| 8 pages `*.html`, `js/pwa-init.js`, `js/demarches.js` | références réécrites par l'outil (aucune autre ligne modifiée) |
| `tests/assets-versions.test.js` | échoue si une référence est périmée / sans empreinte, si les en-têtes ou l'ordre des scripts changent |
| 4 tests existants | regex `?v=` élargie : ancien format `AAAAMMJJ.n` **ou** empreinte ; `defer` toléré |

## Pourquoi c'est sûr

- **Immuable** : une URL `?v=<empreinte>` ne change jamais de contenu ; modifier un fichier change son URL. Les pages HTML restent `no-cache` : le prochain chargement lit les nouvelles URLs.
- **defer** : exécution dans l'ordre du document, avant `DOMContentLoaded`, même portée globale (les `const` partagés entre scripts fonctionnent). Turnstile : le rendu est protégé par `window.turnstile` et `tsReady` re-rend si besoin. `supabase.js` (`document.currentScript`) reste valide en defer.
- **Service worker non modifié** (`mc-v14`) : stratégie réseau d'abord ; son `fetch()` interne passe par le cache HTTP, donc devient instantané. Le shell hors-ligne relit les URLs versionnées dans la page. Les anciennes entrées sont bornées (150) et purgées à chaque changement de `C`. Aucune bascule forcée de version.

## Procédure à suivre désormais

1. Modifier un fichier de `js/` ou `css/`.
2. `node scripts/versionner-assets.js --write` (met à jour toutes les références).
3. `npm test` (le contrôle d'empreinte fait échouer la CI sinon).
4. Déployer **après autorisation** : HTML + js/css ensemble (le même déploiement).

**Retour arrière** : remettre `Cache-Control: no-cache` sur `/js/*` et `/css/*` dans `_headers`. Les empreintes peuvent rester.

## Non fait (et pourquoi)

| Sujet | Raison | Piste |
|---|---|---|
| Chargement à la demande des modules | Les modules mairie écrivent à l'exécution dans des tables partagées (`E0`, `LG`, `SUB`) et se patchent entre eux (`paie-ui.js` encapsule `SUB.paie` de `maire.js`). Les charger après coup change l'état initial et l'ordre des patchs : risque sans test en navigateur. `paie-calc.js` / `qr-local.js` sont appelés en synchrone. | Lot 2 : registre de modules + tests navigateur |
| Minification | Hors périmètre « sans build » ; ~1 Mo non minifié | `esbuild --minify` en script optionnel avant déploiement |
| `index.html`, `saas.html` | `defer` non appliqué (hors audit) ; ils bénéficient du cache immuable et des empreintes | à traiter séparément |
| Polices Google Fonts | Feuille bloquante (préconnexion déjà présente) | auto-héberger (CSP à adapter) |
| Mapbox / Turnstile | Ressources tierces | — |
| Prettier sur `js/pwa-init.js` | avertissement déjà présent avant P6 | `npm run format` |
