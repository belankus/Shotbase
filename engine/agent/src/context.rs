//! Transient foreground evidence. Only the resulting label, source and reason reach SQLite.
#[path = "hybrid.rs"]
mod hybrid;
use crate::{library::key, monitor::paused};
use hybrid::Pointer;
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
    pointer: Pointer,
    triggered: bool,
}
enum Sample {
    Ignore,
    Overlay,
    Cancelled,
    Block,
    Excluded,
    Active(Window),
}
type Evidence = Result<Window, &'static str>;
struct Capture {
    start: Instant,
    source: Evidence,
    left_overlay: Option<Instant>,
}
#[derive(Default)]
struct State {
    enabled: bool,
    exclusions: Vec<String>,
    samples: VecDeque<(Instant, Sample)>,
    pending: HashMap<PathBuf, (Instant, u64, Evidence)>,
    capture: Option<Capture>,
    chord_down: bool,
    native: Option<(u32, NativeEvidence)>,
    generation: u64,
}
static STATE: LazyLock<Mutex<State>> = LazyLock::new(Default::default);
const PERIOD: Duration = Duration::from_secs(5);
impl State {
    fn reset(&mut self) {
        self.samples.clear();
        self.pending.clear();
        self.native = None;
        self.generation = self.generation.wrapping_add(1);
        self.capture = None;
        self.chord_down = false;
    }
    fn expire(&mut self, now: Instant) {
        if self
            .native
            .as_ref()
            .is_some_and(|(_, e)| now.saturating_duration_since(e.when) > Duration::from_secs(30))
        {
            self.native = None;
        }
        self.samples
            .retain(|(t, _)| now.duration_since(*t) <= PERIOD);
        self.pending
            .retain(|_, (t, _, _)| now.duration_since(*t) < Duration::from_secs(9));
    }
    fn candidate(&self, since: Option<Instant>) -> Evidence {
        let mut found: Option<&Window> = None;
        let mut count = 0;
        for (time, sample) in &self.samples {
            if since.is_some_and(|start| *time < start) {
                continue;
            }
            match sample {
                Sample::Ignore | Sample::Overlay => continue,
                Sample::Cancelled => return Err("cancelled"),
                Sample::Block | Sample::Excluded => return Err("blocked"),
                Sample::Active(w) => {
                    if found.is_some_and(|v| v.id != w.id || v.name != w.name) {
                        return Err("ambiguous");
                    }
                    found = Some(w);
                    count += 1;
                }
            }
        }
        if count < if since.is_some() { 3 } else { 2 } {
            return Err("unstable");
        }
        let mut source = found.cloned().ok_or("unstable")?;
        source.triggered = since.is_some();
        let recent = self.samples.iter().rev().take(3);
        let mut stable = 0;
        let mut changed_window = false;
        for (_, sample) in recent {
            if let Sample::Active(v) = sample {
                if v.pointer == Pointer::Excluded {
                    source.pointer = Pointer::Excluded;
                    break;
                }
                if matches!(v.pointer, Pointer::Other(..)) && v.pointer != source.pointer {
                    changed_window = true;
                }
                if v.pointer == source.pointer {
                    stable += 1;
                }
            }
        }
        if source.pointer != Pointer::Excluded && stable < 3 {
            source.pointer = if changed_window || matches!(source.pointer, Pointer::Other(..)) {
                Pointer::Moving
            } else {
                Pointer::Unavailable
            };
        }
        Ok(source)
    }
    fn record(&mut self, now: Instant, sample: Sample, shortcut: bool, cancel: bool) {
        self.expire(now);
        let overlay = matches!(sample, Sample::Overlay);
        let entered = overlay && !matches!(self.samples.back(), Some((_, Sample::Overlay)));
        if shortcut || (entered && self.capture.is_none()) {
            // Use only evidence from before the capture UI took focus.
            let source = self.candidate(now.checked_sub(Duration::from_millis(750)));
            self.capture = Some(Capture {
                start: now,
                source,
                left_overlay: None,
            });
        }
        if let Some(c) = &mut self.capture {
            if cancel
                || now.duration_since(c.start) >= Duration::from_secs(15)
                || c.left_overlay
                    .is_some_and(|t| now.duration_since(t) > Duration::from_secs(2))
            {
                self.capture = None;
                self.samples.clear();
                self.samples.push_back((now, Sample::Cancelled));
            } else {
                match &sample {
                    Sample::Block | Sample::Excluded => c.source = Err("blocked"),
                    Sample::Active(w)
                        if c.source
                            .as_ref()
                            .is_ok_and(|v| v.id != w.id || v.name != w.name) =>
                    {
                        c.source = Err("ambiguous")
                    }
                    _ => {}
                }
                if !overlay && matches!(self.samples.back(), Some((_, Sample::Overlay))) {
                    c.left_overlay = Some(now);
                }
            }
        }
        self.samples.push_back((now, sample));
    }
    fn observe(&mut self, now: Instant, shortcut: bool, cancel: bool) {
        self.record(now, foreground(&self.exclusions), shortcut, cancel);
    }
    fn take_source(&mut self) -> Evidence {
        self.capture
            .take()
            .map_or_else(|| self.candidate(None), |c| c.source)
    }
}

fn foreground(exclusions: &[String]) -> Sample {
    // SAFETY: resolve the top-level window from a physical point, never retain the point.
    unsafe {
        // Keep window bounds and the point hit-test in the same physical coordinate space.
        use windows_sys::Win32::UI::HiDpi::*;
        let previous = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if previous.is_null() {
            return Sample::Block;
        }
        let hwnd = GetForegroundWindow();
        let mut sample = inspect(hwnd, exclusions);
        if let Sample::Active(ref mut active) = sample {
            let mut pt = windows_sys::Win32::Foundation::POINT::default();
            if GetPhysicalCursorPos(&mut pt) != 0 {
                let hit = GetAncestor(WindowFromPhysicalPoint(pt), GA_ROOT);
                active.pointer = if hit == hwnd {
                    Pointer::Same
                } else if hit.is_null() || hit == GetShellWindow() || hit == GetDesktopWindow() {
                    Pointer::Unavailable
                } else {
                    match inspect(hit, exclusions) {
                        Sample::Active(other) => Pointer::Other(other.id, other.name),
                        Sample::Excluded => Pointer::Excluded,
                        _ => Pointer::Unavailable,
                    }
                };
            }
        }
        SetThreadDpiAwarenessContext(previous);
        sample
    }
}

fn inspect(hwnd: windows_sys::Win32::Foundation::HWND, exclusions: &[String]) -> Sample {
    // SAFETY: HWND is borrowed. The only owned handle is closed after querying its image.
    unsafe {
        let mut pid = 0;
        let mut rect = RECT::default();
        if hwnd.is_null() {
            // Windows can temporarily have no foreground HWND while opening the overlay.
            return Sample::Ignore;
        }
        if GetWindowThreadProcessId(hwnd, &mut pid) == 0 {
            return Sample::Block;
        }
        if GetWindowRect(hwnd, &mut rect) == 0 {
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
        let Some(stem) = Path::new(&path).file_stem().and_then(|s| s.to_str()) else {
            return Sample::Block;
        };
        let lower = stem.to_lowercase();
        if matches!(
            lower.as_str(),
            "snippingtool" | "screenclippinghost" | "screensketch"
        ) {
            return Sample::Overlay;
        }
        #[cfg(debug_assertions)]
        if let Some(root) = std::env::var_os("SHOTBASE_FIXTURE_ROOT") {
            if !key(Path::new(&path)).starts_with(key(Path::new(&root))) {
                return Sample::Block;
            }
            // The isolated integration suite simulates only the capture overlay.
            if lower == "testoverlay" {
                return Sample::Overlay;
            }
        }
        if matches!(
            lower.as_str(),
            "shotbase" | "shotbase-agent" | "shotbase-capture"
        ) {
            return Sample::Ignore;
        }
        let name = display_name(stem);
        if exclusions
            .iter()
            .any(|s| s == &lower || s == &name.to_lowercase())
        {
            return Sample::Excluded;
        }
        Sample::Active(Window {
            id: hwnd as usize,
            name: stem.into(),
            width: rect.right.abs_diff(rect.left),
            height: rect.bottom.abs_diff(rect.top),
            pointer: Pointer::Unavailable,
            triggered: false,
        })
    }
}
pub fn display_name(stem: &str) -> &str {
    match stem.to_lowercase().as_str() {
        "code" => "VS Code",
        "msedge" => "Microsoft Edge",
        "chrome" => "Google Chrome",
        _ => stem,
    }
}
pub fn configure((enabled, apps): (bool, String)) {
    let mut state = STATE.lock().unwrap();
    *state = State {
        generation: state.generation.wrapping_add(1),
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
// Observe only the Windows capture chord and cancellation during a capture.
// No keyboard hook, shortcut registration or keystroke history.
fn pressed(key: u16) -> bool {
    // SAFETY: GetAsyncKeyState takes a virtual key code and returns a bit mask.
    unsafe { windows_sys::Win32::UI::Input::KeyboardAndMouse::GetAsyncKeyState(key.into()) < 0 }
}
pub fn start(settings: (bool, String)) {
    configure(settings);
    thread::spawn(|| {
        use windows_sys::Win32::UI::Input::KeyboardAndMouse::*;
        let mut last = Instant::now();
        loop {
            thread::sleep(Duration::from_millis(25));
            let mut state = STATE.lock().unwrap();
            if state.enabled && !paused() {
                let down =
                    (pressed(VK_LWIN) || pressed(VK_RWIN)) && pressed(VK_SHIFT) && pressed(VK_S);
                let shortcut = down && !state.chord_down;
                state.chord_down = down;
                let cancel = state.capture.is_some() && pressed(VK_ESCAPE);
                if shortcut || cancel || last.elapsed() >= Duration::from_millis(150) {
                    last = Instant::now();
                    state.observe(last, shortcut, cancel);
                }
            }
        }
    });
}
// Context expires on pause, opt-out, process exit or after 30 seconds.
// Correlate only the unique final PNG, never the editor or the file dialog.
pub(crate) struct NativeEvidence {
    when: Instant,
    generation: u64,
    source: Evidence,
}

pub(crate) fn before_overlay() -> Option<NativeEvidence> {
    let mut state = STATE.lock().unwrap();
    if !state.enabled || paused() {
        return None;
    }
    let when = Instant::now();
    state.expire(when);
    let source = match foreground(&state.exclusions) {
        Sample::Active(w) => state
            .candidate(Some(when - Duration::from_secs(1)))
            .and_then(|v| {
                if v.id == w.id && v.name == w.name {
                    Ok(v)
                } else {
                    Err("ambiguous")
                }
            }),
        _ => Err("blocked"),
    };
    Some(NativeEvidence {
        when,
        generation: state.generation,
        source,
    })
}
pub(crate) fn begin_native(pid: u32, evidence: Option<NativeEvidence>) {
    let mut s = STATE.lock().unwrap();
    s.native = evidence
        .filter(|e| s.enabled && !paused() && s.generation == e.generation)
        .map(|e| (pid, e));
}
pub(crate) fn end_native(pid: u32) {
    let mut s = STATE.lock().unwrap();
    if s.native.as_ref().is_some_and(|e| e.0 == pid) {
        s.native = None;
    }
}
pub(crate) fn bind_native(pid: u32, path: &Path) {
    let mut s = STATE.lock().unwrap();
    let now = Instant::now();
    s.expire(now);
    if !s.enabled || paused() || s.pending.len() >= 512 {
        return;
    }
    let evidence = s
        .native
        .as_ref()
        .filter(|e| e.0 == pid)
        .map(|e| e.1.source.clone())
        .unwrap_or(Err("unobserved"));
    if let Ok(time) = SystemTime::now().duration_since(UNIX_EPOCH) {
        s.pending.insert(
            key(path),
            (
                now,
                116444736000000000 + time.as_nanos() as u64 / 100,
                evidence,
            ),
        );
    }
}
pub fn created(event: &notify::Event) {
    use notify::event::{EventKind, ModifyKind, RenameMode};
    if !event.kind.is_create()
        && !matches!(
            event.kind,
            EventKind::Modify(ModifyKind::Name(RenameMode::To | RenameMode::Both))
        )
    {
        return;
    }
    let mut state = STATE.lock().unwrap();
    if !state.enabled || paused() {
        return;
    }
    let now = Instant::now();
    let Some(path) = event.paths.last() else {
        return;
    };
    if !matches!(
        path.extension()
            .and_then(|s| s.to_str())
            .unwrap_or_default()
            .to_ascii_lowercase()
            .as_str(),
        "png" | "jpeg" | "jpg"
    ) {
        return;
    }
    if state.pending.contains_key(&key(path)) {
        return;
    }
    state.observe(now, false, false);
    let window = state.take_source();
    let Ok(time) = SystemTime::now().duration_since(UNIX_EPOCH) else {
        return;
    };
    let ticks = 116444736000000000 + time.as_nanos() as u64 / 100;
    if state.pending.len() < 512 {
        state.pending.insert(key(path), (now, ticks, window));
    }
}
fn fresh(stamp: &str, time: u64) -> bool {
    let mut fields = stamp.split(':');
    (0..2).all(|_| {
        fields
            .next()
            .and_then(|s| s.parse::<u64>().ok())
            .is_some_and(|t| time.abs_diff(t) <= 50_000_000)
    })
}
pub fn estimate(
    path: &Path,
    stamp: &str,
    w: u32,
    h: u32,
) -> Result<(String, &'static str), &'static str> {
    let mut state = STATE.lock().unwrap();
    if !state.enabled || paused() {
        return Err("disabled");
    }
    state.expire(Instant::now());
    let (_, time, window) = state.pending.remove(&key(path)).ok_or("unobserved")?;
    if !fresh(stamp, time) {
        return Err("timestamp");
    }
    drop(state);
    hybrid::resolve(window?, w, h)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn pointer_transition_before_overlay_cannot_override_focus() {
        let now = Instant::now();
        for reverse in [false, true] {
            let mut s = State::default();
            for i in 0..4 {
                let pointer = if (i == 3) == reverse {
                    Pointer::Same
                } else {
                    Pointer::Other(2, "Preview".into())
                };
                s.record(
                    now + Duration::from_millis(150 * i),
                    Sample::Active(Window {
                        id: 1,
                        name: "Editor".into(),
                        width: 300,
                        height: 200,
                        pointer,
                        triggered: false,
                    }),
                    false,
                    false,
                );
            }
            s.record(
                now + Duration::from_millis(600),
                Sample::Overlay,
                false,
                false,
            );
            let source = s.take_source().unwrap();
            assert!(source.pointer == Pointer::Moving);
        }
    }
    #[test]
    fn capture_edges_and_delay() {
        let now = Instant::now();
        let w = Window {
            id: 1,
            name: "Editor".into(),
            width: 300,
            height: 200,
            pointer: Pointer::Unavailable,
            triggered: false,
        };
        let prepare = |shortcut| {
            let mut state = State::default();
            for i in 0..5 {
                state.record(
                    now + Duration::from_millis(i * 150),
                    Sample::Active(w.clone()),
                    false,
                    false,
                );
            }
            state.record(
                now + Duration::from_millis(750),
                Sample::Overlay,
                shortcut,
                false,
            );
            state
        };
        for shortcut in [true, false] {
            let mut s = prepare(shortcut);
            s.record(now + Duration::from_secs(8), Sample::Overlay, false, false);
            assert_eq!(s.take_source().unwrap().name, "Editor");
            assert!(s.take_source().is_err());
        }
        let mut s = prepare(true);
        s.record(
            now + Duration::from_secs(1),
            Sample::Active(Window { id: 2, ..w.clone() }),
            false,
            false,
        );
        assert_eq!(s.take_source().err(), Some("ambiguous"));
        let mut s = prepare(true);
        s.record(now + Duration::from_secs(1), Sample::Block, false, false);
        assert_eq!(s.take_source().err(), Some("blocked"));
        for (secs, cancel) in [(1, true), (16, false)] {
            let mut s = prepare(true);
            s.record(
                now + Duration::from_secs(secs),
                Sample::Overlay,
                false,
                cancel,
            );
            assert_eq!(s.take_source().err(), Some("cancelled"));
        }
        let mut s = prepare(true);
        s.reset();
        assert!(s.capture.is_none() && s.samples.is_empty());
    }
    #[test]
    fn ambiguity_expiry_and_pause() {
        let mut s = State::default();
        let now = Instant::now();
        let win = Window {
            id: 1,
            name: "Editor".into(),
            width: 300,
            height: 200,
            pointer: Pointer::Unavailable,
            triggered: false,
        };
        for _ in 0..2 {
            s.samples.push_back((now, Sample::Active(win.clone())));
        }
        s.samples.push_back((now, Sample::Ignore));
        assert!(s.candidate(None).is_ok());
        s.samples.push_back((
            now,
            Sample::Active(Window {
                id: 2,
                ..win.clone()
            }),
        ));
        assert!(s.candidate(None).is_err());
        s.samples.pop_back();
        s.samples.push_back((now, Sample::Block));
        assert!(s.candidate(None).is_err());
        s.pending.insert("x".into(), (now, 0, Ok(win.clone())));
        s.expire(now + Duration::from_secs(30));
        assert!(s.samples.is_empty() && s.pending.is_empty());
        s.samples.push_back((now, Sample::Block));
        s.pending.insert("x".into(), (now, 0, Ok(win.clone())));
        s.reset();
        assert!(s.samples.is_empty() && s.pending.is_empty());
        assert!(!fresh("1:90000000:1", 90000000));
        assert!(fresh("1:1:1", 1));
    }
}
