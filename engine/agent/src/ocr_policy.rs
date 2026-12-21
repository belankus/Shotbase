use anyhow::Result;
use rusqlite::Connection;
use windows_sys::Win32::{
    System::{
        Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS},
        SystemInformation::GetTickCount,
    },
    UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO},
};

use std::{
    sync::Mutex,
    time::{Duration, Instant},
};
use windows_sys::Win32::{Foundation::FILETIME, System::Threading::GetSystemTimes};

pub(super) const CPU_LIMIT: f64 = 30.0;
struct Times {
    idle: u64,
    kernel: u64,
    user: u64,
}
impl Times {
    fn read() -> Option<Self> {
        fn ticks(t: FILETIME) -> u64 {
            (u64::from(t.dwHighDateTime) << 32) | u64::from(t.dwLowDateTime)
        }
        let mut idle = FILETIME::default();
        let mut kernel = FILETIME::default();
        let mut user = FILETIME::default();
        // SAFETY: all three pointers refer to distinct writable FILETIMEs.
        if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
            return None;
        }
        Some(Self {
            idle: ticks(idle),
            kernel: ticks(kernel),
            user: ticks(user),
        })
    }
    fn percent_since(&self, previous: &Self) -> Option<f64> {
        // Windows includes idle time in the kernel counter.
        let total = self
            .kernel
            .checked_sub(previous.kernel)?
            .checked_add(self.user.checked_sub(previous.user)?)?;
        let busy = total.checked_sub(self.idle.checked_sub(previous.idle)?)?;
        (total > 0).then(|| 100.0 * busy as f64 / total as f64)
    }
}

// Share the interval with status requests. Polling the UI cannot reset the baseline.
struct Sample {
    at: Instant,
    times: Times,
    percent: Option<f64>,
}
fn system_cpu() -> Option<f64> {
    static LAST: Mutex<Option<Sample>> = Mutex::new(None);
    let mut last = LAST.lock().ok()?;
    let now = Instant::now();
    if let Some(prev) = last.as_ref()
        && now.duration_since(prev.at) < Duration::from_secs(1)
    {
        return prev.percent;
    }
    let previous = last.take();
    let times = Times::read()?;
    let percent = previous
        .filter(|p| now.duration_since(p.at) <= Duration::from_secs(3))
        .and_then(|p| times.percent_since(&p.times));
    *last = Some(Sample {
        at: now,
        times,
        percent,
    });
    percent
}

#[derive(Clone, Copy, Default)]
pub(super) struct Conditions {
    pub battery: bool,
    pub low: bool,
    pub active: bool,
    pub cpu: Option<f64>,
}

impl Conditions {
    pub fn current() -> Self {
        let mut power = SYSTEM_POWER_STATUS::default();
        let mut input = LASTINPUTINFO {
            cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32,
            dwTime: 0,
        };
        // SAFETY: both outputs are initialized writable Windows structures.
        unsafe {
            let known = GetSystemPowerStatus(&mut power) != 0;
            let active = GetLastInputInfo(&mut input) == 0
                || GetTickCount().wrapping_sub(input.dwTime) < 60_000;
            Self {
                cpu: system_cpu(),
                ..Self::from_power(known, power, active)
            }
        }
    }
    fn from_power(known: bool, p: SYSTEM_POWER_STATUS, active: bool) -> Self {
        let battery = known && p.ACLineStatus == 0 && p.BatteryFlag != 128;
        let low = known
            && (p.SystemStatusFlag == 1
                || (battery
                    && (p.BatteryLifePercent <= 20
                        || (p.BatteryFlag != 255 && p.BatteryFlag & 6 != 0))));
        Self {
            battery,
            low,
            active,
            cpu: None,
        }
    }
}

pub(super) struct Policy {
    pub paused: bool,
    pub idle_only: bool,
    pub pause_battery: bool,
    pub conditions: Conditions,
}
impl Policy {
    pub fn load(db: &Connection, conditions: Conditions) -> Result<Self> {
        Ok(db.query_row(
            "SELECT ocr_paused,ocr_idle_only,ocr_pause_battery FROM settings",
            [],
            |r| {
                Ok(Self {
                    paused: r.get(0)?,
                    idle_only: r.get(1)?,
                    pause_battery: r.get(2)?,
                    conditions,
                })
            },
        )?)
    }
    pub fn bulk_reason(&self) -> Option<&'static str> {
        if self.conditions.low {
            Some("low_power")
        } else if self.pause_battery && self.conditions.battery {
            Some("battery")
        } else if self.idle_only && self.conditions.active {
            Some("activity")
        } else if self.conditions.cpu.is_none() {
            Some("cpu_unknown")
        } else if self.conditions.cpu.is_some_and(|v| v >= CPU_LIMIT) {
            Some("cpu")
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cpu_counters() {
        let start = Times {
            idle: 100,
            kernel: 200,
            user: 50,
        };
        let end = Times {
            idle: 170,
            kernel: 280,
            user: 70,
        };
        assert_eq!(end.percent_since(&start), Some(30.0));
        assert_eq!(start.percent_since(&start), None);
        assert_eq!(start.percent_since(&end), None);
        assert_eq!(Times { idle: 201, ..end }.percent_since(&start), None);
    }
    #[test]
    fn power_thresholds() {
        let mut p = SYSTEM_POWER_STATUS {
            ACLineStatus: 0,
            BatteryLifePercent: 21,
            ..Default::default()
        };
        assert!(!Conditions::from_power(true, p, false).low);
        p.BatteryLifePercent = 20;
        assert!(Conditions::from_power(true, p, false).low);
        p.ACLineStatus = 1;
        assert!(!Conditions::from_power(true, p, false).low);
        p.SystemStatusFlag = 1;
        assert!(Conditions::from_power(true, p, false).low);
        assert!(!Conditions::from_power(false, p, false).low);
        p.SystemStatusFlag = 0;
        p.ACLineStatus = 0;
        p.BatteryFlag = 255;
        p.BatteryLifePercent = 255;
        assert!(!Conditions::from_power(true, p, false).low);
    }
}
