# ADR 0003 — Intégration continue et protection des branches

- Statut : accepté
- Date : 2026-12-16

## Contexte

Le dépôt est public : n'importe qui peut proposer une pull request. Rien
ne vérifiait jusqu'ici qu'une PR compile, passe les tests ou embarque un
frontend à jour avant sa fusion. Seule la publication d'une release lançait
les tests, c'est-à-dire trop tard. Aucune règle ne protégeait `dev` ni
`main`.

## Décision

**`.github/workflows/ci.yml` valide chaque PR et chaque commit arrivant
sur `dev` ou `main`.** Il comprend quatre jobs parallèles (Rust, scripts,
frontend, build des binaires de release) et un job `validation` qui les
résume. `release.yml` appelle ce même workflow avant de publier : une
version ne part jamais sans être passée par la CI complète.

**Un ruleset GitHub protège `dev` et `main`** : PR obligatoire, check
`validation` exigé, force-push et suppression interdits. Aucune
approbation n'est exigée : le projet a un seul mainteneur, qui ne peut pas
approuver ses propres PR. Exiger le seul job `validation` évite de
modifier le ruleset à chaque ajout de job.

**Le frontend versionné est contrôlé exactement.** Le build Vite est
reproductible à lockfile constant : la CI régénère `web/dist/` et refuse
toute différence avec la version commitée. C'est plus strict que la
comparaison des dates de commit faite par `build-release.sh`.

Précautions propres à un dépôt public :

- déclencheur `pull_request`, jamais `pull_request_target` : le code d'une
  PR venue d'un fork s'exécute avec un jeton en lecture seule, sans
  secret ;
- `permissions: contents: read` par défaut ; seul le job de publication de
  `release.yml`, déclenché par un tag que seul un mainteneur peut pousser,
  obtient l'écriture ;
- `persist-credentials: false` : le jeton n'est pas laissé dans
  `.git/config` à la portée des scripts du dépôt ;
- actions tierces épinglées par leur commit et image actionlint par son
  digest : une étiquette déplacée ne change pas ce qui s'exécute ;
- versions des outils de build déclarées une seule fois
  (`.github/actions/outils-build`), communes à la CI et à la release.

## Conséquences

- Une PR ne peut être fusionnée dans `dev` ou `main` que si la CI passe,
  en 5 minutes environ. Plus aucun commit direct sur ces branches,
  conformément à `AGENTS.md`.
- Une PR qui touche `web/frontend/` doit commiter le `web/dist/`
  régénéré, et inversement.
- Les jobs ne mettent pas en cache les compilations Rust : chaque
  exécution repart de zéro, ce qui est plus lent mais garantit un build
  propre. Un cache pourra s'ajouter si la durée devient gênante.
- Les PR de contributeurs extérieurs restent soumises au réglage GitHub
  par défaut : la première exécution d'un nouveau contributeur attend
  l'approbation d'un mainteneur.
