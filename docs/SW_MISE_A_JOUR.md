# Service worker — procédure de mise à jour (P2, 28/11/2026)

## Principe
- `sw.js` ne force plus `skipWaiting()`. Un nouveau SW s'installe puis **attend**.
- `js/pwa-init.js` affiche le bandeau « Une nouvelle version est disponible — Actualiser ». Au clic : message `mc-skip-waiting`, activation, **un seul** rechargement.
- Sans clic : la nouvelle version s'active quand tous les onglets sont fermés.
- Recherche de mise à jour au retour sur l'onglet (≤ 1 fois / 30 min) ; `/sw.js` reste en `Cache-Control: no-cache` (`updateViaCache: "none"`).

## Publier une modification de `sw.js`
1. Incrémenter `const C="mc-vNN"` (cache) et les 2 tests qui le vérifient (`tests/pwa-icons-push.test.js`, `tests/etat-civil-signature-offline.test.js`).
2. `node scripts/run-js-tests.js` (dont `tests/sw-mise-a-jour.test.js`).
3. Déployer. Les anciens caches `mc-*` sont supprimés à l'activation.

## Publier une modification de JS/CSS
Changer le `?v=` dans la page HTML : l'URL change, le cache n'est pas réutilisé. Le shell hors-ligne relit les `?v=` de `mairie.html` à chaque installation du SW : si seul un `?v=` change, **incrémenter aussi `C`** pour que le shell soit rechargé.

## Secours (page blanche ou figée chez un utilisateur)
| Cas | Action |
|---|---|
| Un utilisateur | Paramètres du navigateur → Effacer les données du site, ou Chrome : DevTools → Application → Service Workers → Unregister + Clear storage |
| Tous les utilisateurs | Incrémenter `C`, déployer, demander « Actualiser » (bandeau). En dernier recours : déployer un `sw.js` dont l'unique rôle est `caches.keys().then(k=>Promise.all(k.map(x=>caches.delete(x))))` puis `registration.unregister()` |
| Console de la page | `navigator.serviceWorker.controller.postMessage({type:"mc-clear-cache"})` vide tous les caches |

## Bornes du cache
150 entrées max (pages `/`, `/mairie`, `/saas`, `guard.js` épinglées), 2 Mo max par entrée, pages stockées sans `?query`, réseau > 6 s → copie en cache servie.
