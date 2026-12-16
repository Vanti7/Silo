#!/usr/bin/env bash
# Installe silo, ou met à jour une installation existante, à partir d'une
# release GitHub : aucun outil de build n'est requis sur le NAS, curl
# suffit.
#
#   curl -fsSL https://github.com/Vanti7/Silo/releases/latest/download/install.sh | sudo bash
#
# Première installation (aucune unité systemd en place) : configuration
# /etc/silo/silo.env créée depuis l'exemple, unité systemd et binaire, puis
# activation du service. Ensuite, la même commande met à jour le binaire.
# Dans les deux cas, la bascule est faite par le apply-update.sh de la
# release, comme pour scripts/deploy.sh : sauvegarde, redémarrage,
# vérification et retour arrière automatique. La configuration n'est
# jamais écrasée.
#
# Usage : install.sh [--version vX.Y.Z] [--with-unit]
#   via curl : curl -fsSL …/install.sh | sudo bash -s -- --version v0.2.0
#
# Tout le script est fait de fonctions appelées par la dernière ligne :
# lu depuis un tube, il ne s'exécute qu'une fois reçu en entier, et une
# commande qui lirait l'entrée standard ne peut pas en consommer la suite.
set -euo pipefail

# Adresse et chemins surchargeables, pour un miroir des releases et pour
# exercer le script hors d'un vrai système (voir install_test.sh). Les
# chemins d'installation sont aussi ceux que lit apply-update.sh.
url_releases="${SILO_RELEASES_URL:-https://github.com/Vanti7/Silo/releases}"
binaire="${SILO_BIN:-/usr/local/bin/silo}"
fichier_env="${SILO_ENV_FILE:-/etc/silo/silo.env}"
unite_cible="${SILO_UNIT_FILE:-/etc/systemd/system/silo.service}"
service="${SILO_SERVICE:-silo}"

version=""
with_unit="non"
premiere_installation="non"
dossier=""
sudo_cmd=()

usage() {
  cat <<'USAGE'
Usage : install.sh [options]

Installe silo depuis une release GitHub, ou met à jour l'installation
existante (sauvegarde et retour arrière automatique).

Options :
  --version <vX.Y.Z>  installe cette version (défaut : la dernière)
  --with-unit         met aussi à jour l'unité systemd d'une installation
                      existante (la première installation la pose toujours)
  -h, --help          affiche cette aide
USAGE
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --version)
        [ $# -ge 2 ] || { echo "erreur : --version attend une valeur (ex. v0.2.0)" >&2; exit 1; }
        version="$2"
        shift
        ;;
      --with-unit) with_unit="oui" ;;
      -h|--help) usage; exit 0 ;;
      *) echo "erreur : paramètre inconnu : $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
  done

  if [ -n "$version" ]; then
    version="v${version#v}"
    if ! [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "erreur : version invalide : $version (attendu : vX.Y.Z, ex. v0.2.0)" >&2
      exit 1
    fi
  fi
}

prepare_sudo() {
  if [ "$(id -u)" -eq 0 ]; then
    return
  fi
  sudo_cmd=(sudo -n)
  if ! "${sudo_cmd[@]}" true 2>/dev/null; then
    echo "erreur : l'installation demande les droits root." >&2
    echo "Relance avec sudo : curl -fsSL $url_releases/latest/download/install.sh | sudo bash" >&2
    exit 1
  fi
}

exige_outils() {
  local outil
  for outil in curl sha256sum systemctl; do
    if ! command -v "$outil" >/dev/null 2>&1; then
      echo "erreur : '$outil' introuvable sur cet hôte." >&2
      if [ "$outil" = "curl" ]; then
        echo "Debian : apt install curl" >&2
      fi
      exit 1
    fi
  done
}

# arch_hote donne l'architecture de la machine dans le nommage des
# binaires publiés (silo-linux-<arch>).
arch_hote() {
  case "$(uname -m)" in
    x86_64) echo "amd64" ;;
    aarch64 | arm64) echo "arm64" ;;
    *)
      echo "erreur : aucune release pour l'architecture $(uname -m) (amd64, arm64)." >&2
      echo "Compile silo depuis les sources : voir « Build de production » dans le README." >&2
      exit 1
      ;;
  esac
}

telecharger() {
  local base fichier
  if [ -n "$version" ]; then
    base="$url_releases/download/$version"
  else
    base="$url_releases/latest/download"
  fi
  for fichier in "$@"; do
    if ! curl -fsSL --proto-redir =https -o "$dossier/$fichier" "$base/$fichier"; then
      echo "erreur : téléchargement impossible : $base/$fichier" >&2
      echo "Vérifie la connexion du NAS, et que la release existe : $url_releases" >&2
      exit 1
    fi
  done
}

# verifier_sommes contrôle chaque fichier téléchargé contre SHA256SUMS,
# avant toute modification du système. Les lignes au format binaire
# (« *fichier ») sont acceptées comme le texte.
verifier_sommes() {
  local attendues="$dossier/sommes-attendues" fichier
  : > "$attendues"
  for fichier in "$@"; do
    if ! awk -v f="$fichier" '
        { nom = $2; sub(/^\*/, "", nom) }
        nom == f { print; trouve = 1 }
        END { exit !trouve }
      ' "$dossier/SHA256SUMS" >> "$attendues"; then
      echo "erreur : $fichier absent de SHA256SUMS : release incomplète." >&2
      exit 1
    fi
  done
  if ! (cd "$dossier" && sha256sum --quiet -c "$attendues"); then
    echo "erreur : somme de contrôle invalide (téléchargement corrompu ou altéré)." >&2
    echo "Rien n'a été installé." >&2
    exit 1
  fi
}

# racines_manquantes liste les racines de partage de la configuration
# absentes de l'hôte : silo refuse de démarrer sans elles, mieux vaut le
# dire avant de démarrer le service qu'après un échec de la bascule.
racines_manquantes() {
  local ligne entree chemin
  local -a entrees=()
  ligne="$(grep -E '^[[:space:]]*SILO_SHARE_ROOTS=' "$fichier_env" | tail -n1)" || true
  ligne="${ligne#*=}"
  ligne="${ligne//\"/}"
  ligne="${ligne//\'/}"
  IFS=',' read -r -a entrees <<< "$ligne"
  for entree in "${entrees[@]}"; do
    chemin="${entree#*=}"
    chemin="${chemin#"${chemin%%[![:space:]]*}"}"
    chemin="${chemin%"${chemin##*[![:space:]]}"}"
    if [ -n "$chemin" ] && [ ! -d "$chemin" ]; then
      echo "$chemin"
    fi
  done
}

preparer_premiere_installation() {
  echo "== première installation =="
  if ! systemctl cat docker.service >/dev/null 2>&1; then
    echo "erreur : Docker est introuvable, et le service silo en dépend (Requires=docker.service)." >&2
    echo "Debian : apt install docker.io, puis relance cette commande." >&2
    exit 1
  fi

  if [ -f "$fichier_env" ]; then
    echo "configuration existante conservée : $fichier_env"
  else
    "${sudo_cmd[@]}" install -D -m 0644 "$dossier/silo.env.example" "$fichier_env"
    echo "configuration créée : $fichier_env"
  fi

  local manquantes chemin
  manquantes="$(racines_manquantes)"
  if [ -n "$manquantes" ]; then
    echo "erreur : racine(s) de partage introuvable(s) sur cet hôte :" >&2
    while IFS= read -r chemin; do
      echo "  $chemin" >&2
    done <<< "$manquantes"
    echo "Adapte SILO_SHARE_ROOTS dans $fichier_env, puis relance la même" >&2
    echo "commande : la configuration sera conservée." >&2
    exit 1
  fi

  premiere_installation="oui"
  with_unit="oui"
}

deja_a_jour() {
  local nom_binaire="$1"
  [ -f "$binaire" ] || return 1
  [ "$(sha256sum < "$binaire")" = "$(sha256sum < "$dossier/$nom_binaire")" ]
}

# version_installee s'appuie sur `silo --version`, que les binaires
# antérieurs à cette commande (0.2.0) ne connaissent pas : on retombe
# alors sur la version demandée, si elle est connue.
version_installee() {
  if ! "$binaire" --version 2>/dev/null; then
    if [ -n "$version" ]; then
      echo "silo ${version#v}"
    else
      echo "silo (version non affichée par ce binaire)"
    fi
  fi
}

activer_service() {
  "${sudo_cmd[@]}" systemctl enable --quiet "$service"
  echo "service $service activé au démarrage du NAS"
  echo
  echo "Interface : http://<adresse-du-nas>:8080 (port réglé par SILO_LISTEN_ADDR)."
  echo "Au premier accès, un assistant crée le compte administrateur."
  echo "Configuration : $fichier_env, puis : sudo systemctl restart $service"
}

main() {
  parse_args "$@"
  prepare_sudo
  exige_outils

  local arch nom_binaire
  arch="$(arch_hote)"
  nom_binaire="silo-linux-$arch"

  dossier="$(mktemp -d)"
  trap 'rm -rf "$dossier"' EXIT

  echo "== téléchargement de silo ${version:-(dernière version)} pour linux/$arch =="
  telecharger SHA256SUMS "$nom_binaire" apply-update.sh silo.service silo.env.example
  verifier_sommes "$nom_binaire" apply-update.sh silo.service silo.env.example

  if [ ! -f "$unite_cible" ]; then
    preparer_premiere_installation
  elif [ "$with_unit" = "non" ] && deja_a_jour "$nom_binaire"; then
    echo "silo est déjà à jour : $(version_installee)"
    return
  fi

  echo "== bascule =="
  bash "$dossier/apply-update.sh" "$dossier/$nom_binaire" "$with_unit" "$dossier/silo.service"

  if [ "$premiere_installation" = "oui" ]; then
    activer_service
  fi
  echo "== terminé : $(version_installee) =="
}

main "$@"
