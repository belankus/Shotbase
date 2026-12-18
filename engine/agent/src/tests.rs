use super::library::Library;
use anyhow::Result;
use rusqlite::Connection;
use std::{env, fs, path::PathBuf};

struct Fixture(PathBuf);
impl Fixture {
    fn new(name: &str) -> Result<Self> {
        let path = env::temp_dir().join(format!("shotbase-{name}-{}", std::process::id()));
        fs::create_dir(&path)?;
        Ok(Self(path))
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn protocol_and_reopen() -> Result<()> {
    let dir = Fixture::new("contract")?;
    let mut lines = include_str!("../../../shared/protocol/list.jsonl").lines();
    let req: serde_json::Value = serde_json::from_str(lines.next().unwrap())?;
    let expected: serde_json::Value = serde_json::from_str(lines.next().unwrap())?;
    fs::create_dir(dir.0.join("Inbox"))?;
    fs::copy(
        "../../tests/fixtures/Alpine.png",
        dir.0.join("Inbox/Alpine.png"),
    )?;
    for _ in 0..2 {
        let mut m = super::monitor::Monitor::open(&dir.0)?;
        let data = m.command(&req)?;
        assert_eq!(data["items"].as_array().unwrap().len(), 1);
        for key in ["id", "name", "thumbnail"] {
            assert_eq!(data["items"][0][key], expected["result"]["items"][0][key]);
        }
        assert_eq!(
            image::image_dimensions(dir.0.join("cache/1.png"))?,
            (480, 270)
        );
    }
    Ok(())
}

#[test]
fn offline_timeline_uses_persisted_utc_and_fallback() -> Result<()> {
    let dir = Fixture::new("timeline")?;
    let lib = Library::open(&dir.0)?;
    lib.db.execute("UPDATE roots SET offline=1", [])?;
    for (stamp, source, utc) in [
        (
            "133000000000000001:133000000000000002:99",
            "created",
            133000000000000001_i64,
        ),
        (
            "0:133000000000000002:99",
            "modified",
            133000000000000002_i64,
        ),
        ("", "modified", 0),
    ] {
        lib.db.execute(
            "INSERT OR REPLACE INTO shots(id,root,path,stamp) VALUES(1,1,'offline.png',?1)",
            [stamp],
        )?;
        let data = lib.snapshot()?;
        assert_eq!(data["items"][0]["timeSource"], source);
        assert_eq!(data["items"][0]["fileTimeUtc"], utc);
    }
    Ok(())
}

#[test]
fn upgrade_existing_library() -> Result<()> {
    let dir = Fixture::new("upgrade")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    db.execute_batch(include_str!("../schema.sql"))?;
    db.execute("INSERT INTO shots VALUES(17,'Alpine.png',1)", [])?;
    drop(db);
    let mut lib = Library::open(&dir.0)?;
    fs::copy(
        "../../tests/fixtures/Alpine.png",
        dir.0.join("Inbox/Alpine.png"),
    )?;
    lib.scan()?;
    assert_eq!(lib.snapshot()?["items"][0]["id"], 17);
    let backup = Connection::open(dir.0.join("library.v1.backup.db"))?;
    assert_eq!(
        backup.query_row("PRAGMA user_version", [], |r| r.get::<_, i32>(0))?,
        1
    );
    Ok(())
}

#[test]
fn rename_move_copy_and_cleanup() -> Result<()> {
    let dir = Fixture::new("rename")?;
    let other = Fixture::new("other")?;
    let mut lib = Library::open(&dir.0)?;
    lib.configure("roots.add", &other.0)?;
    let path = dir.0.join("Inbox/image.png");
    fs::copy("../../tests/fixtures/Alpine.png", &path)?;
    lib.scan()?;
    lib.db.execute("UPDATE shots SET favorite=1", [])?;
    let mut src = path;
    for dest in [dir.0.join("Inbox/new.png"), other.0.join("moved.png")] {
        fs::rename(&src, &dest)?;
        lib.scan()?;
        let data = lib.snapshot()?;
        assert_eq!(data["items"][0]["favorite"], true);
        assert_eq!(data["items"][0]["id"], 1);
        assert_eq!(data["items"].as_array().unwrap().len(), 1);
        src = dest;
    }
    fs::copy(src, other.0.join("copy.png"))?;
    lib.scan()?;
    assert_eq!(lib.snapshot()?["items"].as_array().unwrap().len(), 2);
    assert_eq!(lib.snapshot()?["items"][0]["favorite"], false);
    lib.configure("roots.remove", &other.0)?;
    lib.clean()?;
    assert_eq!(fs::read_dir(lib.cache)?.count(), 0);
    assert_eq!(fs::read_dir(&other.0)?.count(), 2);
    Ok(())
}
