# Ice Cubes — reprise du 29 décembre 2026

**Prochaine étape** — Obtenir un aperçu iPhone interactif de la lecture progressive et des sondages à partir des sources SwiftUI existantes. Vérifier ensuite sur iOS que le fil conserve sa position. Les changements sont déjà intégrés. Aucune compilation iOS ni validation visuelle n’a encore abouti.

## Retrouver la bonne version

Dans le [fork NicoBerlo1/IceCubesApp](https://github.com/NicoBerlo1/IceCubesApp), utiliser `perso/ice-cubes`. Le commit `33068e2` réunit les deux changements ci-dessous. La branche `main` est restée à la version 2.1.7 du projet d’origine, commit `98098b9`.

Si le dépôt est absent, lancer cette commande dans un dossier accessible en écriture.

```sh
git clone --branch perso/ice-cubes --single-branch https://github.com/NicoBerlo1/IceCubesApp.git
```

Si le dépôt est déjà ouvert, vérifier `git status -sb` et conserver les éventuelles modifications locales. Lire `AGENTS.MD` avant d’éditer. Garder les deux sujets sur des branches séparées pour les futures PR vers `Dimillian/IceCubesApp`. Aucune PR ouverte à ce stade.

## Lecture progressive et sauts du fil

Branche `feat/progressive-timeline`, commit `5d58bc1`. Le lecteur remonte de l’ancien vers le récent. Dans les réglages, **Lecture progressive** propose Désactivée par défaut, 20 ou 40 messages par page. L’objectif est de retrouver le même message au même décalage vertical, même quand de nouveaux messages arrivent au-dessus.

| Action dans un intervalle | Comportement attendu |
| --- | --- |
| ↓ à gauche | Partir du message juste au-dessus et charger les messages plus anciens vers le bas. |
| ↑ à droite ou « Afficher plus » | Partir du message juste en dessous et charger les messages plus récents vers le haut. |

La ligne reste entre les deux séries tant qu’il manque des messages. Voir [TimelineGapView](Packages/StatusKit/Sources/StatusKit/List/TimelineGapView.swift), [la pagination](Packages/Timeline/Sources/Timeline/TimelineGap+Pagination.swift) et [TimelineViewModel](Packages/Timeline/Sources/Timeline/View/TimelineViewModel.swift).

**Causes possibles des sauts** — L’ancien code enregistrait la position de façon asynchrone, réancrait surtout le premier message, animait les insertions et pouvait perdre les intervalles en cache. [TimelineViewport](Packages/StatusKit/Sources/StatusKit/List/TimelineViewport.swift) mesure désormais la ligne visible et son décalage dans le `UIScrollView`. Ces causes restent à confirmer sur iOS.

**Essai prioritaire** — S’arrêter au milieu d’un long message avec le début hors écran. Faire arriver plus de 80 messages, alterner les deux flèches et contrôler les doublons, les omissions et la position. Répéter après passage en arrière-plan, réouverture à froid et chargement d’une image. Si le décalage se perd à froid, examiner [TimelineListView](Packages/Timeline/Sources/Timeline/View/TimelineListView.swift). Après `scrollTo`, la seconde tentative de `viewport.restore` peut encore échouer si la cellule manque au moment où `scrollTarget` est effacé.

## Choix dans les sondages

Branche `fix/poll-own-votes`, commit `e20d97b`. [StatusPollViewModel](Packages/StatusKit/Sources/StatusKit/Poll/StatusPollViewModel.swift) distingue les sélections en cours des votes confirmés. [StatusPollView](Packages/StatusKit/Sources/StatusKit/Poll/StatusPollView.swift) affiche une coche devant chaque choix confirmé, même après clôture.

Le défaut de mise à jour à la clôture a été reproduit. L’égalité de deux objets `Poll` dépend uniquement de leur identifiant, ce qui pouvait empêcher la notification du changement. Le correctif conserve les choix déjà connus quand une actualisation omet les indices du vote. Si aucun choix n’a jamais été communiqué ou confirmé, aucune coche n’est inventée.

Tester un vote simple puis multiple, dans le fil et en vue détaillée. Rouvrir le sondage actif, puis fermé. Vérifier aussi qu’une sélection non envoyée n’apparaît jamais comme un vote confirmé.

## Ce qui a été vérifié et ce qui reste à faire

- Sous Linux avec Swift 6.2.2, six tests isolés par sujet ont réussi avec des dépendances simulées. L’analyse syntaxique des sources modifiées, les traductions français et anglais et `git diff --check` ont été contrôlés. Les tests conservés sont [TimelineGapTests](Packages/Timeline/Tests/TimelineTests/TimelineGapTests.swift) et [StatusPollViewModelTests](Packages/StatusKit/Tests/StatusKitTests/StatusPollViewModelTests.swift).
- Dans la tâche Cloud précédente, le dossier de travail était en lecture seule. Le compilateur de l’aperçu SwiftUI et le portail privé étaient indisponibles. Vérifier l’environnement de la nouvelle tâche avant de conclure à un problème du projet.
- Si l’aperçu ne prend pas en charge les dépendances du projet complet, essayer d’abord la vraie vue `TimelineGapView` avec des messages de test, puis les sondages. Préciser quelles vues ont réellement tourné et fournir le lien privé si disponible.
- L’aperçu SwiftUI ne suffit pas à valider le défilement UIKit. Sur macOS avec Xcode, consulter [le script de lancement](scripts/launch_sim.sh). Si `IceCubesApp.xcconfig` manque, le copier depuis `IceCubesApp.xcconfig.template` et le garder hors Git. Aucune signature ni installation sur iPhone n’a été réalisée.
