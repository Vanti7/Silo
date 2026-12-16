#!/usr/bin/env bash
# Extrait de CHANGELOG.md la section d'une version, qui sert de notes à la
# release GitHub correspondante. Échoue si la section est absente ou vide :
# une release ne part pas sans entrée de changelog.
#
# Usage : notes-release.sh <X.Y.Z> [CHANGELOG.md]
set -euo pipefail

version="${1:?version manquante (ex. 0.2.0)}"
changelog="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/CHANGELOG.md}"

if [ ! -f "$changelog" ]; then
  echo "erreur : changelog introuvable : $changelog" >&2
  exit 1
fi

# Le titre est comparé tel quel, crochet fermant compris, pour que 0.2.0
# ne capture pas la section de 0.2.01. Les lignes vides qui suivent le
# titre sont sautées ; celles de fin disparaissent avec la substitution.
notes="$(awk -v titre="## [$version]" '
  index($0, titre) == 1 { dans = 1; next }
  dans && /^## \[/ { exit }
  dans && !debut && /^[[:space:]]*$/ { next }
  dans { debut = 1; print }
' "$changelog")"

if [ -z "$notes" ]; then
  echo "erreur : aucune entrée pour la version $version dans $changelog." >&2
  echo "Ajoute la section « ## [$version] - AAAA-MM-JJ » au commit de version." >&2
  exit 1
fi

printf '%s\n' "$notes"
