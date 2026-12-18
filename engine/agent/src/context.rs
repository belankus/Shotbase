//! Transient foreground evidence. Only the resulting application label reaches SQLite.
use crate::{library::key, monitor::paused};
use std::{
    collections::{HashMap, VecDeque},
    path::{Path, PathBuf},
    sync::{LazyLock, Mutex},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use windows_sys::Win32::{
    Foundation::{CloseHandle, RECT},
    System::Threading::*,
    UI::WindowsAndMessaging::*,
};

#[derive(Clone)]
struct Window {
    id: usize,
    name: String,
    width: u32,
    height: u32,
}
enum Sample {
    Ignore,
    Block,
    Active(Window),
}
#[derive(Default)]
struct State {
    enabled: bool,
    exclusions: Vec<String>,
    samples: VecDeque<(Instant, Sample)>,
    pending: HashMap<PathBuf, (Instant, u64, Window)>,
}
static STATE: LazyLock<Mutex<State>> = LazyLock::new(Default::default);
const PERIOD: Duration = Duration::from_secs(5);
impl State {
    fn reset(&mut self) {
        self.samples.clear();
        self.pending.clear();
    }
    fn expire(&mut self, now: Instant) {
        self.samples
            .retain(|(t, _)| now.duration_since(*t) <= PERIOD);
        self.pending
            .retain(|_, (t, _, _)| now.duration_since(*t) < Duration::from_secs(20));
    }
    fn candidate(&self) -> Option<Window> {
        let mut found: Option<&Window> = None;
        let mut count = 0;
        for (_, sample) in &self.samples {
            match sample {
                Sample::Ignore => continue,
                Sample::Block => return None,
                Sample::Active(w) => {
                    if found.is_some_and(|v| v.id != w.id || v.name != w.name) {
                        return None;
                    }
                    found = Some(w);
                    count += 1;
                }
            }
        }
        if count < 2 { None } else { found.cloned() }
    }
    fn observe(&mut self, now: Instant) {
        self.expire(now);
        let sample = foreground(&self.exclusions);
        self.samples.push_back((now, sample));
    }
}

fn foreground(exclusions: &[String]) -> Sample {
    // SAFETY: HWND is borrowed. The only owned handle is closed after querying its image.
    unsafe {
        let hwnd = GetForegroundWindow();
        let mut pid = 0;
        let mut rect = RECT::default();
        if hwnd.is_null() || GetWindowThreadProcessId(hwnd, &mut pid) == 0 {
            return Sample::Block;
        }
        // Match PNG pixels even on scaled displays. Restore the watcher's DPI context.
        use windows_sys::Win32::UI::HiDpi::*;
        let previous = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if previous.is_null() {
            return Sample::Block;
        }
        let ok = GetWindowRect(hwnd, &mut rect);
        SetThreadDpiAwarenessContext(previous);
        if ok == 0 {
            return Sample::Block;
        }
        if pid == GetCurrentProcessId() {
            return Sample::Ignore;
        }
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if process.is_null() {
            return Sample::Block;
        }
        let mut buf = [0u16; 1024];
        let mut size = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(process, 0, buf.as_mut_ptr(), &mut size);
        CloseHandle(process);
        if ok == 0 {
            return Sample::Block;
        }
        let path = String::from_utf16_lossy(&buf[..size as usize]);
        #[cfg(debug_assertions)]
        if let Some(root) = std::env::var_os("SHOTBASE_FIXTURE_ROOT")
            && !key(Path::new(&path)).starts_with(key(Path::new(&root)))
        {
            return Sample::Block;
        }
        let Some(stem) = Path::new(&path).file_stem().and_then(|s| s.to_str()) else {
            return Sample::Block;
        };
        let lower = stem.to_lowercase();
        let name = match lower.as_str() {
            "shotbase" | "snippingtool" | "screenclippinghost" | "screensketch" => {
                return Sample::Ignore;
            }
            "code" => "VS Code",
            "msedge" => "Microsoft Edge",
            "chrome" => "Google Chrome",
            _ => stem,
        };
        if exclusions
            .iter()
            .any(|s| s == &lower || s == &name.to_lowercase())
        {
            return Sample::Block;
        }
        Sample::Active(Window {
            id: hwnd as usize,
            name: name.into(),
            width: rect.right.abs_diff(rect.left),
            height: rect.bottom.abs_diff(rect.top),
        })
    }
}
pub fn configure((enabled, apps): (bool, String)) {
    *STATE.lock().unwrap() = State {
        enabled,
        exclusions: apps
            .split(',')
            .map(|s| s.trim().to_lowercase().trim_end_matches(".exe").to_owned())
            .collect(),
        ..Default::default()
    };
}
pub fn clear() {
    STATE.lock().unwrap().reset();
}
pub fn start(settings: (bool, String)) {
    configure(settings);
    thread::spawn(|| {
        loop {
            thread::sleep(Duration::from_millis(150));
            let mut state = STATE.lock().unwrap();
            if state.enabled && !paused() {
                state.observe(Instant::now());
            }
        }
    });
}
pub fn created(event: &notify::Event) {
    if !event.kind.is_create() {
        return;
    }
    let mut state = STATE.lock().unwrap();
    if !state.enabled || paused() {
        return;
    }
    let now = Instant::now();
    state.observe(now);
    let Some(window) = state.candidate() else {
        return;
    };
    let Ok(time) = SystemTime::now().duration_since(UNIX_EPOCH) else {
        return;
    };
    let ticks = 116444736000000000 + time.as_nanos() as u64 / 100;
    for path in &event.paths {
        if state.pending.len() < 512 {
            state
                .pending
                .insert(key(path), (now, ticks, window.clone()));
        }
    }
}
fn plausible(stamp: &str, time: u64, window: &Window, w: u32, h: u32) -> bool {
    let mut fields = stamp.split(':');
    w <= window.width
        && h <= window.height
        && (0..2).all(|_| {
            fields
                .next()
                .and_then(|s| s.parse::<u64>().ok())
                .is_some_and(|t| time.abs_diff(t) <= 50_000_000)
        })
}
pub fn estimate(path: &Path, stamp: &str, w: u32, h: u32) -> Option<String> {
    let mut state = STATE.lock().unwrap();
    if !state.enabled || paused() {
        return None;
    }
    state.expire(Instant::now());
    let (_, time, window) = state.pending.remove(&key(path))?;
    plausible(stamp, time, &window, w, h).then_some(window.name)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ambiguity_expiry_and_pause() {
        let mut s = State::default();
        let now = Instant::now();
        let win = Window {
            id: 1,
            name: "Editor".into(),
            width: 300,
            height: 200,
        };
        for _ in 0..2 {
            s.samples.push_back((now, Sample::Active(win.clone())));
        }
        s.samples.push_back((now, Sample::Ignore));
        assert!(s.candidate().is_some());
        s.samples.push_back((
            now,
            Sample::Active(Window {
                id: 2,
                ..win.clone()
            }),
        ));
        assert!(s.candidate().is_none());
        s.samples.pop_back();
        s.samples.push_back((now, Sample::Block));
        assert!(s.candidate().is_none());
        s.pending.insert("x".into(), (now, 0, win.clone()));
        s.expire(now + Duration::from_secs(30));
        assert!(s.samples.is_empty() && s.pending.is_empty());
        s.samples.push_back((now, Sample::Block));
        s.pending.insert("x".into(), (now, 0, win.clone()));
        s.reset();
        assert!(s.samples.is_empty() && s.pending.is_empty());
        assert!(!plausible("1:90000000:1", 90000000, &win, 100, 100));
        assert!(!plausible("1:1:1", 1, &win, 301, 100));
    }
}
