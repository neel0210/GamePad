//! Phase 4: Windows virtual Xbox 360 controllers via ViGEmBus.
//!
//! The ViGEmClient DLL is loaded at runtime (LoadLibraryW +
//! GetProcAddress), never linked, so the host builds and runs exactly
//! as before on machines without ViGEmBus installed: `apply` simply
//! returns false and the caller falls back to keyboard/mouse injection
//! for that player. The feature is additionally behind the
//! `vigem_enabled` setting (default off) until it has been tested with
//! ViGEmBus installed on a real Windows machine — see
//! docs/MULTIPLAYER.md for the install + test checklist.
//!
//! On non-Windows targets this is a stub that always declines.
//! macOS has no user-space virtual gamepad API (that needs a signed
//! DriverKit extension), so macOS multiplayer is per-player keymaps
//! only; that limitation is stated in the UI and docs, not hidden.

use crate::sessions::XusbReport;

/// Per-player virtual pads, keyed by player slot (1..=4).
/// Only ever touched under a Mutex (see network::SharedHostState).
pub struct VirtualPads {
    enabled: bool,
    status: String,
    #[cfg(target_os = "windows")]
    inner: Option<win::Client>,
    active_slots: Vec<u8>,
}

impl Default for VirtualPads {
    fn default() -> Self {
        Self::new()
    }
}

impl VirtualPads {
    pub fn new() -> Self {
        Self {
            enabled: false,
            status: "Virtual controllers off".to_string(),
            #[cfg(target_os = "windows")]
            inner: None,
            active_slots: Vec::new(),
        }
    }

    #[allow(dead_code)]
    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    pub fn status(&self) -> &str {
        &self.status
    }

    pub fn active_slots(&self) -> &[u8] {
        &self.active_slots
    }

    /// Toggle the feature. Enabling probes for ViGEmClient.dll /
    /// ViGEmBus immediately so the UI can show a truthful status;
    /// failure leaves `enabled` true but every pad absent, so input
    /// keeps flowing through the keyboard fallback.
    pub fn set_enabled(&mut self, enabled: bool) {
        if enabled == self.enabled {
            return;
        }
        self.enabled = enabled;
        if !enabled {
            self.remove_all();
            self.status = "Virtual controllers off".to_string();
            return;
        }
        #[cfg(target_os = "windows")]
        {
            match win::Client::connect() {
                Ok(client) => {
                    self.inner = Some(client);
                    self.status =
                        "ViGEmBus connected — each player gets a virtual Xbox 360 pad"
                            .to_string();
                }
                Err(msg) => {
                    self.inner = None;
                    self.status = format!(
                        "ViGEm unavailable ({msg}) — keyboard fallback per player. \
                         Install ViGEmBus, then toggle this off/on."
                    );
                }
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.status =
                "Virtual controllers need Windows + ViGEmBus; this OS uses per-player keymaps"
                    .to_string();
        }
    }

    /// Route one player's state to their virtual pad, creating the pad
    /// on first use. Returns true when the pad consumed the state
    /// (caller must then skip keyboard injection for this packet).
    pub fn apply(&mut self, slot: u8, report: XusbReport) -> bool {
        if !self.enabled {
            return false;
        }
        #[cfg(target_os = "windows")]
        {
            let Some(client) = self.inner.as_mut() else {
                return false;
            };
            match client.update(slot, &report) {
                Ok(()) => {
                    if !self.active_slots.contains(&slot) {
                        self.active_slots.push(slot);
                        self.active_slots.sort_unstable();
                    }
                    true
                }
                Err(msg) => {
                    self.status = format!("ViGEm pad error ({msg}) — keyboard fallback");
                    self.active_slots.retain(|&s| s != slot);
                    false
                }
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = (slot, report);
            false
        }
    }

    pub fn remove(&mut self, slot: u8) {
        self.active_slots.retain(|&s| s != slot);
        #[cfg(target_os = "windows")]
        if let Some(client) = self.inner.as_mut() {
            client.remove(slot);
        }
    }

    pub fn remove_all(&mut self) {
        let slots = std::mem::take(&mut self.active_slots);
        #[cfg(target_os = "windows")]
        if let Some(client) = self.inner.as_mut() {
            for slot in slots {
                client.remove(slot);
            }
        }
        #[cfg(not(target_os = "windows"))]
        let _ = slots;
    }
}

#[cfg(target_os = "windows")]
mod win {
    use std::collections::HashMap;
    use std::ffi::c_void;

    use crate::sessions::XusbReport;

    // ViGEmClient SDK (nefarius/ViGEmClient). Handles are opaque.
    type VigemClient = *mut c_void;
    type VigemTarget = *mut c_void;
    type VigemError = u32;
    /// VIGEM_ERROR_NONE in the SDK headers. 0 is also accepted
    /// defensively; real failures are 0xE0000001+.
    const VIGEM_ERROR_NONE: VigemError = 0x2000_0000;

    type FnAlloc = unsafe extern "system" fn() -> VigemClient;
    type FnFree = unsafe extern "system" fn(VigemClient);
    type FnConnect = unsafe extern "system" fn(VigemClient) -> VigemError;
    type FnDisconnect = unsafe extern "system" fn(VigemClient);
    type FnTargetAlloc = unsafe extern "system" fn() -> VigemTarget;
    type FnTargetFree = unsafe extern "system" fn(VigemTarget);
    type FnTargetAdd = unsafe extern "system" fn(VigemClient, VigemTarget) -> VigemError;
    type FnTargetRemove = unsafe extern "system" fn(VigemClient, VigemTarget);
    type FnX360Update =
        unsafe extern "system" fn(VigemClient, VigemTarget, XusbReport) -> VigemError;

    extern "system" {
        fn LoadLibraryW(name: *const u16) -> *mut c_void;
        fn GetProcAddress(module: *mut c_void, name: *const u8) -> *mut c_void;
    }

    struct Api {
        // Kept alive for the process lifetime; never freed because the
        // function pointers below point into it.
        _module: *mut c_void,
        alloc: FnAlloc,
        free: FnFree,
        connect: FnConnect,
        disconnect: FnDisconnect,
        target_alloc: FnTargetAlloc,
        target_free: FnTargetFree,
        target_add: FnTargetAdd,
        target_remove: FnTargetRemove,
        x360_update: FnX360Update,
    }

    // Raw handles only; every access is serialized by the caller's Mutex.
    unsafe impl Send for Api {}
    unsafe impl Send for Client {}

    fn load_api() -> Result<Api, String> {
        // The ViGEmBus installer places ViGEmClient.dll in System32;
        // a copy next to the exe also works via the default search order.
        let name: Vec<u16> = "ViGEmClient.dll\0".encode_utf16().collect();
        let module = unsafe { LoadLibraryW(name.as_ptr()) };
        if module.is_null() {
            return Err("ViGEmClient.dll not found".to_string());
        }
        macro_rules! sym {
            ($name:literal, $ty:ty) => {{
                let ptr = unsafe { GetProcAddress(module, concat!($name, "\0").as_ptr()) };
                if ptr.is_null() {
                    return Err(format!("ViGEmClient.dll missing {}", $name));
                }
                unsafe { std::mem::transmute::<*mut c_void, $ty>(ptr) }
            }};
        }
        Ok(Api {
            _module: module,
            alloc: sym!("vigem_alloc", FnAlloc),
            free: sym!("vigem_free", FnFree),
            connect: sym!("vigem_connect", FnConnect),
            disconnect: sym!("vigem_disconnect", FnDisconnect),
            target_alloc: sym!("vigem_target_x360_alloc", FnTargetAlloc),
            target_free: sym!("vigem_target_free", FnTargetFree),
            target_add: sym!("vigem_target_add", FnTargetAdd),
            target_remove: sym!("vigem_target_remove", FnTargetRemove),
            x360_update: sym!("vigem_target_x360_update", FnX360Update),
        })
    }

    fn ok(err: VigemError) -> bool {
        err == VIGEM_ERROR_NONE || err == 0
    }

    pub struct Client {
        api: Api,
        client: VigemClient,
        targets: HashMap<u8, VigemTarget>,
    }

    impl Client {
        pub fn connect() -> Result<Self, String> {
            let api = load_api()?;
            let client = unsafe { (api.alloc)() };
            if client.is_null() {
                return Err("vigem_alloc failed".to_string());
            }
            let err = unsafe { (api.connect)(client) };
            if !ok(err) {
                unsafe { (api.free)(client) };
                return Err(format!(
                    "vigem_connect failed (0x{err:08X}) — is ViGEmBus installed?"
                ));
            }
            Ok(Self { api, client, targets: HashMap::new() })
        }

        pub fn update(&mut self, slot: u8, report: &XusbReport) -> Result<(), String> {
            let target = match self.targets.get(&slot) {
                Some(&t) => t,
                None => {
                    let t = unsafe { (self.api.target_alloc)() };
                    if t.is_null() {
                        return Err("vigem_target_x360_alloc failed".to_string());
                    }
                    let err = unsafe { (self.api.target_add)(self.client, t) };
                    if !ok(err) {
                        unsafe { (self.api.target_free)(t) };
                        return Err(format!("vigem_target_add failed (0x{err:08X})"));
                    }
                    self.targets.insert(slot, t);
                    t
                }
            };
            let err = unsafe { (self.api.x360_update)(self.client, target, *report) };
            if ok(err) {
                Ok(())
            } else {
                Err(format!("vigem_target_x360_update failed (0x{err:08X})"))
            }
        }

        pub fn remove(&mut self, slot: u8) {
            if let Some(t) = self.targets.remove(&slot) {
                unsafe {
                    (self.api.target_remove)(self.client, t);
                    (self.api.target_free)(t);
                }
            }
        }
    }

    impl Drop for Client {
        fn drop(&mut self) {
            let slots: Vec<u8> = self.targets.keys().copied().collect();
            for slot in slots {
                self.remove(slot);
            }
            unsafe {
                (self.api.disconnect)(self.client);
                (self.api.free)(self.client);
            }
        }
    }
}
