use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostConfig {
    pub keymap_label: String,
    pub auto_switch_keymap: bool,
    pub injection_enabled: bool,
    pub launch_at_login: bool,
    pub keep_awake: bool,
    pub mute_key_sound: bool,
    pub clipboard_sync: bool,
    /// Phase 4: Windows virtual Xbox pads via ViGEmBus (default off).
    pub vigem_enabled: bool,
    pub custom_keys: String,
    pub host_id_hex: String,
    pub last_peer_ip: String,
    pub last_device_name: String,
    pub theme_id: String,
}

impl Default for HostConfig {
    fn default() -> Self {
        Self {
            keymap_label: String::new(),
            auto_switch_keymap: true,
            injection_enabled: true,
            launch_at_login: false,
            keep_awake: true,
            mute_key_sound: false,
            clipboard_sync: false,
            vigem_enabled: false,
            custom_keys: String::new(),
            host_id_hex: String::new(),
            last_peer_ip: String::new(),
            last_device_name: String::new(),
            theme_id: "classic".to_string(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrustedDeviceRecord {
    pub device_id: String,
    pub name: String,
    pub root_psk_hex: String,
    pub last_ip: String,
}

pub fn parse_custom_keys(raw: &str) -> HashMap<u32, String> {
    let mut map = HashMap::new();
    for entry in raw.split(',') {
        let entry = entry.trim();
        if let Some((b, k)) = entry.split_once(':') {
            if let Ok(bit) = b.trim().parse::<u32>() {
                let key = k.trim();
                if !key.is_empty() {
                    map.insert(bit, key.to_string());
                }
            }
        }
    }
    map
}

pub fn format_custom_keys(map: &HashMap<u32, String>) -> String {
    let mut pairs: Vec<(u32, &str)> = map.iter().map(|(&b, k)| (b, k.as_str())).collect();
    pairs.sort_by_key(|&(b, _)| b);
    pairs
        .into_iter()
        .map(|(b, k)| format!("{b}:{k}"))
        .collect::<Vec<_>>()
        .join(",")
}

pub fn parse_profile_overrides(raw: &str, fallback_profile_id: &str) -> HashMap<String, HashMap<u32, String>> {
    let mut out = HashMap::new();
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return out;
    }
    if trimmed.contains('=') {
        for section in trimmed.split(';') {
            let section = section.trim();
            if let Some((prof_id, entries)) = section.split_once('=') {
                let map = parse_custom_keys(entries);
                if !prof_id.trim().is_empty() && !map.is_empty() {
                    out.insert(prof_id.trim().to_string(), map);
                }
            }
        }
    } else {
        let map = parse_custom_keys(trimmed);
        if !map.is_empty() {
            out.insert(fallback_profile_id.to_string(), map);
        }
    }
    out
}

pub fn format_profile_overrides(all: &HashMap<String, HashMap<u32, String>>) -> String {
    let mut keys: Vec<&String> = all.keys().collect();
    keys.sort();
    keys.into_iter()
        .filter_map(|prof_id| {
            let formatted = format_custom_keys(&all[prof_id]);
            if formatted.is_empty() {
                None
            } else {
                Some(format!("{prof_id}={formatted}"))
            }
        })
        .collect::<Vec<_>>()
        .join(";")
}

pub fn encode_hex(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0F) as usize] as char);
    }
    out
}

pub fn decode_hex<const N: usize>(hex: &str) -> Option<[u8; N]> {
    let s = hex.trim();
    if s.len() != N * 2 {
        return None;
    }
    let mut out = [0u8; N];
    let (chunks, _) = s.as_bytes().as_chunks::<2>();
    for (i, chunk) in chunks.iter().enumerate() {
        let hi = (chunk[0] as char).to_digit(16)? as u8;
        let lo = (chunk[1] as char).to_digit(16)? as u8;
        out[i] = (hi << 4) | lo;
    }
    Some(out)
}

pub fn app_data_dir() -> Option<PathBuf> {
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA").map(PathBuf::from);
    #[cfg(target_os = "macos")]
    let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Library/Application Support"));
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config"));

    base.map(|b| b.join("GamePad"))
}

impl HostConfig {
    pub fn config_path() -> Option<PathBuf> {
        app_data_dir().map(|d| d.join("config.txt"))
    }

    pub fn load() -> Self {
        let Some(path) = Self::config_path() else {
            return Self::default();
        };
        let Ok(raw) = fs::read_to_string(&path) else {
            return Self::default();
        };
        let (cfg, had_legacy_secret) = Self::parse_with_legacy_check(&raw);
        if had_legacy_secret {
            // Scrub legacy plaintext session_key_hex from disk immediately.
            let _ = cfg.save();
        }
        cfg
    }

    pub fn save(&self) -> Result<(), String> {
        let path = Self::config_path().ok_or_else(|| "Config directory unavailable".to_string())?;
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("Create config dir failed: {e}"))?;
        }
        fs::write(&path, self.serialize()).map_err(|e| format!("Config write failed: {e}"))
    }

    #[cfg_attr(not(test), allow(dead_code))]
    pub fn parse(raw: &str) -> Self {
        Self::parse_with_legacy_check(raw).0
    }

    fn parse_with_legacy_check(raw: &str) -> (Self, bool) {
        let mut cfg = Self::default();
        let mut had_legacy_secret = false;
        for line in raw.lines() {
            if let Some((k, v)) = line.split_once('=') {
                match k.trim() {
                    "keymap_label" => cfg.keymap_label = v.trim().to_string(),
                    "auto_switch_keymap" => cfg.auto_switch_keymap = v.trim() != "false",
                    "injection_enabled" => cfg.injection_enabled = v.trim() != "false",
                    "launch_at_login" => cfg.launch_at_login = v.trim() == "true",
                    "keep_awake" => cfg.keep_awake = v.trim() != "false",
                    "mute_key_sound" => cfg.mute_key_sound = v.trim() == "true",
                    "clipboard_sync" => cfg.clipboard_sync = v.trim() == "true",
                    "vigem_enabled" => cfg.vigem_enabled = v.trim() == "true",
                    "custom_keys" => cfg.custom_keys = v.trim().to_string(),
                    "host_id_hex" => cfg.host_id_hex = v.trim().to_string(),
                    "last_peer_ip" => cfg.last_peer_ip = v.trim().to_string(),
                    "last_device_name" => cfg.last_device_name = v.trim().to_string(),
                    "theme_id" => cfg.theme_id = v.trim().to_string(),
                    "session_key_hex" => had_legacy_secret = true,
                    _ => {}
                }
            }
        }
        (cfg, had_legacy_secret)
    }

    pub fn serialize(&self) -> String {
        format!(
            "keymap_label={}\nauto_switch_keymap={}\ninjection_enabled={}\nlaunch_at_login={}\nkeep_awake={}\nmute_key_sound={}\nclipboard_sync={}\nvigem_enabled={}\ncustom_keys={}\nhost_id_hex={}\nlast_peer_ip={}\nlast_device_name={}\ntheme_id={}\n",
            self.keymap_label,
            self.auto_switch_keymap,
            self.injection_enabled,
            self.launch_at_login,
            self.keep_awake,
            self.mute_key_sound,
            self.clipboard_sync,
            self.vigem_enabled,
            self.custom_keys,
            self.host_id_hex,
            self.last_peer_ip,
            self.last_device_name,
            self.theme_id
        )
    }

    pub fn set_windows_autostart(enable: bool) -> Result<(), String> {
        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
            let status = if enable {
                let exe = std::env::current_exe().map_err(|e| e.to_string())?;
                std::process::Command::new("reg")
                    .args(["add", key, "/v", "GamePadHost", "/t", "REG_SZ", "/d", &format!("\"{}\"", exe.display()), "/f"])
                    .creation_flags(CREATE_NO_WINDOW)
                    .status()
                    .map_err(|e| e.to_string())?
            } else {
                std::process::Command::new("reg")
                    .args(["delete", key, "/v", "GamePadHost", "/f"])
                    .creation_flags(CREATE_NO_WINDOW)
                    .status()
                    .map_err(|e| e.to_string())?
            };
            if !status.success() && enable {
                return Err(format!("reg exited with {status}"));
            }
            Ok(())
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = enable;
            Ok(())
        }
    }
}

#[cfg(target_os = "macos")]
pub(crate) fn mac_keychain_load(service: &str, account: &str) -> Result<Option<Vec<u8>>, String> {
    mac_keychain::load_named(service, account)
}

#[cfg(target_os = "macos")]
pub(crate) fn mac_keychain_save(service: &str, account: &str, data: &[u8]) -> Result<(), String> {
    mac_keychain::save_named(service, account, data)
}

#[cfg(target_os = "macos")]
mod mac_keychain {
    use std::ffi::c_void;
    use std::ptr;

    #[link(name = "Security", kind = "framework")]
    extern "C" {
        static kSecClass: *const c_void;
        static kSecClassGenericPassword: *const c_void;
        static kSecAttrService: *const c_void;
        static kSecAttrAccount: *const c_void;
        static kSecReturnData: *const c_void;
        static kSecMatchLimit: *const c_void;
        static kSecMatchLimitOne: *const c_void;
        static kSecValueData: *const c_void;
        static kSecAttrAccessible: *const c_void;
        static kSecAttrAccessibleAfterFirstUnlock: *const c_void;

        fn SecItemCopyMatching(query: *const c_void, result: *mut *const c_void) -> i32;
        fn SecItemAdd(attributes: *const c_void, result: *mut *const c_void) -> i32;
        fn SecItemUpdate(query: *const c_void, attributes_to_update: *const c_void) -> i32;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        static kCFAllocatorDefault: *const c_void;
        static kCFBooleanTrue: *const c_void;
        static kCFTypeDictionaryKeyCallBacks: c_void;
        static kCFTypeDictionaryValueCallBacks: c_void;

        fn CFStringCreateWithBytes(
            alloc: *const c_void,
            bytes: *const u8,
            num_bytes: isize,
            encoding: u32,
            is_external_rep: u8,
        ) -> *const c_void;
        fn CFDataCreate(alloc: *const c_void, bytes: *const u8, length: isize) -> *const c_void;
        fn CFDataGetLength(the_data: *const c_void) -> isize;
        fn CFDataGetBytePtr(the_data: *const c_void) -> *const u8;
        fn CFDictionaryCreate(
            allocator: *const c_void,
            keys: *const *const c_void,
            values: *const *const c_void,
            num_values: isize,
            key_callbacks: *const c_void,
            value_callbacks: *const c_void,
        ) -> *const c_void;
        fn CFRelease(cf: *const c_void);
    }

    const CF_STRING_ENCODING_UTF8: u32 = 0x0800_0100;
    const ERR_SEC_ITEM_NOT_FOUND: i32 = -25300;
    const SERVICE: &str = "com.gamepad.host.rs.trusted";
    const ACCOUNT: &str = "devices-v2";

    fn cf_str(s: &str) -> *const c_void {
        unsafe {
            CFStringCreateWithBytes(
                kCFAllocatorDefault,
                s.as_ptr(),
                s.len() as isize,
                CF_STRING_ENCODING_UTF8,
                0,
            )
        }
    }

    pub fn load_blob() -> Result<Option<Vec<u8>>, String> {
        load_named(SERVICE, ACCOUNT)
    }

    pub fn load_named(service: &str, account: &str) -> Result<Option<Vec<u8>>, String> {
        unsafe {
            let svc = cf_str(service);
            let acc = cf_str(account);
            let keys = [
                kSecClass,
                kSecAttrService,
                kSecAttrAccount,
                kSecReturnData,
                kSecMatchLimit,
            ];
            let vals = [
                kSecClassGenericPassword,
                svc,
                acc,
                kCFBooleanTrue,
                kSecMatchLimitOne,
            ];
            let query = CFDictionaryCreate(
                kCFAllocatorDefault,
                keys.as_ptr(),
                vals.as_ptr(),
                keys.len() as isize,
                &kCFTypeDictionaryKeyCallBacks as *const c_void,
                &kCFTypeDictionaryValueCallBacks as *const c_void,
            );
            let mut result: *const c_void = ptr::null();
            let status = SecItemCopyMatching(query, &mut result);
            CFRelease(query);
            CFRelease(svc);
            CFRelease(acc);
            if status == ERR_SEC_ITEM_NOT_FOUND {
                return Ok(None);
            }
            if status != 0 || result.is_null() {
                return Err(format!("Keychain read OSStatus {status}"));
            }
            let len = CFDataGetLength(result).max(0) as usize;
            let ptr_bytes = CFDataGetBytePtr(result);
            let slice = if len > 0 && !ptr_bytes.is_null() {
                std::slice::from_raw_parts(ptr_bytes, len).to_vec()
            } else {
                Vec::new()
            };
            CFRelease(result);
            Ok(Some(slice))
        }
    }

    pub fn save_blob(data: &[u8]) -> Result<(), String> {
        save_named(SERVICE, ACCOUNT, data)
    }

    pub fn save_named(service: &str, account: &str, data: &[u8]) -> Result<(), String> {
        unsafe {
            let svc = cf_str(service);
            let acc = cf_str(account);
            let cf_data = CFDataCreate(kCFAllocatorDefault, data.as_ptr(), data.len() as isize);
            let q_keys = [kSecClass, kSecAttrService, kSecAttrAccount];
            let q_vals = [kSecClassGenericPassword, svc, acc];
            let query = CFDictionaryCreate(
                kCFAllocatorDefault,
                q_keys.as_ptr(),
                q_vals.as_ptr(),
                q_keys.len() as isize,
                &kCFTypeDictionaryKeyCallBacks as *const c_void,
                &kCFTypeDictionaryValueCallBacks as *const c_void,
            );

            let upd_keys = [kSecValueData];
            let upd_vals = [cf_data];
            let upd = CFDictionaryCreate(
                kCFAllocatorDefault,
                upd_keys.as_ptr(),
                upd_vals.as_ptr(),
                upd_keys.len() as isize,
                &kCFTypeDictionaryKeyCallBacks as *const c_void,
                &kCFTypeDictionaryValueCallBacks as *const c_void,
            );

            let mut status = SecItemUpdate(query, upd);
            if status == ERR_SEC_ITEM_NOT_FOUND {
                let add_keys = [
                    kSecClass,
                    kSecAttrService,
                    kSecAttrAccount,
                    kSecValueData,
                    kSecAttrAccessible,
                ];
                let add_vals = [
                    kSecClassGenericPassword,
                    svc,
                    acc,
                    cf_data,
                    kSecAttrAccessibleAfterFirstUnlock,
                ];
                let attrs = CFDictionaryCreate(
                    kCFAllocatorDefault,
                    add_keys.as_ptr(),
                    add_vals.as_ptr(),
                    add_keys.len() as isize,
                    &kCFTypeDictionaryKeyCallBacks as *const c_void,
                    &kCFTypeDictionaryValueCallBacks as *const c_void,
                );
                status = SecItemAdd(attrs, ptr::null_mut());
                CFRelease(attrs);
            }
            CFRelease(upd);
            CFRelease(query);
            CFRelease(cf_data);
            CFRelease(svc);
            CFRelease(acc);
            if status != 0 {
                return Err(format!("Keychain save OSStatus {status}"));
            }
            Ok(())
        }
    }
}

#[cfg(target_os = "macos")]
pub(crate) fn mac_keychain_load(service: &str, account: &str) -> Result<Option<Vec<u8>>, String> {
    mac_keychain::load_named(service, account)
}

#[cfg(target_os = "macos")]
pub(crate) fn mac_keychain_save(service: &str, account: &str, data: &[u8]) -> Result<(), String> {
    mac_keychain::save_named(service, account, data)
}

#[cfg(target_os = "windows")]
mod win_dpapi {
    use std::fs;
    use std::ptr;

    #[repr(C)]
    struct CryptoApiBlob {
        cb_data: u32,
        pb_data: *mut u8,
    }

    #[link(name = "crypt32")]
    extern "system" {
        fn CryptProtectData(
            data_in: *const CryptoApiBlob,
            sz_data_descr: *const u16,
            optional_entropy: *const CryptoApiBlob,
            pv_reserved: *mut core::ffi::c_void,
            prompt_struct: *mut core::ffi::c_void,
            dw_flags: u32,
            data_out: *mut CryptoApiBlob,
        ) -> i32;

        fn CryptUnprotectData(
            data_in: *const CryptoApiBlob,
            ppsz_data_descr: *mut *mut u16,
            optional_entropy: *const CryptoApiBlob,
            pv_reserved: *mut core::ffi::c_void,
            prompt_struct: *mut core::ffi::c_void,
            dw_flags: u32,
            data_out: *mut CryptoApiBlob,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn LocalFree(hmem: *mut core::ffi::c_void) -> *mut core::ffi::c_void;
    }

    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x01;

    fn blob_path() -> Option<std::path::PathBuf> {
        super::app_data_dir().map(|d| d.join("trusted_devices.dpapi"))
    }

    pub fn load_blob() -> Result<Option<Vec<u8>>, String> {
        let Some(path) = blob_path() else {
            return Ok(None);
        };
        if !path.exists() {
            return Ok(None);
        }
        let mut enc = fs::read(&path).map_err(|e| format!("Read DPAPI file failed: {e}"))?;
        if enc.is_empty() {
            return Ok(None);
        }
        unsafe {
            let in_blob = CryptoApiBlob {
                cb_data: enc.len() as u32,
                pb_data: enc.as_mut_ptr(),
            };
            let mut out_blob = CryptoApiBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptUnprotectData(
                &in_blob,
                ptr::null_mut(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            );
            if ok == 0 || out_blob.pb_data.is_null() {
                return Err("DPAPI unprotect failed".to_string());
            }
            let plain = std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize).to_vec();
            LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
            Ok(Some(plain))
        }
    }

    pub fn save_blob(data: &[u8]) -> Result<(), String> {
        let path = blob_path().ok_or_else(|| "Config directory unavailable".to_string())?;
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("Create config dir failed: {e}"))?;
        }
        let mut raw = data.to_vec();
        unsafe {
            let in_blob = CryptoApiBlob {
                cb_data: raw.len() as u32,
                pb_data: raw.as_mut_ptr(),
            };
            let mut out_blob = CryptoApiBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptProtectData(
                &in_blob,
                ptr::null(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            );
            if ok == 0 || out_blob.pb_data.is_null() {
                return Err("DPAPI protect failed".to_string());
            }
            let cipher = std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize).to_vec();
            LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
            fs::write(&path, cipher).map_err(|e| format!("Write DPAPI file failed: {e}"))
        }
    }
}

pub fn load_trusted_devices() -> Result<Vec<TrustedDeviceRecord>, String> {
    #[cfg(target_os = "macos")]
    let raw_opt = mac_keychain::load_blob()?;
    #[cfg(target_os = "windows")]
    let raw_opt = win_dpapi::load_blob()?;
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    let raw_opt = {
        let Some(p) = app_data_dir().map(|d| d.join("trusted_devices.json")) else {
            return Ok(Vec::new());
        };
        if p.exists() {
            Some(fs::read(p).map_err(|e| e.to_string())?)
        } else {
            None
        }
    };

    let Some(bytes) = raw_opt else {
        return Ok(Vec::new());
    };
    serde_json::from_slice(&bytes).map_err(|e| format!("Invalid trusted devices store: {e}"))
}

pub fn save_trusted_devices(list: &[TrustedDeviceRecord]) -> Result<(), String> {
    let data = serde_json::to_vec(list).map_err(|e| format!("Serialize trusted devices failed: {e}"))?;
    #[cfg(target_os = "macos")]
    {
        mac_keychain::save_blob(&data)
    }
    #[cfg(target_os = "windows")]
    {
        win_dpapi::save_blob(&data)
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let path = app_data_dir()
            .map(|d| d.join("trusted_devices.json"))
            .ok_or_else(|| "Config directory unavailable".to_string())?;
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        #[cfg(unix)]
        {
            use std::io::Write;
            use std::os::unix::fs::OpenOptionsExt;
            let mut file = fs::OpenOptions::new()
                .write(true)
                .create(true)
                .truncate(true)
                .mode(0o600)
                .open(&path)
                .map_err(|e| e.to_string())?;
            file.write_all(data).map_err(|e| e.to_string())?;
        }
        #[cfg(not(unix))]
        {
            fs::write(&path, data).map_err(|e| e.to_string())?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_roundtrip_and_legacy_secret_scrubbing() {
        let key = [0xA5u8; 32];
        let hex = encode_hex(&key);
        assert_eq!(decode_hex::<32>(&hex), Some(key));

        let cfg = HostConfig {
            keymap_label: "Switch / NX".to_string(),
            auto_switch_keymap: true,
            injection_enabled: false,
            launch_at_login: true,
            keep_awake: false,
            mute_key_sound: true,
            clipboard_sync: true,
            vigem_enabled: true,
            custom_keys: "0:Space,1:B".to_string(),
            host_id_hex: "00112233445566778899aabbccddeeff".to_string(),
            last_peer_ip: "192.168.1.12".to_string(),
            last_device_name: "Pixel".to_string(),
            theme_id: "solar".to_string(),
        };
        let serialized = cfg.serialize();
        assert!(!serialized.contains("session_key_hex"));
        let (parsed, legacy) = HostConfig::parse_with_legacy_check(&serialized);
        assert!(!legacy);
        assert_eq!(parsed, cfg);
        assert_eq!(HostConfig::parse(&serialized), cfg);

        let with_legacy = format!("{serialized}session_key_hex={hex}\n");
        let (parsed_legacy, legacy_flag) = HostConfig::parse_with_legacy_check(&with_legacy);
        assert!(legacy_flag);
        assert_eq!(parsed_legacy, cfg);

        let map = parse_custom_keys(&parsed.custom_keys);
        assert_eq!(map.get(&0).map(String::as_str), Some("Space"));
        assert_eq!(format_custom_keys(&map), "0:Space,1:B");
    }
}
