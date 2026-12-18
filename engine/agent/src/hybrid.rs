//! Resolve capture-time evidence without retaining coordinates or window titles.
use super::Window;
use windows_sys::Win32::{
    Foundation::RECT,
    Graphics::Gdi::{EnumDisplayMonitors, HDC, HMONITOR},
    UI::HiDpi::*,
};

#[derive(Clone, PartialEq, Eq, Default)]
pub(super) enum Pointer {
    #[default]
    Unavailable,
    Same,
    Other(usize, String),
    Excluded,
    Moving,
}

// Windows supplies physical rectangles while the calling thread is DPI aware.
unsafe extern "system" fn collect(_: HMONITOR, _: HDC, r: *mut RECT, data: isize) -> i32 {
    // SAFETY: EnumDisplayMonitors calls synchronously with a valid RECT and our vector.
    unsafe {
        (*(data as *mut Vec<RECT>)).push(*r);
    }
    1
}
fn displays() -> Vec<RECT> {
    let mut rects = Vec::new();
    // SAFETY: the vector outlives the callback. Restore the caller's DPI context.
    unsafe {
        let prior = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if !prior.is_null() {
            EnumDisplayMonitors(
                std::ptr::null_mut(),
                std::ptr::null(),
                Some(collect),
                (&mut rects as *mut Vec<RECT>) as isize,
            );
            SetThreadDpiAwarenessContext(prior);
        }
    }
    rects
}
fn fullscreen(w: u32, h: u32, screens: &[RECT]) -> bool {
    let Some(first) = screens.first() else {
        return false;
    };
    let mut bounds = *first;
    let matches = |r: &RECT| r.left.abs_diff(r.right) == w && r.top.abs_diff(r.bottom) == h;
    for r in screens {
        if matches(r) {
            return true;
        }
        bounds.left = bounds.left.min(r.left);
        bounds.top = bounds.top.min(r.top);
        bounds.right = bounds.right.max(r.right);
        bounds.bottom = bounds.bottom.max(r.bottom);
    }
    matches(&bounds)
}
pub(super) fn resolve(
    active: Window,
    w: u32,
    h: u32,
) -> Result<(String, &'static str), &'static str> {
    select(active, w, h, &displays())
}
fn select(
    active: Window,
    w: u32,
    h: u32,
    screens: &[RECT],
) -> Result<(String, &'static str), &'static str> {
    if active.pointer == Pointer::Excluded {
        return Err("blocked");
    }
    if fullscreen(w, h, screens) {
        return Ok((active.name, "screen"));
    }
    // Without a capture signal a very wide composite can have a stable foreground
    // throughout. Treat that combination as ambiguous, even with a stationary mouse.
    if !active.triggered
        && (w >= active.width.saturating_mul(2) || h >= active.height.saturating_mul(2))
    {
        return Err("composite");
    }
    match active.pointer {
        Pointer::Same => Ok((active.name, "agreement")),
        Pointer::Other(_, name) if active.triggered => Ok((name, "pointer")),
        Pointer::Moving if active.triggered => Err("pointer_moved"),
        _ => Ok((active.name, "foreground")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn secondary_and_virtual_screen_use_foreground() {
        let screens = [
            RECT {
                left: -1920,
                top: -180,
                right: 0,
                bottom: 900,
            },
            RECT {
                left: 0,
                top: 0,
                right: 1600,
                bottom: 900,
            },
        ];
        let win = Window {
            id: 1,
            name: "Editor".into(),
            width: 400,
            height: 300,
            triggered: true,
            pointer: Pointer::Other(2, "Preview".into()),
        };
        for (w, h) in [(1920, 1080), (1600, 900), (3520, 1080)] {
            assert_eq!(
                select(win.clone(), w, h, &screens),
                Ok(("Editor".into(), "screen"))
            );
        }
        assert_eq!(
            select(win.clone(), 410, 320, &screens),
            Ok(("Preview".into(), "pointer"))
        );
        assert_eq!(
            select(
                Window {
                    pointer: Pointer::Excluded,
                    ..win.clone()
                },
                1920,
                1080,
                &screens
            ),
            Err("blocked")
        );
        assert_eq!(
            select(
                Window {
                    pointer: Pointer::Moving,
                    ..win.clone()
                },
                200,
                100,
                &screens
            ),
            Err("pointer_moved")
        );
        assert_eq!(
            select(
                Window {
                    pointer: Pointer::Unavailable,
                    ..win.clone()
                },
                1200,
                800,
                &screens
            ),
            Ok(("Editor".into(), "foreground"))
        );
        assert_eq!(
            select(
                Window {
                    pointer: Pointer::Same,
                    ..win
                },
                401,
                301,
                &screens
            ),
            Ok(("Editor".into(), "agreement"))
        );
    }
}
