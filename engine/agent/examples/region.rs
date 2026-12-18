//! M2.3 experiment. Input is explicit geometry, never screenshot contents.
//! All bounds are half-open physical desktop pixels. Windows are front to back.
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{collections::BTreeMap, io};

#[derive(Clone, Copy)]
struct Rect(i32, i32, i32, i32);
impl Rect {
    fn parse(value: &Value, drag: bool) -> Result<Self> {
        let coords = value.as_array().context("expected four coordinates")?;
        ensure!(coords.len() == 4, "expected four coordinates");
        let get = |i: usize| -> Result<i32> {
            Ok(coords[i].as_i64().context("integer pixel")?.try_into()?)
        };
        let (x, y, u, v) = (get(0)?, get(1)?, get(2)?, get(3)?);
        ensure!(
            x != u && y != v && (drag || x < u && y < v),
            "invalid rectangle"
        );
        Ok(Self(x.min(u), y.min(v), x.max(u), y.max(v)))
    }
    fn contains(self, x: i32, y: i32) -> bool {
        self.0 <= x && x < self.2 && self.1 <= y && y < self.3
    }
}

fn analyze(data: &Value) -> Result<Value> {
    let selection = Rect::parse(&data["drag"], true)?;
    let monitors = data["monitors"].as_array().context("missing monitors")?;
    let layers = data["windows"].as_array().context("missing windows")?;
    ensure!(
        (1..=16).contains(&monitors.len()) && layers.len() <= 128,
        "unsupported layout"
    );
    let screens = monitors
        .iter()
        .map(|m| Rect::parse(m, false))
        .collect::<Result<Vec<_>>>()?;
    let mut windows = Vec::new();
    for layer in layers {
        let name = layer["app"].as_str().filter(|n| !n.is_empty());
        windows.push((Rect::parse(&layer["rect"], false)?, name));
    }
    // Split at every boundary. Each resulting cell has exactly one topmost owner.
    let mut xs = vec![selection.0, selection.2];
    let mut ys = vec![selection.1, selection.3];
    for r in screens.iter().chain(windows.iter().map(|w| &w.0)) {
        xs.extend([r.0, r.2].map(|x| x.clamp(selection.0, selection.2)));
        ys.extend([r.1, r.3].map(|y| y.clamp(selection.1, selection.3)));
    }
    for edges in [&mut xs, &mut ys] {
        edges.sort_unstable();
        edges.dedup();
    }
    let mut pixels = 0u64;
    let mut shares = BTreeMap::<&str, u64>::new();
    for xx in xs.windows(2) {
        for yy in ys.windows(2) {
            let (x, y) = (xx[0], yy[0]);
            if !screens.iter().any(|r| r.contains(x, y)) {
                continue;
            }
            let area = u64::from(xx[1].abs_diff(x)) * u64::from(yy[1].abs_diff(y));
            pixels += area;
            if let Some((_, app)) = windows.iter().find(|(r, _)| r.contains(x, y)) {
                let Some(name) = app else {
                    return Ok(json!({"kind":"unknown","reason":"blocked"}));
                };
                *shares.entry(name).or_default() += area;
            }
        }
    }
    // Desktop counts in the denominator. Gaps between monitors do not.
    let mut ranked: Vec<_> = shares.iter().collect();
    ranked.sort_by_key(|(_, area)| std::cmp::Reverse(**area));
    let meets = |index: usize, percent: u128| {
        ranked
            .get(index)
            .is_some_and(|(_, area)| u128::from(**area) * 100 >= u128::from(pixels) * percent)
    };
    let (kind, app) = if meets(1, 25) {
        ("multiple", None)
    } else if meets(0, 70) {
        ("single", Some(ranked[0].0))
    } else {
        ("unknown", None)
    };
    Ok(json!({"kind":kind,"app":app,"pixels":pixels,"shares":shares}))
}
fn main() -> Result<()> {
    let data: Value = serde_json::from_reader(io::stdin())?;
    println!("{}", analyze(&data)?);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn scene(front: i32) -> Value {
        json!({"drag":[100,100,0,0],"monitors":[[0,0,100,100]],
            "windows":[{"app":"B","rect":[0,0,front,100]},{"app":"A","rect":[0,0,100,100]}]})
    }
    #[test]
    fn reversed_drag_and_thresholds() -> Result<()> {
        for (x, kind) in [
            (24, "single"),
            (25, "multiple"),
            (50, "multiple"),
            (75, "multiple"),
            (76, "single"),
        ] {
            let r = analyze(&scene(x))?;
            assert_eq!(r["kind"], kind);
            assert_eq!(r["shares"]["A"], 100 * (100 - x));
        }
        Ok(())
    }
    #[test]
    fn front_to_back_and_same_app() -> Result<()> {
        let mut d = scene(50);
        d["windows"][0]["app"] = json!("A");
        assert_eq!(analyze(&d)?["shares"], json!({"A":10000}));
        d["windows"][0]["app"] = Value::Null;
        assert_eq!(analyze(&d)?, json!({"kind":"unknown","reason":"blocked"}));
        d["windows"].as_array_mut().unwrap().reverse();
        assert_eq!(analyze(&d)?["app"], "A");
        Ok(())
    }
    #[test]
    fn desktop_and_offscreen() -> Result<()> {
        let mut d = scene(69);
        d["windows"].as_array_mut().unwrap().pop();
        assert_eq!(analyze(&d)?["kind"], "unknown");
        d["windows"][0]["rect"] = json!([0, 0, 70, 100]);
        assert_eq!(analyze(&d)?["app"], "B");
        d["drag"] = json!([-100, -100, 0, 0]);
        assert_eq!(analyze(&d)?["pixels"], 0);
        d["drag"] = json!([1, 0, 1, 2]);
        assert!(analyze(&d).is_err());
        Ok(())
    }
    #[test]
    fn mixed_dpi_negative_origin_gap_and_duplicate_screen() -> Result<()> {
        // Local logical pixels are scaled before adding each physical monitor origin.
        let physical = |origin: i32, dip: i32, dpi: i32| origin + dip * dpi / 96;
        let left = physical(-1920, 1280, 120);
        let right = physical(0, 160, 192);
        let d = json!({"drag":[left,-100,right,300],
          "monitors":[[-1920,-180,0,900],[0,0,2560,1440],[0,0,2560,1440]],
          "windows":[{"app":"A","rect":[-1920,-180,0,900]},{"app":"B","rect":[0,0,2560,1440]}]});
        let r = analyze(&d)?;
        assert_eq!(r["shares"], json!({"A":128000,"B":96000}));
        assert_eq!(r["pixels"], 224000);
        assert_eq!(r["kind"], "multiple");
        Ok(())
    }
}
