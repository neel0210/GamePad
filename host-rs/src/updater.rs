use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};

use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::Deserialize;

use crate::network::{lock_shared, SharedHostState};

const RELEASES_URL: &str = "https://api.github.com/repos/neel0210/GamePad/releases";

/// Absolute curl path: never resolve tools through PATH/CWD.
fn curl_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        crate::win_sys::system32_tool("curl.exe")
    }
    #[cfg(not(target_os = "windows"))]
    {
        PathBuf::from("/usr/bin/curl")
    }
}

// Raw 32-byte Ed25519 verifying key for official GamePad releases.
const RELEASE_PUBKEY: [u8; 32] = [
    0xc6, 0xaa, 0x41, 0xcc, 0x6a, 0x77, 0x37, 0x22, 0xf9, 0xff, 0x19, 0xfb, 0x5c, 0xdd, 0x4a, 0xa9,
    0xf1, 0x02, 0x4f, 0x27, 0xbd, 0x8e, 0xd8, 0x88, 0x91, 0x10, 0x24, 0x65, 0x6a, 0x8e, 0x32, 0x07,
];

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum UpdateState {
    Idle,
    Checking,
    UpToDate(String),
    Available {
        label: String,
        url: String,
        sig_url: String,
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
    prerelease: bool,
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

pub fn current_app_version() -> &'static str {
    option_env!("GAMEPAD_APP_VERSION").unwrap_or("0.10")
}

pub fn current_short_sha() -> &'static str {
    let raw = option_env!("GAMEPAD_BUILD_SHA").unwrap_or("dev");
    // Char-boundary safe: never slice at a fixed byte offset.
    match raw.char_indices().nth(7) {
        Some((idx, _)) => &raw[..idx],
        None => raw,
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

fn parse_version_tuple(tag_or_ver: &str) -> Option<(u32, u32, u32)> {
    let clean = tag_or_ver.trim().trim_start_matches('v');
    let mut parts = clean.split('.');
    let major = parts.next()?.parse::<u32>().ok()?;
    let minor = parts.next()?.parse::<u32>().ok()?;
    let patch = parts
        .next()
        .and_then(|p| p.split('-').next()?.parse::<u32>().ok())
        .unwrap_or(0);
    Some((major, minor, patch))
}

pub fn compare_versions(a: &str, b: &str) -> Option<std::cmp::Ordering> {
    let va = parse_version_tuple(a)?;
    let vb = parse_version_tuple(b)?;
    Some(va.cmp(&vb))
}

/// Only a strictly greater version may replace the installed build:
/// equal versions, downgrades, and unversioned tags (e.g. "latest")
/// are never offered as updates.
fn allow_release_version(tag: &str, local_ver: &str) -> bool {
    compare_versions(tag, local_ver) == Some(std::cmp::Ordering::Greater)
}

pub fn verify_ed25519_sig(payload: &[u8], sig_bytes: &[u8]) -> Result<(), String> {
    let sig_arr: &[u8; 64] = sig_bytes
        .try_into()
        .map_err(|_| "Invalid signature length".to_string())?;
    let vk = VerifyingKey::from_bytes(&RELEASE_PUBKEY)
        .map_err(|_| "Invalid embedded verifying key".to_string())?;
    let sig = Signature::from_bytes(sig_arr);
    vk.verify(payload, &sig)
        .map_err(|_| "Update signature verification failed".to_string())
}

fn target_asset_name() -> &'static str {
    if cfg!(target_os = "windows") {
        "gamepad-host.exe"
    } else {
        "GamePadHost-RS-macOS.zip"
    }
}

pub fn check_for_updates(state: Arc<Mutex<UpdateState>>, shared: Arc<Mutex<SharedHostState>>) {
    {
        let mut st = state.lock().unwrap_or_else(|e| e.into_inner());
        if matches!(*st, UpdateState::Checking | UpdateState::Installing) {
            return;
        }
        *st = UpdateState::Checking;
    }
    lock_shared(&shared).notify_ui();

    std::thread::spawn(move || {
        let result = fetch_latest_release();
        let next = match result {
            Ok(Some((label, sha, url, sig_url))) => {
                let local_sha = current_short_sha();
                let local_ver = current_app_version();
                if !allow_release_version(&label, local_ver) {
                    UpdateState::UpToDate(local_ver.to_string())
                } else if !sha.is_empty() && sha.starts_with(local_sha) && local_sha != "dev" {
                    UpdateState::UpToDate(label)
                } else {
                    UpdateState::Available { label, url, sig_url }
                }
            }
            Ok(None) => UpdateState::UpToDate(current_app_version().to_string()),
            Err(e) => UpdateState::Error(e),
        };
        *state.lock().unwrap_or_else(|e| e.into_inner()) = next;
        lock_shared(&shared).notify_ui();
    });
}

fn fetch_latest_release() -> Result<Option<(String, String, String, String)>, String> {
    let out = Command::new(curl_path())
        .args([
            "-sL",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-filesize",
            "2097152",
            "--max-time",
            "15",
            "-w",
            "\n%{http_code}\n%{url_effective}",
            "-H",
            "Accept: application/vnd.github+json",
            "-H",
            "User-Agent: GamePadHost-RS",
            RELEASES_URL,
        ])
        .output()
        .map_err(|e| format!("curl unavailable: {e}"))?;

    if !out.status.success() {
        return Err(format!("Update check failed (exit {:?})", out.status.code()));
    }

    let raw = String::from_utf8_lossy(&out.stdout);
    let (rest, effective_url) = raw.rsplit_once('\n').unwrap_or(("", ""));
    // Re-validate where redirects actually landed.
    if !effective_url.trim().starts_with("https://api.github.com/") {
        return Err("Update check redirected to an untrusted host".to_string());
    }
    let (json_body, code_str) = rest.rsplit_once('\n').unwrap_or(("", ""));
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
    let wanted_sig = format!("{wanted}.sig");

    // Pick the highest versioned, non-prerelease release carrying a signed
    // asset — never the first match, and never an unversioned tag.
    let mut best: Option<(String, String, String, String)> = None;
    for rel in releases {
        if rel.draft || rel.prerelease {
            continue;
        }
        if parse_version_tuple(&rel.tag_name).is_none() {
            continue;
        }
        let Some(asset) = rel.assets.iter().find(|a| a.name == wanted) else {
            continue;
        };
        let Some(sig_asset) = rel.assets.iter().find(|a| a.name == wanted_sig) else {
            continue;
        };
        let is_higher = match &best {
            None => true,
            Some((best_tag, _, _, _)) => {
                compare_versions(&rel.tag_name, best_tag) == Some(std::cmp::Ordering::Greater)
            }
        };
        if is_higher {
            let sha = rel.body.as_deref().map(extract_commit_sha).unwrap_or_default();
            best = Some((
                rel.tag_name,
                sha,
                asset.browser_download_url.clone(),
                sig_asset.browser_download_url.clone(),
            ));
        }
    }
    Ok(best)
}

pub fn install_update(
    url: String,
    sig_url: String,
    state: Arc<Mutex<UpdateState>>,
    shared: Arc<Mutex<SharedHostState>>,
) {
    {
        let mut st = state.lock().unwrap_or_else(|e| e.into_inner());
        if matches!(*st, UpdateState::Installing) {
            return;
        }
        *st = UpdateState::Installing;
    }
    lock_shared(&shared).notify_ui();

    std::thread::spawn(move || {
        let res = perform_install(&url, &sig_url);
        let next = match res {
            Ok(msg) => UpdateState::Done(msg),
            Err(err) => UpdateState::Error(err),
        };
        *state.lock().unwrap_or_else(|e| e.into_inner()) = next;
        lock_shared(&shared).notify_ui();
    });
}

fn is_allowed_download_url(url: &str) -> bool {
    let Some(rest) = url.strip_prefix("https://") else {
        return false;
    };
    let host = rest.split('/').next().unwrap_or("").to_ascii_lowercase();
    host == "github.com"
        || host == "objects.githubusercontent.com"
        || host == "release-assets.githubusercontent.com"
        || host.ends_with(".githubusercontent.com")
}

fn download_bytes(url: &str, max_secs: &str, max_bytes: u64) -> Result<Vec<u8>, String> {
    if !is_allowed_download_url(url) {
        return Err("Untrusted update download URL".to_string());
    }
    // Download to a temp file so curl's write-out can report the effective
    // (post-redirect) URL for allowlist re-validation, and cap the size
    // during transfer with --max-filesize.
    let tmp = std::env::temp_dir().join(format!(
        "gamepad-update-dl-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0)
    ));
    let out = Command::new(curl_path())
        .args([
            "-sfL",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-filesize",
            &max_bytes.to_string(),
            "--max-time",
            max_secs,
            "-o",
            &tmp.to_string_lossy(),
            "-w",
            "%{url_effective}",
            "--",
            url,
        ])
        .output()
        .map_err(|e| e.to_string())?;
    let result = (|| {
        if !out.status.success() {
            return Err(format!("Download failed (exit {:?})", out.status.code()));
        }
        let effective = String::from_utf8_lossy(&out.stdout);
        if !is_allowed_download_url(effective.trim()) {
            return Err("Update download redirected to an untrusted host".to_string());
        }
        let bytes = std::fs::read(&tmp).map_err(|e| e.to_string())?;
        if bytes.len() as u64 > max_bytes {
            return Err("Update download exceeds size limit".to_string());
        }
        Ok(bytes)
    })();
    let _ = std::fs::remove_file(&tmp);
    result
}

fn perform_install(url: &str, sig_url: &str) -> Result<String, String> {
    let sig_bytes = download_bytes(sig_url, "20", 1024)?;
    let artifact_bytes = download_bytes(url, "90", 150 * 1024 * 1024)?;
    verify_ed25519_sig(&artifact_bytes, &sig_bytes)?;

    if cfg!(target_os = "windows") {
        if artifact_bytes.len() < 1024 || &artifact_bytes[0..2] != b"MZ" {
            return Err("Downloaded binary invalid".to_string());
        }
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let new_exe = exe.with_extension("new.exe");
        std::fs::write(&new_exe, &artifact_bytes).map_err(|e| e.to_string())?;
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

    let base_stage = crate::config::app_data_dir().unwrap_or_else(std::env::temp_dir);
    let tmp_dir = base_stage.join(format!("update-stage-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp_dir);
    std::fs::create_dir_all(&tmp_dir).map_err(|e| e.to_string())?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&tmp_dir, std::fs::Permissions::from_mode(0o700));
    }
    let zip_path = tmp_dir.join("GamePadHost-RS-macOS.zip");
    std::fs::write(&zip_path, &artifact_bytes).map_err(|e| e.to_string())?;

    let unzip = Command::new("/usr/bin/ditto")
        .args(["-x", "-k", &zip_path.to_string_lossy(), &tmp_dir.to_string_lossy()])
        .status()
        .map_err(|e| e.to_string())?;
    if !unzip.success() {
        return Err("Archive extract failed".to_string());
    }

    let extracted_app = tmp_dir.join("GamePadHost-RS.app");
    if !extracted_app.exists() {
        return Err("GamePadHost-RS.app missing in archive".to_string());
    }

    if extracted_app.join("Contents/_CodeSignature").exists() {
        let sig_ok = Command::new("/usr/bin/codesign")
            .args(["--verify", "--deep", "--strict", &extracted_app.to_string_lossy()])
            .status()
            .is_ok_and(|s| s.success());
        if !sig_ok {
            let _ = std::fs::remove_dir_all(&tmp_dir);
            return Err("Downloaded app signature invalid".to_string());
        }
    }

    let target_bundle = resolve_macos_target_bundle();
    if let Some(bundle) = target_bundle {
        let backup = bundle.with_extension("app.old");
        let _ = std::fs::remove_dir_all(&backup);
        let staged = bundle.with_extension("app.new");
        let _ = std::fs::remove_dir_all(&staged);

        let ditto_ok = Command::new("/usr/bin/ditto")
            .args([
                extracted_app.to_string_lossy().as_ref(),
                staged.to_string_lossy().as_ref(),
            ])
            .status()
            .is_ok_and(|s| s.success());

        if ditto_ok {
            let moved_old = if bundle.exists() {
                std::fs::rename(&bundle, &backup).is_ok()
            } else {
                true
            };
            if moved_old && std::fs::rename(&staged, &bundle).is_ok() {
                let _ = std::fs::remove_dir_all(&backup);
                let _ = std::fs::remove_dir_all(&tmp_dir);
                relaunch_macos_bundle(&bundle);
                std::process::exit(0);
            } else {
                if !bundle.exists() && backup.exists() {
                    let _ = std::fs::rename(&backup, &bundle);
                }
                let _ = std::fs::remove_dir_all(&staged);
            }
        }
    }

    let home = std::env::var_os("HOME").map(PathBuf::from).ok_or("HOME missing")?;
    let dst = home.join("Downloads").join("GamePadHost-RS.app");
    let _ = std::fs::remove_dir_all(&dst);
    Command::new("/usr/bin/ditto")
        .args([&extracted_app.to_string_lossy().as_ref(), &dst.to_string_lossy().as_ref()])
        .status()
        .map_err(|e| e.to_string())?;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    let _ = Command::new("/usr/bin/open").args(["-R", &dst.to_string_lossy()]).spawn();
    Ok("Saved to Downloads".to_string())
}

fn resolve_macos_target_bundle() -> Option<PathBuf> {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(bundle) = exe.parent().and_then(|p| p.parent()).and_then(|p| p.parent()) {
            let lossy = bundle.to_string_lossy();
            if bundle.extension().is_some_and(|e| e == "app") && !lossy.contains("/AppTranslocation/") {
                return Some(bundle.to_path_buf());
            }
        }
    }
    let sys = PathBuf::from("/Applications/GamePadHost-RS.app");
    if sys.exists() {
        return Some(sys);
    }
    std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Applications").join("GamePadHost-RS.app"))
}

fn relaunch_macos_bundle(bundle: &std::path::Path) {
    use std::process::Stdio;
    let script = r#"
old_pid="$1"
app_path="$2"
i=0
while /bin/kill -0 "$old_pid" 2>/dev/null && [ "$i" -lt 50 ]; do
  /bin/sleep 0.1
  i=$((i + 1))
done
if /bin/kill -0 "$old_pid" 2>/dev/null; then
  /bin/kill -9 "$old_pid" 2>/dev/null || true
  /bin/sleep 0.2
fi
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
[ -x "$lsregister" ] && "$lsregister" -f "$app_path" >/dev/null 2>&1 || true
/usr/bin/open -n "$app_path" >/dev/null 2>&1 || /usr/bin/open "$app_path"
"#;
    let _ = Command::new("/bin/sh")
        .args([
            "-c",
            script,
            "_",
            &std::process::id().to_string(),
            &bundle.to_string_lossy(),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_commit_sha_from_release_body() {
        let body = "Continuous build from `main`\ncommit:abc1234def5678\n";
        assert_eq!(extract_commit_sha(body), "abc1234def5678");
    }

    #[test]
    fn refuses_tampered_or_missing_signature_and_downgrade() {
        assert!(verify_ed25519_sig(b"hello", &[0u8; 64]).is_err());
        assert!(verify_ed25519_sig(b"hello", &[0u8; 10]).is_err());
        assert!(allow_release_version("v0.11", "0.10"));
        assert!(!allow_release_version("v0.10", "0.10"), "equal is not an update");
        assert!(!allow_release_version("v0.9", "0.10"), "downgrade refused");
        assert!(!allow_release_version("latest", "0.10"), "unversioned tag refused");
    }
}
