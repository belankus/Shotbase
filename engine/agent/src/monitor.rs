use crate::{library::Library, tray};
use anyhow::{Result, ensure};
use notify::{RecommendedWatcher, RecursiveMode, Watcher};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering::SeqCst},
    },
    thread,
    time::{Duration, Instant},
};

static PAUSED: AtomicBool = AtomicBool::new(false);
static DIRTY: AtomicBool = AtomicBool::new(false);
static FORCE: AtomicBool = AtomicBool::new(false);
static ERROR: AtomicBool = AtomicBool::new(false);
static OFFLINE: AtomicBool = AtomicBool::new(false);
static SCANNING: AtomicBool = AtomicBool::new(false);
// One x64 window-message result keeps the completed count and total coherent.
static PROGRESS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

pub fn progress() -> isize {
    PROGRESS.load(SeqCst) as isize
}

pub fn report(done: usize, total: usize) {
    if total > 0 && total <= u32::MAX as usize {
        PROGRESS.store(((total as u64) << 32) | done as u64, SeqCst);
    }
}
static LIBRARY: Mutex<Option<Monitor>> = Mutex::new(None);

pub fn paused() -> bool {
    PAUSED.load(SeqCst)
}
pub fn pause(value: bool) {
    if PAUSED.swap(value, SeqCst) != value {
        tray::monitoring_changed();
    }
    if value {
        crate::context::clear();
    }
    rescan()
}
pub fn rescan() {
    FORCE.store(true, SeqCst)
}
pub fn status() -> &'static str {
    if paused() {
        "Paused"
    } else if SCANNING.load(SeqCst) {
        "Scanning…"
    } else if ERROR.load(SeqCst) {
        "Scan failed · Retry"
    } else if OFFLINE.load(SeqCst) {
        "Folder unavailable"
    } else {
        "Active"
    }
}

// Retain only a change detector between scans, not a second library in memory.
fn fingerprint(value: &Value) -> u64 {
    use std::hash::{DefaultHasher, Hash, Hasher};
    let mut h = DefaultHasher::new();
    value.hash(&mut h);
    h.finish()
}
pub(crate) struct Monitor {
    lib: Library,
    watches: HashMap<PathBuf, RecommendedWatcher>,
    retry: bool,
    previous: u64,
}

impl Monitor {
    pub(crate) fn open(home: &Path) -> Result<Self> {
        Ok(Self {
            lib: Library::open(home)?,
            watches: HashMap::new(),
            retry: false,
            previous: 0,
        })
    }
    fn attach(&mut self) -> Result<()> {
        let paths = self.lib.roots()?;
        self.watches
            .retain(|p, _| !paused() && p.is_dir() && paths.iter().any(|(_, v)| v == p));
        for (_, p) in paths {
            if paused() || self.watches.contains_key(&p) || !crate::library::plain_dir(&p) {
                continue;
            }
            #[cfg(feature = "ocr")]
            let modified = self.lib.modified.clone();
            // Coalesce directory bursts and keep a bounded set of overwrite hints.
            let mut watcher =
                notify::recommended_watcher(move |event: notify::Result<notify::Event>| {
                    if let Ok(ref e) = event {
                        crate::context::created(e);
                        #[cfg(feature = "ocr")]
                        if e.kind.is_modify() && !paused() {
                            let mut paths = modified.lock().unwrap();
                            for path in &e.paths {
                                if paths.len() >= 4096 {
                                    break;
                                }
                                paths.insert(crate::library::key(path));
                            }
                        }
                    }
                    if !paused() && !matches!(event,Ok(ref e) if e.kind.is_access()) {
                        DIRTY.store(true, SeqCst)
                    }
                })?;
            if watcher.watch(&p, RecursiveMode::Recursive).is_ok() {
                self.watches.insert(p, watcher);
            }
        }
        Ok(())
    }

    fn update(&mut self) -> Result<Value> {
        self.update_root(None)
    }

    fn update_root(&mut self, target: Option<i64>) -> Result<Value> {
        self.lib
            .db
            .execute("UPDATE settings SET paused=?1 WHERE paused!=?1", [paused()])?;
        self.attach()?;
        if !paused() {
            SCANNING.store(true, SeqCst);
            PROGRESS.store(u64::MAX, SeqCst);
            let outcome = match target {
                None => self.lib.scan(),
                Some(_) => self.lib.scan_root(target),
            };
            PROGRESS.store(0, SeqCst);
            SCANNING.store(false, SeqCst);
            self.retry = outcome?;
        }
        #[cfg(feature = "ocr")]
        crate::ocr::wake();
        let snapshot = self.lib.snapshot()?;
        OFFLINE.store(
            snapshot["offline"] != json!([])
                || (!paused() && self.watches.len() != self.lib.roots()?.len()),
            SeqCst,
        );
        ERROR.store(false, SeqCst);
        Ok(snapshot)
    }

    pub(crate) fn command(&mut self, req: &Value) -> Result<Value> {
        ensure!(req["v"] == 1, "Invalid protocol");
        let method = req["method"].as_str().unwrap_or_default();
        let params = &req["params"];
        let mut target = None;
        match method {
            "roots.scan" => {
                ensure!(!paused(), "Resume monitoring before scanning");
                let path = Path::new(params["path"].as_str().unwrap_or_default());
                target = Some(
                    self.lib
                        .roots()?
                        .into_iter()
                        .find(|(_, p)| p == path)
                        .ok_or_else(|| anyhow::anyhow!("Unknown folder"))?
                        .0,
                );
            }
            "catalog.get" | "catalog.sync" | "catalog.map" => {
                return crate::catalog::request(self.lib.cache.parent().unwrap(), method, params);
            }
            #[cfg(feature = "ocr")]
            "ocr.search" => return crate::ocr::search(&self.lib.db, params),
            #[cfg(feature = "ocr")]
            "ocr.configure" | "ocr.status" | "ocr.get" | "ocr.clear" | "ocr.retry"
            | "ocr.pause" | "ocr.enqueue" | "ocr.rerun" | "ocr.enhance" => {
                return crate::ocr::request(&mut self.lib.db, method, params);
            }
            "capture.prepare" => {
                let pid = req["client_pid"].as_u64().unwrap_or_default() as u32;
                ensure!(tray::owns_capture(pid), "Capture session ended");
                let file = Path::new(params["path"].as_str().unwrap_or_default());
                let dir = file
                    .parent()
                    .ok_or_else(|| anyhow::anyhow!("Missing capture folder"))?;
                ensure!(
                    file.is_absolute()
                        && file.extension().is_some_and(|s| s == "png")
                        && file
                            .file_name()
                            .is_some_and(|s| s.to_string_lossy().starts_with("Shotbase_"))
                        && !file.exists()
                        && crate::library::plain_dir(dir),
                    "Invalid capture path"
                );
                let key = crate::library::key;
                let dest = key(dir);
                ensure!(
                    !self
                        .lib
                        .exclusions()?
                        .iter()
                        .any(|excluded| dest.starts_with(key(excluded))),
                    "Folder excluded"
                );
                let covered = self
                    .lib
                    .roots()?
                    .iter()
                    .any(|(_, root)| dest.starts_with(key(root)));
                if !covered {
                    if params["consent"] != true {
                        return Ok(json!({"consent":true}));
                    }
                    self.lib.configure("roots.add", dir)?;
                    rescan();
                }
                self.attach()?;
                crate::context::bind_native(pid, file, &params["area"]);
                return Ok(json!({"consent":false,"paused":paused()}));
            }
            "shots.list" => {}
            "library.snapshot" => return self.lib.snapshot(),
            "shots.app"
            | "context.configure"
            | "shots.favorite"
            | "collections.create"
            | "collections.delete"
            | "collections.setMembership" => {
                self.lib.organize(method, params)?;
                if method == "context.configure" {
                    crate::context::configure(self.lib.preferences()?);
                }
                let state = self.lib.snapshot()?;
                self.previous = fingerprint(&state);
                tray::signal("refresh");
                return Ok(state);
            }
            "indexing.pause" => {
                if let Some(path) = params["path"].as_str() {
                    target = self
                        .lib
                        .roots()?
                        .into_iter()
                        .find(|(_, p)| p == Path::new(path))
                        .map(|v| v.0);
                }
                pause(
                    params["paused"]
                        .as_bool()
                        .ok_or_else(|| anyhow::anyhow!("Missing paused"))?,
                );
            }
            "roots.add" | "roots.remove" | "exclusions.add" | "exclusions.remove"
            | "exclusions.clear" => {
                self.lib.configure(
                    method,
                    Path::new(params["path"].as_str().unwrap_or_default()),
                )?;
                if method == "roots.add" {
                    // Keep the denominator limited to the newly registered folder.
                    let path = Path::new(params["path"].as_str().unwrap_or_default());
                    target = self
                        .lib
                        .roots()?
                        .into_iter()
                        .find(|(_, p)| p == path)
                        .map(|v| v.0);
                }
                self.lib.clean()?;
            }
            _ => anyhow::bail!("Unknown request"),
        }
        let state = self.update_root(target)?;
        if self.retry && !paused() {
            DIRTY.store(true, SeqCst);
        }
        if method != "shots.list" {
            tray::signal("refresh");
        }
        self.previous = fingerprint(&state);
        Ok(state)
    }
}

pub fn reply(req: Value) -> Value {
    let id = &req["id"];
    let mut lock = LIBRARY.lock().unwrap();
    match lock.as_mut().unwrap().command(&req) {
        Ok(result) => {
            let mut reply = json!({"v":1,"id":id});
            reply["result"] = result;
            reply
        }
        Err(e) => json!({"v":1,"id":id,"error":{"code":"LIBRARY_ERROR","message":e.to_string()}}),
    }
}

pub fn start(home: &Path) -> Result<()> {
    let monitor = Monitor::open(home)?;
    PAUSED.store(
        monitor
            .lib
            .db
            .query_row("SELECT paused FROM settings", [], |r| r.get(0))?,
        SeqCst,
    );
    crate::context::start(monitor.lib.preferences()?);
    *LIBRARY.lock().unwrap() = Some(monitor);
    #[cfg(feature = "ocr")]
    crate::ocr::start()?;
    thread::spawn(|| {
        let mut last = Instant::now();
        let mut pending = None;
        let mut retries = 0;
        let mut probe = Instant::now();
        loop {
            thread::sleep(Duration::from_millis(100));
            if DIRTY.swap(false, SeqCst) {
                pending = Some(Instant::now());
                retries = 0
            }
            let force = FORCE.swap(false, SeqCst);
            if !paused() && probe.elapsed() >= Duration::from_secs(1) {
                probe = Instant::now();
                if let Ok(guard) = LIBRARY.try_lock()
                    && guard.as_ref().unwrap().watches.keys().any(|p| !p.is_dir())
                {
                    rescan();
                }
            }
            let interval = if OFFLINE.load(SeqCst) { 2 } else { 30 };
            if !force
                && (paused()
                    || (!pending.is_some_and(|t| t.elapsed() >= Duration::from_millis(250))
                        && last.elapsed() < Duration::from_secs(interval)))
            {
                continue;
            }
            pending = None;
            let mut guard = LIBRARY.lock().unwrap();
            let m = guard.as_mut().unwrap();
            match m.update() {
                Ok(state) => {
                    let current = fingerprint(&state);
                    if force || current != m.previous || m.retry {
                        tray::signal("refresh");
                    }
                    m.previous = current;
                    if m.retry && retries < 3 {
                        retries += 1;
                        pending = Some(Instant::now())
                    }
                }
                Err(e) => {
                    eprintln!("{e}");
                    ERROR.store(true, SeqCst);
                }
            }
            last = Instant::now();
        }
    });
    Ok(())
}

#[cfg(feature = "ocr")]
pub(crate) fn with_db<T>(f: impl FnOnce(&mut rusqlite::Connection) -> Result<T>) -> Result<T> {
    let mut lock = LIBRARY.lock().unwrap();
    f(&mut lock.as_mut().unwrap().lib.db)
}
