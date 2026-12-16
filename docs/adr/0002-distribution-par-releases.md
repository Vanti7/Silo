# ADR 0002 — Distribution par releases GitHub

- Statut : accepté
- Date : 2026-12-16

## Contexte

Jusqu'à la 0.2.0, installer silo demandait une dizaine de commandes et la
copie préalable des fichiers de `deploy/` sur le NAS. Mettre à jour
demandait soit une machine de build avec Rust (et `cargo-zigbuild` pour un
NAS ARM) et un accès SSH, soit une compilation sur le NAS lui-même, de
plusieurs minutes sur une carte ARM modeste. Aucune version n'était
publiée sous forme de binaire.

## Décision

**Les binaires sont compilés par GitHub Actions et publiés dans les
releases du dépôt**, déclenchées par le tag `vX.Y.Z`
(`.github/workflows/release.yml`, `scripts/build-release.sh`) :

- linux amd64 et arm64, compilés avec `cargo-zigbuild` pour la glibc 2.31
  (Debian 11) et non pour celle du runner, afin de tourner sur toute
  Debian encore maintenue ;
- avec Rust 1.85.1, la version de Debian 13, ce qui vérifie à chaque
  release que le NAS peut toujours compiler silo lui-même ;
- accompagnés du script d'installation, des fichiers qu'il télécharge
  (`apply-update.sh`, unité systemd, exemple de configuration), d'un
  `SHA256SUMS` couvrant le tout, et de la section du CHANGELOG comme
  notes.

**`scripts/install.sh` installe et met à jour** à partir de ces fichiers,
en une commande `curl … | sudo bash`. Il ne télécharge rien d'autre que
les fichiers d'une même release, vérifie leurs sommes avant toute
modification du système, puis confie la bascule au `apply-update.sh` de
la release, le même que celui de `scripts/deploy.sh` : sauvegarde,
redémarrage, vérification et retour arrière automatique.

**`silo update` délègue à ce script** : il télécharge le `install.sh` de
la dernière release avec curl et l'exécute. Deux autres options ont été
écartées :

- réécrire téléchargement et bascule en Rust : la bascule aurait eu deux
  implémentations à maintenir à l'identique, et le binaire, qui tourne en
  root et écoute sur le réseau, aurait embarqué un client HTTPS (pile TLS
  et certificats racines) pour une commande lancée quelques fois par an ;
- un minuteur systemd de mise à jour automatique : non demandé, et une
  mise à jour d'un outil d'administration doit rester un geste volontaire.

## Conséquences

- Installer ou mettre à jour ne demande plus que curl sur le NAS ; une
  version publiée s'installe en quelques secondes.
- Publier une version se résume au commit de version puis au tag. Le
  workflow refuse un tag qui ne correspond pas à `Cargo.toml`, une version
  sans entrée de changelog ou un frontend versionné périmé, et ne publie
  qu'après le passage complet de la CI (ADR 0003) sur le commit tagué.
- Le dépôt dépend de GitHub pour la distribution. `SILO_RELEASES_URL`
  permet de pointer vers un miroir qui reproduit la même arborescence.
- `SHA256SUMS` provient de la même release que les binaires : il détecte
  un téléchargement corrompu, pas une release altérée par un tiers ayant
  la main sur le dépôt. Signer les releases resterait possible plus tard.
- `silo update` exige curl sur le NAS, déjà nécessaire pour
  l'installation.
- Les architectures autres qu'amd64 et arm64 (armv7, par exemple) n'ont
  pas de release et se compilent depuis les sources, comme avant.
