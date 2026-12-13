use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};

use serde::Deserialize;

use crate::network::SharedHostState;

const RELEASES_URL: &str = "https://api.github.com/repos/neel0210/GamePad/releases";

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum UpdateState {
    Idle,
    Checking,
    UpToDate(String),
    Available {
        label: String,
        url: String,
    },
    Installing,
    Done(String),
    Error(String),
}

#[derive(Deserialize)]
struct GhRelease {
    tag_name: String,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    assets: Vec<GhAsset>,
}

#[derive(Deserialize)]
struct GhAsset {
    name: String,
    browser_download_url: String,
}

pub fn current_short_sha() -> &'static str {
    let raw = option_env!("POKEPAD_BUILD_SHA").unwrap_or("dev");
    if raw.len() > 7 {
        &raw[..7]
    } else {
        raw
    }
}

pub fn cleanup_old_exe() {
    if let Ok(exe) = std::env::current_exe() {
        let old = old_exe_path(&exe);
        if old.exists() {
            let _ = std::fs::remove_file(old);
        }
    }
}

fn old_exe_path(exe: &std::path::Path) -> PathBuf {
    let mut name = exe
        .file_name()
        .map(|s| s.to_os_string())
        .unwrap_or_default();
    name.push(".old");
    exe.with_file_name(name)
}

fn extract_commit_sha(body: &str) -> String {
    for line in body.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("commit:") {
            return rest.trim().to_string();
        }
    }
    String::new()
}

fn target_asset_name() -> &'static str {
    if cfg!(target_os = "windows") {
        "pokepad-host.exe"
    } else {
        "PokePadHost-RS-macOS.zip"
    }
}

pub fn check_for_updates(state: Arc<Mutex<UpdateState>>, shared: Arc<Mutex<SharedHostState>>) {
    {
        let mut st = state.lock().unwrap();
        if matches!(*st, UpdateState::Checking | UpdateState::Installing) {
            return;
        }
        *st = UpdateState::Checking;
    }
    shared.lock().unwrap().notify_ui();

    std::thread::spawn(move || {
        let result = fetch_latest_release();
        let next = match result {
            Ok(Some((label, sha, url))) => {
                let local = current_short_sha();
                if !sha.is_empty() && sha.starts_with(local) && local != "dev" {
                    UpdateState::UpToDate(label)
                } else {
                    UpdateState::Available { label, url }
                }
            }
            Ok(None) => UpdateState::UpToDate(current_short_sha().to_string()),
            Err(e) => UpdateState::Error(e),
        };
        *state.lock().unwrap() = next;
        shared.lock().unwrap().notify_ui();
    });
}

fn fetch_latest_release() -> Result<Option<(String, String, String)>, String> {
    let out = Command::new("curl")
        .args([
            "-sL",
            "--max-time",
            "15",
            "-w",
            "\n%{http_code}",
            "-H",
            "Accept: application/vnd.github+json",
            "-H",
            "User-Agent: PokePadHost-RS",
            RELEASES_URL,
        ])
        .output()
        .map_err(|e| format!("curl unavailable: {e}"))?;

    if !out.status.success() {
        return Err(format!("Update check failed (exit {:?})", out.status.code()));
    }

    let raw = String::from_utf8_lossy(&out.stdout);
    let (json_body, code_str) = raw.rsplit_once('\n').unwrap_or(("", ""));
    let status_code = code_str.trim().parse::<u16>().unwrap_or(0);
    if status_code == 404 {
        return Err("No public release (HTTP 404)".to_string());
    }
    if !(200..300).contains(&status_code) {
        return Err(format!("HTTP {status_code}"));
    }

    let releases: Vec<GhRelease> =
        serde_json::from_str(json_body).map_err(|e| format!("Invalid release JSON: {e}"))?;
    let wanted = target_asset_name();

    for rel in releases {
        if rel.draft {
            continue;
        }
        let Some(asset) = rel.assets.iter().find(|a| a.name == wanted) else {
            continue;
        };
        let sha = rel.body.as_deref().map(extract_commit_sha).unwrap_or_default();
        let label = if rel.tag_name == "latest" && sha.len() >= 7 {
            sha[..7].to_string()
        } else {
            rel.tag_name
        };
        return Ok(Some((label, sha, asset.browser_download_url.clone())));
    }
    Ok(None)
}

pub fn install_update(url: String, state: Arc<Mutex<UpdateState>>, shared: Arc<Mutex<SharedHostState>>) {
    {
        let mut st = state.lock().unwrap();
        if matches!(*st, UpdateState::Installing) {
            return;
        }
        *st = UpdateState::Installing;
    }
    shared.lock().unwrap().notify_ui();

    std::thread::spawn(move || {
        let res = perform_install(&url);
        let next = match res {
            Ok(msg) => UpdateState::Done(msg),
            Err(err) => UpdateState::Error(err),
        };
        *state.lock().unwrap() = next;
        shared.lock().unwrap().notify_ui();
    });
}

fn perform_install(url: &str) -> Result<String, String> {
    if cfg!(target_os = "windows") {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let new_exe = exe.with_extension("new.exe");
        let status = Command::new("curl")
            .args(["-sfL", "--max-time", "90", "-o", &new_exe.to_string_lossy(), url])
            .status()
            .map_err(|e| e.to_string())?;
        if !status.success() {
            let _ = std::fs::remove_file(&new_exe);
            return Err("Download failed".to_string());
        }
        let bytes = std::fs::read(&new_exe).map_err(|e| e.to_string())?;
        if bytes.len() < 1024 || &bytes[0..2] != b"MZ" {
            let _ = std::fs::remove_file(&new_exe);
            return Err("Downloaded binary invalid".to_string());
        }
        let old = old_exe_path(&exe);
        let _ = std::fs::remove_file(&old);
        std::fs::rename(&exe, &old).map_err(|e| e.to_string())?;
        if let Err(e) = std::fs::rename(&new_exe, &exe) {
            let _ = std::fs::rename(&old, &exe);
            return Err(e.to_string());
        }
        Command::new(&exe).spawn().map_err(|e| e.to_string())?;
        std::process::exit(0);
    }

    // macOS zip extract + replace running .app (or save to ~/Downloads)
    let tmp_dir = std::env::temp_dir().join(format!("pokepad-rs-update-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp_dir);
    std::fs::create_dir_all(&tmp_dir).map_err(|e| e.to_string())?;
    let zip_path = tmp_dir.join("PokePadHost-RS-macOS.zip");

    let status = Command::new("curl")
        .args(["-sfL", "--max-time", "90", "-o", &zip_path.to_string_lossy(), url])
        .status()
        .map_err(|e| e.to_string())?;
    if !status.success() {
        return Err("Download failed".to_string());
    }

    let unzip = Command::new("ditto")
        .args(["-x", "-k", &zip_path.to_string_lossy(), &tmp_dir.to_string_lossy()])
        .status()
        .map_err(|e| e.to_string())?;
    if !unzip.success() {
        return Err("Archive extract failed".to_string());
    }

    let extracted_app = tmp_dir.join("PokePadHost-RS.app");
    if !extracted_app.exists() {
        return Err("PokePadHost-RS.app missing in archive".to_string());
    }

    if let Ok(exe) = std::env::current_exe() {
        // Check if running inside .app/Contents/MacOS/pokepad-host
        if let Some(bundle) = exe.parent().and_then(|p| p.parent()).and_then(|p| p.parent()) {
            if bundle.extension().is_some_and(|e| e == "app") {
                let backup = bundle.with_extension("app.old");
                let _ = std::fs::remove_dir_all(&backup);
                if std::fs::rename(bundle, &backup).is_ok() {
                    let mv = Command::new("ditto")
                        .args([&extracted_app.to_string_lossy().as_ref(), &bundle.to_string_lossy().as_ref()])
                        .status();
                    if mv.is_ok_and(|s| s.success()) {
                        let _ = std::fs::remove_dir_all(&backup);
                        let _ = std::fs::remove_dir_all(&tmp_dir);
                        let _ = Command::new("open").args(["-n", &bundle.to_string_lossy()]).spawn();
                        std::process::exit(0);
                    } else {
                        let _ = std::fs::rename(&backup, bundle);
                    }
                }
            }
        }
    }

    let home = std::env::var_os("HOME").map(PathBuf::from).ok_or("HOME missing")?;
    let dst = home.join("Downloads").join("PokePadHost-RS.app");
    let _ = std::fs::remove_dir_all(&dst);
    Command::new("ditto")
        .args([&extracted_app.to_string_lossy().as_ref(), &dst.to_string_lossy().as_ref()])
        .status()
        .map_err(|e| e.to_string())?;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    let _ = Command::new("open").args(["-R", &dst.to_string_lossy()]).spawn();
    Ok("Saved to Downloads".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_commit_sha_from_release_body() {
        let body = "Continuous build from `main`\ncommit:abc1234def5678\n";
        assert_eq!(extract_commit_sha(body), "abc1234def5678");
    }
}
