#!/usr/bin/env bash
# Tests de scripts/install.sh : première installation, mise à jour, choix
# de version et d'architecture, et refus (somme de contrôle, Docker,
# partages, release introuvable).
#
# Les releases sont servies depuis un dossier local (file://) ; systemctl,
# sudo et uname sont remplacés par des doublures, et les chemins
# d'installation redirigés vers un dossier temporaire. Le apply-update.sh
# des fausses releases se contente de journaliser son appel et de copier
# le binaire : la bascule elle-même est couverte par
# lib/apply-update_test.sh.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sous_test="$script_dir/install.sh"

echecs=0

# publier_release crée une fausse release : un binaire par architecture
# qui affiche sa version, les fichiers annexes et leurs sommes de contrôle.
# Avec « sans-version », le binaire refuse --version, comme silo 0.2.0.
publier_release() {
  local chemin="$1" numero="$2" option="${3:-}"
  local rel="$bac/releases/$chemin" arch
  mkdir -p "$rel"
  for arch in amd64 arm64; do
    {
      printf '#!/bin/sh\n# %s\n' "$arch"
      if [ "$option" = "sans-version" ]; then
        cat <<'REFUS'
[ "$1" = "--version" ] && exit 1
REFUS
      fi
      printf 'echo "silo %s"\n' "$numero"
    } > "$rel/silo-linux-$arch"
  done
  cat > "$rel/apply-update.sh" <<'BASCULE'
#!/usr/bin/env bash
echo "apply-update $2" >> "$JOURNAL"
install -m 0755 "$1" "$SILO_BIN"
if [ "$2" = "oui" ]; then
  cp "$3" "$SILO_UNIT_FILE"
fi
exit "$(cat "$ETAT_BASCULE")"
BASCULE
  printf '[Unit]\nDescription=silo %s\n' "$numero" > "$rel/silo.service"
  printf 'SILO_LISTEN_ADDR=:8080\nSILO_SHARE_ROOTS=pool=%s\n' "$bac/pool" > "$rel/silo.env.example"
  (cd "$rel" && sha256sum silo-linux-amd64 silo-linux-arm64 apply-update.sh \
    silo.service silo.env.example > SHA256SUMS)
}

prepare_bac_a_sable() {
  bac="$(mktemp -d)"
  mkdir -p "$bac/faux-outils" "$bac/installe" "$bac/pool"

  export SILO_RELEASES_URL="file://$bac/releases"
  export SILO_BIN="$bac/installe/silo"
  export SILO_ENV_FILE="$bac/etc/silo.env"
  export SILO_UNIT_FILE="$bac/installe/silo.service"
  export SILO_SERVICE="silo-test"

  # Journal des appels, pour vérifier ce qui a réellement été invoqué.
  export JOURNAL="$bac/appels.log"
  : > "$JOURNAL"

  # Code de sortie de la fausse bascule, présence de Docker et
  # architecture rapportée par uname, pilotables par chaque cas.
  export ETAT_BASCULE="$bac/etat_bascule"
  echo 0 > "$ETAT_BASCULE"
  export ETAT_DOCKER="$bac/etat_docker"
  echo 0 > "$ETAT_DOCKER"
  export FAUSSE_ARCH="$bac/arch"
  echo x86_64 > "$FAUSSE_ARCH"

  cat > "$bac/faux-outils/systemctl" <<'OUTIL'
#!/usr/bin/env bash
echo "systemctl $*" >> "$JOURNAL"
if [ "$1" = "cat" ]; then
  exit "$(cat "$ETAT_DOCKER")"
fi
exit 0
OUTIL

  cat > "$bac/faux-outils/uname" <<'OUTIL'
#!/usr/bin/env bash
cat "$FAUSSE_ARCH"
OUTIL

  # Le harnais ne tourne pas forcément en root : sudo est neutralisé et
  # exécute simplement la commande qu'on lui passe.
  cat > "$bac/faux-outils/sudo" <<'OUTIL'
#!/usr/bin/env bash
[ "${1:-}" = "-n" ] && shift
exec "$@"
OUTIL

  chmod +x "$bac/faux-outils/systemctl" "$bac/faux-outils/uname" "$bac/faux-outils/sudo"
  export PATH="$bac/faux-outils:$PATH"

  publier_release latest/download 2.0.0
  publier_release download/v1.0.0 1.0.0 sans-version
}

# installation_existante simule un silo 1.0.0 déjà installé, avec une
# configuration personnalisée.
installation_existante() {
  printf '#!/bin/sh\necho "silo 1.0.0"\n' > "$SILO_BIN"
  chmod +x "$SILO_BIN"
  printf '[Unit]\n' > "$SILO_UNIT_FILE"
  mkdir -p "$(dirname "$SILO_ENV_FILE")"
  printf 'SILO_SHARE_ROOTS=perso=%s\n' "$bac/pool" > "$SILO_ENV_FILE"
}

nettoyer() {
  [ -n "${bac:-}" ] && rm -rf "$bac"
}

verifier() {
  local description="$1" attendu="$2" obtenu="$3"
  if [ "$attendu" = "$obtenu" ]; then
    echo "  OK    $description"
  else
    echo "  ECHEC $description : attendu '$attendu', obtenu '$obtenu'"
    echecs=$((echecs + 1))
  fi
}

verifier_sortie() {
  local description="$1" motif="$2" sortie="$3"
  if grep -qF -- "$motif" <<< "$sortie"; then
    echo "  OK    $description"
  else
    echo "  ECHEC $description : « $motif » absent de la sortie"
    echecs=$((echecs + 1))
  fi
}

compter() {
  grep -c -- "$1" "$JOURNAL" || true
}

installer() {
  bash "$sous_test" "$@" 2>&1
}

# --- Cas 1 : première installation ----------------------------------------
test_premiere_installation() {
  echo "cas : première installation"
  prepare_bac_a_sable

  local statut=0 sortie
  sortie="$(installer)" || statut=$?

  verifier "sortie en succès" "0" "$statut"
  verifier "dernière version installée" "silo 2.0.0" "$("$SILO_BIN")"
  verifier "configuration créée depuis l'exemple" \
    "$(cat "$bac/releases/latest/download/silo.env.example")" "$(cat "$SILO_ENV_FILE")"
  verifier "bascule avec unité systemd" "1" "$(compter 'apply-update oui')"
  verifier "service activé" "1" "$(compter 'systemctl enable --quiet silo-test')"
  verifier_sortie "version affichée" "terminé : silo 2.0.0" "$sortie"

  nettoyer
}

# --- Cas 2 : mise à jour d'une installation existante ----------------------
test_mise_a_jour() {
  echo "cas : mise à jour, configuration et unité conservées"
  prepare_bac_a_sable
  installation_existante
  local config_avant
  config_avant="$(cat "$SILO_ENV_FILE")"

  local statut=0
  installer >/dev/null || statut=$?

  verifier "sortie en succès" "0" "$statut"
  verifier "nouvelle version installée" "silo 2.0.0" "$("$SILO_BIN")"
  verifier "bascule sans unité systemd" "1" "$(compter 'apply-update non')"
  verifier "configuration inchangée" "$config_avant" "$(cat "$SILO_ENV_FILE")"
  verifier "service non réactivé" "0" "$(compter 'systemctl enable')"

  nettoyer
}

# --- Cas 3 : déjà à jour ---------------------------------------------------
test_deja_a_jour() {
  echo "cas : binaire identique à la release, aucune bascule"
  prepare_bac_a_sable
  installation_existante
  cp "$bac/releases/latest/download/silo-linux-amd64" "$SILO_BIN"

  local statut=0 sortie
  sortie="$(installer)" || statut=$?

  verifier "sortie en succès" "0" "$statut"
  verifier "aucune bascule" "0" "$(compter 'apply-update')"
  verifier_sortie "message « déjà à jour »" "déjà à jour : silo 2.0.0" "$sortie"

  nettoyer
}

# --- Cas 4 : --with-unit sur une installation existante --------------------
test_avec_unite() {
  echo "cas : --with-unit met aussi à jour l'unité"
  prepare_bac_a_sable
  installation_existante
  cp "$bac/releases/latest/download/silo-linux-amd64" "$SILO_BIN"

  local statut=0
  installer --with-unit >/dev/null || statut=$?

  verifier "sortie en succès" "0" "$statut"
  verifier "bascule avec unité, même à jour" "1" "$(compter 'apply-update oui')"
  verifier "unité de la release installée" "Description=silo 2.0.0" "$(sed -n 2p "$SILO_UNIT_FILE")"

  nettoyer
}

# --- Cas 5 : version précise, sans préfixe « v » ---------------------------
test_version_precise() {
  echo "cas : --version 1.0.0 installe cette release"
  prepare_bac_a_sable
  installation_existante
  printf '#!/bin/sh\necho "silo 2.0.0"\n' > "$SILO_BIN"

  local statut=0 sortie
  sortie="$(installer --version 1.0.0)" || statut=$?

  verifier "sortie en succès" "0" "$statut"
  verifier "version demandée installée" "silo 1.0.0" "$("$SILO_BIN")"
  verifier_sortie "version affichée sans --version du binaire" "terminé : silo 1.0.0" "$sortie"

  nettoyer
}

# --- Cas 6 : architecture arm64 --------------------------------------------
test_arm64() {
  echo "cas : un hôte aarch64 reçoit le binaire arm64"
  prepare_bac_a_sable
  echo aarch64 > "$FAUSSE_ARCH"

  installer >/dev/null || true

  verifier "binaire arm64 installé" "# arm64" "$(sed -n 2p "$SILO_BIN")"

  nettoyer
}

# --- Cas 7 : architecture sans release -------------------------------------
test_architecture_non_prise_en_charge() {
  echo "cas : architecture sans release"
  prepare_bac_a_sable
  echo armv7l > "$FAUSSE_ARCH"

  local statut=0 sortie
  sortie="$(installer)" || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier "rien installé" "absent" "$([ -e "$SILO_BIN" ] && echo present || echo absent)"
  verifier_sortie "architecture citée" "armv7l" "$sortie"

  nettoyer
}

# --- Cas 8 : somme de contrôle invalide ------------------------------------
test_somme_invalide() {
  echo "cas : binaire altéré après publication"
  prepare_bac_a_sable
  installation_existante
  echo "altéré" >> "$bac/releases/latest/download/silo-linux-amd64"

  local statut=0
  installer >/dev/null || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier "aucune bascule" "0" "$(compter 'apply-update')"
  verifier "version en place intacte" "silo 1.0.0" "$("$SILO_BIN")"

  nettoyer
}

# --- Cas 9 : release introuvable -------------------------------------------
test_release_introuvable() {
  echo "cas : version demandée jamais publiée"
  prepare_bac_a_sable

  local statut=0 sortie
  sortie="$(installer --version v9.9.9)" || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier_sortie "adresse citée" "download/v9.9.9/" "$sortie"

  nettoyer
}

# --- Cas 10 : version mal formée -------------------------------------------
test_version_invalide() {
  echo "cas : version mal formée refusée"
  prepare_bac_a_sable

  local statut=0 sortie
  sortie="$(installer --version latest)" || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier_sortie "format attendu rappelé" "vX.Y.Z" "$sortie"

  nettoyer
}

# --- Cas 11 : Docker absent ------------------------------------------------
test_docker_absent() {
  echo "cas : première installation sans Docker"
  prepare_bac_a_sable
  echo 1 > "$ETAT_DOCKER"

  local statut=0
  installer >/dev/null || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier "aucune bascule" "0" "$(compter 'apply-update')"
  verifier "aucune configuration créée" "absent" "$([ -e "$SILO_ENV_FILE" ] && echo present || echo absent)"

  nettoyer
}

# --- Cas 12 : racine de partage introuvable, puis corrigée -----------------
test_partage_introuvable() {
  echo "cas : racine de partage absente, configuration conservée au second essai"
  prepare_bac_a_sable
  rmdir "$bac/pool"

  local statut=0 sortie
  sortie="$(installer)" || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier "aucune bascule" "0" "$(compter 'apply-update')"
  verifier "configuration créée pour être adaptée" "present" "$([ -e "$SILO_ENV_FILE" ] && echo present || echo absent)"
  verifier_sortie "chemin manquant cité" "$bac/pool" "$sortie"

  mkdir "$bac/pool"
  echo "# adapté par l'utilisateur" >> "$SILO_ENV_FILE"
  statut=0
  installer >/dev/null || statut=$?

  verifier "second essai en succès" "0" "$statut"
  verifier "modification de la configuration conservée" "# adapté par l'utilisateur" "$(tail -n1 "$SILO_ENV_FILE")"

  nettoyer
}

# --- Cas 13 : échec de la bascule ------------------------------------------
test_echec_bascule() {
  echo "cas : la bascule échoue à la première installation"
  prepare_bac_a_sable
  echo 1 > "$ETAT_BASCULE"

  local statut=0
  installer >/dev/null || statut=$?

  verifier "sortie en erreur" "1" "$statut"
  verifier "service non activé" "0" "$(compter 'systemctl enable')"

  nettoyer
}

test_premiere_installation
test_mise_a_jour
test_deja_a_jour
test_avec_unite
test_version_precise
test_arm64
test_architecture_non_prise_en_charge
test_somme_invalide
test_release_introuvable
test_version_invalide
test_docker_absent
test_partage_introuvable
test_echec_bascule

echo
if [ "$echecs" -eq 0 ]; then
  echo "tous les cas passent"
else
  echo "$echecs assertion(s) en échec"
  exit 1
fi
