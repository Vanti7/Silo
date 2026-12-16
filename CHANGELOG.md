# Changelog

Toutes les modifications notables de ce projet sont documentées ici.

Le format suit [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/),
et ce projet adhère au [Semantic Versioning](https://semver.org/lang/fr/).

## [Unreleased]

## [0.3.0] - 2026-12-16

### Added

- Installation en une commande sur le NAS, sans outil de build :
  `curl -fsSL https://github.com/Vanti7/Silo/releases/latest/download/install.sh | sudo bash`.
  Le binaire de la release est vérifié par sa somme SHA-256. La première
  exécution crée la configuration et l'unité systemd, puis active le
  service ; elle s'arrête avant de démarrer silo si une racine de partage
  configurée n'existe pas. Relancée, la même commande met à jour.
- `sudo silo update [vX.Y.Z]` : met à jour silo vers la dernière release,
  ou vers la version indiquée, retour en arrière compris. La version en
  place est sauvegardée et restaurée automatiquement si le service ne
  repart pas ; rien n'est fait si elle est déjà la bonne.
- `silo --version` affiche la version installée.
- Chaque version publiée dispose d'une release GitHub, compilée et
  publiée automatiquement à partir du tag : binaires linux amd64 et arm64,
  compatibles avec toute glibc ≥ 2.31 (Debian 11 et plus récentes), sommes
  de contrôle et notes tirées de ce changelog.

## [0.2.0] - 2026-12-16

### Changed

- Backend réécrit en Rust (voir `docs/adr/0001-backend-rust.md`). L'API,
  les variables `SILO_*`, la base SQLite et `silo reset-password` sont
  inchangés : une instance existante se met à jour sans migration, comptes
  et sessions ouvertes restent valides.
  - Compiler silo demande désormais Rust ≥ 1.85 et un compilateur C au
    lieu de Go (`apt install cargo build-essential` sur Debian 13). Pour
    compiler depuis une autre machine que le NAS, `scripts/build.sh`
    utilise `cargo-zigbuild` s'il est installé.
  - Le binaire dépend de la glibc du système (il était entièrement
    statique).
  - Les listes vides sont renvoyées `[]` par l'API, et non plus `null`.
  - La version est désormais lue dans `Cargo.toml` ; le fichier `VERSION`
    disparaît.
- `scripts/build.sh` n'exige plus npm : `web/dist/` étant versionné, cargo
  suffit à produire un binaire complet, ce qui permet de compiler
  directement sur le NAS. npm n'est requis que pour régénérer le
  frontend. Si ses sources ont changé depuis le build versionné et que
  npm est absent, le build s'interrompt au lieu d'embarquer
  silencieusement une interface périmée (`--backend-only` pour passer
  outre délibérément).

### Fixed

- Les scripts de `scripts/` sont désormais versionnés avec le bit
  d'exécution : après un `git clone` sur le NAS, ils se lançaient avec
  « Permission denied » et demandaient un `chmod +x` manuel. Le dépôt
  étant développé sous Windows (`core.filemode=false`), les `chmod`
  locaux n'étaient jamais enregistrés.
- `.gitattributes` force les fins de ligne LF sur les scripts shell,
  l'unité systemd et l'exemple de configuration, qui échouaient sinon à
  l'exécution sur le NAS s'ils étaient commités en CRLF.

### Added

- `scripts/deploy.sh --local --build` : compile puis bascule, en une
  commande sur le NAS.

- `scripts/deploy.sh` : mise à jour d'une instance existante en une
  commande depuis la machine de build (build, transfert, bascule du
  binaire, redémarrage et vérification que le service répond). La version
  précédente est sauvegardée puis restaurée automatiquement si le service
  ne repart pas. La configuration `/etc/silo/silo.env` n'est jamais
  touchée, et l'unité systemd seulement sur `--with-unit`.
- `scripts/deploy.sh --local` : même bascule, mais exécutée directement
  sur le NAS à partir d'un binaire compilé ailleurs et transféré, sans
  passer par SSH. La logique de bascule est partagée entre les deux modes
  (`scripts/lib/apply-update.sh`) et couverte par des tests qui simulent
  systemd, y compris le retour arrière.
- Réinitialisation de mot de passe :
  - sous-commande `silo reset-password <utilisateur>`, chemin de
    récupération en cas de perte du mot de passe administrateur (l'accès
    shell à l'hôte tient lieu de preuve de propriété) ;
  - page « Mon compte » permettant à tout utilisateur connecté de changer
    son propre mot de passe, la saisie du mot de passe actuel étant exigée ;
  - bouton de réinitialisation sur la page Utilisateurs, pour qu'un
    administrateur redéfinisse le mot de passe de n'importe quel compte.
- Révocation des sessions à chaque changement de mot de passe : un cookie
  obtenu avant le changement cesse de fonctionner. La session à l'origine
  du changement reste active.

- Backend exposant une API REST JSON sous `/api/v1` et servant le
  frontend embarqué.
- Authentification par session opaque (cookie httpOnly), assistant de
  première configuration (création du compte administrateur), gestion des
  utilisateurs et des rôles (`admin` / `user`).
- Tableau de bord système : CPU, mémoire, swap, charge, température,
  uptime, interfaces réseau.
- Gestion du stockage btrfs : liste des systèmes de fichiers, allocation
  data/metadata, sous-volumes, démarrage et statut de scrub.
- Gestion Docker : liste, démarrage/arrêt/redémarrage/suppression des
  containers, logs, liste des images, informations du daemon.
- Explorateur de fichiers confiné aux racines de partage configurées
  (aucune traversée de chemin possible) : navigation,
  téléversement, téléchargement, création de dossier, suppression.
- Frontend React/TypeScript/Vite/Tailwind avec thème clair/sombre,
  inspiré de l'interface Synology DSM.
