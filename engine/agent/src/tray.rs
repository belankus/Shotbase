use std::{
    env, io,
    process::Command,
    ptr::null_mut,
    sync::{
        OnceLock,
        atomic::{AtomicU8, Ordering},
    },
};
use windows_sys::{
    Win32::{
        Foundation::*,
        System::{LibraryLoader::GetModuleHandleW, Registry::*, Threading::*},
        UI::{Shell::*, WindowsAndMessaging::*},
    },
    w,
};

static PROFILE: OnceLock<String> = OnceLock::new();
static TASKBAR: OnceLock<u32> = OnceLock::new();
static STATUS: AtomicU8 = AtomicU8::new(0);
const TRAY: u32 = WM_APP + 1;
const OPEN: usize = 1;
const FOLDER: usize = 2;
const RESCAN: usize = 3;
const SETTINGS: usize = 4;
const QUIT: usize = 5;

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

fn signal(action: &str) -> bool {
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
        OPEN => launch("open"),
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
        RESCAN => {
            if !signal("refresh") && STATUS.swap(1, Ordering::SeqCst) != 1 {
                std::thread::spawn(|| {
                    let ok = env::current_dir().is_ok_and(|p| super::index(&p).is_ok());
                    STATUS.store(if ok { 2 } else { 3 }, Ordering::SeqCst);
                });
            }
        }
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
    let status = if super::SCAN.try_lock().is_err() {
        "Scanning…"
    } else {
        match STATUS.load(Ordering::SeqCst) {
            1 => "Scanning…",
            2 => "Rescan complete",
            3 => "Rescan failed",
            _ => "Ready · Manual scan",
        }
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
            (FOLDER, "Open Screenshot Folder"),
            (RESCAN, "Rescan Library"),
            (0, ""),
            (SETTINGS, "Settings"),
            (QUIT, "Quit Shotbase"),
        ] {
            AppendMenuW(
                m,
                if id == 0 { MF_SEPARATOR } else { MF_STRING },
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
        let mut light = 1u32;
        let mut len = 4;
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
            w!("SystemUsesLightTheme"),
            RRF_RT_REG_DWORD,
            null_mut(),
            (&mut light as *mut u32).cast(),
            &mut len,
        );
        let file = if light == 0 {
            "tray-dark.ico"
        } else {
            "tray-light.ico"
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
        let tip = wide("Shotbase");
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
        TRAY => match lp as u32 {
            WM_LBUTTONDBLCLK => dispatch(hwnd, OPEN),
            WM_RBUTTONUP | WM_CONTEXTMENU => menu(hwnd),
            _ => {}
        },
        WM_COMMAND => dispatch(hwnd, wp & 0xffff),
        WM_SETTINGCHANGE | WM_THEMECHANGED | WM_TIMER => register(hwnd),
        WM_DESTROY => {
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
        register(hwnd);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    Ok(())
}
