//! Sous-commande `silo update [vX.Y.Z]` : met à jour silo depuis les
//! releases GitHub.
//!
//! Le travail est délégué au script d'installation publié avec la dernière
//! release (téléchargement, vérification des sommes de contrôle, bascule
//! avec retour arrière automatique) : la bascule n'a qu'une seule
//! implémentation, partagée avec l'installation en une commande, et ce
//! binaire qui tourne en root n'embarque pas de client HTTPS. Le
//! téléchargement passe par curl, déjà requis par ce script.

use std::process::Command;

use anyhow::{Context, bail};

/// Releases du projet ; `SILO_RELEASES_URL` la remplace (miroir, fork).
const DEFAULT_RELEASES_URL: &str = "https://github.com/Vanti7/Silo/releases";

const USAGE: &str = "usage: silo update [vX.Y.Z]";

pub fn run(args: &[String]) -> anyhow::Result<()> {
    if matches!(args, [a] if a == "-h" || a == "--help") {
        println!("{USAGE}\n\nSans version, installe la dernière release publiée.");
        return Ok(());
    }
    let version = parse_version(args)?;
    let releases_url = std::env::var("SILO_RELEASES_URL")
        .ok()
        .filter(|u| !u.is_empty())
        .unwrap_or_else(|| DEFAULT_RELEASES_URL.to_string());

    let script = tempfile::NamedTempFile::new()
        .context("création du fichier temporaire du script d'installation")?;
    let url = install_script_url(&releases_url);
    let status = Command::new("curl")
        .args(["-fsSL", "--proto-redir", "=https", "-o"])
        .arg(script.path())
        .arg(&url)
        .status()
        .context("exécution de curl (Debian : apt install curl)")?;
    if !status.success() {
        bail!("téléchargement du script d'installation impossible : {url}");
    }

    let mut install = Command::new("bash");
    install.arg(script.path());
    if let Some(version) = &version {
        install.args(["--version", version]);
    }
    let status = install
        .status()
        .context("exécution du script d'installation")?;
    if !status.success() {
        bail!("la mise à jour a échoué (voir les messages ci-dessus)");
    }
    Ok(())
}

/// Version demandée, normalisée en `vX.Y.Z` ; `None` pour la dernière
/// release. Le format est vérifié ici pour refuser une saisie erronée avant
/// tout téléchargement.
fn parse_version(args: &[String]) -> anyhow::Result<Option<String>> {
    match args {
        [] => Ok(None),
        [raw] => {
            let digits = raw.strip_prefix('v').unwrap_or(raw);
            let parts: Vec<&str> = digits.split('.').collect();
            let valid = parts.len() == 3
                && parts
                    .iter()
                    .all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()));
            if !valid {
                bail!("version invalide : {raw:?} (attendu : vX.Y.Z, ex. v0.2.0)");
            }
            Ok(Some(format!("v{digits}")))
        }
        _ => bail!("{USAGE}"),
    }
}

/// Le script de la dernière release sait installer n'importe quelle version
/// publiée : c'est toujours lui qu'on prend, y compris pour revenir à une
/// version antérieure dont la release ne contiendrait pas de script.
fn install_script_url(releases_url: &str) -> String {
    format!(
        "{}/latest/download/install.sh",
        releases_url.trim_end_matches('/')
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn test_parse_version_sans_argument_derniere_release() {
        assert_eq!(parse_version(&[]).unwrap(), None);
    }

    #[test]
    fn test_parse_version_avec_ou_sans_prefixe_normalisee() {
        assert_eq!(
            parse_version(&args(&["v0.2.0"])).unwrap().as_deref(),
            Some("v0.2.0")
        );
        assert_eq!(
            parse_version(&args(&["1.10.3"])).unwrap().as_deref(),
            Some("v1.10.3")
        );
    }

    #[test]
    fn test_parse_version_format_invalide_refusee() {
        for raw in [
            "latest",
            "1.2",
            "v1.2.x",
            "1.2.3.4",
            "v",
            "1..3",
            "1.2.3; rm -rf /",
        ] {
            assert!(parse_version(&args(&[raw])).is_err(), "{raw:?} accepté");
        }
    }

    #[test]
    fn test_parse_version_trop_d_arguments_refusee() {
        assert!(parse_version(&args(&["v0.2.0", "v0.3.0"])).is_err());
    }

    #[test]
    fn test_install_script_url_derniere_release_sans_double_barre() {
        let attendu = "https://exemple.test/releases/latest/download/install.sh";
        assert_eq!(install_script_url("https://exemple.test/releases"), attendu);
        assert_eq!(
            install_script_url("https://exemple.test/releases/"),
            attendu
        );
    }
}
