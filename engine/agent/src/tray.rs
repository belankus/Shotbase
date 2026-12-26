use std::{
    cell::RefCell,
    env, io,
    process::Command,
    ptr::null_mut,
    sync::{
        OnceLock,
        atomic::{AtomicPtr, Ordering},
    },
};
use windows_sys::{
    Win32::{
        Foundation::*,
        System::{LibraryLoader::GetModuleHandleW, Threading::*},
        UI::{Input::KeyboardAndMouse::*, Shell::*, WindowsAndMessaging::*},
    },
    w,
};

static PROFILE: OnceLock<String> = OnceLock::new();
static TASKBAR: OnceLock<u32> = OnceLock::new();
use crate::monitor;
static WINDOW: AtomicPtr<std::ffi::c_void> = AtomicPtr::new(null_mut());
const UPDATE_ICON: u32 = WM_APP + 2;
const SCAN_PROGRESS: u32 = WM_APP + 3;

// Both the IPC worker and the tray menu can change the monitoring state.
// Shell updates always run on the hidden window's message thread.
pub fn monitoring_changed() {
    let hwnd = WINDOW.load(Ordering::Acquire);
    if !hwnd.is_null() {
        unsafe {
            PostMessageW(hwnd, UPDATE_ICON, 0, 0);
        }
    }
}

#[cfg(feature = "ocr")]
const QUICK: usize = 8;
const PAUSE: usize = 6;
const INTERRUPT: usize = 7;
const TRAY: u32 = WM_APP + 1;
const OPEN: usize = 1;
const FOLDER: usize = 2;
const RESCAN: usize = 3;
const SETTINGS: usize = 4;
const QUIT: usize = 5;
const CAPTURE: usize = 9;
const CAPTURE_SETTINGS: u32 = WM_APP + 4;
thread_local! {
    static CAPTURE_LABEL: RefCell<Option<&'static str>> = const { RefCell::new(None) };
}
static HOST: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);

pub fn owns_capture(pid: u32) -> bool {
    pid != 0 && HOST.load(Ordering::Acquire) == pid
}

fn capture() {
    if CAPTURE_LABEL.with_borrow(|label| label.is_none()) {
        return;
    }
    if HOST.load(Ordering::Acquire) != 0 {
        return;
    }
    let evidence = crate::context::before_overlay();
    let result = env::current_exe().and_then(|path| {
        Command::new(path.with_file_name("shotbase-capture.exe"))
            .arg("--capture")
            .arg(PROFILE.get().unwrap())
            .env("SHOTBASE_AGENT_PID", std::process::id().to_string())
            .env("SHOTBASE_CAPTURE_PREVIEW", "1")
            .spawn()
    });
    match result {
        Ok(mut child) => {
            let pid = child.id();
            crate::context::begin_native(pid, evidence);
            HOST.store(pid, Ordering::Release);
            std::thread::spawn(move || {
                let _ = child.wait();
                crate::context::end_native(pid);
                let _ = HOST.compare_exchange(pid, 0, Ordering::AcqRel, Ordering::Acquire);
            });
        }
        Err(e) => eprintln!("Could not launch capture: {e}"),
    }
}

fn reload_capture(hwnd: HWND) -> isize {
    unsafe {
        UnregisterHotKey(hwnd, CAPTURE as i32);
    }
    CAPTURE_LABEL.with_borrow_mut(|slot| *slot = None);
    if env::var_os("SHOTBASE_CAPTURE_PREVIEW").as_deref() != Some("1".as_ref())
        && !std::path::Path::new("capture-preview.enabled").is_file()
        && (env::var_os("SHOTBASE_HOME").is_some()
            || std::path::Path::new("capture-shortcut.txt").exists())
    {
        return 0;
    }
    let choice = std::fs::read_to_string("capture-shortcut.txt").unwrap_or_default();
    let (key, label) = match choice.trim() {
        "5" => (b'5', "Take screenshot\tCtrl+Shift+5"),
        "off" => {
            CAPTURE_LABEL.with_borrow_mut(|slot| *slot = Some("Take screenshot"));
            return 1;
        }
        _ => (b'4', "Take screenshot\tCtrl+Shift+4"),
    };
    let registered = unsafe {
        RegisterHotKey(
            hwnd,
            CAPTURE as i32,
            MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT,
            key as u32,
        )
    };
    CAPTURE_LABEL.with_borrow_mut(|slot| {
        *slot = Some(if registered != 0 {
            label
        } else {
            "Take screenshot (shortcut unavailable)"
        })
    });
    if registered != 0 { 1 } else { 2 }
}
fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

pub fn signal(action: &str) -> bool {
    if PROFILE.get().is_none() {
        return false;
    }
    let key = wide(&format!("{}-{action}", PROFILE.get().unwrap()));
    // The UI owns these auto-reset events. A missing handle means it is closed.
    unsafe {
        let event = OpenEventW(EVENT_MODIFY_STATE, 0, key.as_ptr());
        if event.is_null() {
            return false;
        }
        let ok = SetEvent(event) != 0;
        CloseHandle(event);
        ok
    }
}

// Window activation is requested by a user gesture, never by a background refresh.
// The tray owns the gesture but the WinUI process restores and activates its HWND.
unsafe extern "system" fn grant_gallery(hwnd: HWND, key: LPARAM) -> i32 {
    unsafe {
        if GetPropW(hwnd, key as *const u16) as usize != 1 {
            return 1;
        }
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid != 0 {
            AllowSetForegroundWindow(pid);
        }
        0
    }
}

pub(crate) fn launch(action: &str) {
    if let Some(profile) = PROFILE.get() {
        let key = wide(profile);
        unsafe { EnumWindows(Some(grant_gallery), key.as_ptr() as LPARAM) };
    }
    if !signal(action) {
        let path = env::current_exe().unwrap().with_file_name("Shotbase.exe");
        match Command::new(path).arg(action).spawn() {
            Ok(child) => unsafe {
                AllowSetForegroundWindow(child.id());
            },
            Err(e) => eprintln!("{e}"),
        }
    }
}

fn dispatch(hwnd: HWND, id: usize) {
    match id {
        CAPTURE if CAPTURE_LABEL.with_borrow(|label| label.is_some()) => capture(),
        OPEN => launch("open"),
        #[cfg(feature = "ocr")]
        QUICK => launch("quick"),
        SETTINGS => launch("settings"),
        FOLDER => match env::current_dir()
            .map_err(anyhow::Error::from)
            .and_then(|home| {
                let path = monitor::screenshot_folder(&home)?;
                std::fs::create_dir_all(&path)?;
                Ok(path)
            }) {
            Ok(path) => unsafe {
                ShellExecuteW(
                    hwnd,
                    w!("open"),
                    wide(&path.to_string_lossy()).as_ptr(),
                    null_mut(),
                    null_mut(),
                    SW_SHOWNORMAL,
                );
            },
            Err(e) => eprintln!("Could not open the screenshot folder: {e}"),
        },
        RESCAN => monitor::rescan(),
        PAUSE => monitor::pause(!monitor::paused()),
        INTERRUPT => monitor::pause(true),
        QUIT => {
            signal("quit");
            unsafe {
                DestroyWindow(hwnd);
            }
        }
        _ => {}
    }
}

fn menu(hwnd: HWND) {
    let status = monitor::status();
    let action = if monitor::paused() {
        "Resume Monitoring"
    } else {
        "Pause Monitoring"
    };
    unsafe {
        let m = CreatePopupMenu();
        if m.is_null() {
            return;
        }
        for (id, label) in [
            (OPEN, "Open Shotbase"),
            (
                CAPTURE,
                CAPTURE_LABEL.with_borrow(|label| label.unwrap_or("")),
            ),
            #[cfg(feature = "ocr")]
            (QUICK, "Quick Search"),
            (FOLDER, "Open Screenshot Folder"),
            (0, ""),
            (usize::MAX, status),
            (PAUSE, action),
            (RESCAN, "Rescan Library"),
            (0, ""),
            (SETTINGS, "Settings"),
            (QUIT, "Quit Shotbase"),
        ] {
            if id == CAPTURE && label.is_empty() {
                continue;
            }
            AppendMenuW(
                m,
                if id == 0 {
                    MF_SEPARATOR
                } else if id == usize::MAX || id == RESCAN && monitor::paused() {
                    MF_GRAYED
                } else {
                    MF_STRING
                },
                id,
                wide(label).as_ptr(),
            );
        }
        SetMenuDefaultItem(m, OPEN as u32, 0);
        let mut pt = POINT::default();
        GetCursorPos(&mut pt);
        let icon = NOTIFYICONIDENTIFIER {
            cbSize: std::mem::size_of::<NOTIFYICONIDENTIFIER>() as u32,
            hWnd: hwnd,
            uID: 1,
            ..Default::default()
        };
        let mut position = TPMPARAMS {
            cbSize: std::mem::size_of::<TPMPARAMS>() as u32,
            ..Default::default()
        };
        let placement = if Shell_NotifyIconGetRect(&icon, &mut position.rcExclude) >= 0 {
            let bounds = position.rcExclude;
            pt.x = bounds.right;
            pt.y = bounds.top;
            &position as *const _
        } else {
            null_mut()
        };
        SetForegroundWindow(hwnd);
        let id = TrackPopupMenuEx(
            m,
            TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_RIGHTALIGN | TPM_BOTTOMALIGN,
            pt.x,
            pt.y,
            hwnd,
            placement,
        );
        PostMessageW(hwnd, WM_NULL, 0, 0);
        DestroyMenu(m);
        dispatch(hwnd, id as usize);
    }
}

fn icon(hwnd: HWND, operation: u32) -> bool {
    // Explorer copies the icon. Only the temporary HICON belongs to us.
    unsafe {
        let mut data = NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: hwnd,
            uID: 1,
            ..Default::default()
        };
        if operation == NIM_DELETE {
            return Shell_NotifyIconW(operation, &data) != 0;
        }
        let (file, label) = if monitor::paused() {
            ("tray-paused.ico", "Shotbase · Paused")
        } else {
            ("tray-active.ico", "Shotbase · Active")
        };
        let path = env::current_exe()
            .unwrap()
            .with_file_name("Assets")
            .join(file);
        data.hIcon = LoadImageW(
            null_mut(),
            wide(&path.to_string_lossy()).as_ptr(),
            IMAGE_ICON,
            GetSystemMetrics(SM_CXSMICON),
            GetSystemMetrics(SM_CYSMICON),
            LR_LOADFROMFILE,
        );
        if data.hIcon.is_null() {
            return false;
        }
        data.uFlags = NIF_MESSAGE | NIF_TIP | NIF_ICON;
        data.uCallbackMessage = TRAY;
        let tip = wide(label);
        data.szTip[..tip.len()].copy_from_slice(&tip);
        let ok = Shell_NotifyIconW(operation, &data) != 0;
        DestroyIcon(data.hIcon);
        ok
    }
}

fn register(hwnd: HWND) {
    unsafe {
        if icon(hwnd, NIM_MODIFY) || icon(hwnd, NIM_ADD) {
            KillTimer(hwnd, 1);
        } else {
            SetTimer(hwnd, 1, 2000, None);
        }
    }
}

// A hidden top-level window receives Explorer's broadcast even with the gallery closed.
unsafe extern "system" fn proc(hwnd: HWND, msg: u32, wp: usize, lp: isize) -> isize {
    match msg {
        WM_HOTKEY if wp == CAPTURE => dispatch(hwnd, CAPTURE),
        CAPTURE_SETTINGS => return reload_capture(hwnd),
        SCAN_PROGRESS => return monitor::progress(),
        TRAY => match lp as u32 {
            WM_LBUTTONDBLCLK => dispatch(hwnd, OPEN),
            WM_RBUTTONUP | WM_CONTEXTMENU => menu(hwnd),
            _ => {}
        },
        WM_COMMAND => dispatch(hwnd, wp & 0xffff),
        UPDATE_ICON | WM_DPICHANGED | WM_SETTINGCHANGE | WM_THEMECHANGED | WM_TIMER => {
            register(hwnd)
        }
        WM_DESTROY => {
            unsafe { UnregisterHotKey(hwnd, CAPTURE as i32) };
            WINDOW.store(null_mut(), Ordering::Release);
            icon(hwnd, NIM_DELETE);
            unsafe { PostQuitMessage(0) }
        }
        _ if Some(&msg) == TASKBAR.get() => register(hwnd),
        _ => return unsafe { DefWindowProcW(hwnd, msg, wp, lp) },
    }
    0
}

pub fn run(name: String) -> anyhow::Result<()> {
    let title = wide(&name);
    PROFILE.set(name).unwrap();
    unsafe {
        TASKBAR
            .set(RegisterWindowMessageW(w!("TaskbarCreated")))
            .unwrap();
        let class = WNDCLASSW {
            lpfnWndProc: Some(proc),
            hInstance: GetModuleHandleW(null_mut()),
            lpszClassName: w!("Shotbase.Tray"),
            ..Default::default()
        };
        if RegisterClassW(&class) == 0 {
            return Err(io::Error::last_os_error().into());
        }
        let hwnd = CreateWindowExW(
            0,
            class.lpszClassName,
            title.as_ptr(),
            0,
            0,
            0,
            0,
            0,
            null_mut(),
            null_mut(),
            class.hInstance,
            null_mut(),
        );
        if hwnd.is_null() {
            return Err(io::Error::last_os_error().into());
        }
        WINDOW.store(hwnd, Ordering::Release);
        reload_capture(hwnd);
        register(hwnd);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    Ok(())
}
