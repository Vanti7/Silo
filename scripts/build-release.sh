#!/usr/bin/env bash
# Construit les fichiers d'une release dans <dossier> :
#   - <dossier>/assets/ : binaires linux amd64 et arm64, script
#     d'installation et fichiers qu'il télécharge, SHA256SUMS ;
#   - <dossier>/notes.md : section de la version dans CHANGELOG.md.
#
# Exécuté par .github/workflows/release.yml, il tourne aussi en local avec
# cargo-zigbuild et zig (image Docker silo-rust-full, par exemple).
#
# Les binaires visent la glibc 2.31 (Debian 11) et non celle de la machine
# de build : ils tournent ainsi sur toute Debian encore maintenue, pas
# seulement sur la plus récente. Le frontend embarqué est celui versionné
# dans web/dist/, jamais régénéré ici : la release contient exactement ce
# que le tag désigne.
#
# Usage : scripts/build-release.sh <dossier> [vX.Y.Z]
#   Avec un tag, vérifie qu'il correspond à la version de Cargo.toml.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
glibc_min="2.31"
cibles=("amd64:x86_64-unknown-linux-gnu" "arm64:aarch64-unknown-linux-gnu")

sortie=""
tag=""

parse_args() {
  case $# in
    1) sortie="$1" ;;
    2) sortie="$1"; tag="$2" ;;
    *)
      sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
      exit 1
      ;;
  esac
}

version_cargo() {
  sed -n '/^\[package\]/,/^\[/ s/^version = "\(.*\)"$/\1/p' "$repo_root/Cargo.toml"
}

verifier_tag() {
  local version="$1"
  if [ -n "$tag" ] && [ "$tag" != "v$version" ]; then
    echo "erreur : le tag $tag ne correspond pas à la version de Cargo.toml ($version)." >&2
    echo "Le commit de version (Cargo.toml, Cargo.lock, CHANGELOG.md) doit précéder le tag." >&2
    exit 1
  fi
}

# verifier_frontend refuse un web/dist/ en retard sur les sources, ou dont
# la fraîcheur ne peut être établie (clone sans historique).
verifier_frontend() {
  local etat=0
  bash "$repo_root/scripts/lib/frontend-status.sh" "$repo_root" || etat=$?
  case "$etat" in
    0) ;;
    1)
      echo "erreur : web/dist/ est périmé : les sources du frontend ont changé depuis." >&2
      echo "Régénère le frontend (npm run build) et commite web/dist/ avant la release." >&2
      exit 1
      ;;
    *)
      echo "erreur : fraîcheur de web/dist/ indéterminable (historique git absent ?)." >&2
      exit 1
      ;;
  esac
}

exige_outils() {
  local outil
  for outil in cargo cargo-zigbuild sha256sum; do
    if ! command -v "$outil" >/dev/null 2>&1; then
      echo "erreur : '$outil' introuvable." >&2
      echo "Compilation croisée : cargo install cargo-zigbuild (et zig)." >&2
      exit 1
    fi
  done
}

compiler() {
  local dossier_cible="${CARGO_TARGET_DIR:-$repo_root/target}"
  local entree arch triplet
  for entree in "${cibles[@]}"; do
    arch="${entree%%:*}"
    triplet="${entree#*:}"
    rustup target add "$triplet" >/dev/null 2>&1 || true
    echo "== build silo ($triplet, glibc ≥ $glibc_min) =="
    (cd "$repo_root" && cargo zigbuild --release --locked --target "$triplet.$glibc_min")
    cp "$dossier_cible/$triplet/release/silo" "$sortie/assets/silo-linux-$arch"
  done
}

assembler() {
  cp "$repo_root/scripts/install.sh" \
    "$repo_root/scripts/lib/apply-update.sh" \
    "$repo_root/deploy/silo.service" \
    "$repo_root/deploy/silo.env.example" \
    "$sortie/assets/"
  (cd "$sortie/assets" && sha256sum silo-linux-amd64 silo-linux-arm64 install.sh \
    apply-update.sh silo.service silo.env.example > SHA256SUMS)
}

main() {
  parse_args "$@"
  local version
  version="$(version_cargo)"
  verifier_tag "$version"
  verifier_frontend
  exige_outils

  mkdir -p "$sortie/assets"
  bash "$repo_root/scripts/lib/notes-release.sh" "$version" "$repo_root/CHANGELOG.md" \
    > "$sortie/notes.md"
  compiler
  assembler

  echo "== release $version prête dans $sortie =="
  cat "$sortie/assets/SHA256SUMS"
}

main "$@"
