use super::{inspect, Evidence, Sample};
use windows_sys::Win32::{
    Foundation::{HWND, RECT},
    UI::{HiDpi::*, WindowsAndMessaging::*},
};

pub(super) struct Layers<'a> {
    exclusions: &'a [String],
    windows: Vec<(RECT, Evidence)>,
}

// EnumWindows runs synchronously in front-to-back order. Keep unknown
// surfaces as blockers so a hidden application never wins by default.
unsafe extern "system" fn collect(hwnd: HWND, data: isize) -> i32 {
    unsafe {
        let layers = &mut *(data as *mut Layers<'_>);
        if IsWindowVisible(hwnd) == 0 || IsIconic(hwnd) != 0 {
            return 1;
        }
        let mut r = RECT::default();
        if layers.windows.len() >= 128 || GetWindowRect(hwnd, &mut r) == 0 {
            return 0;
        }
        if r.left < r.right && r.top < r.bottom {
            let source = match inspect(hwnd, layers.exclusions) {
                Sample::Active(w) => Ok(w),
                _ => Err("blocked"),
            };
            layers.windows.push((r, source));
        }
        1
    }
}

pub(super) fn snapshot(exclusions: &[String]) -> Vec<(RECT, Evidence)> {
    let mut layers = Layers {
        exclusions,
        windows: Vec::new(),
    };
    unsafe {
        let old = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if !old.is_null() {
            let ok = EnumWindows(Some(collect), (&mut layers as *mut Layers<'_>) as isize);
            SetThreadDpiAwarenessContext(old);
            if ok == 0 {
                layers.windows.clear();
            }
        }
    }
    layers.windows
}

// Require a single unobstructed surface. Right and bottom are exclusive.
fn owner<T>(layers: &[(RECT, T)], [l, t, r, b]: [i32; 4]) -> Option<&T> {
    if l >= r || t >= b {
        return None;
    }
    let (w, source) = layers
        .iter()
        .find(|(w, _)| w.left < r && w.top < b && w.right > l && w.bottom > t)?;
    (w.left <= l && w.top <= t && w.right >= r && w.bottom >= b).then_some(source)
}

pub(super) fn resolve(layers: &[(RECT, Evidence)], area: &serde_json::Value) -> Evidence {
    let bounds = serde_json::from_value(area.clone()).map_err(|_| "unobserved")?;
    owner(layers, bounds).ok_or("ambiguous")?.clone()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn negative_origin_and_occlusion() {
        let layers = [
            (
                RECT {
                    left: -100,
                    top: 0,
                    right: 0,
                    bottom: 80,
                },
                "popup",
            ),
            (
                RECT {
                    left: -900,
                    top: -200,
                    right: 0,
                    bottom: 800,
                },
                "background",
            ),
        ];
        assert_eq!(owner(&layers, [-90, 0, -1, 70]), Some(&"popup"));
        assert_eq!(owner(&layers, [-900, -100, -100, 80]), Some(&"background"));
        assert_eq!(owner(&layers, [-101, 0, -1, 80]), None);
        assert_eq!(owner(&layers, [-5, 0, 10, 30]), None);
        assert_eq!(owner(&layers, [0, 0, 0, 0]), None);
    }
}
