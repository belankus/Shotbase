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
static CAPTURE_LABEL: OnceLock<Option<&'static str>> = OnceLock::new();
thread_local! {
    // Avoid a second process even before the host has acquired its profile gate.
    static CAPTURE_HOST: RefCell<Option<std::process::Child>> = const { RefCell::new(None) };
}

fn capture() {
    CAPTURE_HOST.with_borrow_mut(|slot| {
        if let Some(child) = slot
            && matches!(child.try_wait(), Ok(None))
        {
            return;
        }
        let result = env::current_exe().and_then(|path| {
            Command::new(path.with_file_name("shotbase-capture.exe"))
                .arg("--capture")
                .arg(PROFILE.get().unwrap())
                .spawn()
        });
        match result {
            Ok(child) => *slot = Some(child),
            Err(e) => eprintln!("Could not launch capture: {e}"),
        }
    });
}

fn capture_label(hwnd: HWND) -> Option<&'static str> {
    if env::var_os("SHOTBASE_CAPTURE_PREVIEW").as_deref() != Some("1".as_ref())
        && !std::path::Path::new("capture-preview.enabled").is_file()
    {
        return None;
    }
    // The tray thread owns the registration until WM_DESTROY.
    let registered = unsafe {
        RegisterHotKey(
            hwnd,
            CAPTURE as i32,
            MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT,
            b'4' as u32,
        )
    };
    Some(if registered != 0 {
        "Capture preview\tCtrl+Shift+4"
    } else {
        "Capture preview (shortcut unavailable)"
    })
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

fn launch(action: &str) {
    if !signal(action) {
        let path = env::current_exe().unwrap().with_file_name("Shotbase.exe");
        if let Err(e) = Command::new(path).arg(action).spawn() {
            eprintln!("{e}")
        }
    }
}

fn dispatch(hwnd: HWND, id: usize) {
    match id {
        CAPTURE if matches!(CAPTURE_LABEL.get(), Some(Some(_))) => capture(),
        OPEN => launch("open"),
        #[cfg(feature = "ocr")]
        QUICK => launch("quick"),
        SETTINGS => launch("settings"),
        FOLDER => unsafe {
            let path = wide(&env::current_dir().unwrap().join("Inbox").to_string_lossy());
            ShellExecuteW(
                hwnd,
                w!("open"),
                path.as_ptr(),
                null_mut(),
                null_mut(),
                SW_SHOWNORMAL,
            );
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
        AppendMenuW(m, MF_DISABLED | MF_GRAYED, 0, wide(status).as_ptr());
        for (id, label) in [
            (0, ""),
            (OPEN, "Open Shotbase"),
            (
                CAPTURE,
                CAPTURE_LABEL.get().copied().flatten().unwrap_or(""),
            ),
            #[cfg(feature = "ocr")]
            (QUICK, "Quick Search"),
            (FOLDER, "Open Screenshot Folder"),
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
                } else if id == RESCAN && monitor::paused() {
                    MF_GRAYED
                } else {
                    MF_STRING
                },
                id,
                wide(label).as_ptr(),
            );
        }
        let mut pt = POINT::default();
        GetCursorPos(&mut pt);
        SetForegroundWindow(hwnd);
        let id = TrackPopupMenu(
            m,
            TPM_RETURNCMD | TPM_RIGHTBUTTON,
            pt.x,
            pt.y,
            0,
            hwnd,
            null_mut(),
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
        CAPTURE_LABEL.set(capture_label(hwnd)).unwrap();
        register(hwnd);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    Ok(())
}
