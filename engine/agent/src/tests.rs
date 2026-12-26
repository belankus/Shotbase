use super::library::Library;
use anyhow::Result;
use rusqlite::Connection;
use serde_json::json;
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
        let mut m = super::monitor::Monitor::open(&dir.0, true)?;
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
fn organize_restart_and_delete() -> Result<()> {
    let dir = Fixture::new("organize")?;
    let mut lib = Library::open(&dir.0, true)?;
    let file = dir.0.join("Inbox/CODE review.png");
    fs::copy("../../tests/fixtures/Alpine.png", &file)?;
    let original = fs::read(&file)?;
    lib.scan()?;
    lib.organize("shots.favorite", &json!({"shotId":1,"enabled":true}))?;
    lib.organize("collections.create", &json!({"name":" Alpha ","shotId":1}))?;
    assert!(
        lib.organize("collections.create", &json!({"name":"alpha"}))
            .is_err()
    );
    assert!(
        lib.organize("collections.create", &json!({"name":"  "}))
            .is_err()
    );
    assert!(
        lib.organize(
            "collections.create",
            &json!({"name":"Rollback","shotId":999})
        )
        .is_err()
    );
    lib.organize("collections.create", &json!({"name":"Beta"}))?;
    let beta = lib.snapshot()?["collections"][1]["id"].clone();
    for enabled in [true, false, true, true] {
        lib.organize(
            "collections.setMembership",
            &json!({"collectionId":beta,"shotId":1,"enabled":enabled}),
        )?;
        assert_eq!(
            lib.snapshot()?["collections"][1]["shotIds"]
                .as_array()
                .unwrap()
                .len(),
            enabled as usize
        );
    }
    assert_eq!(lib.snapshot()?["collections"].as_array().unwrap().len(), 2);
    lib.organize("collections.delete", &json!({"collectionId":1}))?;
    drop(lib);
    let mut lib = Library::open(&dir.0, true)?;
    lib.scan()?;
    let data = lib.snapshot()?;
    assert_eq!(
        data["collections"],
        json!([{"id":beta,"name":"Beta","shotIds":[1]}])
    );
    assert_eq!(data["items"][0]["favorite"], true);
    assert_eq!(original, fs::read(file)?);
    Ok(())
}

#[test]
fn exclusion_clears_private_metadata_and_cache() -> Result<()> {
    let dir = Fixture::new("excluded")?;
    let mut lib = Library::open(&dir.0, true)?;
    let secret = dir.0.join("Inbox/excluded");
    fs::create_dir(&secret)?;
    let file = secret.join("private.png");
    fs::copy("../../tests/fixtures/Alpine.png", &file)?;
    lib.scan()?;
    lib.organize("collections.create", &json!({"name":"One","shotId":1}))?;
    lib.configure("exclusions.add", &secret)?;
    lib.clean()?;
    lib.scan()?;
    assert_eq!(
        lib.db
            .query_row("SELECT count(*) FROM shots", [], |r| r.get::<_, i64>(0))?,
        0
    );
    assert_eq!(lib.snapshot()?["collections"][0]["shotIds"], json!([]));
    assert_eq!(fs::read_dir(&lib.cache)?.count(), 0);
    assert!(file.exists());
    assert!(
        !fs::read_dir(&dir.0)?
            .flatten()
            .any(|f| f.path().extension().is_some_and(|s| s == "log"))
    );
    Ok(())
}

#[test]
fn fresh_profile_does_not_create_legacy_inbox() -> Result<()> {
    let dir = Fixture::new("fresh-profile")?;
    let lib = Library::open(&dir.0, false)?;
    assert!(!dir.0.join("Inbox").exists());
    assert!(lib.roots()?.is_empty());
    Ok(())
}

#[test]
fn migrate_v2_retains_favorites() -> Result<()> {
    let dir = Fixture::new("v2")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    db.execute_batch(include_str!("../schema.sql"))?;
    db.execute_batch(include_str!("../migrate2.sql"))?;
    db.execute(
        "INSERT INTO shots(root,path,favorite) VALUES(1,'offline.png',1)",
        [],
    )?;
    drop(db);
    let lib = Library::open(&dir.0, false)?;
    assert!(dir.0.join("library.v2.backup.db").is_file());
    assert_eq!(lib.snapshot()?["items"][0]["favorite"], true);
    Ok(())
}

#[test]
fn offline_timeline_uses_persisted_utc_and_fallback() -> Result<()> {
    let dir = Fixture::new("timeline")?;
    let lib = Library::open(&dir.0, true)?;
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
    let mut lib = Library::open(&dir.0, true)?;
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
    let mut lib = Library::open(&dir.0, true)?;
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

#[test]
fn migrate_v4_preserves_app_preferences_and_labels() -> Result<()> {
    let dir = Fixture::new("v4")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    for sql in [
        include_str!("../schema.sql"),
        include_str!("../migrate2.sql"),
        include_str!("../migrate3.sql"),
        include_str!("../migrate4.sql"),
    ] {
        db.execute_batch(sql)?;
    }
    db.execute(
        "UPDATE settings SET context_enabled=1,excluded_apps='example.exe'",
        [],
    )?;
    db.execute(
        "INSERT INTO shots(id,root,path,app_name,app_source) VALUES(1,1,'a.png','Editor','manual')",
        [],
    )?;
    drop(db);
    let lib = Library::open(&dir.0, true)?;
    assert!(dir.0.join("library.v4.backup.db").is_file());
    assert_eq!(lib.preferences()?, (true, "example.exe".into()));
    let shot = &lib.snapshot()?["items"][0];
    assert_eq!(shot["app"], "Editor");
    assert_eq!(shot["appSource"], "manual");
    assert!(shot["appReason"].is_null());
    Ok(())
}

#[test]
fn migrate_v3_context_defaults_and_manual_override() -> Result<()> {
    let dir = Fixture::new("v3")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    db.execute_batch(include_str!("../schema.sql"))?;
    db.execute_batch(include_str!("../migrate2.sql"))?;
    db.execute_batch(include_str!("../migrate3.sql"))?;
    db.execute(
        "INSERT INTO shots(id,root,path,favorite) VALUES(1,1,'offline.png',1)",
        [],
    )?;
    drop(db);
    let mut lib = Library::open(&dir.0, true)?;
    assert!(dir.0.join("library.v3.backup.db").is_file());
    assert_eq!(lib.preferences()?, (false, String::new()));
    assert_eq!(lib.snapshot()?["items"][0]["appSource"], "unknown");
    lib.db.execute(
        "UPDATE shots SET app_name='Editor',app_source='estimated'",
        [],
    )?;
    lib.organize("shots.app", &json!({"shotId":1,"app":"VS Code"}))?;
    assert_eq!(lib.snapshot()?["items"][0]["appSource"], "manual");
    lib.organize("shots.app", &json!({"shotId":1,"app":""}))?;
    drop(lib);
    let lib = Library::open(&dir.0, true)?;
    let data = lib.snapshot()?;
    assert_eq!(data["items"][0]["appSource"], "cleared");
    assert!(data["items"][0]["app"].is_null());
    assert_eq!(data["items"][0]["favorite"], true);
    Ok(())
}

#[test]
fn exclusion_boundaries_and_overlap() -> Result<()> {
    let dir = Fixture::new("rules")?;
    let mut lib = Library::open(&dir.0, true)?;
    let root = dir.0.join("Inbox");
    let parent = root.join("Work");
    let child = parent.join("Draft");
    let deeper = child.join("More");
    let sibling = parent.join("Drafts");
    let outside = dir.0.join("Inbox2");
    for folder in [&deeper, &sibling, &outside] {
        fs::create_dir_all(folder)?;
    }
    lib.configure("exclusions.add", &child)?;
    for bad in [
        &root,
        &parent,
        &child,
        &deeper,
        &outside,
        &parent.join("DRAFT"),
        &parent.join("Draft/../Drafts"),
    ] {
        assert!(lib.configure("exclusions.add", bad).is_err());
    }
    lib.configure("exclusions.add", &sibling)?;
    assert_eq!(lib.exclusions()?.len(), 2);
    lib.configure("exclusions.remove", &child)?;
    assert_eq!(lib.exclusions()?, vec![sibling]);
    Ok(())
}

#[test]
fn scoped_scan_and_clear_preserve_siblings() -> Result<()> {
    let dir = Fixture::new("scoped")?;
    let ext = Fixture::new("scoped-other")?;
    let mut lib = Library::open(&dir.0, true)?;
    let inbox = dir.0.join("Inbox");
    lib.configure("roots.add", &ext.0)?;
    for root in [&inbox, &ext.0] {
        fs::copy("../../tests/fixtures/Alpine.png", root.join("original.png"))?;
        fs::create_dir_all(root.join("Work/Private"))?;
        lib.configure("exclusions.add", &root.join("Work/Private"))?;
    }
    lib.scan()?;
    fs::remove_file(inbox.join("original.png"))?;
    fs::copy("../../tests/fixtures/Orchid.png", ext.0.join("new.png"))?;
    let id = lib
        .roots()?
        .into_iter()
        .find(|(_, p)| p == &inbox)
        .unwrap()
        .0;
    lib.scan_root(Some(id))?;
    let state = lib.snapshot()?;
    assert_eq!(state["items"].as_array().unwrap().len(), 1);
    assert_eq!(state["items"][0]["name"], "original.png");
    lib.configure("exclusions.clear", &inbox.join("Work"))?;
    assert_eq!(lib.exclusions()?, vec![ext.0.join("Work/Private")]);
    Ok(())
}

#[test]
fn persistent_app_names() -> Result<()> {
    use super::library::apply_detection;
    let dir = Fixture::new("names")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    db.execute_batch(concat!(
        include_str!("../schema.sql"),
        include_str!("../migrate2.sql"),
        include_str!("../migrate3.sql"),
        include_str!("../migrate4.sql"),
        include_str!("../migrate5.sql")
    ))?;
    db.execute_batch(
        "INSERT INTO shots(id,root,path,app_name,app_source) VALUES
        (1,1,'a.png','explorer','estimated'),(2,1,'b.png','VS Code','estimated'),
        (3,1,'c.png','explorer','manual');",
    )?;
    drop(db);
    let mut lib = Library::open(&dir.0, true)?;
    assert!(dir.0.join("library.v5.backup.db").exists());
    assert!(lib.snapshot()?["items"][1]["detectedApp"].is_null());
    lib.organize("shots.app", &json!({"shotId":1,"app":"File Explorer"}))?;
    drop(lib);
    let mut lib = Library::open(&dir.0, true)?;
    for id in 4..=9 {
        lib.db.execute(
            "INSERT INTO shots(id,root,path) VALUES(?1,1,?1||'.png')",
            [id],
        )?;
    }
    let detect =
        |lib: &Library, id: i64, source: Option<&str>, expected: Option<&str>| -> Result<()> {
            apply_detection(&lib.db, id, source, "screen")?;
            let label: Option<String> =
                lib.db
                    .query_row("SELECT app_name FROM shots WHERE id=?1", [id], |r| r.get(0))?;
            assert_eq!(label.as_deref(), expected);
            Ok(())
        };
    detect(&lib, 3, Some("explorer"), Some("explorer"))?;
    detect(&lib, 4, Some("Explorer"), Some("File Explorer"))?;
    detect(&lib, 5, Some("code"), Some("VS Code"))?;
    detect(&lib, 6, None, None)?;
    lib.organize("shots.app", &json!({"shotId":6,"app":"explorer"}))?;
    lib.organize(
        "shots.app",
        &json!({"shotId":4,"app":"One","scope":"single"}),
    )?;
    detect(&lib, 7, Some("explorer"), Some("File Explorer"))?;
    lib.organize("shots.app", &json!({"shotId":7,"app":"New"}))?;
    detect(&lib, 8, Some("explorer"), Some("New"))?;
    lib.organize(
        "shots.app",
        &json!({"shotId":8,"app":"New","scope":"forget"}),
    )?;
    detect(&lib, 9, Some("explorer"), Some("explorer"))?;
    Ok(())
}

#[cfg(feature = "ocr")]
#[test]
fn upgrade_v6_ocr_stays_off() -> Result<()> {
    let dir = Fixture::new("ocr-upgrade")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    for sql in [
        include_str!("../schema.sql"),
        include_str!("../migrate2.sql"),
        include_str!("../migrate3.sql"),
        include_str!("../migrate4.sql"),
        include_str!("../migrate5.sql"),
        include_str!("../migrate6.sql"),
    ] {
        db.execute_batch(sql)?;
    }
    db.execute_batch(
        "INSERT INTO shots(root,path,favorite) VALUES(1,'existing.png',1);
                      INSERT INTO app_names VALUES('explorer','File Explorer');",
    )?;
    drop(db);
    let mut lib = Library::open(&dir.0, true)?;
    let backup = Connection::open(dir.0.join("library.v6.backup.db"))?;
    assert_eq!(
        backup.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))?,
        6
    );
    assert_eq!(lib.snapshot()?["items"][0]["favorite"], true);
    assert_eq!(
        lib.db
            .query_row("SELECT label FROM app_names", [], |r| r.get::<_, String>(0))?,
        "File Explorer"
    );
    let state = super::ocr::request(&mut lib.db, "ocr.status", &json!({}))?;
    assert_eq!(state["mode"], "off");
    assert_eq!(state["queued"], 0);
    Ok(())
}

#[cfg(feature = "ocr")]
#[test]
fn ocr_same_stamp_overwrite() -> Result<()> {
    use sha2::{Digest, Sha256};
    let dir = Fixture::new("same-stamp")?;
    let mut lib = Library::open(&dir.0, true)?;
    let path = dir.0.join("Inbox/test.png");
    fs::copy("../../tests/fixtures/Alpine.png", &path)?;
    lib.scan()?;
    let bytes = fs::read(&path)?;
    let hash = Sha256::digest(&bytes);
    lib.db.execute("UPDATE settings SET ocr_mode='new'", [])?;
    lib.db.execute(
        "INSERT INTO ocr_jobs(shot,status,digest) VALUES(1,'indexed',?1)",
        [&hash[..]],
    )?;
    lib.db
        .execute("INSERT INTO ocr_text(rowid,body) VALUES(1,'previous')", [])?;
    let stamp = fs::metadata(&path)?.modified()?;
    let mut replacement = fs::read("../../tests/fixtures/Lagoon.png")?;
    assert!(replacement.len() <= bytes.len());
    replacement.resize(bytes.len(), 0);
    fs::write(&path, replacement)?;
    fs::File::options()
        .write(true)
        .open(&path)?
        .set_modified(stamp)?;
    assert_eq!(
        lib.db
            .query_row("SELECT stamp FROM shots", [], |r| r.get::<_, String>(0))?,
        super::library::stamp(&fs::metadata(&path)?)
    );
    lib.modified
        .lock()
        .unwrap()
        .insert(super::library::key(&path));
    lib.scan()?;
    assert_eq!(
        lib.db
            .query_row("SELECT status FROM ocr_jobs", [], |r| r.get::<_, String>(0))?,
        "queued"
    );
    assert_eq!(
        lib.db
            .query_row("SELECT count(*) FROM ocr_text", [], |r| r.get::<_, i64>(0))?,
        0
    );
    Ok(())
}

#[cfg(feature = "ocr")]
#[test]
fn ocr_upgrade_v7_keeps_results() -> Result<()> {
    let dir = Fixture::new("ocr-migration")?;
    let db = Connection::open(dir.0.join("library.db"))?;
    for sql in [
        include_str!("../schema.sql"),
        include_str!("../migrate2.sql"),
        include_str!("../migrate3.sql"),
        include_str!("../migrate4.sql"),
        include_str!("../migrate5.sql"),
        include_str!("../migrate6.sql"),
        include_str!("../migrate7.sql"),
    ] {
        db.execute_batch(sql)?;
    }
    db.execute_batch(
        "UPDATE settings SET ocr_mode='all';
        INSERT INTO shots(root,path) VALUES(1,'old.png'),(1,'waiting.png');
        UPDATE ocr_jobs SET status='indexed' WHERE shot=1;
        INSERT INTO ocr_text(rowid,body) VALUES(1,'retained');",
    )?;
    drop(db);
    let mut lib = Library::open(&dir.0, true)?;
    assert!(dir.0.join("library.v7.backup.db").is_file());
    let state = super::ocr::request(&mut lib.db, "ocr.status", &json!({}))?;
    assert_eq!(state["queued"], 1);
    assert_eq!(state["indexed"], 1);
    assert_eq!(state["idleOnly"], true);
    assert_eq!(state["pauseOnBattery"], true);
    assert_eq!(
        super::ocr::request(&mut lib.db, "ocr.get", &json!({"shotId":1}))?["text"],
        "retained"
    );
    Ok(())
}

#[cfg(feature = "ocr")]
#[test]
fn clear_removes_legacy_fts_terms_from_active_database() -> Result<()> {
    let dir = Fixture::new("ocr-privacy")?;
    let mut lib = Library::open(&dir.0, true)?;
    let path = dir.0.join("library.db");
    lib.db.execute_batch(
        "INSERT INTO ocr_text(ocr_text,rank) VALUES('secure-delete',0);
         UPDATE settings SET ocr_mode='all';
         INSERT INTO shots(root,path) VALUES(1,'sample.png');
         INSERT INTO ocr_text(rowid,body) VALUES(1,'privatecanaryword');",
    )?;
    let contains = || -> Result<bool> {
        let term = b"privatecanaryword";
        Ok(std::fs::read(&path)?.windows(term.len()).any(|w| w == term))
    };
    assert!(contains()?);
    drop(lib);
    lib = Library::open(&dir.0, true)?;
    super::ocr::request(&mut lib.db, "ocr.clear", &json!({}))?;
    assert!(!contains()?);
    Ok(())
}
