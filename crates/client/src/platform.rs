//! Platform services with one interface: settings storage, the map cache, page URL parameters,
//! keyboard lock and the leave confirmation.

use std::cell::RefCell;
use std::rc::Rc;

use crate::settings::Settings;

/// Result of an asynchronous map cache lookup: `None` while pending.
#[derive(Debug, Clone, Default)]
pub struct Lookup(Rc<RefCell<Option<Option<Vec<u8>>>>>);

impl Lookup {
    pub fn poll(&self) -> Option<Option<Vec<u8>>> {
        self.0.borrow_mut().take()
    }
}

/// Where settings were loaded from, and whether they can be saved.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Storage {
    Available,
    Unavailable,
}

#[cfg(not(target_arch = "wasm32"))]
mod imp {
    use std::path::PathBuf;

    use super::*;

    fn config_path() -> Option<PathBuf> {
        Some(dirs::config_dir()?.join("webspades").join("settings.toml"))
    }

    fn cache_path(hash: &str) -> Option<PathBuf> {
        Some(
            dirs::cache_dir()?
                .join("webspades")
                .join("maps")
                .join(format!("{hash}.wsmap")),
        )
    }

    pub fn load_settings() -> (Settings, Storage) {
        match config_path() {
            Some(p) => (
                std::fs::read_to_string(p)
                    .map(|t| Settings::from_toml(&t))
                    .unwrap_or_default(),
                Storage::Available,
            ),
            None => (Settings::default(), Storage::Unavailable),
        }
    }

    pub fn save_settings(settings: &Settings) -> bool {
        let Some(p) = config_path() else { return false };
        p.parent()
            .is_some_and(|d| std::fs::create_dir_all(d).is_ok())
            && std::fs::write(p, settings.to_toml()).is_ok()
    }

    pub fn cache_lookup(hash: &str) -> Lookup {
        let bytes = cache_path(hash).and_then(|p| std::fs::read(p).ok());
        Lookup(Rc::new(RefCell::new(Some(bytes))))
    }

    pub fn cache_store(hash: &str, bytes: Vec<u8>) {
        if let Some(p) = cache_path(hash) {
            if let Some(dir) = p.parent() {
                let _ = std::fs::create_dir_all(dir);
            }
            let _ = std::fs::write(p, bytes);
        }
    }

    /// Native has no URL; the server comes from the command line or the menu.
    pub fn url_param(name: &str) -> Option<String> {
        let flag = format!("--{name}");
        let mut args = std::env::args().skip(1);
        while let Some(a) = args.next() {
            if a == flag {
                return args.next();
            }
            if let Some(v) = a.strip_prefix(&format!("{flag}=")) {
                return Some(v.to_owned());
            }
        }
        None
    }

    /// Native windows never lose the game to browser shortcuts.
    pub fn shortcuts_locked() -> bool {
        true
    }

    pub fn keyboard_lock_supported() -> bool {
        false
    }

    pub fn request_fullscreen_and_lock() {}
    pub fn set_leave_guard(_on: bool) {}
    pub fn is_web() -> bool {
        false
    }
    /// Returns false: native clients are updated by the player, not by reloading.
    pub fn reload_for_version(_version: u16) -> bool {
        false
    }
}

#[cfg(target_arch = "wasm32")]
mod imp {
    use std::cell::Cell;

    use wasm_bindgen::JsCast;

    use super::*;
    use crate::web::glue;

    const SETTINGS_KEY: &str = "webspades.settings";

    thread_local! {
        static LOCKED: Cell<bool> = const { Cell::new(false) };
    }

    pub fn load_settings() -> (Settings, Storage) {
        match glue::storage_get(SETTINGS_KEY) {
            Some(text) => (Settings::from_toml(&text), Storage::Available),
            None => (Settings::default(), Storage::Unavailable),
        }
    }

    pub fn save_settings(settings: &Settings) -> bool {
        glue::storage_set(SETTINGS_KEY, &settings.to_toml())
    }

    pub fn cache_lookup(hash: &str) -> Lookup {
        let lookup = Lookup::default();
        let slot = lookup.0.clone();
        let promise = glue::cache_get(hash);
        wasm_bindgen_futures::spawn_local(async move {
            let value = wasm_bindgen_futures::JsFuture::from(promise).await.ok();
            let bytes = value
                .and_then(|v| v.dyn_into::<js_sys::Uint8Array>().ok())
                .map(|a| a.to_vec());
            *slot.borrow_mut() = Some(bytes);
        });
        lookup
    }

    pub fn cache_store(hash: &str, bytes: Vec<u8>) {
        let promise = glue::cache_put(hash, &bytes);
        wasm_bindgen_futures::spawn_local(async move {
            let _ = wasm_bindgen_futures::JsFuture::from(promise).await;
        });
    }

    pub fn url_param(name: &str) -> Option<String> {
        let search = web_sys::window()?.location().search().ok()?;
        web_sys::UrlSearchParams::new_with_str(&search)
            .ok()?
            .get(name)
    }

    pub fn shortcuts_locked() -> bool {
        LOCKED.with(|l| l.get()) && glue::is_fullscreen()
    }

    pub fn keyboard_lock_supported() -> bool {
        glue::keyboard_lock_supported()
    }

    pub fn request_fullscreen_and_lock() {
        let Some(canvas) = web_sys::window()
            .and_then(|w| w.document())
            .and_then(|d| d.get_element_by_id("webspades"))
            .and_then(|e| e.dyn_into::<web_sys::HtmlCanvasElement>().ok())
        else {
            return;
        };
        let promise = glue::enter_fullscreen_and_lock(&canvas);
        wasm_bindgen_futures::spawn_local(async move {
            let locked = wasm_bindgen_futures::JsFuture::from(promise)
                .await
                .ok()
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            LOCKED.with(|l| l.set(locked));
        });
    }

    pub fn set_leave_guard(on: bool) {
        glue::set_leave_guard(on);
    }

    pub fn is_web() -> bool {
        true
    }

    pub fn reload_for_version(version: u16) -> bool {
        glue::reload_once_for(version)
    }
}

pub use imp::*;
