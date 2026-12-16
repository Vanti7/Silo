#!/usr/bin/env bash
# Tests de scripts/lib/notes-release.sh : extraction de la section d'une
# version dans un changelog au format Keep a Changelog.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sous_test="$script_dir/notes-release.sh"

echecs=0
bac="$(mktemp -d)"
trap 'rm -rf "$bac"' EXIT

cat > "$bac/CHANGELOG.md" <<'CHANGELOG'
# Changelog

## [Unreleased]

## [0.2.01] - 2026-12-20

### Fixed

- correctif de la 0.2.01

## [0.2.0] - 2026-12-16

### Added

- nouveauté de la 0.2.0

### Fixed

- correctif de la 0.2.0

## [0.1.5] - 2026-09-01

## [0.1.0] - 2026-08-01

### Added

- première version
CHANGELOG

verifier() {
  local description="$1" attendu="$2" obtenu="$3"
  if [ "$attendu" = "$obtenu" ]; then
    echo "  OK    $description"
  else
    echo "  ECHEC $description : attendu '$attendu', obtenu '$obtenu'"
    echecs=$((echecs + 1))
  fi
}

extraire() {
  bash "$sous_test" "$1" "$bac/CHANGELOG.md" 2>/dev/null
}

echo "cas : section entre deux versions"
attendu="$(printf '### Added\n\n- nouveauté de la 0.2.0\n\n### Fixed\n\n- correctif de la 0.2.0')"
verifier "contenu de la 0.2.0, sans la 0.2.01" "$attendu" "$(extraire 0.2.0)"

echo "cas : dernière section du fichier"
verifier "contenu de la 0.1.0" "$(printf '### Added\n\n- première version')" "$(extraire 0.1.0)"

echo "cas : version absente"
statut=0
extraire 9.9.9 >/dev/null || statut=$?
verifier "sortie en erreur" "1" "$statut"

echo "cas : section vide"
statut=0
extraire 0.1.5 >/dev/null || statut=$?
verifier "sortie en erreur" "1" "$statut"

echo
if [ "$echecs" -eq 0 ]; then
  echo "tous les cas passent"
else
  echo "$echecs assertion(s) en échec"
  exit 1
fi
